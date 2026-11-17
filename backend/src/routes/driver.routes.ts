import { Router } from 'express';
import { z } from 'zod';
import { env } from '../config/env.js';
import { normalizeVehicleCategory } from '../config/vehicles.js';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import {
  acceptRideDispatch,
  completeRideTrip,
  dispatchNextDriverForBooking,
  expireTimedOutDispatchOffers,
  markDriverArrived,
  recordTripGpsPoint,
  rejectRideDispatch,
  startRideTrip,
  VehicleMismatchError,
} from '../services/dispatch.service.js';
import {
  assertValidGpsCoordinates,
  isValidGpsCoordinates,
  removeDriverFromGeoIndex,
  reverseGeocodeSriLanka,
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
  vehicleType: z.string().trim().min(2).max(40),
  vehicleName: z.string().trim().min(2, 'Enter vehicle model & color (min 2 chars)').max(100),
  plateNumber: z.string().trim().min(4, 'Enter a valid plate number (min 4 chars)').max(20),
  licenseNumber: z.string().trim().max(40).optional().default(''),
});

driverRouter.post('/register', async (req: AuthenticatedRequest, res) => {
  try {
    const data = registerDriverSchema.parse(req.body);
    const canonicalVehicleType = normalizeVehicleCategory(data.vehicleType);

    const driver = await withTransaction(async (client) => {
      const normalizedPlate = data.plateNumber.trim().toUpperCase();
      // If another inactive account had this plate from earlier testing/login, release its plate constraint
      await client.query(
        `DELETE FROM drivers
         WHERE plate_number = $1
           AND user_id != $2
           AND NOT EXISTS (
             SELECT 1 FROM bookings b WHERE b.driver_id = drivers.id
           )`,
        [normalizedPlate, req.user!.sub]
      );

      const existing = await client.query<{ id: string }>(
        'SELECT id FROM drivers WHERE user_id = $1 FOR UPDATE',
        [req.user!.sub]
      );
      if (existing.rows[0]) {
        const up = await client.query(
          `UPDATE drivers
           SET vehicle_type = $2, vehicle_name = $3, plate_number = UPPER($4),
               license_number = $5, vehicle_approved = TRUE, updated_at = NOW()
           WHERE user_id = $1
           RETURNING *`,
          [
            req.user!.sub,
            canonicalVehicleType,
            data.vehicleName,
            data.plateNumber,
            data.licenseNumber,
          ]
        );
        return up.rows[0];
      }

      const ins = await client.query(
        `INSERT INTO drivers (user_id, vehicle_type, vehicle_name, plate_number, license_number, driver_state, vehicle_approved)
         VALUES ($1, $2, $3, UPPER($4), $5, 'OFFLINE', TRUE)
         RETURNING *`,
        [
          req.user!.sub,
          canonicalVehicleType,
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
        vehicleApproved: Boolean(driver.vehicle_approved ?? true),
        driverState: driver.driver_state ?? 'OFFLINE',
        operatingCity: driver.operating_city ?? '',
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
  lat: z.number().optional(),
  lng: z.number().optional(),
  accuracyM: z.number().min(0).max(5000).optional(),
});

driverRouter.patch('/availability', async (req: AuthenticatedRequest, res) => {
  try {
    const data = availabilitySchema.parse(req.body);

    const existingRes = await query<{
      id: string;
      vehicle_type: string;
      driver_state: string;
      current_lat: number | null;
      current_lng: number | null;
      is_location_fresh: boolean;
    }>(
      `SELECT id, vehicle_type, driver_state, current_lat, current_lng,
              (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh
       FROM drivers
       WHERE user_id = $1
       LIMIT 1`,
      [req.user!.sub, String(env.driverLocationMaxAgeSeconds)]
    );
    const existing = existingRes.rows[0];
    if (!existing) {
      res.status(404).json({ error: 'Driver profile not found' });
      return;
    }

    let resolvedLat: number | null = data.lat ?? null;
    let resolvedLng: number | null = data.lng ?? null;

    if (resolvedLat !== null || resolvedLng !== null) {
      if (resolvedLat === null || resolvedLng === null) {
        res.status(400).json({ error: 'Both lat and lng must be provided together.' });
        return;
      }
      assertValidGpsCoordinates(resolvedLat, resolvedLng, 'driver GPS');
    } else if (data.isOnline) {
      if (
        existing.current_lat !== null &&
        existing.current_lng !== null &&
        existing.is_location_fresh &&
        isValidGpsCoordinates(Number(existing.current_lat), Number(existing.current_lng))
      ) {
        resolvedLat = Number(existing.current_lat);
        resolvedLng = Number(existing.current_lng);
      } else {
        res.status(400).json({
          error:
            'Valid live device GPS coordinates are required to go online. Enable device location services.',
        });
        return;
      }
    }

    let derivedCity: string | null = null;
    if (resolvedLat !== null && resolvedLng !== null) {
      const geoPlace = await reverseGeocodeSriLanka(resolvedLat, resolvedLng).catch(() => null);
      derivedCity = geoPlace?.city ?? null;
    }

    let releasedBookingIds: string[] = [];

    const driver = await withTransaction(async (client) => {
      const dRes = await client.query<{
        id: string;
        vehicle_type: string;
        is_online: boolean;
        is_available: boolean;
        driver_state: string;
        operating_city: string;
        current_lat: number | null;
        current_lng: number | null;
      }>(
        `UPDATE drivers
         SET is_online = $2,
             is_available = CASE
               WHEN $2 = FALSE THEN FALSE
               WHEN EXISTS (
                 SELECT 1 FROM bookings b
                 WHERE b.driver_id = drivers.id
                   AND b.status IN ('Rider Assigned', 'Arrived', 'On the Way')
               ) OR EXISTS (
                 SELECT 1 FROM ride_dispatches rd
                 WHERE rd.driver_id = drivers.id
                   AND rd.status = 'offered'
                   AND rd.reserved_until IS NOT NULL
                   AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
               ) THEN FALSE
               ELSE TRUE
             END,
             driver_state = CASE
               WHEN $2 = FALSE THEN CASE
                 WHEN EXISTS (
                   SELECT 1 FROM bookings b
                   WHERE b.driver_id = drivers.id
                     AND b.status IN ('Rider Assigned', 'Arrived', 'On the Way')
                 ) THEN 'ON_TRIP'
                 ELSE 'OFFLINE'
               END
               WHEN EXISTS (
                 SELECT 1 FROM bookings b
                 WHERE b.driver_id = drivers.id
                   AND b.status IN ('Rider Assigned', 'Arrived', 'On the Way')
               ) THEN 'ON_TRIP'
               WHEN EXISTS (
                 SELECT 1 FROM ride_dispatches rd
                 WHERE rd.driver_id = drivers.id
                   AND rd.status = 'offered'
                   AND rd.reserved_until IS NOT NULL
                   AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
               ) THEN 'RESERVED'
               ELSE 'AVAILABLE'
             END,
             current_lat = COALESCE($3, current_lat),
             current_lng = COALESCE($4, current_lng),
             last_location_accuracy_m = COALESCE($5, last_location_accuracy_m),
             operating_city = COALESCE(NULLIF($6, ''), operating_city),
             current_geom = CASE WHEN COALESCE($3::double precision, current_lat) IS NOT NULL
                                  AND COALESCE($4::double precision, current_lng) IS NOT NULL
                                 THEN ST_SetSRID(ST_MakePoint(
                                   COALESCE($4::double precision, current_lng),
                                   COALESCE($3::double precision, current_lat)
                                 ), 4326)::geography
                                 ELSE current_geom END,
             last_location_at = CASE WHEN $3 IS NOT NULL AND $4 IS NOT NULL THEN NOW() ELSE last_location_at END,
             updated_at = NOW()
         WHERE user_id = $1
         RETURNING id, vehicle_type, is_online, is_available, driver_state, operating_city, current_lat, current_lng`,
        [
          req.user!.sub,
          data.isOnline,
          resolvedLat,
          resolvedLng,
          data.accuracyM ?? null,
          derivedCity,
        ]
      );

      const d = dRes.rows[0];
      if (!data.isOnline) {
        // Release any unaccepted offer reservation held by this driver so the booking immediately advances
        const expRes = await client.query<{ booking_id: string }>(
          `UPDATE ride_dispatches
           SET status = 'expired', responded_at = NOW()
           WHERE driver_id = $1 AND status = 'offered'
           RETURNING booking_id`,
          [d.id]
        );
        releasedBookingIds = expRes.rows.map((r) => r.booking_id);
      }
      return d;
    });

    const finalLat = resolvedLat ?? (driver.current_lat !== null ? Number(driver.current_lat) : null);
    const finalLng = resolvedLng ?? (driver.current_lng !== null ? Number(driver.current_lng) : null);

    if (data.isOnline && finalLat !== null && finalLng !== null) {
      await updateDriverGeoLocation({
        driverId: driver.id,
        vehicleType: driver.vehicle_type,
        lat: finalLat,
        lng: finalLng,
        heading: 0,
        speedKmh: 0,
        accuracyM: data.accuracyM,
        operatingCity: derivedCity ?? undefined,
        isOnline: true,
        isAvailable: driver.is_available,
        driverState: driver.driver_state as 'OFFLINE' | 'AVAILABLE' | 'RESERVED' | 'ON_TRIP',
      });
    } else if (!data.isOnline) {
      await removeDriverFromGeoIndex(driver.id, driver.vehicle_type);
      for (const bId of releasedBookingIds) {
        await dispatchNextDriverForBooking(bId).catch(() => {});
      }
    }

    res.json({
      ok: true,
      isOnline: data.isOnline,
      driverState: driver.driver_state,
      operatingCity: driver.operating_city,
      driverId: driver.id,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update availability',
    });
  }
});

const locationSchema = z.object({
  lat: z.number(),
  lng: z.number(),
  heading: z.number().min(0).max(360).optional().default(0),
  speedKmh: z.number().min(0).max(200).optional().default(0),
  accuracyM: z.number().min(0).max(500).optional().default(10),
  bookingId: z.string().optional(),
});

driverRouter.post('/location', async (req: AuthenticatedRequest, res) => {
  try {
    const data = locationSchema.parse(req.body);
    assertValidGpsCoordinates(data.lat, data.lng, 'driver GPS');

    const dRes = await query<{
      id: string;
      vehicle_type: string;
      is_online: boolean;
      is_available: boolean;
      driver_state: string;
      operating_city: string;
    }>(
      'SELECT id, vehicle_type, is_online, is_available, driver_state, operating_city FROM drivers WHERE user_id = $1',
      [req.user!.sub]
    );
    const driver = dRes.rows[0];
    if (!driver) {
      res.status(404).json({ error: 'Driver profile not found' });
      return;
    }

    let operatingCity = driver.operating_city;
    if (!operatingCity) {
      const geoPlace = await reverseGeocodeSriLanka(data.lat, data.lng).catch(() => null);
      operatingCity = geoPlace?.city ?? '';
    }

    await updateDriverGeoLocation({
      driverId: driver.id,
      vehicleType: driver.vehicle_type,
      lat: data.lat,
      lng: data.lng,
      heading: data.heading,
      speedKmh: data.speedKmh,
      accuracyM: data.accuracyM,
      operatingCity: operatingCity || undefined,
      isOnline: driver.is_online,
      isAvailable: driver.is_available,
      driverState: driver.driver_state as 'OFFLINE' | 'AVAILABLE' | 'RESERVED' | 'ON_TRIP',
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

    res.json({ ok: true, operatingCity, tripTelemetry });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update location',
    });
  }
});

driverRouter.get('/requests', async (req: AuthenticatedRequest, res) => {
  await expireTimedOutDispatchOffers().catch(() => {});

  const dRes = await query<{
    id: string;
    vehicle_type: string;
    vehicle_approved: boolean;
    driver_state: string;
    is_online: boolean;
    is_available: boolean;
    current_lat: number | null;
    current_lng: number | null;
    is_location_fresh: boolean;
  }>(
    `SELECT id, vehicle_type, vehicle_approved, driver_state, is_online, is_available,
            current_lat, current_lng,
            (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh
     FROM drivers WHERE user_id = $1`,
    [req.user!.sub, String(env.driverLocationMaxAgeSeconds)]
  );
  const driver = dRes.rows[0];
  if (!driver) {
    res.status(404).json({ error: 'Driver profile not found' });
    return;
  }

  // If this driver is AVAILABLE with valid fresh GPS and a compatible unassigned Searching booking currently has 0 active offers,
  // run the atomic single-driver sequential dispatcher on those bookings.
  if (
    driver.is_online &&
    driver.is_available &&
    driver.driver_state === 'AVAILABLE' &&
    driver.vehicle_approved &&
    driver.is_location_fresh &&
    driver.current_lat !== null &&
    driver.current_lng !== null &&
    isValidGpsCoordinates(Number(driver.current_lat), Number(driver.current_lng))
  ) {
    const waitingRes = await query<{ id: string }>(
      `SELECT b.id
       FROM bookings b
       WHERE b.driver_id IS NULL
         AND b.status = 'Searching'
         AND (b.vehicle_type IS NULL OR b.vehicle_type = $1)
         AND b.created_at > NOW() - INTERVAL '1 hour'
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd_any
           WHERE rd_any.booking_id = b.id AND rd_any.status = 'offered'
         )
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd_self
           WHERE rd_self.booking_id = b.id AND rd_self.driver_id = $2
         )
       ORDER BY b.created_at ASC
       LIMIT 3`,
      [driver.vehicle_type, driver.id]
    );
    for (const row of waitingRes.rows) {
      await dispatchNextDriverForBooking(row.id).catch(() => {});
    }

    // Preserve Food Delivery offer attachment (compatible Food Delivery bookings have vehicle_type IS NULL)
    await query(
      `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status)
       SELECT b.id,
              $1,
              ROUND((ST_Distance(
                ST_SetSRID(ST_MakePoint(b.pickup_lng, b.pickup_lat), 4326)::geography,
                ST_SetSRID(ST_MakePoint($3::double precision, $2::double precision), 4326)::geography
              ) / 1000.0)::numeric, 2),
              'offered'
       FROM bookings b
       WHERE b.driver_id IS NULL
         AND b.service_type = 'Food Delivery'
         AND b.status IN ('Confirmed', 'Preparing', 'Ready for Pickup', 'Rider Assigned')
         AND b.pickup_lat IS NOT NULL
         AND b.pickup_lng IS NOT NULL
         AND b.created_at > NOW() - INTERVAL '2 hours'
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd2
           WHERE rd2.booking_id = b.id AND rd2.driver_id = $1
         )
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd_other
           WHERE rd_other.driver_id = $1
             AND rd_other.status = 'offered'
             AND rd_other.reserved_until IS NOT NULL
         )
       ON CONFLICT DO NOTHING`,
      [driver.id, driver.current_lat, driver.current_lng]
    );
  }

  const [offersRes, activeRes] = await Promise.all([
    query<{
      booking_id: string;
      distance_to_pickup_km: string;
      expires_at: Date | null;
    }>(
      `SELECT rd.booking_id, rd.distance_to_pickup_km, rd.expires_at
       FROM ride_dispatches rd
       JOIN bookings b ON b.id = rd.booking_id
       WHERE rd.driver_id = $1
         AND rd.status = 'offered'
         AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
         AND b.driver_id IS NULL
         AND (b.vehicle_type IS NULL OR b.vehicle_type = $2)
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Confirmed', 'Preparing', 'Ready for Pickup', 'Rider Assigned'))
         )
       ORDER BY rd.offered_at DESC`,
      [driver.id, driver.vehicle_type]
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
        return b
          ? {
              ...b,
              distanceToPickupKm: Number(r.distance_to_pickup_km),
              expiresAt: r.expires_at ? new Date(r.expires_at).toISOString() : null,
            }
          : null;
      })
    )
  ).filter(Boolean);

  const activeTrip = activeRes.rows[0]
    ? await getBookingByIdForApi(activeRes.rows[0].id)
    : null;

  res.json({
    offers,
    activeTrip,
    driverState: driver.driver_state,
  });
});

driverRouter.post('/rides/:id/accept', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await acceptRideDispatch({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    const status = err instanceof VehicleMismatchError ? 400 : 409;
    res.status(status).json({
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
