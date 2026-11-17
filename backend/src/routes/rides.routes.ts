import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import {
  getBookingByIdForApi,
  listBookingsForUser,
} from '../services/bookings.service.js';
import {
  cancelBooking,
  createRideBooking,
  expireTimedOutDispatchOffers,
} from '../services/dispatch.service.js';
import {
  computeRoute,
  findNearbyDrivers,
} from '../services/geo.service.js';
import {
  calculatePointToPointFare,
  VehicleTierRow,
} from '../services/pricing.service.js';

export const ridesRouter = Router();
ridesRouter.use(requireAuth);

const estimateSchema = z.object({
  originLat: z.number().min(-90).max(90),
  originLng: z.number().min(-180).max(180),
  destLat: z.number().min(-90).max(90),
  destLng: z.number().min(-180).max(180),
  isParcel: z.boolean().optional().default(false),
});

ridesRouter.post('/rides/estimate', async (req, res) => {
  try {
    const data = estimateSchema.parse(req.body);
    const [route, vehiclesRes, nearby] = await Promise.all([
      computeRoute(data.originLat, data.originLng, data.destLat, data.destLng),
      query<VehicleTierRow>('SELECT * FROM vehicle_types ORDER BY base_fare_lkr ASC'),
      findNearbyDrivers({
        lat: data.originLat,
        lng: data.originLng,
        radiusKm: 10,
      }),
    ]);

    const vehicleEstimates = vehiclesRes.rows.map((v) => {
      const fare = calculatePointToPointFare(v, route.distanceKm, data.isParcel);
      const nearestOfType = nearby.find((d) => d.vehicleType === v.id);
      return {
        vehicleType: v.id,
        name: v.name,
        etaMins: nearestOfType?.etaMins ?? v.eta_mins,
        nearbyCount: nearby.filter((d) => d.vehicleType === v.id).length,
        ...fare,
      };
    });

    res.json({
      distanceKm: route.distanceKm,
      estimatedMinutes: route.estimatedMinutes,
      routeSource: route.source,
      polyline: route.polyline,
      estimates: vehicleEstimates,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to estimate ride',
    });
  }
});

ridesRouter.get('/drivers/nearby', async (req, res) => {
  const lat = Number(req.query.lat);
  const lng = Number(req.query.lng);
  const radiusKm = Number(req.query.radiusKm ?? 8);
  const vehicleType = req.query.vehicleType as string | undefined;

  if (Number.isNaN(lat) || Number.isNaN(lng)) {
    res.status(400).json({ error: 'lat and lng query parameters are required' });
    return;
  }

  const drivers = await findNearbyDrivers({
    lat,
    lng,
    radiusKm: Number.isNaN(radiusKm) ? 8 : radiusKm,
    vehicleType: vehicleType || undefined,
  });

  res.json({ drivers });
});

const createRideSchema = z.object({
  bookingMode: z.enum(['p2p', 'flexible']),
  isParcel: z.boolean().optional().default(false),
  vehicleType: z.enum(['bike', 'tuktuk', 'car']),
  pickupAddress: z.string().min(3).max(250),
  pickupLat: z.number().min(-90).max(90),
  pickupLng: z.number().min(-180).max(180),
  destinationAddress: z.string().max(250).optional(),
  destLat: z.number().min(-90).max(90).optional(),
  destLng: z.number().min(-180).max(180).optional(),
  parcelNote: z.string().max(300).optional(),
  paymentMethod: z.string().min(2).max(60),
  promoCode: z.string().max(40).optional(),
});

ridesRouter.post('/rides', async (req: AuthenticatedRequest, res) => {
  try {
    const data = createRideSchema.parse(req.body);
    const result = await createRideBooking({
      customerId: req.user!.sub,
      ...data,
    });
    res.status(201).json(result);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to create ride booking',
    });
  }
});

ridesRouter.get('/bookings', async (req: AuthenticatedRequest, res) => {
  const status = req.query.status as string | undefined;
  const bookings = await listBookingsForUser(req.user!.sub, status);
  res.json({ bookings });
});

async function canAccessBooking(bookingId: string, userId: string): Promise<boolean> {
  const res = await query<{ ok: number }>(
    `SELECT 1 AS ok
     FROM bookings b
     LEFT JOIN drivers d ON d.id = b.driver_id
     LEFT JOIN restaurants r ON r.id = b.restaurant_id
     WHERE b.id = $1
       AND (b.customer_id = $2 OR d.user_id = $2 OR r.owner_user_id = $2)
     LIMIT 1`,
    [bookingId, userId]
  );
  return (res.rowCount ?? 0) > 0;
}

ridesRouter.get('/bookings/:id', async (req: AuthenticatedRequest, res) => {
  const bookingId = String(req.params.id);
  const booking = await getBookingByIdForApi(bookingId);
  if (!booking) {
    res.status(404).json({ error: 'Booking not found' });
    return;
  }
  if (!(await canAccessBooking(bookingId, req.user!.sub))) {
    res.status(403).json({ error: 'Forbidden: booking access denied' });
    return;
  }
  res.json({ booking });
});

ridesRouter.get('/rides/:id/breadcrumbs', async (req: AuthenticatedRequest, res) => {
  const bookingId = String(req.params.id);
  if (!(await canAccessBooking(bookingId, req.user!.sub))) {
    res.status(403).json({ error: 'Forbidden: ride breadcrumbs access denied' });
    return;
  }

  const rows = await query<{
    lat: number;
    lng: number;
    speed_kmh: number;
    heading: number;
    cumulative_distance_km: number;
    recorded_at: Date;
  }>(
    `SELECT lat, lng, speed_kmh, heading, cumulative_distance_km, recorded_at
     FROM ride_gps_breadcrumbs
     WHERE booking_id = $1
     ORDER BY id ASC`,
    [bookingId]
  );

  res.json({
    breadcrumbs: rows.rows.map((r) => ({
      lat: Number(r.lat),
      lng: Number(r.lng),
      speedKmh: Number(r.speed_kmh),
      heading: Number(r.heading),
      cumulativeDistanceKm: Number(r.cumulative_distance_km),
      recordedAt: new Date(r.recorded_at).toISOString(),
    })),
  });
});

ridesRouter.post('/rides/:id/expire-offers', async (req: AuthenticatedRequest, res) => {
  try {
    const bookingId = String(req.params.id);
    if (!(await canAccessBooking(bookingId, req.user!.sub))) {
      res.status(403).json({ error: 'Forbidden' });
      return;
    }
    const rawTimeout = (req.body as { timeoutSeconds?: number })?.timeoutSeconds;
    const timeoutSeconds = typeof rawTimeout === 'number' ? rawTimeout : 0;
    const result = await expireTimedOutDispatchOffers({
      bookingId,
      timeoutSeconds,
    });
    res.json(result);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to expire dispatch offers',
    });
  }
});

ridesRouter.post('/bookings/:id/cancel', async (req: AuthenticatedRequest, res) => {
  try {
    const reason = (req.body as { reason?: string })?.reason;
    const booking = await cancelBooking({
      bookingId: String(req.params.id),
      userId: req.user!.sub,
      reason,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to cancel booking',
    });
  }
});

const rateSchema = z.object({
  rating: z.number().int().min(1).max(5),
  review: z.string().max(400).optional(),
});

ridesRouter.post('/bookings/:id/rate', async (req: AuthenticatedRequest, res) => {
  try {
    const data = rateSchema.parse(req.body);
    await withTransaction(async (client) => {
      const bRes = await client.query<{ driver_id: string | null }>(
        `UPDATE bookings
         SET customer_rating = $3, customer_review = $4, updated_at = NOW()
         WHERE id = $1 AND customer_id = $2 AND status IN ('Completed', 'Delivered')
           AND customer_rating IS NULL
         RETURNING driver_id`,
        [String(req.params.id), req.user!.sub, data.rating, data.review ?? null]
      );
      if (bRes.rowCount === 0) {
        throw new Error('Booking cannot be rated or was already rated.');
      }
      const driverId = bRes.rows[0].driver_id;
      if (driverId) {
        await client.query(
          `UPDATE drivers
           SET rating = ROUND(((rating * GREATEST(total_trips - 1, 1)) + $2) / GREATEST(total_trips, 1), 2),
               updated_at = NOW()
           WHERE id = $1`,
          [driverId, data.rating]
        );
      }
    });
    const booking = await getBookingByIdForApi(String(req.params.id));
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to submit rating',
    });
  }
});
