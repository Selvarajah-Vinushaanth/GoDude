import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';

export const trackingRouter = Router();

const SHAREABLE_SERVICES = new Set([
  'Ride Booking',
  'Flexible Ride',
  'Parcel Delivery',
]);

function resolvePublicBaseUrl(req: {
  protocol: string;
  get(name: string): string | undefined;
}): string {
  const configured = process.env.PUBLIC_TRACKING_BASE_URL?.trim();
  if (configured) return configured.replace(/\/+$/, '');
  const proto = req.get('x-forwarded-proto') || req.protocol || 'https';
  const host = req.get('x-forwarded-host') || req.get('host') || 'api.godude.rodeo';
  return `${proto}://${host}`;
}

// POST /api/bookings/:id/share-link — Generate or reuse a secure live tracking web link
trackingRouter.post(
  '/api/bookings/:id/share-link',
  requireAuth,
  async (req: AuthenticatedRequest, res) => {
    try {
      const bookingId = String(req.params.id);
      const found = await query<{
        id: string;
        customer_id: string;
        service_type: string;
        status: string;
        share_token: string | null;
        share_expires_at: Date | null;
      }>(
        `SELECT id, customer_id, service_type, status, share_token, share_expires_at
         FROM bookings
         WHERE id = $1
         LIMIT 1`,
        [bookingId]
      );
      const booking = found.rows[0];
      if (!booking) {
        res.status(404).json({ error: 'Booking not found.' });
        return;
      }
      if (booking.customer_id !== req.user!.sub && req.user!.role !== 'admin') {
        res.status(403).json({ error: 'You can only share links for your own bookings.' });
        return;
      }
      if (!SHAREABLE_SERVICES.has(booking.service_type)) {
        res.status(400).json({
          error: 'Live shareable tracking links are available for Ride Booking and Parcel Delivery.',
        });
        return;
      }
      if (
        booking.status === 'Cancelled' ||
        booking.status === 'Completed' ||
        booking.status === 'Delivered' ||
        booking.status === 'Returned to Sender'
      ) {
        res.status(400).json({
          error: `Cannot create a live tracking link for a ${booking.status.toLowerCase()} booking.`,
        });
        return;
      }

      let token = booking.share_token;
      let expiresAt = booking.share_expires_at;
      const now = Date.now();
      if (!token || !expiresAt || new Date(expiresAt).getTime() <= now) {
        token = crypto.randomBytes(16).toString('hex');
        expiresAt = new Date(now + 24 * 60 * 60 * 1000);
        await query(
          `UPDATE bookings
           SET share_token = $2,
               share_expires_at = $3
           WHERE id = $1`,
          [booking.id, token, expiresAt]
        );
      }

      const baseUrl = resolvePublicBaseUrl(req);
      const shareUrl = `${baseUrl}/track/${token}`;
      res.json({
        bookingId: booking.id,
        serviceType: booking.service_type,
        shareToken: token,
        shareUrl,
        expiresAt: new Date(expiresAt).toISOString(),
      });
    } catch (err) {
      res.status(500).json({
        error: err instanceof Error ? err.message : 'Failed to generate tracking link',
      });
    }
  }
);

// GET /api/track/:token — Public live tracking status JSON (safe privacy-filtered subset)
trackingRouter.get('/api/track/:token', async (req, res) => {
  try {
    const token = String(req.params.token ?? '').trim();
    if (!/^[a-f0-9]{16,64}$/i.test(token)) {
      res.status(404).json({ error: 'Invalid tracking link.' });
      return;
    }

    const r = await query<{
      id: string;
      service_type: string;
      status: string;
      pickup_address: string | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
      destination_address: string | null;
      dest_lat: number | null;
      dest_lng: number | null;
      vehicle_type: string | null;
      distance_km: number | null;
      eta_mins: number | null;
      route_polyline: unknown;
      share_expires_at: Date | null;
      updated_at: Date;
      driver_name: string | null;
      vehicle_plate: string | null;
      vehicle_model: string | null;
      driver_lat: number | null;
      driver_lng: number | null;
      driver_heading: number | null;
      driver_rating: number | null;
    }>(
      `SELECT b.id, b.service_type, b.status,
              b.pickup_address, b.pickup_lat, b.pickup_lng,
              b.destination_address, b.dest_lat, b.dest_lng,
              b.vehicle_type,
              COALESCE(b.actual_distance_km, b.estimated_distance_km) AS distance_km,
              b.eta_mins,
              b.route_polyline, b.share_expires_at, b.updated_at,
              u.full_name AS driver_name,
              d.plate_number AS vehicle_plate,
              d.vehicle_name AS vehicle_model,
              d.current_lat AS driver_lat,
              d.current_lng AS driver_lng,
              d.current_heading AS driver_heading,
              d.rating AS driver_rating
       FROM bookings b
       LEFT JOIN drivers d ON d.id = b.driver_id
       LEFT JOIN users u ON u.id = d.user_id
       WHERE b.share_token = $1
       LIMIT 1`,
      [token]
    );

    const row = r.rows[0];
    if (!row) {
      res.status(404).json({ error: 'Tracking link not found or expired.' });
      return;
    }

    const expired =
      row.share_expires_at !== null &&
      new Date(row.share_expires_at).getTime() < Date.now();
    const isTerminal =
      row.status === 'Completed' ||
      row.status === 'Delivered' ||
      row.status === 'Cancelled' ||
      row.status === 'Returned to Sender';

    if (expired || isTerminal) {
      await query(
        `UPDATE bookings SET share_token = NULL, share_expires_at = NULL WHERE id = $1`,
        [row.id]
      ).catch(() => {});
      res.status(410).json({
        error: isTerminal
          ? 'This trip has finished. Live tracking link has been removed.'
          : 'This live tracking link has expired.',
        removed: true,
      });
      return;
    }

    res.json({
      bookingId: row.id,
      serviceType: row.service_type,
      status: row.status,
      active: !isTerminal,
      pickup: {
        address: row.pickup_address ?? 'Pickup point',
        lat: row.pickup_lat !== null ? Number(row.pickup_lat) : null,
        lng: row.pickup_lng !== null ? Number(row.pickup_lng) : null,
      },
      destination: {
        address: row.destination_address ?? 'Destination',
        lat: row.dest_lat !== null ? Number(row.dest_lat) : null,
        lng: row.dest_lng !== null ? Number(row.dest_lng) : null,
      },
      vehicleType: row.vehicle_type,
      distanceKm: row.distance_km !== null ? Number(row.distance_km) : null,
      etaMins: row.eta_mins !== null ? Number(row.eta_mins) : null,
      driver: row.driver_name
        ? {
            name: row.driver_name,
            vehiclePlate: row.vehicle_plate,
            vehicleModel: row.vehicle_model,
            rating: row.driver_rating !== null ? Number(row.driver_rating) : 4.9,
            lat: row.driver_lat !== null ? Number(row.driver_lat) : null,
            lng: row.driver_lng !== null ? Number(row.driver_lng) : null,
            heading: row.driver_heading !== null ? Number(row.driver_heading) : 0,
          }
        : null,
      routePolyline: Array.isArray(row.route_polyline) ? row.route_polyline : [],
      updatedAt: new Date(row.updated_at).toISOString(),
    });
  } catch (err) {
    res.status(500).json({
      error: err instanceof Error ? err.message : 'Failed to load tracking state',
    });
  }
});

function renderRemovedTrackingPage(title: string, message: string): string {
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>GO dUDe — Live Tracking Ended</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { background: #003B40; color: #f8fafc; min-height: 100vh; display: flex; flex-direction: column; }
    header { background: #003B40; color: #fff; padding: 14px 18px; display: flex; align-items: center; justify-content: space-between; border-bottom: 1px solid rgba(255,255,255,0.1); }
    .brand { font-weight: 900; font-size: 18px; letter-spacing: -0.3px; }
    .brand span { color: #FFC107; }
    .badge { padding: 5px 12px; border-radius: 999px; font-size: 12px; font-weight: 800; background: #334155; color: #e2e8f0; }
    main { flex: 1; display: flex; align-items: center; justify-content: center; padding: 24px; }
    .panel { max-width: 420px; width: 100%; background: #ffffff; color: #0f172a; border-radius: 22px; padding: 28px 24px; text-align: center; box-shadow: 0 20px 50px rgba(0,0,0,0.35); }
    .icon { width: 56px; height: 56px; margin: 0 auto 16px; border-radius: 999px; background: #E6F7F8; color: #008C95; display: flex; align-items: center; justify-content: center; font-size: 26px; font-weight: 900; }
    h1 { font-size: 19px; font-weight: 900; margin-bottom: 8px; }
    p { font-size: 13.5px; color: #475569; line-height: 1.5; }
  </style>
</head>
<body>
  <header>
    <div class="brand">GO <span>dUDe</span> Live</div>
    <div class="badge">Ended</div>
  </header>
  <main>
    <div class="panel">
      <div class="icon">✓</div>
      <h1>${title}</h1>
      <p>${message}</p>
    </div>
  </main>
</body>
</html>`;
}

// GET /track/:token — Public live tracking interactive web page powered by Google Maps
trackingRouter.get('/track/:token', async (req, res) => {
  const token = String(req.params.token ?? '').replace(/[^a-f0-9]/gi, '');
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.setHeader('Cache-Control', 'no-store');

  if (!/^[a-f0-9]{16,64}$/i.test(token)) {
    res.status(404).send(
      renderRemovedTrackingPage(
        'Tracking Link Unavailable',
        'This live tracking link is invalid or has already been removed.'
      )
    );
    return;
  }

  try {
    const found = await query<{
      id: string;
      status: string;
      share_expires_at: Date | null;
    }>(
      `SELECT id, status, share_expires_at FROM bookings WHERE share_token = $1 LIMIT 1`,
      [token]
    );
    const booking = found.rows[0];
    if (!booking) {
      res.status(410).send(
        renderRemovedTrackingPage(
          'Live Tracking Link Removed',
          'This trip has already finished or the share link was removed for privacy.'
        )
      );
      return;
    }

    const expired =
      booking.share_expires_at !== null &&
      new Date(booking.share_expires_at).getTime() < Date.now();
    const isTerminal =
      booking.status === 'Completed' ||
      booking.status === 'Delivered' ||
      booking.status === 'Cancelled' ||
      booking.status === 'Returned to Sender';

    if (expired || isTerminal) {
      await query(
        `UPDATE bookings SET share_token = NULL, share_expires_at = NULL WHERE id = $1`,
        [booking.id]
      ).catch(() => {});
      res.status(410).send(
        renderRemovedTrackingPage(
          isTerminal ? 'Trip Finished' : 'Tracking Link Expired',
          isTerminal
            ? 'This trip has finished and its live tracking link has been automatically removed for privacy.'
            : 'This live tracking link has expired and been removed.'
        )
      );
      return;
    }
  } catch (_) {
    res.status(500).send(
      renderRemovedTrackingPage(
        'Unable to Load Tracking',
        'Please try again in a moment.'
      )
    );
    return;
  }

  const gmapsKey = env.googleMapsApiKey;

  res.setHeader(
    'Content-Security-Policy',
    "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval' https://maps.googleapis.com https://maps.gstatic.com; style-src 'self' 'unsafe-inline' https://fonts.googleapis.com; font-src 'self' https://fonts.gstatic.com data:; img-src 'self' data: blob: https://*.googleapis.com https://*.gstatic.com https://*.google.com; connect-src 'self' https://*.googleapis.com https://*.gstatic.com;"
  );
  res.send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>GO dUDe — Live Trip Tracking</title>
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { background: #003B40; color: #003B40; min-height: 100vh; display: flex; flex-direction: column; }
    header { background: #003B40; color: #fff; padding: 14px 18px; display: flex; align-items: center; justify-content: space-between; border-bottom: 1px solid rgba(255,255,255,0.1); }
    .brand { font-weight: 900; font-size: 18px; letter-spacing: -0.3px; }
    .brand span { color: #FFC107; }
    .badge { padding: 5px 12px; border-radius: 999px; font-size: 12px; font-weight: 800; background: #008C95; color: #fff; }
    .badge.done { background: #16a34a; }
    .badge.cancelled { background: #dc2626; }
    #map { flex: 1; min-height: 58vh; width: 100%; background: #E6F7F8; }
    .card { background: #fff; border-radius: 22px 22px 0 0; margin-top: -16px; position: relative; z-index: 500; padding: 18px; box-shadow: 0 -8px 24px rgba(0,0,0,0.18); }
    .title-row { display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; }
    .service { font-size: 16px; font-weight: 900; color: #003B40; }
    .ref { font-size: 12px; color: #537B80; font-weight: 700; }
    .route { background: #F5FCFC; border: 1px solid #CDE7E9; border-radius: 14px; padding: 12px; margin-bottom: 12px; }
    .point { display: flex; gap: 10px; align-items: flex-start; font-size: 13px; margin-bottom: 8px; }
    .point:last-child { margin-bottom: 0; }
    .dot { width: 10px; height: 10px; border-radius: 50%; margin-top: 4px; flex-shrink: 0; }
    .dot.p { background: #008C95; }
    .dot.d { background: #FFC107; }
    .driver-box { display: flex; align-items: center; justify-content: space-between; background: #E6F7F8; border-radius: 14px; padding: 12px 14px; }
    .driver-name { font-size: 14px; font-weight: 800; color: #003B40; }
    .driver-sub { font-size: 12px; color: #2B5B60; margin-top: 2px; }
    .meta { margin-top: 10px; font-size: 11px; color: #537B80; text-align: center; }
  </style>
</head>
<body>
  <header>
    <div class="brand">GO <span>dUDe</span> Live</div>
    <div id="statusBadge" class="badge">Connecting...</div>
  </header>
  <div id="map"></div>
  <div class="card" id="infoCard">
    <div class="title-row">
      <div class="service" id="serviceType">Loading live trip...</div>
      <div class="ref" id="bookingRef"></div>
    </div>
    <div class="route">
      <div class="point"><span class="dot p"></span><div><strong>Pickup:</strong> <span id="pickupAddr">-</span></div></div>
      <div class="point"><span class="dot d"></span><div><strong>Drop-off:</strong> <span id="destAddr">-</span></div></div>
    </div>
    <div class="driver-box" id="driverBox">
      <div>
        <div class="driver-name" id="driverName">Assigning driver...</div>
        <div class="driver-sub" id="driverSub">Live GPS updates automatically every 4 seconds</div>
      </div>
      <div class="ref" id="etaLabel"></div>
    </div>
    <div class="meta" id="updatedAt">Waiting for GPS signal...</div>
  </div>
  <script>
    const TOKEN = ${JSON.stringify(token)};
    // Same clean Soft Mint / Teal map look as the GO dUDe apps.
    const GODUDE_MAP_STYLE = [
      { elementType: 'geometry', stylers: [{ color: '#F1F9FA' }] },
      { elementType: 'labels.icon', stylers: [{ visibility: 'off' }] },
      { elementType: 'labels.text.fill', stylers: [{ color: '#4D777B' }] },
      { elementType: 'labels.text.stroke', stylers: [{ color: '#FFFFFF' }, { weight: 3 }] },
      { featureType: 'administrative', elementType: 'geometry', stylers: [{ visibility: 'off' }] },
      { featureType: 'administrative.land_parcel', stylers: [{ visibility: 'off' }] },
      { featureType: 'administrative.locality', elementType: 'labels.text.fill', stylers: [{ color: '#18494E' }] },
      { featureType: 'landscape.man_made', elementType: 'geometry', stylers: [{ color: '#EAF5F6' }] },
      { featureType: 'landscape.natural', elementType: 'geometry', stylers: [{ color: '#E6F4F3' }] },
      { featureType: 'poi', stylers: [{ visibility: 'off' }] },
      { featureType: 'poi.park', elementType: 'geometry', stylers: [{ visibility: 'on' }, { color: '#D3EFE2' }] },
      { featureType: 'road', elementType: 'geometry', stylers: [{ color: '#FFFFFF' }] },
      { featureType: 'road', elementType: 'geometry.stroke', stylers: [{ color: '#DCEDEF' }] },
      { featureType: 'road', elementType: 'labels.text.fill', stylers: [{ color: '#6B9A9E' }] },
      { featureType: 'road.arterial', elementType: 'geometry.stroke', stylers: [{ color: '#CFE6E9' }] },
      { featureType: 'road.highway', elementType: 'geometry', stylers: [{ color: '#FFF0BF' }] },
      { featureType: 'road.highway', elementType: 'geometry.stroke', stylers: [{ color: '#F6DC8C' }] },
      { featureType: 'transit', stylers: [{ visibility: 'off' }] },
      { featureType: 'water', elementType: 'geometry', stylers: [{ color: '#BFE5EA' }] },
      { featureType: 'water', elementType: 'labels.text.fill', stylers: [{ color: '#5FA2AA' }] },
    ];

    let map = null, pickupMarker = null, destMarker = null, driverMarker = null, routeLine = null, routeCasing = null, fitted = false, timer = null;

    function initGoDudeMap() {
      map = new google.maps.Map(document.getElementById('map'), {
        center: { lat: 6.9271, lng: 79.8612 },
        zoom: 13,
        mapTypeControl: false,
        streetViewControl: false,
        fullscreenControl: true,
        clickableIcons: false,
        gestureHandling: 'greedy',
        styles: GODUDE_MAP_STYLE,
      });
      poll();
      timer = setInterval(poll, 4000);
    }

    async function poll() {
      try {
        const res = await fetch('/api/track/' + encodeURIComponent(TOKEN));
        const data = await res.json();
        if (!res.ok) {
          if (timer) clearInterval(timer);
          document.getElementById('statusBadge').textContent = 'Ended';
          document.getElementById('statusBadge').className = 'badge done';
          const mapEl = document.getElementById('map');
          if (mapEl) mapEl.remove();
          const cardEl = document.getElementById('infoCard');
          if (cardEl) {
            cardEl.style.margin = '48px auto';
            cardEl.style.maxWidth = '420px';
            cardEl.style.borderRadius = '22px';
            cardEl.style.textAlign = 'center';
            cardEl.innerHTML = '<h2 style="font-size:18px;font-weight:900;margin-bottom:8px;">Trip Finished</h2><p style="font-size:13.5px;color:#2B5B60;line-height:1.5;">' + (data.error || 'This live tracking link has been automatically removed for privacy.') + '</p>';
          }
          return;
        }
        const badge = document.getElementById('statusBadge');
        badge.textContent = data.status;
        badge.className = 'badge' + ((data.status === 'Completed' || data.status === 'Delivered') ? ' done' : data.status === 'Cancelled' ? ' cancelled' : '');
        document.getElementById('serviceType').textContent = data.serviceType;
        document.getElementById('bookingRef').textContent = data.bookingId;
        document.getElementById('pickupAddr').textContent = data.pickup.address;
        document.getElementById('destAddr').textContent = data.destination.address;

        if (data.driver) {
          document.getElementById('driverName').textContent = data.driver.name + ' ★ ' + Number(data.driver.rating || 4.9).toFixed(1);
          document.getElementById('driverSub').textContent = [data.driver.vehicleModel, data.driver.vehiclePlate].filter(Boolean).join(' · ') || 'Verified GO dUDe Partner';
        }
        const distPart = data.distanceKm ? (Number(data.distanceKm).toFixed(1) + ' km') : '';
        const etaPart = data.etaMins ? ('~' + data.etaMins + ' min') : '';
        document.getElementById('etaLabel').textContent = [distPart, etaPart].filter(Boolean).join(' · ');
        document.getElementById('updatedAt').textContent = 'Live updated: ' + new Date(data.updatedAt).toLocaleTimeString();

        if (map && window.google && window.google.maps) {
          const bounds = new google.maps.LatLngBounds();
          let hasPoint = false;

          if (data.pickup.lat && data.pickup.lng) {
            const p = { lat: Number(data.pickup.lat), lng: Number(data.pickup.lng) };
            bounds.extend(p);
            hasPoint = true;
            if (!pickupMarker) {
              pickupMarker = new google.maps.Marker({
                position: p,
                map,
                title: 'Pickup',
                icon: {
                  path: google.maps.SymbolPath.CIRCLE,
                  scale: 8,
                  fillColor: '#008C95',
                  fillOpacity: 1,
                  strokeColor: '#ffffff',
                  strokeWeight: 2.5,
                },
              });
            }
          }

          if (data.destination.lat && data.destination.lng) {
            const d = { lat: Number(data.destination.lat), lng: Number(data.destination.lng) };
            bounds.extend(d);
            hasPoint = true;
            if (!destMarker) {
              destMarker = new google.maps.Marker({
                position: d,
                map,
                title: 'Drop-off',
                icon: {
                  path: google.maps.SymbolPath.CIRCLE,
                  scale: 8,
                  fillColor: '#FFC107',
                  fillOpacity: 1,
                  strokeColor: '#ffffff',
                  strokeWeight: 2.5,
                },
              });
            }
          }

          if (data.driver && data.driver.lat && data.driver.lng) {
            const v = { lat: Number(data.driver.lat), lng: Number(data.driver.lng) };
            bounds.extend(v);
            hasPoint = true;
            if (!driverMarker) {
              driverMarker = new google.maps.Marker({
                position: v,
                map,
                title: 'Live Vehicle',
                icon: {
                  path: google.maps.SymbolPath.FORWARD_CLOSED_ARROW,
                  scale: 6,
                  rotation: Number(data.driver.heading || 0),
                  fillColor: '#008C95',
                  fillOpacity: 1,
                  strokeColor: '#FFFFFF',
                  strokeWeight: 2,
                },
              });
            } else {
              driverMarker.setPosition(v);
            }
          }

          if (Array.isArray(data.routePolyline) && data.routePolyline.length > 1) {
            const path = data.routePolyline.map((pt) => ({ lat: Number(pt.lat), lng: Number(pt.lng) }));
            if (routeCasing) routeCasing.setMap(null);
            if (routeLine) routeLine.setMap(null);
            routeCasing = new google.maps.Polyline({
              path,
              geodesic: true,
              strokeColor: '#FFFFFF',
              strokeOpacity: 0.92,
              strokeWeight: 9,
              zIndex: 1,
              map,
            });
            routeLine = new google.maps.Polyline({
              path,
              geodesic: true,
              strokeColor: '#008C95',
              strokeOpacity: 1,
              strokeWeight: 5,
              zIndex: 2,
              map,
            });
          }

          if (!fitted && hasPoint) {
            map.fitBounds(bounds, 55);
            fitted = true;
          }
        }
        if (!data.active && timer) clearInterval(timer);
      } catch (_) {}
    }
  </script>
  ${
    gmapsKey
      ? `<script async defer src="https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(gmapsKey)}&callback=initGoDudeMap"></script>`
      : `<script>poll(); timer = setInterval(poll, 4000);</script>`
  }
</body>
</html>`);
});
