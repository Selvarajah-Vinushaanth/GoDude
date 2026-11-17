import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import {
  acceptRideDispatch,
  completeRideTrip,
  markDriverArrived,
  recordTripGpsPoint,
  rejectRideDispatch,
  startRideTrip,
} from '../services/dispatch.service.js';
import {
  removeDriverFromGeoIndex,
  updateDriverGeoLocation,
} from '../services/geo.service.js';

export const driverRouter = Router();
driverRouter.use(requireAuth, requireRole('driver', 'partner', 'admin'));

function formatRouteError(err: unknown, fallback: string): string {
  if (err instanceof z.ZodError) {
    return err.issues
      .map((i) => `${i.path.join('.') || 'field'}: ${i.message}`)
      .join('; ');
  }
  return err instanceof Error ? err.message : fallback;
}

const registerDriverSchema = z.object({
  vehicleType: z.enum(['bike', 'tuktuk', 'car']),
  vehicleName: z.string().trim().min(2, 'Enter vehicle model & color (min 2 chars)').max(100),
  plateNumber: z.string().trim().min(4, 'Enter a valid plate number (min 4 chars)').max(20),
  licenseNumber: z.string().trim().max(40).optional().default(''),
});

driverRouter.post('/register', async (req: AuthenticatedRequest, res) => {
  try {
    const data = registerDriverSchema.parse(req.body);
    const driver = await withTransaction(async (client) => {
      const existing = await client.query<{ id: string }>(
        'SELECT id FROM drivers WHERE user_id = $1',
        [req.user!.sub]
      );
      if (existing.rows[0]) {
        const up = await client.query(
          `UPDATE drivers
           SET vehicle_type = $2, vehicle_name = $3, plate_number = UPPER($4),
               license_number = $5, updated_at = NOW()
           WHERE user_id = $1
           RETURNING *`,
          [
            req.user!.sub,
            data.vehicleType,
            data.vehicleName,
            data.plateNumber,
            data.licenseNumber,
          ]
        );
        return up.rows[0];
      }

      const ins = await client.query(
        `INSERT INTO drivers (user_id, vehicle_type, vehicle_name, plate_number, license_number)
         VALUES ($1, $2, $3, UPPER($4), $5)
         RETURNING *`,
        [
          req.user!.sub,
          data.vehicleType,
          data.vehicleName,
          data.plateNumber,
          data.licenseNumber,
        ]
      );
      return ins.rows[0];
    });

    res.status(201).json({
      driver: {
        id: driver.id,
        vehicleType: driver.vehicle_type,
        vehicleName: driver.vehicle_name,
        plateNumber: driver.plate_number,
        isOnline: driver.is_online,
        isAvailable: driver.is_available,
        rating: Number(driver.rating),
        totalTrips: Number(driver.total_trips),
      },
    });
  } catch (err) {
    res.status(400).json({
      error: formatRouteError(err, 'Driver registration failed'),
    });
  }
});

const availabilitySchema = z.object({
  isOnline: z.boolean(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
});

driverRouter.patch('/availability', async (req: AuthenticatedRequest, res) => {
  try {
    const data = availabilitySchema.parse(req.body);
    const dRes = await query<{
      id: string;
      vehicle_type: string;
      is_available: boolean;
    }>(
      `UPDATE drivers
       SET is_online = $2,
           current_lat = COALESCE($3, current_lat),
           current_lng = COALESCE($4, current_lng),
           current_geom = CASE WHEN $3::double precision IS NOT NULL AND $4::double precision IS NOT NULL
                               THEN ST_SetSRID(ST_MakePoint($4, $3), 4326)::geography
                               ELSE current_geom END,
           last_location_at = CASE WHEN $2 THEN NOW() ELSE last_location_at END,
           updated_at = NOW()
       WHERE user_id = $1
       RETURNING id, vehicle_type, is_available`,
      [req.user!.sub, data.isOnline, data.lat ?? null, data.lng ?? null]
    );

    const driver = dRes.rows[0];
    if (!driver) {
      res.status(404).json({ error: 'Driver profile not found' });
      return;
    }

    if (data.isOnline && data.lat !== undefined && data.lng !== undefined) {
      await updateDriverGeoLocation({
        driverId: driver.id,
        vehicleType: driver.vehicle_type,
        lat: data.lat,
        lng: data.lng,
        heading: 0,
        speedKmh: 0,
        isOnline: true,
        isAvailable: driver.is_available,
      });
    } else if (!data.isOnline) {
      await removeDriverFromGeoIndex(driver.id, driver.vehicle_type);
    }

    res.json({ ok: true, isOnline: data.isOnline, driverId: driver.id });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update availability',
    });
  }
});

const locationSchema = z.object({
  lat: z.number().min(-90).max(90),
  lng: z.number().min(-180).max(180),
  heading: z.number().min(0).max(360).optional().default(0),
  speedKmh: z.number().min(0).max(200).optional().default(0),
  accuracyM: z.number().min(0).max(500).optional().default(10),
  bookingId: z.string().optional(),
});

driverRouter.post('/location', async (req: AuthenticatedRequest, res) => {
  try {
    const data = locationSchema.parse(req.body);
    const dRes = await query<{
      id: string;
      vehicle_type: string;
      is_online: boolean;
      is_available: boolean;
    }>(
      'SELECT id, vehicle_type, is_online, is_available FROM drivers WHERE user_id = $1',
      [req.user!.sub]
    );
    const driver = dRes.rows[0];
    if (!driver) {
      res.status(404).json({ error: 'Driver profile not found' });
      return;
    }

    await updateDriverGeoLocation({
      driverId: driver.id,
      vehicleType: driver.vehicle_type,
      lat: data.lat,
      lng: data.lng,
      heading: data.heading,
      speedKmh: data.speedKmh,
      isOnline: driver.is_online,
      isAvailable: driver.is_available,
    });

    let tripTelemetry = null;
    if (data.bookingId) {
      tripTelemetry = await recordTripGpsPoint({
        bookingId: data.bookingId,
        driverId: driver.id,
        lat: data.lat,
        lng: data.lng,
        speedKmh: data.speedKmh,
        heading: data.heading,
        accuracyM: data.accuracyM,
      });
    }

    res.json({ ok: true, tripTelemetry });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update location',
    });
  }
});

driverRouter.get('/requests', async (req: AuthenticatedRequest, res) => {
  const dRes = await query<{ id: string; vehicle_type: string }>(
    'SELECT id, vehicle_type FROM drivers WHERE user_id = $1',
    [req.user!.sub]
  );
  const driver = dRes.rows[0];
  if (!driver) {
    res.status(404).json({ error: 'Driver profile not found' });
    return;
  }

  const [offersRes, activeRes] = await Promise.all([
    query<{
      booking_id: string;
      distance_to_pickup_km: string;
    }>(
      `SELECT rd.booking_id, rd.distance_to_pickup_km
       FROM ride_dispatches rd
       JOIN bookings b ON b.id = rd.booking_id
       WHERE rd.driver_id = $1
         AND rd.status = 'offered'
         AND b.driver_id IS NULL
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Confirmed', 'Preparing', 'Ready for Pickup', 'Rider Assigned'))
         )
       ORDER BY rd.offered_at DESC`,
      [driver.id]
    ),
    query<{ id: string }>(
      `SELECT id FROM bookings
       WHERE driver_id = $1 AND status IN ('Rider Assigned', 'Arrived', 'On the Way')
       ORDER BY updated_at DESC LIMIT 1`,
      [driver.id]
    ),
  ]);

  const offers = (
    await Promise.all(
      offersRes.rows.map(async (r) => {
        const b = await getBookingByIdForApi(r.booking_id);
        return b ? { ...b, distanceToPickupKm: Number(r.distance_to_pickup_km) } : null;
      })
    )
  ).filter(Boolean);

  const activeTrip = activeRes.rows[0]
    ? await getBookingByIdForApi(activeRes.rows[0].id)
    : null;

  res.json({ offers, activeTrip });
});

driverRouter.post('/rides/:id/accept', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await acceptRideDispatch({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(409).json({
      error: formatRouteError(err, 'Failed to accept ride'),
    });
  }
});

driverRouter.post('/rides/:id/reject', async (req: AuthenticatedRequest, res) => {
  try {
    const result = await rejectRideDispatch({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json(result);
  } catch (err) {
    res.status(400).json({
      error: formatRouteError(err, 'Failed to reject ride offer'),
    });
  }
});

driverRouter.post('/rides/:id/arrive', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await markDriverArrived({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to mark arrived',
    });
  }
});

driverRouter.post('/rides/:id/start', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await startRideTrip({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to start trip',
    });
  }
});

driverRouter.post('/rides/:id/complete', async (req: AuthenticatedRequest, res) => {
  try {
    const paymentMethod = (req.body as { paymentMethod?: string })?.paymentMethod;
    const booking = await completeRideTrip({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
      paymentMethod,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to complete trip',
    });
  }
});
