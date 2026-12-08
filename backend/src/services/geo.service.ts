import dns from 'node:dns';
import net from 'node:net';
import { env } from '../config/env.js';
import { normalizeVehicleCategory } from '../config/vehicles.js';
import { getRedis } from '../config/redis.js';
import { query } from '../db/pool.js';
import { sampleFilter } from './media.service.js';
import type { UnifiedDriverState } from './availability.service.js';

dns.setDefaultResultOrder('ipv4first');
net.setDefaultAutoSelectFamily(false);

export interface LatLngPoint {
  lat: number;
  lng: number;
}

export interface RouteAlternative {
  distanceKm: number;
  estimatedMinutes: number;
  polyline: LatLngPoint[];
}

export interface RouteCalculationResult {
  distanceKm: number;
  estimatedMinutes: number;
  polyline: LatLngPoint[];
  alternatives?: RouteAlternative[];
  source: 'google' | 'haversine';
}

export interface PlaceSuggestion {
  id: string;
  name: string;
  area: string;
  city: string;
  address: string;
  lat: number;
  lng: number;
  source: 'catalog' | 'restaurant' | 'google';
}

const PLUS_CODE_RE = /^[23456789CFGHJMPQRVWX]{4,8}\+[23456789CFGHJMPQRVWX]{2,4}$/i;
const COLOMBO_CODE_RE = /^C[O0](\d{1,2})$/i;
const INTERNAL_SHORT_CODE_RE = /^[A-Z]{1,3}\s*\d{1,3}$/i;
const POSTAL_ONLY_RE = /^\d{4,6}$/;
const PUNCTUATION_ONLY_RE = /^[/\\\-.,;:\s]+$/;

function isJunkLocationToken(token: string | null | undefined): boolean {
  if (!token) return true;
  const trimmed = token.trim();
  if (!trimmed || trimmed.length < 2) return true;
  if (PUNCTUATION_ONLY_RE.test(trimmed)) return true;
  if (POSTAL_ONLY_RE.test(trimmed)) return true;
  if (PLUS_CODE_RE.test(trimmed)) return true;
  if (/^\d+\/\d+$/.test(trimmed)) return true;
  if (/^sri\s+lanka$/i.test(trimmed)) return true;
  return false;
}

function cleanAddressToken(raw: string | null | undefined): string {
  if (!raw) return '';
  let s = raw.trim();
  // Remove leading/standalone Google Plus Codes like "M2RF+X8C" or "VVHF+JH4"
  s = s
    .split(',')
    .map((part) => part.trim())
    .filter((part) => !PLUS_CODE_RE.test(part))
    .join(', ')
    .trim();
  // Expand postal zone shorthand like CO5 / C05 -> Colombo 05
  const coMatch = COLOMBO_CODE_RE.exec(s);
  if (coMatch) {
    const zoneNum = Number(coMatch[1]);
    if (zoneNum >= 1 && zoneNum <= 15) {
      return `Colombo ${String(zoneNum).padStart(2, '0')}`;
    }
    return 'Colombo';
  }
  return s;
}

/**
 * Normalizes a Sri Lankan city label so internal postal/district codes (e.g. "CO5", "40000"),
 * punctuation fragments ("/"), Plus Codes, or empty strings are never surfaced as customer cities.
 */
export function normalizeSriLankaCityLabel(
  rawCity?: string | null,
  fallbackArea?: string | null,
  formattedAddress?: string | null,
  nearestCatalogCity?: string | null
): string {
  const candidates = [rawCity, fallbackArea];
  if (formattedAddress) {
    const parts = formattedAddress.split(',').map((p) => p.trim()).reverse();
    candidates.push(...parts);
  }
  if (nearestCatalogCity) {
    candidates.push(nearestCatalogCity);
  }

  for (const candidate of candidates) {
    if (!candidate) continue;
    const expanded = cleanAddressToken(candidate);
    if (!expanded || isJunkLocationToken(expanded)) continue;
    if (INTERNAL_SHORT_CODE_RE.test(expanded)) continue;

    // Normalize "Colombo 05" / "Colombo 00500" -> city "Colombo"
    const colomboZone = /^Colombo(?:\s+\d{1,5})?$/i.exec(expanded);
    if (colomboZone) {
      return 'Colombo';
    }

    // Strip trailing postal codes like "Jaffna 40000" -> "Jaffna"
    const withoutPostal = expanded.replace(/\s+\d{4,6}$/, '').trim();
    if (!withoutPostal || isJunkLocationToken(withoutPostal)) continue;
    if (INTERNAL_SHORT_CODE_RE.test(withoutPostal)) continue;
    if (/^C[O0]\d{1,2}$/i.test(withoutPostal)) return 'Colombo';

    return withoutPostal;
  }

  return 'Colombo';
}

export interface NearbyDriverResult {
  driverId: string;
  userId: string;
  name: string;
  phone: string;
  vehicleType: string;
  vehicleName: string;
  plateNumber: string;
  rating: number;
  lat: number;
  lng: number;
  heading: number;
  straightLineKm?: number;
  distanceKm: number;
  etaMins: number;
}

export function isValidGpsCoordinates(lat: number, lng: number): boolean {
  if (
    typeof lat !== 'number' ||
    typeof lng !== 'number' ||
    !Number.isFinite(lat) ||
    !Number.isFinite(lng)
  ) {
    return false;
  }
  if (lat < -90 || lat > 90 || lng < -180 || lng > 180) {
    return false;
  }
  // Reject Null Island (0, 0) uninitialized GPS coordinates
  if (Math.abs(lat) < 0.001 && Math.abs(lng) < 0.001) {
    return false;
  }
  return true;
}

export function assertValidGpsCoordinates(
  lat: number,
  lng: number,
  label = 'GPS'
): void {
  if (!isValidGpsCoordinates(lat, lng)) {
    throw new Error(
      `Invalid ${label} coordinates (${lat}, ${lng}). Valid non-zero latitude/longitude required.`
    );
  }
}

const EARTH_RADIUS_KM = 6371.0;

export function toRad(deg: number): number {
  return (deg * Math.PI) / 180;
}

export function calculateHaversineKm(
  lat1: number,
  lng1: number,
  lat2: number,
  lng2: number
): number {
  const dLat = toRad(lat2 - lat1);
  const dLng = toRad(lng2 - lng1);
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos(toRad(lat1)) *
      Math.cos(toRad(lat2)) *
      Math.sin(dLng / 2) *
      Math.sin(dLng / 2);
  const c = 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
  return EARTH_RADIUS_KM * c;
}

export interface BreadcrumbValidation {
  accepted: boolean;
  reason?: string;
  incrementalKm: number;
}

/**
 * Filters GPS noise and impossible velocity jumps before accumulating trip distance.
 */
export function validateGpsBreadcrumb(params: {
  prevLat: number | null;
  prevLng: number | null;
  prevTimestampMs: number | null;
  lat: number;
  lng: number;
  timestampMs: number;
  accuracyM: number;
}): BreadcrumbValidation {
  if (params.accuracyM > 75) {
    return {
      accepted: false,
      reason: `Low GPS accuracy (${params.accuracyM.toFixed(0)}m > 75m)`,
      incrementalKm: 0,
    };
  }

  if (params.prevLat === null || params.prevLng === null || params.prevTimestampMs === null) {
    return { accepted: true, incrementalKm: 0 };
  }

  const distKm = calculateHaversineKm(
    params.prevLat,
    params.prevLng,
    params.lat,
    params.lng
  );
  const dtHours = Math.max((params.timestampMs - params.prevTimestampMs) / 3_600_000, 1 / 3600);
  const impliedSpeedKmh = distKm / dtHours;

  if (distKm > 0.05 && impliedSpeedKmh > 165) {
    return {
      accepted: false,
      reason: `Velocity spike rejected (${impliedSpeedKmh.toFixed(0)} km/h)`,
      incrementalKm: 0,
    };
  }

  // Ignore < 6m stationary drift so meter does not tick while parked in traffic
  const effectiveKm = distKm < 0.006 ? 0 : distKm;
  return {
    accepted: true,
    incrementalKm: Number(effectiveKm.toFixed(4)),
  };
}

/**
 * Builds a multi-segment road-corridor polyline when the Google Routes API is unavailable,
 * following realistic urban grid/collector deflections instead of a 2-point straight line.
 */
function buildRoadCorridorPolyline(
  originLat: number,
  originLng: number,
  destLat: number,
  destLng: number,
  segments = 16
): LatLngPoint[] {
  const dLat = destLat - originLat;
  const dLng = destLng - originLng;
  const len = Math.hypot(dLat, dLng);
  if (len < 1e-5) {
    return [
      { lat: originLat, lng: originLng },
      { lat: destLat, lng: destLng },
    ];
  }
  // Perpendicular unit vector for subtle road-network curvature
  const perpLat = -dLng / len;
  const perpLng = dLat / len;
  const maxOffset = Math.min(0.008, len * 0.12);

  const pts: LatLngPoint[] = [];
  for (let i = 0; i <= segments; i++) {
    const t = i / segments;
    // Smooth S-curve + collector turn profile along Sri Lankan arterial corridors
    const wave =
      Math.sin(t * Math.PI) * 0.65 +
      Math.sin(t * Math.PI * 2) * 0.35;
    const offset = (i === 0 || i === segments) ? 0 : maxOffset * wave;
    pts.push({
      lat: Number((originLat + dLat * t + perpLat * offset).toFixed(6)),
      lng: Number((originLng + dLng * t + perpLng * offset).toFixed(6)),
    });
  }
  return pts;
}

/**
 * Decodes a Google Maps encoded polyline string (precision 1e-5) into LatLng points.
 */
export function decodeGooglePolyline(encoded: string): LatLngPoint[] {
  const points: LatLngPoint[] = [];
  if (!encoded) return points;
  let index = 0;
  let lat = 0;
  let lng = 0;

  while (index < encoded.length) {
    let shift = 0;
    let result = 0;
    let byte = 0;
    do {
      byte = encoded.charCodeAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20 && index < encoded.length);
    const dLat = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lat += dLat;

    shift = 0;
    result = 0;
    do {
      byte = encoded.charCodeAt(index++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    } while (byte >= 0x20 && index < encoded.length);
    const dLng = (result & 1) !== 0 ? ~(result >> 1) : result >> 1;
    lng += dLng;

    points.push({ lat: lat / 1e5, lng: lng / 1e5 });
  }
  return points;
}

function parseGoogleDurationSeconds(durationStr?: string): number {
  if (!durationStr) return 0;
  const match = /^(\d+(?:\.\d+)?)s$/.exec(durationStr.trim());
  return match ? Math.round(Number(match[1])) : 0;
}

/**
 * Computes road distance, ETA, and polyline using Google Maps Routes API v2 with Redis caching
 * and multi-segment road corridor fallback when offline or unconfigured.
 */
export async function computeRoute(
  originLat: number,
  originLng: number,
  destLat: number,
  destLng: number
): Promise<RouteCalculationResult> {
  const straightKm = calculateHaversineKm(originLat, originLng, destLat, destLng);

  if (straightKm < 0.05) {
    return {
      distanceKm: 0.5,
      estimatedMinutes: 3,
      polyline: [
        { lat: originLat, lng: originLng },
        { lat: destLat, lng: destLng },
      ],
      alternatives: [],
      source: 'haversine',
    };
  }

  const cacheKey = `route:v3:google:${originLat.toFixed(4)},${originLng.toFixed(4)}:${destLat.toFixed(4)},${destLng.toFixed(4)}`;
  const redis = getRedis();
  if (redis) {
    try {
      const cached = await redis.get(cacheKey);
      if (cached) {
        return JSON.parse(cached) as RouteCalculationResult;
      }
    } catch {
      // Ignore cache read error
    }
  }

  if (env.googleMapsApiKey) {
    try {
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 5000);
      const resp = await fetch('https://routes.googleapis.com/directions/v2:computeRoutes', {
        method: 'POST',
        signal: controller.signal,
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': env.googleMapsApiKey,
          'X-Goog-FieldMask':
            'routes.duration,routes.distanceMeters,routes.polyline.encodedPolyline',
        },
        body: JSON.stringify({
          origin: {
            location: { latLng: { latitude: originLat, longitude: originLng } },
          },
          destination: {
            location: { latLng: { latitude: destLat, longitude: destLng } },
          },
          travelMode: 'DRIVE',
          routingPreference: 'TRAFFIC_AWARE',
          computeAlternativeRoutes: true,
        }),
      });
      clearTimeout(timeout);

      if (resp.ok) {
        const data = (await resp.json()) as {
          routes?: Array<{
            distanceMeters?: number;
            duration?: string;
            polyline?: { encodedPolyline?: string };
          }>;
        };
        const route = data.routes?.[0];
        if (route && (route.distanceMeters ?? 0) > 0) {
          const mapGoogleRoute = (r: {
            distanceMeters?: number;
            duration?: string;
            polyline?: { encodedPolyline?: string };
          }): RouteAlternative => {
            const poly = decodeGooglePolyline(r.polyline?.encodedPolyline ?? '');
            const durationSec = parseGoogleDurationSeconds(r.duration);
            return {
              distanceKm: Math.max(
                0.5,
                Number(((r.distanceMeters ?? 0) / 1000).toFixed(2))
              ),
              estimatedMinutes: Math.max(3, Math.round(durationSec / 60) + 2),
              polyline:
                poly.length >= 2
                  ? poly
                  : buildRoadCorridorPolyline(originLat, originLng, destLat, destLng),
            };
          };

          const primary = mapGoogleRoute(route);
          const alternatives = (data.routes ?? []).slice(1, 3).map(mapGoogleRoute);
          const result: RouteCalculationResult = {
            distanceKm: primary.distanceKm,
            estimatedMinutes: primary.estimatedMinutes,
            polyline: primary.polyline,
            alternatives,
            source: 'google',
          };

          if (redis) {
            await redis.set(cacheKey, JSON.stringify(result), 'EX', 600).catch(() => {});
          }
          return result;
        }
      }
    } catch {
      // Fall back to urban road corridor estimate below
    }
  }

  const urbanDistanceKm = Math.max(1.2, Number((straightKm * 1.32).toFixed(2)));
  const estimatedMinutes = Math.max(4, Math.round((urbanDistanceKm / 24.0) * 60 + 3));
  const polyline = buildRoadCorridorPolyline(originLat, originLng, destLat, destLng, 16);

  return {
    distanceKm: urbanDistanceKm,
    estimatedMinutes,
    polyline,
    alternatives: [],
    source: 'haversine',
  };
}

/**
 * Searches Sri Lanka locations across locations_catalog, approved restaurants, and Google Places API.
 */
export async function searchSriLankaLocations(rawQuery: string): Promise<PlaceSuggestion[]> {
  const q = rawQuery.trim();
  if (!q) {
    const allRes = await query<{
      id: string;
      name: string;
      area: string;
      city: string;
      address: string;
      lat: number;
      lng: number;
    }>('SELECT id, name, area, city, address, lat, lng FROM locations_catalog ORDER BY name LIMIT 15');
    return allRes.rows.map((l) => ({
      id: l.id,
      name: l.name,
      area: l.area,
      city: l.city,
      address: l.address,
      lat: Number(l.lat),
      lng: Number(l.lng),
      source: 'catalog' as const,
    }));
  }

  const pattern = `%${q}%`;
  const [catRes, restRes] = await Promise.all([
    query<{
      id: string;
      name: string;
      area: string;
      city: string;
      address: string;
      lat: number;
      lng: number;
    }>(
      `SELECT id, name, area, city, address, lat, lng
       FROM locations_catalog
       WHERE name ILIKE $1 OR area ILIKE $1 OR city ILIKE $1 OR address ILIKE $1
       ORDER BY name
       LIMIT 10`,
      [pattern]
    ),
    query<{
      id: string;
      name: string;
      city: string;
      address: string;
      lat: number;
      lng: number;
    }>(
      `SELECT id, name, city, address, lat, lng
       FROM restaurants
       WHERE approval_status = 'approved' AND ${sampleFilter('restaurants')} AND (name ILIKE $1 OR address ILIKE $1 OR city ILIKE $1)
       ORDER BY is_open DESC, rating DESC
       LIMIT 5`,
      [pattern]
    ),
  ]);

  const results: PlaceSuggestion[] = [
    ...catRes.rows.map((l) => ({
      id: l.id,
      name: l.name,
      area: l.area,
      city: l.city,
      address: l.address,
      lat: Number(l.lat),
      lng: Number(l.lng),
      source: 'catalog' as const,
    })),
    ...restRes.rows.map((r) => ({
      id: `place-${r.id}`,
      name: r.name,
      area: r.city,
      city: r.city,
      address: r.address,
      lat: Number(r.lat),
      lng: Number(r.lng),
      source: 'restaurant' as const,
    })),
  ];

  if (q.length >= 2 && results.length < 8 && env.googleMapsApiKey) {
    try {
      const searchQ = q.toLowerCase().includes('sri lanka') ? q : `${q}, Sri Lanka`;
      const placesUrl = `https://maps.googleapis.com/maps/api/place/textsearch/json?query=${encodeURIComponent(
        searchQ
      )}&region=lk&key=${encodeURIComponent(env.googleMapsApiKey)}`;
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 3500);
      const resp = await fetch(placesUrl, {
        signal: controller.signal,
        headers: { Accept: 'application/json' },
      });
      clearTimeout(timeout);
      if (resp.ok) {
        const data = (await resp.json()) as {
          status?: string;
          results?: Array<{
            place_id?: string;
            name?: string;
            formatted_address?: string;
            geometry?: { location?: { lat?: number; lng?: number } };
          }>;
        };
        if (data.status === 'OK' || data.status === 'ZERO_RESULTS') {
          const seenNames = new Set(results.map((r) => r.name.toLowerCase()));
          for (const item of (data.results ?? []).slice(0, 6)) {
            const lat = Number(item.geometry?.location?.lat);
            const lng = Number(item.geometry?.location?.lng);
            if (!isValidGpsCoordinates(lat, lng)) continue;
            const formatted = item.formatted_address?.trim() || item.name?.trim() || q;
            const rawShortName = item.name?.trim() || formatted.split(',')[0].trim();
            const shortName = cleanAddressToken(rawShortName) || rawShortName;
            if (seenNames.has(shortName.toLowerCase())) continue;
            seenNames.add(shortName.toLowerCase());
            const parts = formatted
              .split(',')
              .map((p) => p.trim())
              .filter((p) => p.length > 0 && !PLUS_CODE_RE.test(p) && !POSTAL_ONLY_RE.test(p));
            const rawArea =
              parts.length >= 2
                ? cleanAddressToken(parts[parts.length - 2])
                : cleanAddressToken(shortName);
            const area = isJunkLocationToken(rawArea) ? shortName : rawArea;
            const city = normalizeSriLankaCityLabel(
              parts.length >= 2 ? parts[parts.length - 2] : undefined,
              area,
              formatted
            );
            results.push({
              id: `gplace-${item.place_id ?? `${lat.toFixed(4)}-${lng.toFixed(4)}`}`,
              name: shortName,
              area: area || city,
              city,
              address: cleanAddressToken(formatted) || formatted,
              lat,
              lng,
              source: 'google',
            });
          }
        }
      }
    } catch {
      // Google Places optional enrichment; local catalog results still returned
    }
  }

  return results;
}

/**
 * Reverse-geocodes coordinates in Sri Lanka using Google Maps Geocoding API + catalog fallback.
 */
export async function reverseGeocodeSriLanka(
  lat: number,
  lng: number
): Promise<PlaceSuggestion> {
  const nearestRes = await query<{
    id: string;
    name: string;
    area: string;
    city: string;
    address: string;
    lat: number;
    lng: number;
    dist_m: number;
  }>(
    `SELECT id, name, area, city, address, lat, lng,
            ST_Distance(
              geom,
              ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography
            ) AS dist_m
     FROM locations_catalog
     ORDER BY dist_m ASC
     LIMIT 1`,
    [lng, lat]
  );

  const nearest = nearestRes.rows[0];
  if (nearest && Number(nearest.dist_m) <= 250) {
    return {
      id: nearest.id,
      name: nearest.name,
      area: nearest.area,
      city: nearest.city,
      address: nearest.address,
      lat,
      lng,
      source: 'catalog',
    };
  }

  if (env.googleMapsApiKey) {
    try {
      const url = `https://maps.googleapis.com/maps/api/geocode/json?latlng=${lat},${lng}&key=${encodeURIComponent(
        env.googleMapsApiKey
      )}`;
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 3500);
      const resp = await fetch(url, {
        signal: controller.signal,
        headers: { Accept: 'application/json' },
      });
      clearTimeout(timeout);
      if (resp.ok) {
        const data = (await resp.json()) as {
          status?: string;
          results?: Array<{
            formatted_address?: string;
            address_components?: Array<{
              long_name?: string;
              types?: string[];
            }>;
          }>;
        };
        const first = data.results?.[0];
        if (data.status === 'OK' && first?.formatted_address) {
          const comps = first.address_components ?? [];
          const findComp = (type: string) =>
            comps.find((c) => c.types?.includes(type))?.long_name?.trim();
          const rawArea =
            findComp('sublocality_level_1') ||
            findComp('sublocality') ||
            findComp('neighborhood') ||
            findComp('route') ||
            nearest?.area ||
            '';
          const cleanArea = cleanAddressToken(rawArea);
          const rawCity =
            findComp('locality') ||
            findComp('administrative_area_level_2') ||
            findComp('administrative_area_level_1');
          const city = normalizeSriLankaCityLabel(
            rawCity,
            cleanArea,
            first.formatted_address,
            nearest?.city
          );
          const area = !isJunkLocationToken(cleanArea) ? cleanArea : (nearest?.area || city);
          const rawShort =
            findComp('premise') ||
            findComp('point_of_interest') ||
            findComp('route') ||
            first.formatted_address.split(',')[0].trim();
          const shortName = !isJunkLocationToken(cleanAddressToken(rawShort))
            ? cleanAddressToken(rawShort)
            : area;
          return {
            id: `gpin-${lat.toFixed(5)}-${lng.toFixed(5)}`,
            name: shortName,
            area,
            city,
            address: cleanAddressToken(first.formatted_address) || first.formatted_address,
            lat,
            lng,
            source: 'google',
          };
        }
      }
    } catch {
      // Fall back to nearest hub description below
    }
  }

  const fallbackCity = normalizeSriLankaCityLabel(nearest?.city, nearest?.area);
  const fallbackArea = nearest?.area ?? fallbackCity;
  return {
    id: `pin-${lat.toFixed(5)}-${lng.toFixed(5)}`,
    name: `Pinned Location near ${nearest?.name ?? fallbackCity}`,
    area: fallbackArea,
    city: fallbackCity,
    address: `Near ${nearest?.name ?? fallbackCity} (${lat.toFixed(4)}, ${lng.toFixed(4)})`,
    lat,
    lng,
    source: 'catalog',
  };
}

/**
 * Forward-geocodes a Sri Lankan street address & city name via Google Geocoding API
 * with local Sri Lanka search/catalog fallback so restaurant & saved addresses always map accurately.
 */
export async function geocodeSriLankaAddress(
  address: string,
  city?: string
): Promise<{ lat: number; lng: number; city: string; address: string } | null> {
  const combinedQuery = [address.trim(), city?.trim()]
    .filter((s) => Boolean(s && s.length > 0))
    .join(', ');
  if (!combinedQuery) return null;

  if (env.googleMapsApiKey) {
    try {
      const q = combinedQuery.toLowerCase().includes('sri lanka')
        ? combinedQuery
        : `${combinedQuery}, Sri Lanka`;
      const url = `https://maps.googleapis.com/maps/api/geocode/json?address=${encodeURIComponent(
        q
      )}&region=lk&key=${encodeURIComponent(env.googleMapsApiKey)}`;
      const controller = new AbortController();
      const timeout = setTimeout(() => controller.abort(), 3500);
      const resp = await fetch(url, {
        signal: controller.signal,
        headers: { Accept: 'application/json' },
      });
      clearTimeout(timeout);
      if (resp.ok) {
        const data = (await resp.json()) as {
          status?: string;
          results?: Array<{
            formatted_address?: string;
            geometry?: { location?: { lat?: number; lng?: number } };
            address_components?: Array<{ long_name?: string; types?: string[] }>;
          }>;
        };
        const first = data.results?.[0];
        const lat = Number(first?.geometry?.location?.lat);
        const lng = Number(first?.geometry?.location?.lng);
        if (data.status === 'OK' && isValidGpsCoordinates(lat, lng)) {
          const comps = first?.address_components ?? [];
          const findComp = (type: string) =>
            comps.find((c) => c.types?.includes(type))?.long_name?.trim();
          const resolvedCity = normalizeSriLankaCityLabel(
            findComp('locality') || findComp('administrative_area_level_2') || city,
            findComp('sublocality_level_1') || findComp('sublocality'),
            first?.formatted_address
          );
          return {
            lat,
            lng,
            city: resolvedCity,
            address: cleanAddressToken(first?.formatted_address) || address.trim(),
          };
        }
      }
    } catch {
      // Fall back to searchSriLankaLocations
    }
  }

  const suggestions = await searchSriLankaLocations(combinedQuery).catch(() => []);
  const firstMatch = suggestions[0] ?? (city ? (await searchSriLankaLocations(city).catch(() => []))[0] : undefined);
  if (firstMatch && isValidGpsCoordinates(firstMatch.lat, firstMatch.lng)) {
    return {
      lat: firstMatch.lat,
      lng: firstMatch.lng,
      city: normalizeSriLankaCityLabel(firstMatch.city, firstMatch.area, firstMatch.address, city),
      address: firstMatch.address || address.trim(),
    };
  }
  return null;
}

const REDIS_GEO_KEY = (vehicleType: string) => `drivers:geo:${vehicleType}`;
const REDIS_META_KEY = (driverId: string) => `driver:meta:${driverId}`;

export async function updateDriverGeoLocation(params: {
  driverId: string;
  vehicleType: string;
  lat: number;
  lng: number;
  heading: number;
  speedKmh: number;
  accuracyM?: number;
  operatingCity?: string;
  isOnline: boolean;
  isAvailable: boolean;
  driverState?: UnifiedDriverState;
  activeBookingId?: string | null;
}): Promise<void> {
  assertValidGpsCoordinates(params.lat, params.lng, 'driver GPS');

  await query(
    `UPDATE drivers
     SET current_lat = $2,
         current_lng = $3,
         current_heading = $4,
         current_speed_kmh = $5,
         last_location_accuracy_m = COALESCE($6, last_location_accuracy_m),
         operating_city = COALESCE(NULLIF($7, ''), operating_city),
         current_geom = ST_SetSRID(ST_MakePoint($3, $2), 4326)::geography,
         last_location_at = NOW(),
         updated_at = NOW()
     WHERE id = $1`,
    [
      params.driverId,
      params.lat,
      params.lng,
      params.heading,
      params.speedKmh,
      params.accuracyM ?? null,
      params.operatingCity?.trim() ?? null,
    ]
  );

  const redis = getRedis();
  if (!redis) return;

  const effectivelyAvailable =
    params.isOnline &&
    params.isAvailable &&
    !params.activeBookingId &&
    (params.driverState === undefined || params.driverState === 'AVAILABLE');

  if (effectivelyAvailable) {
    await redis
      .pipeline()
      .geoadd(REDIS_GEO_KEY(params.vehicleType), params.lng, params.lat, params.driverId)
      .hset(REDIS_META_KEY(params.driverId), {
        lat: String(params.lat),
        lng: String(params.lng),
        heading: String(params.heading),
        speedKmh: String(params.speedKmh),
        accuracyM: String(params.accuracyM ?? 10),
        vehicleType: params.vehicleType,
        updatedAt: String(Date.now()),
      })
      .expire(REDIS_META_KEY(params.driverId), env.driverLocationMaxAgeSeconds)
      .exec();
  } else {
    await redis.zrem(REDIS_GEO_KEY(params.vehicleType), params.driverId);
  }
}

export async function removeDriverFromGeoIndex(
  driverId: string,
  vehicleType: string
): Promise<void> {
  const redis = getRedis();
  if (!redis) return;
  await redis
    .pipeline()
    .zrem(REDIS_GEO_KEY(vehicleType), driverId)
    .del(REDIS_META_KEY(driverId))
    .exec();
}

/**
 * Two-stage driver discovery & ETA ranking:
 * Stage 1: PostgreSQL + PostGIS ST_DWithin spatial filter enforcing ONLINE, AVAILABLE,
 *          vehicle_approved, exact vehicle_type match, GPS freshness, and zero active trip/reservation.
 * Stage 2: road distance & pickup ETA calculation and sorting by ETA/road distance.
 */
export async function findNearbyDrivers(params: {
  lat: number;
  lng: number;
  radiusKm?: number;
  vehicleType?: string;
  serviceType?: string;
  limit?: number;
  excludeBookingId?: string;
  maxLocationAgeSeconds?: number;
}): Promise<NearbyDriverResult[]> {
  assertValidGpsCoordinates(params.lat, params.lng, 'pickup');

  const radiusMeters = (params.radiusKm ?? 10) * 1000;
  const limit = params.limit ?? 15;
  const maxAgeSec = Math.max(
    1,
    params.maxLocationAgeSeconds ?? env.driverLocationMaxAgeSeconds
  );
  const canonicalVehicle = params.vehicleType
    ? normalizeVehicleCategory(params.vehicleType)
    : undefined;

  const values: unknown[] = [
    params.lng,
    params.lat,
    radiusMeters,
    limit,
    String(maxAgeSec),
  ];

  let extraSql = '';
  if (canonicalVehicle) {
    values.push(canonicalVehicle);
    extraSql += ` AND d.vehicle_type = $${values.length}`;
  }
  if (params.serviceType === 'Food Delivery') {
    extraSql += ` AND COALESCE(d.accepts_deliveries, TRUE) = TRUE`;
  } else if (params.serviceType === 'Parcel Delivery') {
    extraSql += ` AND COALESCE(d.accepts_parcels, TRUE) = TRUE`;
  } else if (
    params.serviceType === 'Ride Booking' ||
    params.serviceType === 'Flexible Ride'
  ) {
    extraSql += ` AND COALESCE(d.accepts_rides, TRUE) = TRUE`;
  }
  if (params.excludeBookingId) {
    values.push(params.excludeBookingId);
    extraSql += ` AND NOT EXISTS (
      SELECT 1 FROM ride_dispatches rd_prev
      WHERE rd_prev.booking_id = $${values.length} AND rd_prev.driver_id = d.id
    )`;
  }

  const res = await query<{
    driver_id: string;
    user_id: string;
    full_name: string;
    phone: string;
    vehicle_type: string;
    vehicle_name: string;
    plate_number: string;
    rating: string;
    current_lat: number;
    current_lng: number;
    current_heading: number;
    distance_meters: number;
  }>(
    `SELECT d.id AS driver_id,
            d.user_id,
            u.full_name,
            u.phone,
            d.vehicle_type,
            d.vehicle_name,
            d.plate_number,
            d.rating,
            d.current_lat,
            d.current_lng,
            d.current_heading,
            ST_Distance(
              d.current_geom,
              ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography
            ) AS distance_meters
     FROM drivers d
     JOIN users u ON u.id = d.user_id
     WHERE d.is_online = TRUE
       AND d.is_available = TRUE
       AND d.driver_state = 'AVAILABLE'
       AND d.active_booking_id IS NULL
       AND d.is_verified = TRUE
       AND d.vehicle_approved = TRUE
       AND d.current_geom IS NOT NULL
       AND d.current_lat IS NOT NULL
       AND d.current_lng IS NOT NULL
       AND NOT (ABS(d.current_lat) < 0.001 AND ABS(d.current_lng) < 0.001)
       AND d.last_location_at IS NOT NULL
       AND d.last_location_at >= NOW() - ($5 || ' seconds')::interval
       AND NOT EXISTS (
         SELECT 1 FROM bookings b
         WHERE b.driver_id = d.id
           AND b.status IN ('Rider Assigned', 'Arrived', 'On the Way')
       )
       AND NOT EXISTS (
         SELECT 1 FROM ride_dispatches rd
         WHERE rd.driver_id = d.id
           AND rd.status = 'offered'
           AND rd.reserved_until IS NOT NULL
           AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
       )
       AND ST_DWithin(
         d.current_geom,
         ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography,
         $3
       )
       ${extraSql}
     ORDER BY distance_meters ASC
     LIMIT $4`,
    values
  );

  const initialCandidates: NearbyDriverResult[] = res.rows.map((r) => {
    const straightKm = Number((r.distance_meters / 1000).toFixed(2));
    return {
      driverId: r.driver_id,
      userId: r.user_id,
      name: r.full_name,
      phone: r.phone,
      vehicleType: r.vehicle_type,
      vehicleName: r.vehicle_name,
      plateNumber: r.plate_number,
      rating: Number(r.rating),
      lat: Number(r.current_lat),
      lng: Number(r.current_lng),
      heading: Number(r.current_heading),
      straightLineKm: straightKm,
      distanceKm: straightKm,
      etaMins: Math.max(2, Math.round((straightKm / 24) * 60) + 1),
    };
  });

  // Stage 2: Calculate actual road driving distance & pickup ETA for top candidates
  const topSlice = initialCandidates.slice(0, 8);
  await Promise.all(
    topSlice.map(async (cand) => {
      if (cand.distanceKm < 0.05) {
        cand.etaMins = 1;
        return;
      }
      try {
        const road = await computeRoute(cand.lat, cand.lng, params.lat, params.lng);
        cand.distanceKm = road.distanceKm;
        cand.etaMins = road.estimatedMinutes;
      } catch {
        // Keep PostGIS fallback ETA if routing service temporarily unreachable
      }
    })
  );

  initialCandidates.sort((a, b) => {
    if (a.etaMins !== b.etaMins) return a.etaMins - b.etaMins;
    if (a.distanceKm !== b.distanceKm) return a.distanceKm - b.distanceKm;
    return b.rating - a.rating;
  });
  return initialCandidates;
}
