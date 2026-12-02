import crypto from 'node:crypto';
import { Router } from 'express';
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
      if (booking.status === 'Cancelled' || booking.status === 'Completed') {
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
      driver_rating: number | null;
    }>(
      `SELECT b.id, b.service_type, b.status,
              b.pickup_address, b.pickup_lat, b.pickup_lng,
              b.destination_address, b.dest_lat, b.dest_lng,
              b.vehicle_type, b.distance_km, b.eta_mins,
              b.route_polyline, b.share_expires_at, b.updated_at,
              u.full_name AS driver_name,
              d.vehicle_plate, d.vehicle_model,
              d.current_lat AS driver_lat, d.current_lng AS driver_lng,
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
    const isTerminal = row.status === 'Completed' || row.status === 'Cancelled';

    if (expired) {
      res.status(410).json({ error: 'This live tracking link has expired.' });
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

// GET /track/:token — Public live tracking interactive web page (no login required)
trackingRouter.get('/track/:token', (req, res) => {
  const token = String(req.params.token ?? '').replace(/[^a-f0-9]/gi, '');
  // Allow Leaflet CDN + OpenStreetMap tile rendering on this public web page
  res.setHeader(
    'Content-Security-Policy',
    "default-src 'self'; script-src 'self' 'unsafe-inline' https://unpkg.com; style-src 'self' 'unsafe-inline' https://unpkg.com; img-src 'self' data: https://*.tile.openstreetmap.org https://unpkg.com; connect-src 'self';"
  );
  res.setHeader('Content-Type', 'text/html; charset=utf-8');
  res.send(`<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>GO dUDe — Live Trip Tracking</title>
  <link rel="stylesheet" href="https://unpkg.com/leaflet@1.9.4/dist/leaflet.css" />
  <style>
    * { box-sizing: border-box; margin: 0; padding: 0; font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; }
    body { background: #071529; color: #0f172a; min-height: 100vh; display: flex; flex-direction: column; }
    header { background: #071529; color: #fff; padding: 14px 18px; display: flex; align-items: center; justify-content: space-between; border-bottom: 1px solid rgba(255,255,255,0.1); }
    .brand { font-weight: 900; font-size: 18px; letter-spacing: -0.3px; }
    .brand span { color: #38bdf8; }
    .badge { padding: 5px 12px; border-radius: 999px; font-size: 12px; font-weight: 800; background: #2563eb; color: #fff; }
    .badge.done { background: #16a34a; }
    .badge.cancelled { background: #dc2626; }
    #map { flex: 1; min-height: 56vh; width: 100%; }
    .card { background: #fff; border-radius: 22px 22px 0 0; margin-top: -16px; position: relative; z-index: 500; padding: 18px; box-shadow: 0 -8px 24px rgba(0,0,0,0.18); }
    .title-row { display: flex; justify-content: space-between; align-items: center; margin-bottom: 10px; }
    .service { font-size: 16px; font-weight: 900; color: #0f172a; }
    .ref { font-size: 12px; color: #64748b; font-weight: 700; }
    .route { background: #f8fafc; border: 1px solid #e2e8f0; border-radius: 14px; padding: 12px; margin-bottom: 12px; }
    .point { display: flex; gap: 10px; align-items: flex-start; font-size: 13px; margin-bottom: 8px; }
    .point:last-child { margin-bottom: 0; }
    .dot { width: 10px; height: 10px; border-radius: 50%; margin-top: 4px; flex-shrink: 0; }
    .dot.p { background: #0284c7; }
    .dot.d { background: #f58220; }
    .driver-box { display: flex; align-items: center; justify-content: space-between; background: #eff6ff; border-radius: 14px; padding: 12px 14px; }
    .driver-name { font-size: 14px; font-weight: 800; color: #0f172a; }
    .driver-sub { font-size: 12px; color: #475569; margin-top: 2px; }
    .meta { margin-top: 10px; font-size: 11px; color: #64748b; text-align: center; }
    .err { padding: 32px 20px; text-align: center; color: #fff; }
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
  <script src="https://unpkg.com/leaflet@1.9.4/dist/leaflet.js"></script>
  <script>
    const TOKEN = ${JSON.stringify(token)};
    const map = L.map('map').setView([6.9271, 79.8612], 13);
    L.tileLayer('https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png', {
      maxZoom: 19,
      attribution: '&copy; OpenStreetMap contributors'
    }).addTo(map);

    let pickupMarker, destMarker, driverMarker, routeLine, fitted = false, timer = null;

    async function poll() {
      try {
        const res = await fetch('/api/track/' + encodeURIComponent(TOKEN));
        const data = await res.json();
        if (!res.ok) {
          document.getElementById('statusBadge').textContent = 'Unavailable';
          document.getElementById('statusBadge').className = 'badge cancelled';
          document.getElementById('serviceType').textContent = data.error || 'Tracking link expired';
          if (timer) clearInterval(timer);
          return;
        }
        const badge = document.getElementById('statusBadge');
        badge.textContent = data.status;
        badge.className = 'badge' + (data.status === 'Completed' ? ' done' : data.status === 'Cancelled' ? ' cancelled' : '');
        document.getElementById('serviceType').textContent = data.serviceType;
        document.getElementById('bookingRef').textContent = data.bookingId;
        document.getElementById('pickupAddr').textContent = data.pickup.address;
        document.getElementById('destAddr').textContent = data.destination.address;

        if (data.driver) {
          document.getElementById('driverName').textContent = data.driver.name + ' ★ ' + Number(data.driver.rating || 4.9).toFixed(1);
          document.getElementById('driverSub').textContent = [data.driver.vehicleModel, data.driver.vehiclePlate].filter(Boolean).join(' · ') || 'Verified GO dUDe Partner';
        }
        document.getElementById('etaLabel').textContent = data.etaMins ? ('~' + data.etaMins + ' min') : '';
        document.getElementById('updatedAt').textContent = 'Live updated: ' + new Date(data.updatedAt).toLocaleTimeString();

        const bounds = [];
        if (data.pickup.lat && data.pickup.lng) {
          const p = [data.pickup.lat, data.pickup.lng];
          bounds.push(p);
          if (!pickupMarker) pickupMarker = L.circleMarker(p, { radius: 8, color: '#0284c7', fillColor: '#38bdf8', fillOpacity: 1 }).addTo(map).bindPopup('Pickup');
        }
        if (data.destination.lat && data.destination.lng) {
          const d = [data.destination.lat, data.destination.lng];
          bounds.push(d);
          if (!destMarker) destMarker = L.circleMarker(d, { radius: 8, color: '#ea580c', fillColor: '#fb923c', fillOpacity: 1 }).addTo(map).bindPopup('Drop-off');
        }
        if (data.driver && data.driver.lat && data.driver.lng) {
          const v = [data.driver.lat, data.driver.lng];
          bounds.push(v);
          if (!driverMarker) {
            driverMarker = L.marker(v).addTo(map).bindPopup('Live Vehicle');
          } else {
            driverMarker.setLatLng(v);
          }
        }
        if (Array.isArray(data.routePolyline) && data.routePolyline.length > 1) {
          const latlngs = data.routePolyline.map(pt => [pt.lat, pt.lng]);
          if (routeLine) map.removeLayer(routeLine);
          routeLine = L.polyline(latlngs, { color: '#2563eb', weight: 4 }).addTo(map);
        }
        if (!fitted && bounds.length > 0) {
          map.fitBounds(bounds, { padding: [45, 45] });
          fitted = true;
        }
        if (!data.active && timer) clearInterval(timer);
      } catch (_) {}
    }

    poll();
    timer = setInterval(poll, 4000);
  </script>
</body>
</html>`);
});
