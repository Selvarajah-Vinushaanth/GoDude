import { Router } from 'express';
import { z } from 'zod';
import { env } from '../config/env.js';
import { normalizeVehicleCategory } from '../config/vehicles.js';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import {
  acceptRideDispatch,
  completeOutboundLeg,
  completeRideTrip,
  dispatchNextDriverForBooking,
  expireTimedOutDispatchOffers,
  markDriverArrived,
  recordTripGpsPoint,
  rejectRideDispatch,
  startReturnLeg,
  startReturnWaitingTimer,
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
import {
  recalculateDriverAvailability,
  syncDriverPoolSnapshot,
  UnifiedDriverState,
} from '../services/availability.service.js';
import {
  computeDrivingTimeSnapshot,
  formatDurationHrMin,
} from '../services/driving_time.service.js';
import { adjustDriverWalletBalance } from '../services/payment_lifecycle.service.js';

export const driverRouter = Router();
driverRouter.use(requireAuth, requireRole('driver', 'admin'));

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

      const existing = await client.query<{
        id: string;
        vehicle_type: string;
        vehicle_name: string;
        plate_number: string;
        is_verified: boolean;
        vehicle_approved: boolean;
      }>(
        `SELECT id, vehicle_type, vehicle_name, plate_number, is_verified, vehicle_approved
         FROM drivers
         WHERE user_id = $1 FOR UPDATE`,
        [req.user!.sub]
      );
      if (existing.rows[0]) {
        const prev = existing.rows[0];
        const vehicleDetailsChanged =
          prev.vehicle_type !== canonicalVehicleType ||
          prev.plate_number.trim().toUpperCase() !== normalizedPlate ||
          prev.vehicle_name.trim() !== data.vehicleName.trim();
        const keepApproved =
          !vehicleDetailsChanged && Boolean(prev.is_verified) && Boolean(prev.vehicle_approved);
        const up = await client.query(
          `UPDATE drivers
           SET vehicle_type = $2, vehicle_name = $3, plate_number = UPPER($4),
               license_number = $5,
               is_verified = $6,
               vehicle_approved = $6,
               is_online = CASE WHEN $6 = FALSE THEN FALSE ELSE is_online END,
               is_available = CASE WHEN $6 = FALSE THEN FALSE ELSE is_available END,
               driver_state = CASE WHEN $6 = FALSE THEN 'OFFLINE' ELSE driver_state END,
               updated_at = NOW()
           WHERE user_id = $1
           RETURNING *`,
          [
            req.user!.sub,
            canonicalVehicleType,
            data.vehicleName,
            data.plateNumber,
            data.licenseNumber,
            keepApproved,
          ]
        );
        return up.rows[0];
      }

      const ins = await client.query(
        `INSERT INTO drivers (user_id, vehicle_type, vehicle_name, plate_number, license_number, driver_state, is_verified, vehicle_approved, is_online, is_available)
         VALUES ($1, $2, $3, UPPER($4), $5, 'OFFLINE', FALSE, FALSE, FALSE, FALSE)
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
        isVerified: Boolean(driver.is_verified),
        vehicleApproved: Boolean(driver.vehicle_approved),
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
  accuracyM: z.number().min(0).max(50000).optional(),
});

driverRouter.patch('/availability', async (req: AuthenticatedRequest, res) => {
  try {
    const data = availabilitySchema.parse(req.body);

    const existingRes = await query<{
      id: string;
      vehicle_type: string;
      driver_state: string;
      is_online: boolean;
      is_verified: boolean;
      vehicle_approved: boolean;
      current_lat: number | null;
      current_lng: number | null;
      is_location_fresh: boolean;
      driving_seconds_used: number;
      last_offline_at: Date | null;
      offline_cooldown_until: Date | null;
      driving_limit_reached_at: Date | null;
    }>(
      `SELECT id, vehicle_type, driver_state, is_online, is_verified, vehicle_approved, current_lat, current_lng,
              (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh,
              COALESCE(driving_seconds_used, 0) AS driving_seconds_used,
              last_offline_at, offline_cooldown_until, driving_limit_reached_at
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

    if (data.isOnline && (!existing.is_verified || !existing.vehicle_approved)) {
      res.status(403).json({
        error:
          'Your driver & vehicle account is pending admin approval. You can go online once approved by GoDude Admin.',
      });
      return;
    }

    const preDrivingSnapshot = computeDrivingTimeSnapshot(existing);
    if (data.isOnline && preDrivingSnapshot.isCooldownActive) {
      res.status(403).json({
        error: `You have reached the 12-hour maximum driving limit. Rest offline for ${formatDurationHrMin(preDrivingSnapshot.offlineSecondsRemaining)} before going back online.`,
        code: 'DRIVING_TIME_LIMIT_REACHED',
        drivingTime: preDrivingSnapshot,
      });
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

    // The city only labels an online driver. Going offline never needs it, and
    // going online must not wait on a slow external geocoder: if it does not
    // answer quickly the stored operating_city is kept (COALESCE below) and the
    // live location updates refresh it afterwards.
    let derivedCity: string | null = null;
    if (data.isOnline && resolvedLat !== null && resolvedLng !== null) {
      const geoPlace = await Promise.race([
        reverseGeocodeSriLanka(resolvedLat, resolvedLng).catch(() => null),
        new Promise<null>((resolve) => setTimeout(() => resolve(null), 1500)),
      ]);
      derivedCity = geoPlace?.city ?? null;
    }

    let releasedBookingIds: string[] = [];

    if (!data.isOnline) {
      const activeBookingRes = await query<{ id: string; service_type: string }>(
        `SELECT id, service_type
         FROM bookings
         WHERE driver_id = $1
           AND status IN ('Rider Assigned', 'Arrived', 'On the Way')
         LIMIT 1`,
        [existing.id]
      );
      if (activeBookingRes.rows[0]) {
        const ab = activeBookingRes.rows[0];
        res.status(409).json({
          error: `Cannot go offline while you have an active ${ab.service_type} assignment (${ab.id}) in progress.`,
        });
        return;
      }
    }

    const driver = await withTransaction(async (client) => {
      const colomboToday = new Intl.DateTimeFormat('en-CA', {
        timeZone: 'Asia/Colombo',
      }).format(new Date());

      const shouldResetDrivingTime = Boolean(data.isOnline && preDrivingSnapshot.needsReset);

      await client.query(
        `UPDATE drivers
         SET is_online = $2,
             online_seconds_today = CASE
               WHEN $2 = FALSE AND online_session_started_at IS NOT NULL THEN
                 (CASE WHEN online_stats_date = $7 THEN COALESCE(online_seconds_today, 0) ELSE 0 END)
                 + GREATEST(0, FLOOR(EXTRACT(EPOCH FROM (NOW() - online_session_started_at)))::int)
               ELSE
                 CASE WHEN online_stats_date = $7 THEN COALESCE(online_seconds_today, 0) ELSE 0 END
             END,
             online_session_started_at = CASE
               WHEN $2 = TRUE THEN COALESCE(online_session_started_at, NOW())
               ELSE NULL
             END,
             online_stats_date = $7,
             driving_seconds_used = CASE
               WHEN $8 = TRUE THEN 0
               ELSE COALESCE(driving_seconds_used, 0)
             END,
             offline_cooldown_until = CASE
               WHEN $8 = TRUE THEN NULL
               ELSE offline_cooldown_until
             END,
             driving_limit_reached_at = CASE
               WHEN $8 = TRUE THEN NULL
               ELSE driving_limit_reached_at
             END,
             last_offline_at = CASE
               WHEN $2 = FALSE THEN CASE WHEN is_online = TRUE THEN NOW() ELSE COALESCE(last_offline_at, NOW()) END
               ELSE last_offline_at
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
             last_location_at = CASE
               WHEN ($3 IS NOT NULL AND $4 IS NOT NULL)
                 OR ($2 = TRUE AND current_lat IS NOT NULL AND current_lng IS NOT NULL)
               THEN NOW()
               ELSE last_location_at
             END,
             updated_at = NOW()
         WHERE id = $1`,
        [
          existing.id,
          data.isOnline,
          resolvedLat,
          resolvedLng,
          data.accuracyM ?? null,
          derivedCity,
          colomboToday,
          shouldResetDrivingTime,
        ]
      );

      if (!data.isOnline) {
        // Release any unaccepted offer reservation held by this driver so the booking immediately advances
        const expRes = await client.query<{ booking_id: string }>(
          `UPDATE ride_dispatches
           SET status = 'expired', responded_at = NOW()
           WHERE driver_id = $1 AND status = 'offered'
           RETURNING booking_id`,
          [existing.id]
        );
        releasedBookingIds = expRes.rows.map((r) => r.booking_id);
      }

      const recalc = await recalculateDriverAvailability(existing.id, client);
      const metaRes = await client.query<{
        operating_city: string;
        is_online: boolean;
        driving_seconds_used: number;
        last_offline_at: Date | null;
        offline_cooldown_until: Date | null;
        driving_limit_reached_at: Date | null;
      }>(
        `SELECT operating_city, is_online, COALESCE(driving_seconds_used, 0) AS driving_seconds_used,
                last_offline_at, offline_cooldown_until, driving_limit_reached_at
         FROM drivers WHERE id = $1`,
        [existing.id]
      );
      const metaRow = metaRes.rows[0];
      return {
        id: existing.id,
        vehicle_type: recalc?.vehicleType ?? existing.vehicle_type,
        is_online: recalc?.isOnline ?? data.isOnline,
        is_available: recalc?.isAvailable ?? false,
        driver_state: recalc?.driverState ?? (data.isOnline ? 'AVAILABLE' : 'OFFLINE'),
        active_booking_id: recalc?.activeBookingId ?? null,
        active_service_type: recalc?.activeServiceType ?? null,
        operating_city: metaRow?.operating_city ?? derivedCity ?? '',
        current_lat: recalc?.currentLat ?? resolvedLat,
        current_lng: recalc?.currentLng ?? resolvedLng,
        drivingTime: metaRow
          ? computeDrivingTimeSnapshot(metaRow)
          : preDrivingSnapshot,
      };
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
        driverState: driver.driver_state as UnifiedDriverState,
        activeBookingId: driver.active_booking_id,
      });
    } else if (!data.isOnline) {
      await removeDriverFromGeoIndex(driver.id, driver.vehicle_type);
      // Re-dispatching released bookings must finish before responding so the
      // next driver already holds the offer when this driver sees "offline".
      for (const bId of releasedBookingIds) {
        await dispatchNextDriverForBooking(bId).catch(() => { });
      }
    }
    await syncDriverPoolSnapshot(driver.id).catch(() => { });

    res.json({
      ok: true,
      isOnline: data.isOnline,
      isAvailable: driver.is_available,
      driverState: driver.driver_state,
      activeBookingId: driver.active_booking_id,
      activeServiceType: driver.active_service_type,
      operatingCity: driver.operating_city,
      driverId: driver.id,
      drivingTime: driver.drivingTime,
    });
  } catch (err) {
    const msg =
      err instanceof z.ZodError
        ? err.issues.map((i) => `${i.path.join('.') || 'field'}: ${i.message}`).join('; ')
        : err instanceof Error
          ? err.message
          : 'Failed to update availability';
    res.status(400).json({ error: msg });
  }
});

const locationSchema = z.object({
  lat: z.number(),
  lng: z.number(),
  heading: z.number().min(0).max(360).optional().default(0),
  speedKmh: z.number().min(0).max(200).optional().default(0),
  accuracyM: z.number().min(0).max(50000).optional().default(10),
  bookingId: z.string().optional(),
});

driverRouter.post('/location', async (req: AuthenticatedRequest, res) => {
  try {
    const data = locationSchema.parse(req.body);
    assertValidGpsCoordinates(data.lat, data.lng, 'driver GPS');

    const dRes = await query<{
      id: string;
      vehicle_type: string;
      is_verified: boolean;
      vehicle_approved: boolean;
      is_online: boolean;
      is_available: boolean;
      driver_state: string;
      active_booking_id: string | null;
      operating_city: string;
    }>(
      'SELECT id, vehicle_type, is_verified, vehicle_approved, is_online, is_available, driver_state, active_booking_id, operating_city FROM drivers WHERE user_id = $1',
      [req.user!.sub]
    );
    const driver = dRes.rows[0];
    if (!driver) {
      res.status(404).json({ error: 'Driver profile not found' });
      return;
    }

    if (!driver.is_verified || !driver.vehicle_approved) {
      res.status(403).json({
        error: 'Driver account is awaiting admin approval.',
      });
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
      driverState: driver.driver_state as UnifiedDriverState,
      activeBookingId: driver.active_booking_id,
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
    const msg =
      err instanceof z.ZodError
        ? err.issues.map((i) => `${i.path.join('.') || 'field'}: ${i.message}`).join('; ')
        : err instanceof Error
          ? err.message
          : 'Failed to update location';
    res.status(400).json({ error: msg });
  }
});

driverRouter.get('/requests', async (req: AuthenticatedRequest, res) => {
  await expireTimedOutDispatchOffers().catch(() => { });

  const dRes = await query<{
    id: string;
    vehicle_type: string;
    is_verified: boolean;
    vehicle_approved: boolean;
    driver_state: string;
    active_booking_id: string | null;
    active_service_type: string | null;
    is_online: boolean;
    is_available: boolean;
    current_lat: number | null;
    current_lng: number | null;
    is_location_fresh: boolean;
    accepts_rides: boolean;
    accepts_parcels: boolean;
    accepts_deliveries: boolean;
  }>(
    `SELECT id, vehicle_type, is_verified, vehicle_approved, driver_state, active_booking_id, active_service_type, is_online, is_available,
            current_lat, current_lng,
            (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh,
            COALESCE(accepts_rides, TRUE) AS accepts_rides,
            COALESCE(accepts_parcels, TRUE) AS accepts_parcels,
            COALESCE(accepts_deliveries, TRUE) AS accepts_deliveries
     FROM drivers WHERE user_id = $1`,
    [req.user!.sub, String(env.driverLocationMaxAgeSeconds)]
  );
  const driver = dRes.rows[0];
  if (!driver) {
    res.status(404).json({ error: 'Driver profile not found' });
    return;
  }

  // Unapproved drivers must wait for Admin verification before receiving dispatches
  if (!driver.is_verified || !driver.vehicle_approved) {
    res.json({
      offers: [],
      activeTrip: null,
      driverState: driver.driver_state,
      isVerified: Boolean(driver.is_verified),
      vehicleApproved: Boolean(driver.vehicle_approved),
      isLocationFresh: Boolean(driver.is_location_fresh),
      activeBookingId: null,
      activeServiceType: null,
    });
    return;
  }

  // Optional keepalive coordinates sent during request polling recover drivers if Socket.IO dropped
  const qLat = req.query.lat !== undefined ? Number(req.query.lat) : NaN;
  const qLng = req.query.lng !== undefined ? Number(req.query.lng) : NaN;
  if (
    driver.is_online &&
    Number.isFinite(qLat) &&
    Number.isFinite(qLng) &&
    isValidGpsCoordinates(qLat, qLng)
  ) {
    await updateDriverGeoLocation({
      driverId: driver.id,
      vehicleType: driver.vehicle_type,
      lat: qLat,
      lng: qLng,
      heading: 0,
      speedKmh: 0,
      isOnline: driver.is_online,
      isAvailable: driver.is_available,
      driverState: driver.driver_state as UnifiedDriverState,
      activeBookingId: driver.active_booking_id,
    }).catch(() => { });
    driver.current_lat = qLat;
    driver.current_lng = qLng;
    driver.is_location_fresh = true;
  }

  // If this driver is AVAILABLE with valid fresh GPS and a compatible unassigned Searching booking currently has 0 active offers,
  // run the atomic single-driver sequential dispatcher on those bookings.
  if (
    driver.is_online &&
    driver.is_available &&
    driver.driver_state === 'AVAILABLE' &&
    driver.is_verified &&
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
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Preparing', 'Ready for Pickup'))
         )
         AND (b.vehicle_type IS NULL OR b.vehicle_type = $1)
         AND (
           (b.service_type = 'Food Delivery' AND $3::boolean = TRUE)
           OR (b.service_type = 'Parcel Delivery' AND $4::boolean = TRUE)
           OR (b.service_type IN ('Ride Booking', 'Flexible Ride') AND $5::boolean = TRUE)
           OR (b.service_type NOT IN ('Food Delivery', 'Parcel Delivery', 'Ride Booking', 'Flexible Ride'))
         )
         AND b.created_at > NOW() - INTERVAL '2 hours'
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd_any
           WHERE rd_any.booking_id = b.id
             AND rd_any.status = 'offered'
             AND (rd_any.expires_at IS NULL OR rd_any.expires_at > NOW())
         )
         AND NOT EXISTS (
           SELECT 1 FROM ride_dispatches rd_self
           WHERE rd_self.booking_id = b.id AND rd_self.driver_id = $2
         )
       ORDER BY b.created_at ASC
       LIMIT 3`,
      [
        driver.vehicle_type,
        driver.id,
        Boolean(driver.accepts_deliveries),
        Boolean(driver.accepts_parcels),
        Boolean(driver.accepts_rides),
      ]
    );
    for (const row of waitingRes.rows) {
      await dispatchNextDriverForBooking(row.id).catch(() => { });
    }
    const refreshedState = await query<{
      driver_state: string;
      active_booking_id: string | null;
      active_service_type: string | null;
    }>(
      'SELECT driver_state, active_booking_id, active_service_type FROM drivers WHERE id = $1',
      [driver.id]
    );
    if (refreshedState.rows[0]) {
      driver.driver_state = refreshedState.rows[0].driver_state;
      driver.active_booking_id = refreshedState.rows[0].active_booking_id;
      driver.active_service_type = refreshedState.rows[0].active_service_type;
    }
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
           (b.service_type = 'Food Delivery' AND $3::boolean = TRUE)
           OR (b.service_type = 'Parcel Delivery' AND $4::boolean = TRUE)
           OR (b.service_type IN ('Ride Booking', 'Flexible Ride') AND $5::boolean = TRUE)
           OR (b.service_type NOT IN ('Food Delivery', 'Parcel Delivery', 'Ride Booking', 'Flexible Ride'))
         )
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Preparing', 'Ready for Pickup'))
         )
       ORDER BY rd.offered_at DESC`,
      [
        driver.id,
        driver.vehicle_type,
        Boolean(driver.accepts_deliveries),
        Boolean(driver.accepts_parcels),
        Boolean(driver.accepts_rides),
      ]
    ),
    query<{ id: string }>(
      `SELECT id FROM bookings
       WHERE driver_id = $1 AND status IN ('Rider Assigned', 'Arrived', 'On the Way', 'Waiting for Return')
       ORDER BY updated_at DESC LIMIT 1`,
      [driver.id]
    ),
  ]);

  const offers = !driver.is_online
    ? []
    : (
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
    isLocationFresh: Boolean(driver.is_location_fresh),
    activeBookingId: driver.active_booking_id,
    activeServiceType: driver.active_service_type,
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
    const body = (req.body ?? {}) as { pickupOtp?: string; parcelCondition?: string };
    const booking = await startRideTrip({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
      pickupOtp: body.pickupOtp,
      parcelCondition: body.parcelCondition,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to start trip',
    });
  }
});

driverRouter.post('/rides/:id/complete-outbound', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await completeOutboundLeg({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to complete outbound leg',
    });
  }
});

driverRouter.post('/rides/:id/start-wait', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await startReturnWaitingTimer({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to start waiting timer',
    });
  }
});

driverRouter.post('/rides/:id/start-return', async (req: AuthenticatedRequest, res) => {
  try {
    const booking = await startReturnLeg({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to start return trip',
    });
  }
});

const preferencesSchema = z.object({
  acceptsRides: z.boolean(),
  acceptsParcels: z.boolean(),
  acceptsDeliveries: z.boolean(),
});

driverRouter.patch('/preferences', async (req: AuthenticatedRequest, res) => {
  try {
    const data = preferencesSchema.parse(req.body);
    if (!data.acceptsRides && !data.acceptsParcels && !data.acceptsDeliveries) {
      res.status(400).json({
        error: 'At least one trip service must remain enabled.',
      });
      return;
    }
    const { row, releasedBookingIds } = await withTransaction(async (client) => {
      const upd = await client.query<{
        id: string;
        accepts_rides: boolean;
        accepts_parcels: boolean;
        accepts_deliveries: boolean;
      }>(
        `UPDATE drivers
         SET accepts_rides = $2,
             accepts_parcels = $3,
             accepts_deliveries = $4,
             updated_at = NOW()
         WHERE user_id = $1
         RETURNING id, accepts_rides, accepts_parcels, accepts_deliveries`,
        [req.user!.sub, data.acceptsRides, data.acceptsParcels, data.acceptsDeliveries]
      );
      const drvRow = upd.rows[0];
      if (!drvRow) {
        return { row: null, releasedBookingIds: [] as string[] };
      }

      const expRes = await client.query<{ booking_id: string }>(
        `UPDATE ride_dispatches rd
         SET status = 'expired', responded_at = NOW()
         FROM bookings b
         WHERE rd.booking_id = b.id
           AND rd.driver_id = $1
           AND rd.status = 'offered'
           AND (
             ($2::boolean = FALSE AND b.service_type IN ('Ride Booking', 'Flexible Ride'))
             OR ($3::boolean = FALSE AND b.service_type = 'Parcel Delivery')
             OR ($4::boolean = FALSE AND b.service_type = 'Food Delivery')
           )
         RETURNING rd.booking_id`,
        [drvRow.id, data.acceptsRides, data.acceptsParcels, data.acceptsDeliveries]
      );
      const released = expRes.rows.map((r) => r.booking_id);
      if (released.length > 0) {
        await recalculateDriverAvailability(drvRow.id, client);
      }
      return { row: drvRow, releasedBookingIds: released };
    });

    if (!row) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }

    for (const bid of releasedBookingIds) {
      await dispatchNextDriverForBooking(bid).catch(() => { });
    }

    res.json({
      acceptsRides: Boolean(row.accepts_rides),
      acceptsParcels: Boolean(row.accepts_parcels),
      acceptsDeliveries: Boolean(row.accepts_deliveries),
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update driver preferences',
    });
  }
});

driverRouter.get('/wallet', async (req: AuthenticatedRequest, res) => {
  try {
    const dRes = await query<{
      id: string;
      wallet_balance_lkr: number;
      pending_savings_debt_lkr: number;
      accepts_rides: boolean;
      accepts_parcels: boolean;
      accepts_deliveries: boolean;
      is_online: boolean;
      online_seconds_today: number;
      online_session_started_at: Date | null;
      online_stats_date: string | null;
      total_trips: number;
      rating: string;
      driving_seconds_used: number;
      last_offline_at: Date | null;
      offline_cooldown_until: Date | null;
      driving_limit_reached_at: Date | null;
      safety_audio_recording_enabled: boolean;
      emergency_contact_phone: string;
      tips_lkr: number;
      points: number;
    }>(
      `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr,
              COALESCE(accepts_rides, TRUE) AS accepts_rides,
              COALESCE(accepts_parcels, TRUE) AS accepts_parcels,
              COALESCE(accepts_deliveries, TRUE) AS accepts_deliveries,
              is_online,
              COALESCE(online_seconds_today, 0) AS online_seconds_today,
              online_session_started_at,
              online_stats_date,
              total_trips,
              rating,
              COALESCE(driving_seconds_used, 0) AS driving_seconds_used,
              last_offline_at,
              offline_cooldown_until,
              driving_limit_reached_at,
              COALESCE(safety_audio_recording_enabled, FALSE) AS safety_audio_recording_enabled,
              COALESCE(emergency_contact_phone, '') AS emergency_contact_phone,
              COALESCE(tips_lkr, 0) AS tips_lkr,
              COALESCE(points, 0) AS points
       FROM drivers
       WHERE user_id = $1
       LIMIT 1`,
      [req.user!.sub]
    );
    const drv = dRes.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }

    const colomboNow = new Date(
      new Date().toLocaleString('en-US', { timeZone: 'Asia/Colombo' })
    );
    const todayKey = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Colombo',
    }).format(new Date());
    // Monday-start week in Asia/Colombo
    const dayOfWeekMon0 = (colomboNow.getDay() + 6) % 7;
    const weekStartLocal = new Date(
      colomboNow.getFullYear(),
      colomboNow.getMonth(),
      colomboNow.getDate() - dayOfWeekMon0
    );
    const weekEndLocal = new Date(
      weekStartLocal.getFullYear(),
      weekStartLocal.getMonth(),
      weekStartLocal.getDate() + 6
    );
    const fmtShort = new Intl.DateTimeFormat('en-US', {
      month: 'short',
      day: 'numeric',
    });
    const weekLabel = `${fmtShort.format(weekStartLocal)} - ${fmtShort.format(weekEndLocal)}`;

    const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    const weekDateKeys = Array.from({ length: 7 }, (_, i) => {
      const d = new Date(
        weekStartLocal.getFullYear(),
        weekStartLocal.getMonth(),
        weekStartLocal.getDate() + i
      );
      const y = d.getFullYear();
      const m = String(d.getMonth() + 1).padStart(2, '0');
      const day = String(d.getDate()).padStart(2, '0');
      return `${y}-${m}-${day}`;
    });

    const [txRes, completedRes, activeTripRes, rideCfgRes] = await Promise.all([
      query<{
        id: string;
        booking_id: string | null;
        tx_type: string;
        amount_lkr: number;
        requested_amount_lkr: number;
        shortfall_lkr: number;
        balance_before_lkr: number;
        balance_after_lkr: number;
        payment_method: string;
        status: string;
        note: string;
        created_at: Date;
      }>(
        `SELECT id, booking_id, tx_type, amount_lkr, requested_amount_lkr, shortfall_lkr,
                balance_before_lkr, balance_after_lkr, payment_method, status, note, created_at
         FROM driver_wallet_transactions
         WHERE driver_id = $1
         ORDER BY created_at DESC
         LIMIT 50`,
        [drv.id]
      ),
      query<{
        id: string;
        service_type: string;
        title: string;
        payment_method: string;
        total_paid_lkr: number;
        delivery_or_service_fee_lkr: number;
        rider_earnings_lkr: number;
        platform_commission_lkr: number;
        savings_earned_lkr: number;
        completed_at: Date | null;
        updated_at: Date;
        colombo_date: string;
      }>(
        `SELECT id, service_type, title, payment_method, total_paid_lkr,
                delivery_or_service_fee_lkr, rider_earnings_lkr,
                COALESCE(platform_commission_lkr, 0) AS platform_commission_lkr,
                savings_earned_lkr,
                completed_at, updated_at,
                TO_CHAR(COALESCE(completed_at, updated_at) AT TIME ZONE 'Asia/Colombo', 'YYYY-MM-DD') AS colombo_date
         FROM bookings
         WHERE driver_id = $1
           AND status IN ('Completed', 'Delivered')
         ORDER BY COALESCE(completed_at, updated_at) DESC
         LIMIT 60`,
        [drv.id]
      ),
      query<{ started_at: Date | null }>(
        `SELECT started_at
         FROM bookings
         WHERE driver_id = $1
           AND status = 'On the Way'
           AND started_at IS NOT NULL
         ORDER BY started_at ASC
         LIMIT 1`,
        [drv.id]
      ),
      query<{ platform_commission_pct: string | number; savings_pct: string | number }>(
        `SELECT platform_commission_pct, savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
      ).catch(() => ({ rows: [] as Array<{ platform_commission_pct: string | number; savings_pct: string | number }> })),
    ]);

    const drivingTime = computeDrivingTimeSnapshot(drv, {
      activeTripStartedAt: activeTripRes.rows[0]?.started_at ?? null,
    });
    if (
      drivingTime.needsReset &&
      (Number(drv.driving_seconds_used ?? 0) > 0 || drv.offline_cooldown_until != null)
    ) {
      await query(
        `UPDATE drivers
         SET driving_seconds_used = 0,
             offline_cooldown_until = NULL,
             driving_limit_reached_at = NULL,
             updated_at = NOW()
         WHERE id = $1`,
        [drv.id]
      ).catch(() => { });
    }

    const dailyMap = new Map<string, number>();
    for (const k of weekDateKeys) dailyMap.set(k, 0);

    let weeklyTotalLKR = 0;
    let weeklyTripsCount = 0;
    let todayEarningsLKR = 0;
    let todayTripsCount = 0;
    let totalGrossRideLKR = 0;
    let totalRideCommissionLKR = 0;
    let totalRideSavingsLKR = 0;
    let totalNetRideLKR = 0;

    const rideCommPct = Math.max(
      0,
      Math.min(45, Number(rideCfgRes.rows[0]?.platform_commission_pct ?? 10))
    );
    const rideSavPct = Math.max(
      0,
      Math.min(100, Number(rideCfgRes.rows[0]?.savings_pct ?? 10))
    );

    const tripBreakdown = completedRes.rows.map((b) => {
      const isRide =
        b.service_type === 'Ride Booking' || b.service_type === 'Flexible Ride';
      const grossFare = Number(b.total_paid_lkr ?? 0);
      const commissionLkr = Number(b.platform_commission_lkr ?? 0);
      const savingsLkr = Number(b.savings_earned_lkr ?? 0);
      const explicitEarn = Number(b.rider_earnings_lkr ?? 0);
      const netEarned =
        explicitEarn > 0
          ? explicitEarn
          : b.service_type === 'Food Delivery'
            ? Math.max(0, Number(b.delivery_or_service_fee_lkr ?? 0))
            : isRide
              ? Math.max(0, grossFare - commissionLkr - savingsLkr)
              : Math.max(0, grossFare - commissionLkr);

      // Driver App displays gross fare (e.g. LKR 500) for Ride Booking; commission + savings are deducted at settlement/withdrawal.
      const displayEarnings = isRide ? grossFare : netEarned;

      if (isRide) {
        totalGrossRideLKR += grossFare;
        totalRideCommissionLKR += commissionLkr;
        totalRideSavingsLKR += savingsLkr;
        totalNetRideLKR += netEarned;
      }

      if (dailyMap.has(b.colombo_date)) {
        dailyMap.set(
          b.colombo_date,
          (dailyMap.get(b.colombo_date) ?? 0) + displayEarnings
        );
        weeklyTotalLKR += displayEarnings;
        weeklyTripsCount += 1;
      }
      if (b.colombo_date === todayKey) {
        todayEarningsLKR += displayEarnings;
        todayTripsCount += 1;
      }

      return {
        id: b.id,
        serviceType: b.service_type,
        title: b.title,
        paymentMethod: b.payment_method,
        totalPaidLKR: grossFare,
        grossFareLKR: grossFare,
        platformCommissionLKR: commissionLkr,
        savingsEarnedLKR: savingsLkr,
        netDriverPayoutLKR: netEarned,
        driverEarningsLKR: displayEarnings,
        completedAt: new Date(b.completed_at ?? b.updated_at).toISOString(),
      };
    });

    const baseSeconds =
      drv.online_stats_date === todayKey ? Number(drv.online_seconds_today ?? 0) : 0;
    const liveSessionSec =
      drv.is_online && drv.online_session_started_at
        ? Math.max(
          0,
          Math.floor(
            (Date.now() - new Date(drv.online_session_started_at).getTime()) / 1000
          )
        )
        : 0;
    const onlineSecondsToday = baseSeconds + liveSessionSec;

    const walletBal = Number(drv.wallet_balance_lkr ?? 0);
    const pendingDebt = Number(drv.pending_savings_debt_lkr ?? 0);
    const lastTrip = tripBreakdown.length > 0 ? tripBreakdown[0] : null;
    const totalPoints = Number(drv.points ?? 0) + Number(drv.total_trips ?? 0) * 10;

    res.json({
      driverId: drv.id,
      walletBalanceLKR: walletBal,
      pendingSavingsDebtLKR: pendingDebt,
      netBalanceLKR: walletBal - pendingDebt,
      ridePayoutSummary: {
        commissionPct: rideCommPct,
        savingsPct: rideSavPct,
        totalDeductionPct: Number((rideCommPct + rideSavPct).toFixed(2)),
        grossRideEarningsLKR: totalGrossRideLKR,
        totalCommissionDeductedLKR: totalRideCommissionLKR,
        totalSavingsAllocatedLKR: totalRideSavingsLKR,
        netRideEarningsLKR: totalNetRideLKR,
        withdrawableBalanceLKR: Math.max(0, walletBal - pendingDebt),
      },
      tipsLKR: Number(drv.tips_lkr ?? 0),
      points: totalPoints,
      safetyAudioRecordingEnabled: Boolean(drv.safety_audio_recording_enabled),
      emergencyContactPhone: drv.emergency_contact_phone ?? '',
      acceptsRides: Boolean(drv.accepts_rides),
      acceptsParcels: Boolean(drv.accepts_parcels),
      acceptsDeliveries: Boolean(drv.accepts_deliveries),
      onlineSecondsToday,
      drivingTime,
      lastTrip,
      weeklyEarnings: {
        weekLabel,
        totalLKR: weeklyTotalLKR,
        tripsCount: weeklyTripsCount,
        todayTripsCount,
        todayEarningsLKR,
        onlineSecondsToday,
        tipsLKR: Number(drv.tips_lkr ?? 0),
        points: totalPoints,
        totalTripsAllTime: Number(drv.total_trips ?? 0),
        rating: Number(drv.rating ?? 5),
        dailyBars: weekDateKeys.map((dateKey, idx) => ({
          label: dayLabels[idx],
          dateKey,
          amountLKR: dailyMap.get(dateKey) ?? 0,
        })),
      },
      tripBreakdown,
      transactions: txRes.rows.map((r) => ({
        id: r.id,
        bookingId: r.booking_id,
        txType: r.tx_type,
        amountLKR: Number(r.amount_lkr),
        requestedAmountLKR: Number(r.requested_amount_lkr),
        shortfallLKR: Number(r.shortfall_lkr),
        balanceBeforeLKR: Number(r.balance_before_lkr),
        balanceAfterLKR: Number(r.balance_after_lkr),
        paymentMethod: r.payment_method,
        status: r.status,
        note: r.note,
        createdAt: new Date(r.created_at).toISOString(),
      })),
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to load driver wallet',
    });
  }
});

const driverWithdrawSchema = z.object({
  amountLKR: z.number().int().min(100, 'Minimum withdrawal is LKR 100'),
  bankDetails: z.string().trim().max(200).optional(),
});

driverRouter.post('/wallet/withdraw', async (req: AuthenticatedRequest, res) => {
  try {
    const data = driverWithdrawSchema.parse(req.body);
    const result = await withTransaction(async (client) => {
      const dRes = await client.query<{
        id: string;
        wallet_balance_lkr: number;
        pending_savings_debt_lkr: number;
      }>(
        `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr
         FROM drivers
         WHERE user_id = $1
         FOR UPDATE`,
        [req.user!.sub]
      );
      const drv = dRes.rows[0];
      if (!drv) {
        throw new Error('Driver profile not found.');
      }
      const pendingDebt = Number(drv.pending_savings_debt_lkr ?? 0);
      if (pendingDebt > 0) {
        throw new Error(
          `Please settle your pending cash trip dues (LKR ${pendingDebt}) before withdrawing.`
        );
      }
      const available = Number(drv.wallet_balance_lkr ?? 0);
      if (data.amountLKR > available) {
        throw new Error(
          `Requested amount (LKR ${data.amountLKR}) exceeds withdrawable balance (LKR ${available}).`
        );
      }
      const note = data.bankDetails?.trim()
        ? `Driver payout withdrawal to ${data.bankDetails.trim()}`
        : 'Driver net payout withdrawal';
      const adj = await adjustDriverWalletBalance(client, {
        driverId: drv.id,
        txType: 'payout_withdrawal',
        amountLkr: -data.amountLKR,
        paymentMethod: 'Bank Payout',
        note,
      });
      return {
        withdrawnLKR: data.amountLKR,
        walletBalanceLKR: adj.walletBalanceLkr,
        pendingSavingsDebtLKR: adj.pendingSavingsDebtLkr,
        netBalanceLKR: adj.walletBalanceLkr - adj.pendingSavingsDebtLkr,
      };
    });
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(400).json({
      error: formatRouteError(err, 'Failed to withdraw driver payout'),
    });
  }
});

driverRouter.get('/driving-time', async (req: AuthenticatedRequest, res) => {
  try {
    const dRes = await query<{
      id: string;
      is_online: boolean;
      driving_seconds_used: number;
      last_offline_at: Date | null;
      offline_cooldown_until: Date | null;
      driving_limit_reached_at: Date | null;
    }>(
      `SELECT id, is_online,
              COALESCE(driving_seconds_used, 0) AS driving_seconds_used,
              last_offline_at, offline_cooldown_until, driving_limit_reached_at
       FROM drivers
       WHERE user_id = $1
       LIMIT 1`,
      [req.user!.sub]
    );
    const drv = dRes.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }
    const activeTripRes = await query<{ started_at: Date | null }>(
      `SELECT started_at
       FROM bookings
       WHERE driver_id = $1
         AND status = 'On the Way'
         AND started_at IS NOT NULL
       ORDER BY started_at ASC
       LIMIT 1`,
      [drv.id]
    );
    const drivingTime = computeDrivingTimeSnapshot(drv, {
      activeTripStartedAt: activeTripRes.rows[0]?.started_at ?? null,
    });
    if (
      drivingTime.needsReset &&
      (Number(drv.driving_seconds_used ?? 0) > 0 || drv.offline_cooldown_until != null)
    ) {
      await query(
        `UPDATE drivers
         SET driving_seconds_used = 0,
             offline_cooldown_until = NULL,
             driving_limit_reached_at = NULL,
             updated_at = NOW()
         WHERE id = $1`,
        [drv.id]
      );
    }
    res.json({ drivingTime });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to load driving time',
    });
  }
});

function formatHourBucketLabel(hour24: number): string {
  if (hour24 === 0) return '12 AM';
  if (hour24 === 12) return '12 PM';
  return hour24 < 12 ? `${hour24} AM` : `${hour24 - 12} PM`;
}

driverRouter.get('/demand-heatmap', async (req: AuthenticatedRequest, res) => {
  try {
    const dRes = await query<{
      id: string;
      vehicle_type: string;
      operating_city: string;
      current_lat: number | null;
      current_lng: number | null;
    }>(
      `SELECT id, vehicle_type, COALESCE(operating_city, '') AS operating_city, current_lat, current_lng
       FROM drivers WHERE user_id = $1 LIMIT 1`,
      [req.user!.sub]
    );
    const drv = dRes.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }

    const reqLat = req.query.lat !== undefined ? Number(req.query.lat) : NaN;
    const reqLng = req.query.lng !== undefined ? Number(req.query.lng) : NaN;
    const centerLat =
      Number.isFinite(reqLat) && isValidGpsCoordinates(reqLat, reqLng)
        ? reqLat
        : (drv.current_lat != null ? Number(drv.current_lat) : null);
    const centerLng =
      Number.isFinite(reqLng) && isValidGpsCoordinates(reqLat, reqLng)
        ? reqLng
        : (drv.current_lng != null ? Number(drv.current_lng) : null);

    let resolvedCity = drv.operating_city;
    if (!resolvedCity && centerLat !== null && centerLng !== null) {
      const geo = await reverseGeocodeSriLanka(centerLat, centerLng).catch(() => null);
      if (geo?.city) resolvedCity = geo.city;
    }

    // Real open demand zones from actual unfulfilled / active searching bookings
    const openBookingsRes = await query<{
      id: string;
      service_type: string;
      pickup_address: string;
      pickup_lat: number;
      pickup_lng: number;
      created_at: Date;
    }>(
      `SELECT id, service_type, pickup_address, pickup_lat, pickup_lng, created_at
       FROM bookings
       WHERE driver_id IS NULL
         AND (
           status = 'Searching'
           OR (service_type = 'Food Delivery' AND status IN ('Preparing', 'Ready for Pickup'))
         )
         AND pickup_lat IS NOT NULL
         AND pickup_lng IS NOT NULL
         AND created_at >= NOW() - INTERVAL '3 hours'
       ORDER BY created_at DESC
       LIMIT 60`
    );

    // Cluster nearby open bookings into ~1.1km demand grid cells (real rows only)
    const clusters = new Map<
      string,
      {
        latSum: number;
        lngSum: number;
        count: number;
        address: string;
        services: Set<string>;
      }
    >();
    for (const row of openBookingsRes.rows) {
      const lat = Number(row.pickup_lat);
      const lng = Number(row.pickup_lng);
      if (!Number.isFinite(lat) || !Number.isFinite(lng)) continue;
      const cellKey = `${(Math.round(lat * 100) / 100).toFixed(2)},${(Math.round(lng * 100) / 100).toFixed(2)}`;
      const existing = clusters.get(cellKey);
      if (existing) {
        existing.latSum += lat;
        existing.lngSum += lng;
        existing.count += 1;
        existing.services.add(row.service_type);
      } else {
        clusters.set(cellKey, {
          latSum: lat,
          lngSum: lng,
          count: 1,
          address: row.pickup_address,
          services: new Set([row.service_type]),
        });
      }
    }

    const zones = Array.from(clusters.entries()).map(([key, c]) => {
      const estWaitMax = Math.max(2, Math.min(15, Math.round(14 / (c.count + 1))));
      const estWaitMin = Math.max(1, estWaitMax - 3);
      return {
        id: `zone-${key}`,
        area: c.address.split(',')[0].trim() || resolvedCity || 'Nearby Area',
        city: resolvedCity || 'Sri Lanka',
        lat: Number((c.latSum / c.count).toFixed(5)),
        lng: Number((c.lngSum / c.count).toFixed(5)),
        activeRequestsCount: c.count,
        waitRangeLabel: `${estWaitMin}-${estWaitMax} min`,
        intensity: Math.min(1, 0.35 + c.count * 0.2),
        services: Array.from(c.services),
      };
    });

    // Real 24-hour booking/earnings trends over the last 30 days (Asia/Colombo)
    const hourlyRes = await query<{
      hr: number;
      trips_count: string;
      avg_earn_lkr: string;
    }>(
      `SELECT
         EXTRACT(HOUR FROM COALESCE(completed_at, created_at) AT TIME ZONE 'Asia/Colombo')::int AS hr,
         COUNT(*)::text AS trips_count,
         COALESCE(AVG(GREATEST(rider_earnings_lkr, delivery_or_service_fee_lkr, 0)), 0)::int::text AS avg_earn_lkr
       FROM bookings
       WHERE status != 'Cancelled'
         AND created_at >= NOW() - INTERVAL '30 days'
       GROUP BY 1
       ORDER BY 1 ASC`
    );
    const byHour = new Map<number, { tripsCount: number; avgEarningsLKR: number }>();
    for (const r of hourlyRes.rows) {
      byHour.set(Number(r.hr), {
        tripsCount: Number(r.trips_count ?? 0),
        avgEarningsLKR: Number(r.avg_earn_lkr ?? 0),
      });
    }
    const maxTripsInHour = Math.max(
      1,
      ...Array.from(byHour.values()).map((v) => v.tripsCount)
    );
    const hourlyTrends = Array.from({ length: 24 }, (_, hour) => {
      const stat = byHour.get(hour) ?? { tripsCount: 0, avgEarningsLKR: 0 };
      return {
        hour,
        label: formatHourBucketLabel(hour),
        tripsCount: stat.tripsCount,
        avgEarningsLKR: stat.avgEarningsLKR,
        score: stat.tripsCount > 0 ? Number((stat.tripsCount / maxTripsInHour).toFixed(2)) : 0,
      };
    });

    res.json({
      city: resolvedCity || 'Colombo',
      activeRequestsTotal: openBookingsRes.rows.length,
      zones,
      hourlyTrends,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to load demand heatmap',
    });
  }
});

driverRouter.get('/opportunities', async (req: AuthenticatedRequest, res) => {
  try {
    const dRes = await query<{ id: string; operating_city: string }>(
      `SELECT id, COALESCE(operating_city, '') AS operating_city FROM drivers WHERE user_id = $1 LIMIT 1`,
      [req.user!.sub]
    );
    const drv = dRes.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }

    const savedOnly = req.query.savedOnly === 'true';
    const promotionsOnly = req.query.promotionsOnly === 'true';
    const dateFilter = typeof req.query.date === 'string' ? req.query.date.trim() : '';

    const [offersRes, savedRes, trendStatsRes] = await Promise.all([
      query<{
        id: string;
        title: string;
        business_name: string;
        category: string;
        city: string;
        discount_label: string;
        promo_code: string;
        description: string;
        valid_until: string;
        created_at: Date;
      }>(
        `SELECT id, title, business_name, category, city, discount_label, promo_code,
                description, valid_until, created_at
         FROM promotional_offers
         WHERE category = 'Ride Deals'
           AND (valid_until IS NULL OR valid_until >= TO_CHAR(NOW() AT TIME ZONE 'Asia/Colombo', 'YYYY-MM-DD'))
         ORDER BY created_at DESC
         LIMIT 20`
      ),
      query<{ opportunity_key: string }>(
        `SELECT opportunity_key FROM driver_saved_opportunities WHERE driver_id = $1`,
        [drv.id]
      ),
      query<{ hr: number; cnt: string }>(
        `SELECT EXTRACT(HOUR FROM created_at AT TIME ZONE 'Asia/Colombo')::int AS hr, COUNT(*)::text AS cnt
         FROM bookings
         WHERE status != 'Cancelled' AND created_at >= NOW() - INTERVAL '30 days'
         GROUP BY 1 ORDER BY COUNT(*) DESC LIMIT 1`
      ),
    ]);

    const savedKeys = new Set(savedRes.rows.map((r) => r.opportunity_key));
    const todayKey = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Colombo',
    }).format(new Date());

    const items: Array<{
      key: string;
      kind: 'promotion' | 'trend';
      title: string;
      subtitle: string;
      categoryLabel: string;
      badge: string;
      city: string;
      dateKey: string;
      saved: boolean;
    }> = [];

    for (const o of offersRes.rows) {
      const key = `promo:${o.id}`;
      items.push({
        key,
        kind: 'promotion',
        title: o.title,
        subtitle: o.description,
        categoryLabel: 'Promotions',
        badge: o.discount_label,
        city: o.city,
        dateKey: todayKey,
        saved: savedKeys.has(key),
      });
    }

    const peakHourRow = trendStatsRes.rows[0];
    if (peakHourRow && Number(peakHourRow.cnt) > 0) {
      const cityLabel = drv.operating_city || 'your area';
      const peakHr = Number(peakHourRow.hr);
      const trendKey = `trend:${cityLabel.toLowerCase()}:${todayKey}`;
      items.push({
        key: trendKey,
        kind: 'trend',
        title: `Earnings trends for trips & deliveries in ${cityLabel}`,
        subtitle: `Explore peak demand windows (strongest around ${formatHourBucketLabel(peakHr)}) to maximize trip earnings today.`,
        categoryLabel: 'Earnings',
        badge: `${Number(peakHourRow.cnt)} recent trips`,
        city: cityLabel,
        dateKey: todayKey,
        saved: savedKeys.has(trendKey),
      });
    }

    const filtered = items.filter((item) => {
      if (savedOnly && !item.saved) return false;
      if (promotionsOnly && item.kind !== 'promotion') return false;
      if (dateFilter && item.dateKey !== dateFilter) return false;
      return true;
    });

    res.json({
      city: drv.operating_city || 'Colombo',
      todayKey,
      opportunities: filtered,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to load opportunities',
    });
  }
});

driverRouter.post('/opportunities/:key/save', async (req: AuthenticatedRequest, res) => {
  try {
    const key = String(req.params.key).trim();
    if (!key) {
      res.status(400).json({ error: 'Opportunity key is required.' });
      return;
    }
    const dRes = await query<{ id: string }>(
      'SELECT id FROM drivers WHERE user_id = $1 LIMIT 1',
      [req.user!.sub]
    );
    const drv = dRes.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }
    const existing = await query<{ id: string }>(
      'SELECT id FROM driver_saved_opportunities WHERE driver_id = $1 AND opportunity_key = $2',
      [drv.id, key]
    );
    if (existing.rows[0]) {
      await query('DELETE FROM driver_saved_opportunities WHERE id = $1', [existing.rows[0].id]);
      res.json({ saved: false, key });
      return;
    }
    await query(
      'INSERT INTO driver_saved_opportunities (driver_id, opportunity_key) VALUES ($1, $2) ON CONFLICT DO NOTHING',
      [drv.id, key]
    );
    res.json({ saved: true, key });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to toggle saved opportunity',
    });
  }
});

const safetySettingsSchema = z.object({
  audioRecordingEnabled: z.boolean(),
  emergencyContactPhone: z.string().max(32).optional(),
});

driverRouter.patch('/safety-settings', async (req: AuthenticatedRequest, res) => {
  try {
    const data = safetySettingsSchema.parse(req.body);
    const upd = await query<{
      safety_audio_recording_enabled: boolean;
      emergency_contact_phone: string;
    }>(
      `UPDATE drivers
       SET safety_audio_recording_enabled = $2,
           emergency_contact_phone = COALESCE($3, emergency_contact_phone),
           updated_at = NOW()
       WHERE user_id = $1
       RETURNING safety_audio_recording_enabled, emergency_contact_phone`,
      [
        req.user!.sub,
        data.audioRecordingEnabled,
        data.emergencyContactPhone?.trim() ?? null,
      ]
    );
    const row = upd.rows[0];
    if (!row) {
      res.status(404).json({ error: 'Driver profile not found.' });
      return;
    }
    res.json({
      audioRecordingEnabled: Boolean(row.safety_audio_recording_enabled),
      emergencyContactPhone: row.emergency_contact_phone ?? '',
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update safety settings',
    });
  }
});

driverRouter.post('/rides/:id/complete', async (req: AuthenticatedRequest, res) => {
  try {
    const body = (req.body ?? {}) as {
      paymentMethod?: string;
      deliveryOtp?: string;
      recipientVerifiedName?: string;
    };
    const booking = await completeRideTrip({
      bookingId: String(req.params.id),
      driverUserId: req.user!.sub,
      paymentMethod: body.paymentMethod,
      deliveryOtp: body.deliveryOtp,
      recipientVerifiedName: body.recipientVerifiedName,
    });
    res.json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to complete trip',
    });
  }
});
