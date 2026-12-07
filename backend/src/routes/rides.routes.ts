import { Router } from 'express';
import { z } from 'zod';
import { normalizeVehicleCategory } from '../config/vehicles.js';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import {
  getBookingByIdForApi,
  listBookingsForUser,
} from '../services/bookings.service.js';
import {
  cancelBooking,
  createRideBooking,
  dispatchNextDriverForBooking,
  expandRideSearchVehicles,
  expireTimedOutDispatchOffers,
} from '../services/dispatch.service.js';
import {
  assertValidGpsCoordinates,
  computeRoute,
  findNearbyDrivers,
} from '../services/geo.service.js';
import {
  calculatePointToPointFare,
  calculateReturnTripFare,
  VehicleTierRow,
} from '../services/pricing.service.js';

export const ridesRouter = Router();
ridesRouter.use(['/rides', '/bookings', '/drivers'], requireAuth);

const estimateSchema = z.object({
  originLat: z.number().min(-90).max(90),
  originLng: z.number().min(-180).max(180),
  destLat: z.number().min(-90).max(90),
  destLng: z.number().min(-180).max(180),
  isParcel: z.boolean().optional().default(false),
  tripType: z.enum(['one_way', 'return']).optional().default('one_way'),
  returnMode: z.enum(['wait_and_return', 'scheduled_return']).optional().default('wait_and_return'),
  waitMinutes: z.number().int().min(0).max(240).optional().default(0),
  returnOriginLat: z.number().min(-90).max(90).optional(),
  returnOriginLng: z.number().min(-180).max(180).optional(),
  returnDestLat: z.number().min(-90).max(90).optional(),
  returnDestLng: z.number().min(-180).max(180).optional(),
});

ridesRouter.post('/rides/estimate', async (req, res) => {
  try {
    const data = estimateSchema.parse(req.body);
    assertValidGpsCoordinates(data.originLat, data.originLng, 'origin');
    assertValidGpsCoordinates(data.destLat, data.destLng, 'destination');
    const isReturnTrip = data.tripType === 'return' && !data.isParcel;
    const retOriginLat = data.returnOriginLat ?? data.destLat;
    const retOriginLng = data.returnOriginLng ?? data.destLng;
    const retDestLat = data.returnDestLat ?? data.originLat;
    const retDestLng = data.returnDestLng ?? data.originLng;
    if (isReturnTrip) {
      assertValidGpsCoordinates(retOriginLat, retOriginLng, 'return pickup');
      assertValidGpsCoordinates(retDestLat, retDestLng, 'return destination');
    }

    const [route, returnRoute, vehiclesRes, nearby, cfgRes] = await Promise.all([
      computeRoute(data.originLat, data.originLng, data.destLat, data.destLng),
      isReturnTrip
        ? computeRoute(retOriginLat, retOriginLng, retDestLat, retDestLng)
        : Promise.resolve(null),
      query<VehicleTierRow>('SELECT * FROM vehicle_types ORDER BY base_fare_lkr ASC'),
      findNearbyDrivers({
        lat: data.originLat,
        lng: data.originLng,
        radiusKm: 10,
      }),
      query<{ savings_pct?: string | number }>(
        data.isParcel
          ? `SELECT savings_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
          : `SELECT savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
      ),
    ]);

    const savingsPct = Math.max(
      0,
      Math.min(100, Number(cfgRes.rows[0]?.savings_pct ?? 10))
    );
    const waitMins =
      isReturnTrip && data.returnMode === 'wait_and_return'
        ? data.waitMinutes ?? 0
        : 0;

    const vehicleEstimates = vehiclesRes.rows.map((v) => {
      const fare =
        isReturnTrip && returnRoute
          ? calculateReturnTripFare(
              v,
              route.distanceKm,
              returnRoute.distanceKm,
              null,
              waitMins,
              savingsPct
            )
          : (() => {
              const p2p = calculatePointToPointFare(
                v,
                route.distanceKm,
                data.isParcel,
                null,
                savingsPct
              );
              return {
                ...p2p,
                outboundDistanceKm: route.distanceKm,
                returnDistanceKm: 0,
                totalDistanceKm: route.distanceKm,
                outboundFareLKR: p2p.subtotalLKR,
                returnFareLKR: 0,
                waitMinutes: 0,
                waitFeeLKR: 0,
              };
            })();
      const nearestOfType = nearby.find((d) => d.vehicleType === v.id);
      return {
        vehicleType: v.id,
        name: v.name,
        etaMins: nearestOfType?.etaMins ?? v.eta_mins,
        nearbyCount: nearby.filter((d) => d.vehicleType === v.id).length,
        ...fare,
      };
    });

    const totalDistanceKm =
      isReturnTrip && returnRoute
        ? Number((route.distanceKm + returnRoute.distanceKm).toFixed(2))
        : route.distanceKm;
    const totalEstimatedMinutes =
      isReturnTrip && returnRoute
        ? route.estimatedMinutes + returnRoute.estimatedMinutes
        : route.estimatedMinutes;

    res.json({
      tripType: isReturnTrip ? 'return' : 'one_way',
      distanceKm: totalDistanceKm,
      outboundDistanceKm: route.distanceKm,
      returnDistanceKm: isReturnTrip && returnRoute ? returnRoute.distanceKm : 0,
      estimatedMinutes: totalEstimatedMinutes,
      outboundEstimatedMinutes: route.estimatedMinutes,
      returnEstimatedMinutes: isReturnTrip && returnRoute ? returnRoute.estimatedMinutes : 0,
      routeSource: route.source,
      polyline: route.polyline,
      returnPolyline: isReturnTrip && returnRoute ? returnRoute.polyline : [],
      estimates: vehicleEstimates,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to estimate ride',
    });
  }
});

ridesRouter.get('/drivers/nearby', async (req, res) => {
  try {
    const lat = Number(req.query.lat);
    const lng = Number(req.query.lng);
    const radiusKm = Number(req.query.radiusKm ?? 8);
    const rawVehicleType = req.query.vehicleType as string | undefined;

    if (Number.isNaN(lat) || Number.isNaN(lng)) {
      res.status(400).json({ error: 'lat and lng query parameters are required' });
      return;
    }

    assertValidGpsCoordinates(lat, lng, 'query location');
    const vehicleType = rawVehicleType
      ? normalizeVehicleCategory(rawVehicleType)
      : undefined;

    const drivers = await findNearbyDrivers({
      lat,
      lng,
      radiusKm: Number.isNaN(radiusKm) ? 8 : radiusKm,
      vehicleType,
    });

    res.json({ drivers });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Invalid nearby driver query',
    });
  }
});

const createRideSchema = z.object({
  bookingMode: z.enum(['p2p', 'flexible']),
  isParcel: z.boolean().optional().default(false),
  tripType: z.enum(['one_way', 'return']).optional().default('one_way'),
  returnMode: z.enum(['wait_and_return', 'scheduled_return']).optional().default('wait_and_return'),
  waitMinutes: z.number().int().min(0).max(240).optional().default(0),
  vehicleType: z.string().min(1).max(32),
  pickupAddress: z.string().min(3).max(250),
  pickupLat: z.number().min(-90).max(90),
  pickupLng: z.number().min(-180).max(180),
  destinationAddress: z.string().max(250).optional(),
  destLat: z.number().min(-90).max(90).optional(),
  destLng: z.number().min(-180).max(180).optional(),
  returnPickupAddress: z.string().max(250).optional(),
  returnPickupLat: z.number().min(-90).max(90).optional(),
  returnPickupLng: z.number().min(-180).max(180).optional(),
  returnDestinationAddress: z.string().max(250).optional(),
  returnDestLat: z.number().min(-90).max(90).optional(),
  returnDestLng: z.number().min(-180).max(180).optional(),
  returnScheduledAt: z.string().max(64).optional(),
  parcelNote: z.string().max(300).optional(),
  paymentMethod: z.string().min(2).max(60),
  promoCode: z.string().max(40).optional(),
  idempotencyKey: z.string().min(8).max(120).optional(),
});

ridesRouter.post('/rides', async (req: AuthenticatedRequest, res) => {
  try {
    const data = createRideSchema.parse(req.body);
    const canonicalVehicleType = normalizeVehicleCategory(data.vehicleType);
    const headerIdempotencyKey = req.header('idempotency-key')?.trim();
    const idempotencyKey = data.idempotencyKey ?? (headerIdempotencyKey || undefined);

    const result = await createRideBooking({
      customerId: req.user!.sub,
      ...data,
      vehicleType: canonicalVehicleType,
      idempotencyKey,
    });
    res.status(result.deduplicated ? 200 : 201).json(result);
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

ridesRouter.post('/rides/:id/retry-dispatch', async (req: AuthenticatedRequest, res) => {
  try {
    const bookingId = String(req.params.id);
    const existing = await query<{ customer_id: string; status: string }>(
      'SELECT customer_id, status FROM bookings WHERE id = $1',
      [bookingId]
    );
    if (!existing.rows[0]) {
      res.status(404).json({ error: 'Booking not found' });
      return;
    }
    if (existing.rows[0].customer_id !== req.user!.sub) {
      res.status(403).json({ error: 'Forbidden' });
      return;
    }
    if (existing.rows[0].status !== 'Searching') {
      res.status(409).json({
        error: `Cannot retry dispatch when booking status is ${existing.rows[0].status}`,
      });
      return;
    }

    await query(
      `UPDATE bookings
       SET no_driver_reason = NULL, updated_at = NOW()
       WHERE id = $1`,
      [bookingId]
    );
    const dispatch = await dispatchNextDriverForBooking(bookingId, {
      excludePreviousRejections: false,
    });
    const booking = await getBookingByIdForApi(bookingId);
    res.json({ booking, dispatch });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to retry dispatch',
    });
  }
});

const expandVehiclesSchema = z.object({
  vehicleTypes: z.array(z.string().min(1).max(32)).min(1).max(3),
});

ridesRouter.post('/rides/:id/expand-vehicles', async (req: AuthenticatedRequest, res) => {
  try {
    const data = expandVehiclesSchema.parse(req.body);
    const result = await expandRideSearchVehicles({
      bookingId: String(req.params.id),
      customerId: req.user!.sub,
      vehicleTypes: data.vehicleTypes,
    });
    res.json(result);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to expand vehicle search',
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
  restaurantRating: z.number().int().min(1).max(5).optional(),
  restaurantReview: z.string().max(400).optional(),
});

ridesRouter.post('/bookings/:id/rate', async (req: AuthenticatedRequest, res) => {
  try {
    const data = rateSchema.parse(req.body);
    await withTransaction(async (client) => {
      const restRating = data.restaurantRating ?? data.rating;
      const bRes = await client.query<{
        driver_id: string | null;
        restaurant_id: string | null;
        service_type: string;
      }>(
        `UPDATE bookings
         SET customer_rating = $3,
             customer_review = $4,
             restaurant_rating = CASE WHEN service_type = 'Food Delivery' THEN $5 ELSE restaurant_rating END,
             restaurant_review = CASE WHEN service_type = 'Food Delivery' THEN $6 ELSE restaurant_review END,
             updated_at = NOW()
         WHERE id = $1 AND customer_id = $2 AND status IN ('Completed', 'Delivered')
           AND customer_rating IS NULL
         RETURNING driver_id, restaurant_id, service_type`,
        [
          String(req.params.id),
          req.user!.sub,
          data.rating,
          data.review ?? null,
          restRating,
          data.restaurantReview ?? data.review ?? null,
        ]
      );
      if (bRes.rowCount === 0) {
        throw new Error('Booking cannot be rated or was already rated.');
      }
      const row = bRes.rows[0];
      if (row.driver_id) {
        await client.query(
          `UPDATE drivers d
           SET rating = COALESCE(
                 (
                   SELECT ROUND(LEAST(5.00, GREATEST(1.00, AVG(b.customer_rating)::numeric)), 2)
                   FROM bookings b
                   WHERE b.driver_id = d.id AND b.customer_rating IS NOT NULL
                 ),
                 LEAST(5.00, GREATEST(1.00, $2::numeric))
               ),
               updated_at = NOW()
           WHERE d.id = $1`,
          [row.driver_id, data.rating]
        );
      }
      if (row.restaurant_id && row.service_type === 'Food Delivery') {
        await client.query(
          `UPDATE restaurants r
           SET rating = COALESCE(
                 (
                   SELECT ROUND(LEAST(5.00, GREATEST(1.00, AVG(b.restaurant_rating)::numeric)), 2)
                   FROM bookings b
                   WHERE b.restaurant_id = r.id AND b.restaurant_rating IS NOT NULL
                 ),
                 LEAST(5.00, GREATEST(1.00, $2::numeric))
               ),
               review_count = (
                 SELECT COUNT(*)::int
                 FROM bookings b
                 WHERE b.restaurant_id = r.id AND b.restaurant_rating IS NOT NULL
               ),
               updated_at = NOW()
           WHERE r.id = $1`,
          [row.restaurant_id, restRating]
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
