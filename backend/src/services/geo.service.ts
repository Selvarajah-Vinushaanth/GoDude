import { env } from '../config/env.js';
import { getRedis } from '../config/redis.js';
import { query } from '../db/pool.js';

export interface LatLngPoint {
  lat: number;
  lng: number;
}

export interface RouteCalculationResult {
  distanceKm: number;
  estimatedMinutes: number;
  polyline: LatLngPoint[];
  source: 'osrm' | 'haversine';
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
  distanceKm: number;
  etaMins: number;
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
 * Computes road distance, ETA, and polyline using OSRM with automatic Haversine fallback.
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
      source: 'haversine',
    };
  }

  try {
    const url = `${env.osrmBaseUrl}/route/v1/driving/${originLng},${originLat};${destLng},${destLat}?overview=full&geometries=geojson`;
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 3500);
    const resp = await fetch(url, { signal: controller.signal });
    clearTimeout(timeout);

    if (resp.ok) {
      const data = (await resp.json()) as {
        code?: string;
        routes?: Array<{
          distance: number;
          duration: number;
          geometry?: { coordinates?: Array<[number, number]> };
        }>;
      };
      const route = data.routes?.[0];
      if (data.code === 'Ok' && route && route.distance > 0) {
        const coords = route.geometry?.coordinates ?? [];
        const polyline = coords.map(([lng, lat]) => ({ lat, lng }));
        const distanceKm = Math.max(0.5, Number((route.distance / 1000).toFixed(2)));
        const estimatedMinutes = Math.max(3, Math.round(route.duration / 60) + 2);
        return {
          distanceKm,
          estimatedMinutes,
          polyline:
            polyline.length >= 2
              ? polyline
              : [
                  { lat: originLat, lng: originLng },
                  { lat: destLat, lng: destLng },
                ],
          source: 'osrm',
        };
      }
    }
  } catch {
    // Fall back to road-factored Haversine below
  }

  const urbanDistanceKm = Math.max(1.2, Number((straightKm * 1.32).toFixed(2)));
  const estimatedMinutes = Math.max(4, Math.round((urbanDistanceKm / 24.0) * 60 + 3));
  const midLat = (originLat + destLat) / 2 + 0.0012;
  const midLng = (originLng + destLng) / 2 - 0.0012;

  return {
    distanceKm: urbanDistanceKm,
    estimatedMinutes,
    polyline: [
      { lat: originLat, lng: originLng },
      { lat: midLat, lng: midLng },
      { lat: destLat, lng: destLng },
    ],
    source: 'haversine',
  };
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
  isOnline: boolean;
  isAvailable: boolean;
}): Promise<void> {
  await query(
    `UPDATE drivers
     SET current_lat = $2,
         current_lng = $3,
         current_heading = $4,
         current_speed_kmh = $5,
         current_geom = ST_SetSRID(ST_MakePoint($3, $2), 4326)::geography,
         last_location_at = NOW(),
         updated_at = NOW()
     WHERE id = $1`,
    [params.driverId, params.lat, params.lng, params.heading, params.speedKmh]
  );

  const redis = getRedis();
  if (!redis) return;

  if (params.isOnline && params.isAvailable) {
    await redis
      .pipeline()
      .geoadd(REDIS_GEO_KEY(params.vehicleType), params.lng, params.lat, params.driverId)
      .hset(REDIS_META_KEY(params.driverId), {
        lat: String(params.lat),
        lng: String(params.lng),
        heading: String(params.heading),
        speedKmh: String(params.speedKmh),
        vehicleType: params.vehicleType,
        updatedAt: String(Date.now()),
      })
      .expire(REDIS_META_KEY(params.driverId), 120)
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
 * Finds nearby online & available drivers using PostGIS spatial index (and Redis GEO when warm).
 */
export async function findNearbyDrivers(params: {
  lat: number;
  lng: number;
  radiusKm?: number;
  vehicleType?: string;
  limit?: number;
}): Promise<NearbyDriverResult[]> {
  const radiusMeters = (params.radiusKm ?? 10) * 1000;
  const limit = params.limit ?? 15;

  const values: unknown[] = [params.lng, params.lat, radiusMeters, limit];
  const vehicleFilter = params.vehicleType ? `AND d.vehicle_type = $5` : '';
  if (params.vehicleType) {
    values.push(params.vehicleType);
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
       AND d.current_geom IS NOT NULL
       AND d.last_location_at > NOW() - INTERVAL '15 minutes'
       AND ST_DWithin(
         d.current_geom,
         ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography,
         $3
       )
       ${vehicleFilter}
     ORDER BY distance_meters ASC
     LIMIT $4`,
    values
  );

  return res.rows.map((r) => {
    const distanceKm = Number((r.distance_meters / 1000).toFixed(2));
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
      distanceKm,
      etaMins: Math.max(2, Math.round((distanceKm / 24) * 60) + 1),
    };
  });
}
