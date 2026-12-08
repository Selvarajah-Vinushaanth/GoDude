import crypto from 'node:crypto';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import {
  isVehicleCategoryCompatible,
  normalizeVehicleCategory,
} from '../config/vehicles.js';
import { PoolClient, query, withTransaction } from '../db/pool.js';
import {
  assertValidGpsCoordinates,
  calculateHaversineKm,
  computeRoute,
  findNearbyDrivers,
  removeDriverFromGeoIndex,
  updateDriverGeoLocation,
  validateGpsBreadcrumb,
} from './geo.service.js';
import {
  assertPromoOfferEligible,
  calculateFlexibleRideFare,
  calculatePointToPointFare,
  calculateReturnTripFare,
  PromoOfferRow,
  VehicleTierRow,
} from './pricing.service.js';
import { BookingApiRecord, getBookingByIdForApi } from './bookings.service.js';
import { notifyRestaurantOwner, notifyUser } from './notification.service.js';
import {
  captureBookingPayment,
  recordBookingAuthorization,
  resolveInitialPaymentState,
  settleCancelledOrFailedPayment,
} from './payment_lifecycle.service.js';
import {
  completeParcelDelivery,
  confirmParcelPickup,
  getParcelConfig,
  recordParcelHistory,
} from './parcel.service.js';
import {
  recalculateDriverAvailability,
  recalculateManyDriversAvailability,
  syncDriverPoolSnapshot,
} from './availability.service.js';
import { recordCompletedTripDrivingSeconds } from './driving_time.service.js';

async function getRideRatesConfig(client?: PoolClient): Promise<{
  platformCommissionPct: number;
  savingsPct: number;
}> {
  const runner = client
    ? (sql: string) =>
      client.query<{ platform_commission_pct?: string | number; savings_pct?: string | number }>(
        sql
      )
    : (sql: string) =>
      query<{ platform_commission_pct?: string | number; savings_pct?: string | number }>(sql);
  const res = await runner(
    `SELECT platform_commission_pct, savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
  );
  const row = res.rows[0];
  return {
    platformCommissionPct: Math.max(
      0,
      Math.min(45, Number(row?.platform_commission_pct ?? 15))
    ),
    savingsPct: Math.max(0, Math.min(50, Number(row?.savings_pct ?? 10))),
  };
}

function isDispatchableBookingStatus(serviceType: string, status: string): boolean {
  if (serviceType === 'Food Delivery') {
    return status === 'Preparing' || status === 'Ready for Pickup';
  }
  return status === 'Searching';
}

export class VehicleMismatchError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'VehicleMismatchError';
  }
}

export class DriverUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'DriverUnavailableError';
  }
}

let ioInstance: SocketIOServer | null = null;
let sweepTimer: ReturnType<typeof setInterval> | null = null;

export function registerSocketIo(io: SocketIOServer): void {
  ioInstance = io;
}

export function getSocketIo(): SocketIOServer | null {
  return ioInstance;
}

export function startDispatchSweepWorker(): void {
  if (sweepTimer) return;
  sweepTimer = setInterval(() => {
    void expireTimedOutDispatchOffers().catch((err) => {
      console.error('[DispatchSweep] Error sweeping expired offers:', err);
    });
    void expireUnacceptedRestaurantOrders().catch((err) => {
      console.error('[DispatchSweep] Error sweeping unaccepted food orders:', err);
    });
    void dispatchScheduledReturnTrips().catch((err) => {
      console.error('[DispatchSweep] Error dispatching scheduled return trips:', err);
    });
  }, env.dispatchSweepIntervalMs);
  sweepTimer.unref?.();
}

export function stopDispatchSweepWorker(): void {
  if (sweepTimer) {
    clearInterval(sweepTimer);
    sweepTimer = null;
  }
}

export function generateBookingRef(prefix: 'RID' | 'PAR' | 'FLX' | 'ORD'): string {
  const num = crypto.randomInt(100000, 999999);
  return `${prefix}-GD-${num}`;
}

export async function releaseDriversToPool(
  driverIds: string[],
  client?: PoolClient
): Promise<void> {
  await recalculateManyDriversAvailability(driverIds, client);
}

export async function dispatchNextDriverForBooking(
  bookingId: string,
  options?: {
    maxLocationAgeSeconds?: number;
    offerTimeoutSeconds?: number;
    excludePreviousRejections?: boolean;
  }
): Promise<{
  dispatched: boolean;
  driverId: string | null;
  matchedRadiusKm: number;
  noDriverReason: string | null;
}> {
  const bRes = await query<{
    id: string;
    customer_id: string;
    service_type: string;
    booking_mode: string;
    trip_type?: string | null;
    return_mode?: string | null;
    current_leg?: string | null;
    wait_minutes?: number | null;
    wait_fee_lkr?: number | null;
    vehicle_type: string | null;
    pickup_address: string;
    pickup_lat: number | null;
    pickup_lng: number | null;
    destination_address: string;
    dest_lat: number | null;
    dest_lng: number | null;
    return_pickup_address?: string | null;
    return_pickup_lat?: number | null;
    return_pickup_lng?: number | null;
    return_destination_address?: string | null;
    return_dest_lat?: number | null;
    return_dest_lng?: number | null;
    return_scheduled_at?: Date | string | null;
    outbound_distance_km?: string | number | null;
    return_distance_km?: string | number | null;
    outbound_fare_lkr?: number | null;
    return_fare_lkr?: number | null;
    estimated_distance_km: string;
    total_paid_lkr: number;
    parcel_note: string | null;
    restaurant_id: string | null;
    driver_id: string | null;
    status: string;
  }>('SELECT * FROM bookings WHERE id = $1 LIMIT 1', [bookingId]);

  const b = bRes.rows[0];
  if (
    !b ||
    b.driver_id ||
    !isDispatchableBookingStatus(b.service_type, b.status) ||
    b.pickup_lat === null ||
    b.pickup_lng === null
  ) {
    return {
      dispatched: false,
      driverId: null,
      matchedRadiusKm: 0,
      noDriverReason: null,
    };
  }

  // Do not expand or send another reservation while an unexpired offer is already pending on this booking
  const activeOfferRes = await query<{ driver_id: string }>(
    `SELECT driver_id FROM ride_dispatches
     WHERE booking_id = $1
       AND status = 'offered'
       AND (expires_at IS NULL OR expires_at > NOW())
     LIMIT 1`,
    [b.id]
  );
  if (activeOfferRes.rows[0]) {
    return {
      dispatched: true,
      driverId: activeOfferRes.rows[0].driver_id,
      matchedRadiusKm: 0,
      noDriverReason: null,
    };
  }

  const isReturnLegDispatch =
    b.trip_type === 'return' && b.current_leg === 'return';
  const pickupLat = Number(
    isReturnLegDispatch && b.return_pickup_lat !== null && b.return_pickup_lat !== undefined
      ? b.return_pickup_lat
      : b.pickup_lat
  );
  const pickupLng = Number(
    isReturnLegDispatch && b.return_pickup_lng !== null && b.return_pickup_lng !== undefined
      ? b.return_pickup_lng
      : b.pickup_lng
  );
  const vehicleCategory = b.vehicle_type
    ? normalizeVehicleCategory(b.vehicle_type)
    : undefined;
  const maxAgeSec = Math.max(
    1,
    options?.maxLocationAgeSeconds ?? env.driverLocationMaxAgeSeconds
  );
  const timeoutSec = Math.max(
    5,
    options?.offerTimeoutSeconds ?? env.driverOfferTimeoutSeconds
  );

  const radii = env.dispatchRadiiKm.filter((r) => r <= env.dispatchMaxRadiusKm);
  if (radii.length === 0 || radii[radii.length - 1] < env.dispatchMaxRadiusKm) {
    radii.push(env.dispatchMaxRadiusKm);
  }

  for (const radiusKm of radii) {
    const candidates = await findNearbyDrivers({
      lat: pickupLat,
      lng: pickupLng,
      radiusKm,
      vehicleType: vehicleCategory,
      serviceType: b.service_type,
      limit: 12,
      excludeBookingId: options?.excludePreviousRejections === false ? undefined : b.id,
      maxLocationAgeSeconds: maxAgeSec,
    });

    if (candidates.length === 0) {
      continue;
    }

    for (const candidate of candidates) {
      const reservation = await withTransaction(async (client) => {
        const bCheck = await client.query<{
          status: string;
          service_type: string;
          driver_id: string | null;
        }>(
          `SELECT status, service_type, driver_id FROM bookings WHERE id = $1 FOR UPDATE`,
          [b.id]
        );
        if (
          !bCheck.rows[0] ||
          bCheck.rows[0].driver_id ||
          !isDispatchableBookingStatus(
            bCheck.rows[0].service_type,
            bCheck.rows[0].status
          )
        ) {
          return { stop: true as const, reserved: false as const };
        }

        // Atomically reserve this driver ONLY if still ONLINE, AVAILABLE, fresh GPS, matching vehicle, no active trip/offer across ANY service
        const lockRes = await client.query<{ id: string; user_id: string }>(
          `UPDATE drivers
           SET driver_state = 'RESERVED',
               is_available = FALSE,
               active_service_type = $3,
               last_state_changed_at = CASE WHEN driver_state IS DISTINCT FROM 'RESERVED' THEN NOW() ELSE last_state_changed_at END,
               updated_at = NOW()
           WHERE id = $1
             AND is_online = TRUE
             AND is_available = TRUE
             AND driver_state = 'AVAILABLE'
             AND active_booking_id IS NULL
             AND is_verified = TRUE
             AND vehicle_approved = TRUE
             AND (
               ($3 = 'Food Delivery' AND COALESCE(accepts_deliveries, TRUE) = TRUE)
               OR ($3 = 'Parcel Delivery' AND COALESCE(accepts_parcels, TRUE) = TRUE)
               OR ($3 IN ('Ride Booking', 'Flexible Ride') AND COALESCE(accepts_rides, TRUE) = TRUE)
               OR ($3 NOT IN ('Food Delivery', 'Parcel Delivery', 'Ride Booking', 'Flexible Ride'))
             )
             ${vehicleCategory ? 'AND vehicle_type = $4' : ''}
             AND last_location_at IS NOT NULL
             AND last_location_at >= NOW() - ($2 || ' seconds')::interval
             AND NOT EXISTS (
               SELECT 1 FROM bookings b2
               WHERE b2.driver_id = drivers.id
                 AND b2.status IN ('Rider Assigned', 'Arrived', 'On the Way')
             )
             AND NOT EXISTS (
               SELECT 1 FROM ride_dispatches rd2
               WHERE rd2.driver_id = drivers.id
                 AND rd2.status = 'offered'
                 AND rd2.reserved_until IS NOT NULL
                 AND (rd2.expires_at IS NULL OR rd2.expires_at > NOW())
             )
           RETURNING id, user_id`,
          vehicleCategory
            ? [candidate.driverId, String(maxAgeSec), bCheck.rows[0].service_type, vehicleCategory]
            : [candidate.driverId, String(maxAgeSec), bCheck.rows[0].service_type]
        ).catch(() => ({ rows: [], rowCount: 0 }));

        if ((lockRes.rowCount ?? 0) === 0) {
          return { stop: false as const, reserved: false as const };
        }

        const ins = await client.query<{ expires_at: Date }>(
          `INSERT INTO ride_dispatches (
             booking_id, driver_id, distance_to_pickup_km, status, expires_at, reserved_until
           )
           VALUES (
             $1, $2, $3, 'offered',
             NOW() + ($4 || ' seconds')::interval,
             NOW() + ($4 || ' seconds')::interval
           )
           ON CONFLICT DO NOTHING
           RETURNING expires_at`,
          [b.id, candidate.driverId, candidate.distanceKm, String(timeoutSec)]
        );

        if ((ins.rowCount ?? 0) === 0) {
          await recalculateDriverAvailability(candidate.driverId, client);
          return { stop: false as const, reserved: false as const };
        }

        await client.query(
          `UPDATE bookings
           SET search_radius_km = $2, no_driver_reason = NULL, updated_at = NOW()
           WHERE id = $1`,
          [b.id, radiusKm]
        );

        return {
          stop: true as const,
          reserved: true as const,
          expiresAt: ins.rows[0].expires_at,
          driverUserId: lockRes.rows[0].user_id,
        };
      });

      if (reservation.reserved) {
        await syncDriverPoolSnapshot(candidate.driverId).catch(() => { });

        ioInstance?.to(`driver:${candidate.driverId}`).emit('driver:ride:offer', {
          bookingId: b.id,
          serviceType: b.service_type,
          bookingMode: b.booking_mode,
          tripType: b.trip_type === 'return' ? 'return' : 'one_way',
          returnMode: b.return_mode === 'scheduled_return' ? 'scheduled_return' : 'wait_and_return',
          currentLeg: b.current_leg ?? 'outbound',
          waitMinutes: Number(b.wait_minutes ?? 0),
          waitFeeLKR: Number(b.wait_fee_lkr ?? 0),
          vehicleType: b.vehicle_type,
          pickupAddress: b.pickup_address,
          pickupLat,
          pickupLng,
          destinationAddress: b.destination_address,
          destLat: b.dest_lat ? Number(b.dest_lat) : null,
          destLng: b.dest_lng ? Number(b.dest_lng) : null,
          returnPickupAddress: b.return_pickup_address ?? null,
          returnPickupLat:
            b.return_pickup_lat !== null && b.return_pickup_lat !== undefined
              ? Number(b.return_pickup_lat)
              : null,
          returnPickupLng:
            b.return_pickup_lng !== null && b.return_pickup_lng !== undefined
              ? Number(b.return_pickup_lng)
              : null,
          returnDestinationAddress: b.return_destination_address ?? null,
          returnDestLat:
            b.return_dest_lat !== null && b.return_dest_lat !== undefined
              ? Number(b.return_dest_lat)
              : null,
          returnDestLng:
            b.return_dest_lng !== null && b.return_dest_lng !== undefined
              ? Number(b.return_dest_lng)
              : null,
          returnScheduledAt: b.return_scheduled_at
            ? new Date(b.return_scheduled_at).toISOString()
            : null,
          outboundDistanceKm: Number(b.outbound_distance_km ?? b.estimated_distance_km),
          returnDistanceKm: Number(b.return_distance_km ?? 0),
          outboundFareLKR: Number(b.outbound_fare_lkr ?? b.total_paid_lkr),
          returnFareLKR: Number(b.return_fare_lkr ?? 0),
          distanceKm: Number(b.estimated_distance_km),
          estimatedFareLKR: b.total_paid_lkr,
          distanceToPickupKm: candidate.distanceKm,
          etaMins: candidate.etaMins,
          parcelNote: b.parcel_note,
          matchedRadiusKm: radiusKm,
          timeoutSeconds: timeoutSec,
          expiresAt: reservation.expiresAt.toISOString(),
        });

        ioInstance?.to(`booking:${b.id}`).emit('booking:driver:requested', {
          bookingId: b.id,
          matchedRadiusKm: radiusKm,
          etaMins: candidate.etaMins,
          distanceToPickupKm: candidate.distanceKm,
          expiresAt: reservation.expiresAt.toISOString(),
        });
        ioInstance?.to(`user:${b.customer_id}`).emit('booking:driver:requested', {
          bookingId: b.id,
          matchedRadiusKm: radiusKm,
          etaMins: candidate.etaMins,
          distanceToPickupKm: candidate.distanceKm,
          expiresAt: reservation.expiresAt.toISOString(),
        });

        return {
          dispatched: true,
          driverId: candidate.driverId,
          matchedRadiusKm: radiusKm,
          noDriverReason: null,
        };
      }

      if (reservation.stop) {
        return {
          dispatched: false,
          driverId: null,
          matchedRadiusKm: radiusKm,
          noDriverReason: null,
        };
      }
    }
  }

  const maxRadiusKm = radii[radii.length - 1];
  const diagRes = await query<{
    online_total: string;
    matching_vehicle: string;
    matching_service: string;
    fresh_gps_service: string;
  }>(
    `SELECT
       COUNT(*) FILTER (WHERE is_online = TRUE AND is_verified = TRUE AND vehicle_approved = TRUE)::text AS online_total,
       COUNT(*) FILTER (WHERE is_online = TRUE AND is_verified = TRUE AND vehicle_approved = TRUE AND ($1::text IS NULL OR vehicle_type = $1))::text AS matching_vehicle,
       COUNT(*) FILTER (
         WHERE is_online = TRUE AND is_verified = TRUE AND vehicle_approved = TRUE
           AND ($1::text IS NULL OR vehicle_type = $1)
           AND (
             ($2 = 'Food Delivery' AND COALESCE(accepts_deliveries, TRUE) = TRUE)
             OR ($2 = 'Parcel Delivery' AND COALESCE(accepts_parcels, TRUE) = TRUE)
             OR ($2 IN ('Ride Booking', 'Flexible Ride') AND COALESCE(accepts_rides, TRUE) = TRUE)
             OR ($2 NOT IN ('Food Delivery', 'Parcel Delivery', 'Ride Booking', 'Flexible Ride'))
           )
       )::text AS matching_service,
       COUNT(*) FILTER (
         WHERE is_online = TRUE AND is_verified = TRUE AND vehicle_approved = TRUE
           AND is_available = TRUE AND driver_state = 'AVAILABLE'
           AND ($1::text IS NULL OR vehicle_type = $1)
           AND (
             ($2 = 'Food Delivery' AND COALESCE(accepts_deliveries, TRUE) = TRUE)
             OR ($2 = 'Parcel Delivery' AND COALESCE(accepts_parcels, TRUE) = TRUE)
             OR ($2 IN ('Ride Booking', 'Flexible Ride') AND COALESCE(accepts_rides, TRUE) = TRUE)
             OR ($2 NOT IN ('Food Delivery', 'Parcel Delivery', 'Ride Booking', 'Flexible Ride'))
           )
           AND last_location_at IS NOT NULL
           AND last_location_at >= NOW() - ($3 || ' seconds')::interval
       )::text AS fresh_gps_service
     FROM drivers`,
    [vehicleCategory ?? null, b.service_type, String(maxAgeSec)]
  ).catch(() => ({ rows: [] }));

  const diag = diagRes.rows[0];
  const onlineTotal = Number(diag?.online_total ?? 0);
  const matchingVehicle = Number(diag?.matching_vehicle ?? 0);
  const matchingService = Number(diag?.matching_service ?? 0);
  const freshGpsService = Number(diag?.fresh_gps_service ?? 0);

  let noDriverReason = `No eligible online ${vehicleCategory ?? 'delivery'} drivers with active GPS available within ${maxRadiusKm} km.`;
  if (onlineTotal === 0) {
    noDriverReason = `No verified ${vehicleCategory ?? 'delivery'} drivers are currently online within ${maxRadiusKm} km.`;
  } else if (matchingVehicle === 0) {
    noDriverReason = `No verified ${vehicleCategory ?? 'delivery'} drivers are online for your selected vehicle type within ${maxRadiusKm} km.`;
  } else if (matchingService === 0) {
    noDriverReason = `Online ${vehicleCategory ?? 'delivery'} drivers currently have ${b.service_type} requests toggled off.`;
  } else if (freshGpsService === 0) {
    noDriverReason = `Online ${vehicleCategory ?? 'delivery'} drivers are busy or refreshing GPS signal.`;
  }
  await query(
    `UPDATE bookings
     SET search_radius_km = $2, no_driver_reason = $3, updated_at = NOW()
     WHERE id = $1`,
    [b.id, maxRadiusKm, noDriverReason]
  );

  ioInstance?.to(`booking:${b.id}`).emit('driver:unavailable', {
    bookingId: b.id,
    maxRadiusKm,
    reason: noDriverReason,
  });
  ioInstance?.to(`user:${b.customer_id}`).emit('driver:unavailable', {
    bookingId: b.id,
    maxRadiusKm,
    reason: noDriverReason,
  });

  return {
    dispatched: false,
    driverId: null,
    matchedRadiusKm: maxRadiusKm,
    noDriverReason,
  };
}

export async function createRideBooking(params: {
  customerId: string;
  bookingMode: 'p2p' | 'flexible';
  isParcel: boolean;
  tripType?: 'one_way' | 'return';
  returnMode?: 'wait_and_return' | 'scheduled_return';
  waitMinutes?: number;
  vehicleType: string;
  pickupAddress: string;
  pickupLat: number;
  pickupLng: number;
  destinationAddress?: string;
  destLat?: number;
  destLng?: number;
  returnPickupAddress?: string;
  returnPickupLat?: number;
  returnPickupLng?: number;
  returnDestinationAddress?: string;
  returnDestLat?: number;
  returnDestLng?: number;
  returnScheduledAt?: string;
  parcelNote?: string;
  paymentMethod: string;
  promoCode?: string;
  idempotencyKey?: string;
}): Promise<{
  booking: BookingApiRecord;
  dispatchedDriversCount: number;
  matchedRadiusKm: number;
  noDriverReason: string | null;
  deduplicated?: boolean;
}> {
  const canonicalVehicleType = normalizeVehicleCategory(params.vehicleType);
  assertValidGpsCoordinates(params.pickupLat, params.pickupLng, 'pickup');
  if (params.bookingMode === 'p2p') {
    if (params.destLat === undefined || params.destLng === undefined) {
      throw new Error('Destination coordinates are required for Point-to-Point bookings.');
    }
    assertValidGpsCoordinates(params.destLat, params.destLng, 'destination');
  }

  const cleanIdempotency = params.idempotencyKey?.trim() || null;
  if (cleanIdempotency) {
    const existingRes = await query<{
      id: string;
      search_radius_km: number;
      no_driver_reason: string | null;
    }>(
      `SELECT id, search_radius_km, no_driver_reason
       FROM bookings
       WHERE customer_id = $1 AND idempotency_key = $2
       LIMIT 1`,
      [params.customerId, cleanIdempotency]
    );
    if (existingRes.rows[0]) {
      const existingBooking = (await getBookingByIdForApi(existingRes.rows[0].id))!;
      return {
        booking: existingBooking,
        dispatchedDriversCount: existingBooking.driverId ? 1 : 0,
        matchedRadiusKm: Number(existingRes.rows[0].search_radius_km ?? env.dispatchRadiiKm[0]),
        noDriverReason: existingRes.rows[0].no_driver_reason ?? null,
        deduplicated: true,
      };
    }
  }

  const vehicleRes = await query<VehicleTierRow>(
    'SELECT * FROM vehicle_types WHERE id = $1',
    [canonicalVehicleType]
  );
  const vehicle = vehicleRes.rows[0];
  if (!vehicle) {
    throw new Error(`Unsupported vehicle type: ${canonicalVehicleType}`);
  }

  let promoOffer: PromoOfferRow | null = null;
  if (params.promoCode?.trim()) {
    const promoRes = await query<PromoOfferRow>(
      `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until,
              approval_status, max_redemptions, redemption_count, radius_km, lat, lng
       FROM promotional_offers
       WHERE UPPER(promo_code) = UPPER($1)`,
      [params.promoCode.trim()]
    );
    const rawPromo = promoRes.rows[0] ?? null;
    if (!rawPromo) {
      throw new Error(`Promo code "${params.promoCode.trim()}" is invalid.`);
    }
    assertPromoOfferEligible(rawPromo, {
      lat: params.pickupLat,
      lng: params.pickupLng,
    });
    promoOffer = rawPromo;
  }

  const isReturnTrip =
    params.bookingMode === 'p2p' &&
    !params.isParcel &&
    params.tripType === 'return';
  const resolvedReturnMode: 'wait_and_return' | 'scheduled_return' =
    isReturnTrip && params.returnMode === 'scheduled_return'
      ? 'scheduled_return'
      : 'wait_and_return';
  const resolvedWaitMinutes =
    isReturnTrip && resolvedReturnMode === 'wait_and_return'
      ? Math.max(0, Math.min(240, Math.round(params.waitMinutes ?? 0)))
      : 0;

  const rideRates = params.isParcel ? null : await getRideRatesConfig();
  const parcelSavRes = params.isParcel
    ? await query<{ savings_pct?: string | number }>(
      `SELECT savings_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
    )
    : null;
  const configuredSavingsPct = params.isParcel
    ? Math.max(0, Math.min(100, Number(parcelSavRes?.rows[0]?.savings_pct ?? 10)))
    : rideRates!.savingsPct;

  let routeDistanceKm = 0;
  let outboundDistanceKm = 0;
  let returnDistanceKm = 0;
  let routeEtaMins = vehicle.eta_mins;
  let polyline: Array<{ lat: number; lng: number }> = [
    { lat: params.pickupLat, lng: params.pickupLng },
  ];
  let returnPolyline: Array<{ lat: number; lng: number }> = [];

  let subtotalLKR = vehicle.base_fare_lkr;
  let outboundFareLKR = vehicle.base_fare_lkr;
  let returnFareLKR = 0;
  let waitFeeLKR = 0;
  let serviceFeeLKR = 0;
  let discountLKR = 0;
  let totalPaidLKR = vehicle.base_fare_lkr;
  let savingsEarnedLKR = Math.round(
    vehicle.base_fare_lkr * (configuredSavingsPct / 100)
  );

  let resolvedReturnPickupAddress: string | null = null;
  let resolvedReturnPickupLat: number | null = null;
  let resolvedReturnPickupLng: number | null = null;
  let resolvedReturnDestinationAddress: string | null = null;
  let resolvedReturnDestLat: number | null = null;
  let resolvedReturnDestLng: number | null = null;
  let resolvedReturnScheduledAt: Date | null = null;

  if (params.bookingMode === 'p2p') {
    const route = await computeRoute(
      params.pickupLat,
      params.pickupLng,
      params.destLat!,
      params.destLng!
    );
    outboundDistanceKm = route.distanceKm;
    routeDistanceKm = route.distanceKm;
    routeEtaMins = route.estimatedMinutes;
    polyline = route.polyline;

    if (isReturnTrip) {
      resolvedReturnPickupAddress =
        params.returnPickupAddress?.trim() ||
        params.destinationAddress ||
        'Selected Pin';
      resolvedReturnPickupLat = params.returnPickupLat ?? params.destLat!;
      resolvedReturnPickupLng = params.returnPickupLng ?? params.destLng!;
      resolvedReturnDestinationAddress =
        params.returnDestinationAddress?.trim() || params.pickupAddress;
      resolvedReturnDestLat = params.returnDestLat ?? params.pickupLat;
      resolvedReturnDestLng = params.returnDestLng ?? params.pickupLng;

      assertValidGpsCoordinates(
        resolvedReturnPickupLat,
        resolvedReturnPickupLng,
        'return pickup'
      );
      assertValidGpsCoordinates(
        resolvedReturnDestLat,
        resolvedReturnDestLng,
        'return destination'
      );

      if (params.returnScheduledAt?.trim()) {
        const parsedDt = new Date(params.returnScheduledAt.trim());
        if (!Number.isNaN(parsedDt.getTime())) {
          resolvedReturnScheduledAt = parsedDt;
        }
      }

      const returnRoute = await computeRoute(
        resolvedReturnPickupLat,
        resolvedReturnPickupLng,
        resolvedReturnDestLat,
        resolvedReturnDestLng
      );
      returnDistanceKm = returnRoute.distanceKm;
      routeDistanceKm = Number(
        (outboundDistanceKm + returnDistanceKm).toFixed(2)
      );
      routeEtaMins = route.estimatedMinutes + returnRoute.estimatedMinutes;
      returnPolyline = returnRoute.polyline;

      const returnFare = calculateReturnTripFare(
        vehicle,
        outboundDistanceKm,
        returnDistanceKm,
        promoOffer,
        resolvedWaitMinutes,
        configuredSavingsPct
      );
      outboundFareLKR = returnFare.outboundFareLKR;
      returnFareLKR = returnFare.returnFareLKR;
      waitFeeLKR = returnFare.waitFeeLKR;
      subtotalLKR = returnFare.subtotalLKR;
      serviceFeeLKR = 0;
      discountLKR = returnFare.discountLKR;
      totalPaidLKR = returnFare.totalFareLKR;
      savingsEarnedLKR = returnFare.savingsAllocationLKR;
    } else {
      const fare = calculatePointToPointFare(
        vehicle,
        routeDistanceKm,
        params.isParcel,
        promoOffer,
        configuredSavingsPct
      );
      outboundFareLKR = fare.subtotalLKR;
      subtotalLKR = fare.subtotalLKR;
      serviceFeeLKR = fare.parcelHandlingFeeLKR;
      discountLKR = fare.discountLKR;
      totalPaidLKR = fare.totalFareLKR;
      savingsEarnedLKR = fare.savingsAllocationLKR;
    }
  }

  const serviceType =
    params.bookingMode === 'flexible'
      ? 'Flexible Ride'
      : params.isParcel
        ? 'Parcel Delivery'
        : 'Ride Booking';

  const prefix =
    params.bookingMode === 'flexible' ? 'FLX' : params.isParcel ? 'PAR' : 'RID';
  const bookingId = generateBookingRef(prefix);

  const title =
    params.bookingMode === 'flexible'
      ? `Flexible Ride · ${vehicle.name}`
      : params.isParcel
        ? `Courier · ${vehicle.name}`
        : isReturnTrip
          ? `Return Ride · ${vehicle.name}`
          : `Ride · ${vehicle.name}`;

  const destLabel =
    params.bookingMode === 'flexible'
      ? 'Flexible Open Destination'
      : params.destinationAddress || 'Selected Pin';

  const subtitle =
    params.bookingMode === 'flexible'
      ? `${params.pickupAddress.split(',')[0]} · Metered Open Trip`
      : isReturnTrip
        ? `${params.pickupAddress.split(',')[0]} ⇄ ${destLabel.split(',')[0]}`
        : `${params.pickupAddress.split(',')[0]} → ${destLabel.split(',')[0]}`;

  const itemsSummary: string[] =
    params.bookingMode === 'flexible'
      ? ['Mode: Flexible GPS-Metered Ride (Open Destination)']
      : isReturnTrip
        ? [
          `Trip Type: Return Trip (${routeDistanceKm} km total, ~${routeEtaMins} mins)`,
          `Outbound: ${params.pickupAddress} → ${destLabel} (${outboundDistanceKm} km · LKR ${outboundFareLKR})`,
          `Return: ${resolvedReturnPickupAddress} → ${resolvedReturnDestinationAddress} (${returnDistanceKm} km · LKR ${returnFareLKR})`,
          resolvedReturnScheduledAt
            ? `Return Schedule: ${resolvedReturnScheduledAt.toISOString()}`
            : null,
        ].filter((x): x is string => Boolean(x))
        : [
          `Mode: Point-to-Point (${routeDistanceKm} km, ~${routeEtaMins} mins)`,
          ifNote(params.isParcel, params.parcelNote),
        ].filter((x): x is string => Boolean(x));

  const initialRadiusKm = env.dispatchRadiiKm[0] ?? 2;

  await withTransaction(async (client) => {
    const commissionPct = params.isParcel
      ? Math.max(
        0,
        Math.min(
          45,
          Number(
            (
              await client.query<{ platform_commission_pct: string | number }>(
                `SELECT platform_commission_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
              )
            ).rows[0]?.platform_commission_pct ?? 15
          )
        )
      )
      : (await getRideRatesConfig(client)).platformCommissionPct;
    const platformCommissionLKR =
      totalPaidLKR > 0 ? Math.round((totalPaidLKR * commissionPct) / 100) : 0;
    // Ride Booking & Flexible Ride deduct both platform commission % and customer savings % from gross fare
    // (e.g. 10% commission + 10% savings = 20% total -> driver nets 80%). Parcel Delivery stays commission-only.
    const riderEarningsLKR = !params.isParcel
      ? Math.max(0, totalPaidLKR - platformCommissionLKR - savingsEarnedLKR)
      : Math.max(0, totalPaidLKR - platformCommissionLKR);

    const initialPayment = resolveInitialPaymentState({
      paymentMethod: params.paymentMethod,
      bookingMode: params.bookingMode,
      isDelivery: Boolean(params.isParcel),
    });

    await client.query(
      `INSERT INTO bookings (
        id, customer_id, service_type, booking_mode, trip_type,
        return_mode, current_leg, wait_minutes, wait_fee_lkr,
        title, subtitle, status, progress_step,
        payment_method, payment_status, pickup_address, pickup_lat, pickup_lng,
        destination_address, dest_lat, dest_lng,
        return_pickup_address, return_pickup_lat, return_pickup_lng,
        return_destination_address, return_dest_lat, return_dest_lng,
        return_scheduled_at, outbound_distance_km, return_distance_km,
        outbound_fare_lkr, return_fare_lkr, return_route_polyline,
        vehicle_type, parcel_note, route_polyline,
        subtotal_lkr, delivery_or_service_fee_lkr, discount_lkr, total_paid_lkr,
        savings_earned_lkr, rider_earnings_lkr, platform_commission_lkr,
        eta_mins, estimated_distance_km, items_summary,
        idempotency_key, search_radius_km
      ) VALUES (
        $1, $2, $3, $4, $5,
        $6, $7, $8, $9,
        $10, $11, 'Searching', 1,
        $12, $13, $14, $15, $16,
        $17, $18, $19,
        $20, $21, $22,
        $23, $24, $25,
        $26, $27, $28,
        $29, $30, $31::jsonb,
        $32, $33, $34::jsonb,
        $35, $36, $37, $38,
        $39, $40, $41,
        $42, $43, $44::jsonb,
        $45, $46
      )`,
      [
        bookingId,
        params.customerId,
        serviceType,
        params.bookingMode,
        isReturnTrip ? 'return' : 'one_way',
        isReturnTrip ? resolvedReturnMode : 'wait_and_return',
        'outbound',
        resolvedWaitMinutes,
        waitFeeLKR,
        title,
        subtitle,
        params.paymentMethod,
        initialPayment.bookingPaymentStatus,
        params.pickupAddress,
        params.pickupLat,
        params.pickupLng,
        destLabel,
        params.destLat ?? null,
        params.destLng ?? null,
        resolvedReturnPickupAddress,
        resolvedReturnPickupLat,
        resolvedReturnPickupLng,
        resolvedReturnDestinationAddress,
        resolvedReturnDestLat,
        resolvedReturnDestLng,
        resolvedReturnScheduledAt,
        outboundDistanceKm,
        returnDistanceKm,
        outboundFareLKR,
        returnFareLKR,
        JSON.stringify(returnPolyline),
        canonicalVehicleType,
        params.parcelNote?.trim() || null,
        JSON.stringify(polyline),
        subtotalLKR,
        serviceFeeLKR,
        discountLKR,
        totalPaidLKR,
        savingsEarnedLKR,
        riderEarningsLKR,
        platformCommissionLKR,
        routeEtaMins,
        routeDistanceKm,
        JSON.stringify(itemsSummary),
        cleanIdempotency,
        initialRadiusKm,
      ]
    );

    if (promoOffer && discountLKR > 0) {
      const claimed = await client.query<{ id: string }>(
        `UPDATE promotional_offers
         SET redemption_count = COALESCE(redemption_count, 0) + 1
         WHERE id = $1
           AND COALESCE(approval_status, 'approved') = 'approved'
           AND (max_redemptions IS NULL OR COALESCE(redemption_count, 0) < max_redemptions)
         RETURNING id`,
        [promoOffer.id]
      );
      if (!claimed.rows[0]) {
        throw new Error('This promotional offer has reached its maximum customer limit.');
      }
    }

    await recordBookingAuthorization(client, {
      bookingId,
      userId: params.customerId,
      paymentMethod: params.paymentMethod,
      amountLkr: totalPaidLKR,
      bookingMode: params.bookingMode,
      isDelivery: Boolean(params.isParcel),
    });
  });

  const dispatchResult = await dispatchNextDriverForBooking(bookingId);
  const booking = (await getBookingByIdForApi(bookingId))!;
  ioInstance?.to(`user:${params.customerId}`).emit('booking:status:updated', booking);

  return {
    booking,
    dispatchedDriversCount: dispatchResult.dispatched ? 1 : 0,
    matchedRadiusKm: dispatchResult.matchedRadiusKm,
    noDriverReason: dispatchResult.noDriverReason,
    deduplicated: false,
  };
}

function ifNote(isParcel: boolean, note?: string): string | null {
  if (!isParcel || !note?.trim()) return null;
  return `Parcel Note: ${note.trim()}`;
}

export async function acceptRideDispatch(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const result = await withTransaction(async (client) => {
    const driverRes = await client.query<{
      id: string;
      vehicle_type: string;
      is_verified: boolean;
      vehicle_approved: boolean;
      is_online: boolean;
      driver_state: string;
      current_lat: number | null;
      current_lng: number | null;
      accepts_rides: boolean;
      accepts_parcels: boolean;
      accepts_deliveries: boolean;
    }>(
      `SELECT id, vehicle_type, is_verified, vehicle_approved, is_online, driver_state, current_lat, current_lng,
              COALESCE(accepts_rides, TRUE) AS accepts_rides,
              COALESCE(accepts_parcels, TRUE) AS accepts_parcels,
              COALESCE(accepts_deliveries, TRUE) AS accepts_deliveries
       FROM drivers WHERE user_id = $1 FOR UPDATE`,
      [params.driverUserId]
    );
    const driver = driverRes.rows[0];
    if (!driver) {
      throw new Error('Driver profile not found. Please register as a driver first.');
    }
    if (!driver.is_verified || !driver.vehicle_approved) {
      throw new DriverUnavailableError('Driver account is pending admin approval before accepting trips.');
    }
    if (!driver.is_online || driver.driver_state === 'OFFLINE') {
      throw new DriverUnavailableError('Driver must be online with active GPS to accept rides.');
    }

    const bookingRes = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string | null;
      restaurant_id: string | null;
      service_type: string;
      status: string;
      vehicle_type: string | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
    }>(
      `SELECT id, customer_id, driver_id, restaurant_id, service_type, status, vehicle_type, pickup_lat, pickup_lng
       FROM bookings WHERE id = $1 FOR UPDATE`,
      [params.bookingId]
    );
    const bookingRow = bookingRes.rows[0];
    if (!bookingRow) {
      throw new Error('Ride booking not found.');
    }

    // Idempotent handling: if this exact driver already owns this active ride, return it safely
    if (
      bookingRow.driver_id === driver.id &&
      (bookingRow.status === 'Rider Assigned' ||
        bookingRow.status === 'Arrived' ||
        bookingRow.status === 'On the Way')
    ) {
      return {
        id: bookingRow.id,
        customer_id: bookingRow.customer_id,
        restaurant_id: bookingRow.restaurant_id,
        service_type: bookingRow.service_type,
        pickup_lat: bookingRow.pickup_lat,
        pickup_lng: bookingRow.pickup_lng,
        driverId: driver.id,
        driverLat: driver.current_lat,
        driverLng: driver.current_lng,
        vehicleType: driver.vehicle_type,
        otherOfferedDriverIds: [] as string[],
        idempotentReplay: true,
      };
    }

    // Enforce driver service preferences (Rides, Parcels, Food Deliveries)
    if (
      (bookingRow.service_type === 'Food Delivery' && !driver.accepts_deliveries) ||
      (bookingRow.service_type === 'Parcel Delivery' && !driver.accepts_parcels) ||
      ((bookingRow.service_type === 'Ride Booking' ||
        bookingRow.service_type === 'Flexible Ride') &&
        !driver.accepts_rides)
    ) {
      throw new DriverUnavailableError(
        `You have disabled "${bookingRow.service_type}" in your Service Preferences.`
      );
    }

    // Strict vehicle category compatibility check (e.g., motorbike vs three-wheeler mismatch)
    if (
      bookingRow.vehicle_type &&
      !isVehicleCategoryCompatible({
        requestedCategory: bookingRow.vehicle_type,
        driverCategory: driver.vehicle_type,
      })
    ) {
      throw new VehicleMismatchError(
        `Vehicle category mismatch: booking requires "${bookingRow.vehicle_type}", driver is registered as "${driver.vehicle_type}".`
      );
    }

    // 1. Concurrency check across ALL services (Ride, Food Delivery, Parcel Delivery)
    const existingActiveRes = await client.query<{ id: string; service_type: string }>(
      `SELECT id, service_type FROM bookings
       WHERE driver_id = $1
         AND id != $2
         AND status IN ('Rider Assigned', 'Arrived', 'On the Way')
       LIMIT 1`,
      [driver.id, params.bookingId]
    );
    if (existingActiveRes.rows[0]) {
      throw new DriverUnavailableError(
        `Driver already has an active ${existingActiveRes.rows[0].service_type} assignment (${existingActiveRes.rows[0].id}) in progress.`
      );
    }

    // 2. Rejected, expired, or timed-out offers cannot become accepted
    const dispatchRes = await client.query<{
      status: string;
      distance_to_pickup_km: string;
      is_expired: boolean;
    }>(
      `SELECT status,
              distance_to_pickup_km,
              (expires_at IS NOT NULL AND expires_at < NOW()) AS is_expired
       FROM ride_dispatches
       WHERE booking_id = $1 AND driver_id = $2
       FOR UPDATE`,
      [params.bookingId, driver.id]
    );
    const dispatchRow = dispatchRes.rows[0];
    if (!dispatchRow) {
      throw new DriverUnavailableError(
        'This offer is not assigned to you or has already expired.'
      );
    }
    if (dispatchRow) {
      if (dispatchRow.status === 'rejected' || dispatchRow.status === 'expired') {
        throw new DriverUnavailableError(
          'This ride offer has expired or was already declined.'
        );
      }
      if (dispatchRow.status === 'offered' && dispatchRow.is_expired) {
        await client.query(
          `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW()
           WHERE booking_id = $1 AND driver_id = $2`,
          [params.bookingId, driver.id]
        );
        await releaseDriversToPool([driver.id], client);
        throw new DriverUnavailableError('This ride offer has expired.');
      }
    }

    // Prevent uninvited driver from stealing a booking actively reserved for another driver
    const reservedOtherRes = await client.query<{ driver_id: string }>(
      `SELECT driver_id FROM ride_dispatches
       WHERE booking_id = $1
         AND driver_id != $2
         AND status = 'offered'
         AND (expires_at IS NULL OR expires_at > NOW())
       LIMIT 1`,
      [params.bookingId, driver.id]
    );
    if (reservedOtherRes.rows[0]) {
      throw new DriverUnavailableError(
        'This order is currently reserved for another nearby driver.'
      );
    }

    const updated = await client.query<{
      id: string;
      customer_id: string;
      restaurant_id: string | null;
      service_type: string;
      pickup_lat: number | null;
      pickup_lng: number | null;
    }>(
      `UPDATE bookings
       SET driver_id = $2,
           status = 'Rider Assigned',
           progress_step = 3,
           no_driver_reason = NULL,
           updated_at = NOW()
       WHERE id = $1
         AND driver_id IS NULL
         AND (
           status = 'Searching'
           OR (service_type = 'Food Delivery' AND status IN ('Confirmed', 'Preparing', 'Ready for Pickup', 'Rider Assigned'))
         )
       RETURNING id, customer_id, restaurant_id, service_type, pickup_lat, pickup_lng`,
      [params.bookingId, driver.id]
    );

    if (updated.rowCount === 0) {
      throw new Error('Ride was already accepted by another driver or cancelled.');
    }

    const otherOfferedRes = await client.query<{ driver_id: string }>(
      `SELECT driver_id FROM ride_dispatches
       WHERE booking_id = $1 AND driver_id != $2 AND status = 'offered'`,
      [params.bookingId, driver.id]
    );

    const pickupDistKm = dispatchRow ? Number(dispatchRow.distance_to_pickup_km) : 0;

    await client.query(
      `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status, responded_at)
       VALUES ($1, $2, $3, 'accepted', NOW())
       ON CONFLICT (booking_id, driver_id)
       DO UPDATE SET status = 'accepted', responded_at = NOW()`,
      [params.bookingId, driver.id, pickupDistKm]
    );

    if (otherOfferedRes.rows.length > 0) {
      await client.query(
        `UPDATE ride_dispatches
         SET status = 'expired', responded_at = NOW()
         WHERE booking_id = $1 AND driver_id != $2 AND status = 'offered'`,
        [params.bookingId, driver.id]
      );
      await releaseDriversToPool(
        otherOfferedRes.rows.map((r) => r.driver_id),
        client
      );
    }

    await recalculateDriverAvailability(driver.id, client);

    if (pickupDistKm > 0) {
      const etaToPickup = Math.max(2, Math.round((pickupDistKm / 24) * 60) + 1);
      await client.query('UPDATE bookings SET eta_mins = $2 WHERE id = $1', [
        params.bookingId,
        etaToPickup,
      ]);
    } else if (
      driver.current_lat !== null &&
      driver.current_lng !== null &&
      updated.rows[0].pickup_lat !== null &&
      updated.rows[0].pickup_lng !== null
    ) {
      const distKm = calculateHaversineKm(
        driver.current_lat,
        driver.current_lng,
        updated.rows[0].pickup_lat,
        updated.rows[0].pickup_lng
      );
      const etaToPickup = Math.max(2, Math.round((distKm * 1.32 / 24) * 60) + 1);
      await client.query('UPDATE bookings SET eta_mins = $2 WHERE id = $1', [
        params.bookingId,
        etaToPickup,
      ]);
    }

    return {
      ...updated.rows[0],
      driverId: driver.id,
      driverLat: driver.current_lat,
      driverLng: driver.current_lng,
      vehicleType: driver.vehicle_type,
      otherOfferedDriverIds: otherOfferedRes.rows.map((r) => r.driver_id),
      idempotentReplay: false,
    };
  });

  if (result.idempotentReplay) {
    return (await getBookingByIdForApi(result.id))!;
  }

  await syncDriverPoolSnapshot(result.driverId).catch(() => { });
  for (const otherId of result.otherOfferedDriverIds) {
    await syncDriverPoolSnapshot(otherId).catch(() => { });
  }

  // Refine pickup ETA outside lock using road routing
  if (
    result.driverLat !== null &&
    result.driverLng !== null &&
    result.pickup_lat !== null &&
    result.pickup_lng !== null
  ) {
    try {
      const roadToPickup = await computeRoute(
        Number(result.driverLat),
        Number(result.driverLng),
        Number(result.pickup_lat),
        Number(result.pickup_lng)
      );
      await query('UPDATE bookings SET eta_mins = $2 WHERE id = $1', [
        result.id,
        roadToPickup.estimatedMinutes,
      ]);
    } catch {
      // Initial ETA already persisted
    }
  }

  const apiBooking = (await getBookingByIdForApi(result.id))!;
  ioInstance?.to(`booking:${result.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${result.customer_id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${result.driverId}`).emit('booking:status:updated', apiBooking);
  if (result.restaurant_id) {
    ioInstance?.to(`restaurant:${result.restaurant_id}`).emit('merchant:order:updated', apiBooking);
    void notifyRestaurantOwner({
      restaurantId: result.restaurant_id,
      bookingId: result.id,
      eventType: 'rider_assigned',
      title: 'Delivery Rider Assigned',
      body: `A rider accepted pickup for order ${result.id}.`,
    });
  }
  if (result.service_type === 'Food Delivery') {
    void notifyUser({
      userId: result.customer_id,
      bookingId: result.id,
      roleTarget: 'customer',
      eventType: 'rider_assigned',
      title: 'Delivery Rider Assigned',
      body: `Your rider is heading to pick up order ${result.id}.`,
    });
  } else if (result.service_type === 'Parcel Delivery') {
    await query(
      `UPDATE parcel_deliveries
       SET lifecycle_stage = 'RIDER_ACCEPTED', updated_at = NOW()
       WHERE booking_id = $1`,
      [result.id]
    ).catch(() => { });
    await recordParcelHistory({
      bookingId: result.id,
      fromStage: 'SEARCHING_FOR_RIDER',
      toStage: 'RIDER_ACCEPTED',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: 'Courier rider accepted parcel delivery.',
    }).catch(() => { });
    void notifyUser({
      userId: result.customer_id,
      bookingId: result.id,
      roleTarget: 'customer',
      eventType: 'parcel_rider_assigned',
      title: 'Courier Rider Assigned',
      body: `A rider accepted parcel ${result.id} and is heading to pickup.`,
      data: { bookingId: result.id },
    });
  }

  for (const otherDriverId of result.otherOfferedDriverIds) {
    ioInstance?.to(`driver:${otherDriverId}`).emit('driver:ride:offer:closed', {
      bookingId: result.id,
      reason: 'claimed_by_other_driver',
    });
  }

  return apiBooking;
}

export async function rejectRideDispatch(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<{ rejected: boolean; reofferedCount: number }> {
  const driver = await withTransaction(async (client) => {
    const driverRes = await client.query<{ id: string }>(
      'SELECT id FROM drivers WHERE user_id = $1 LIMIT 1',
      [params.driverUserId]
    );
    const d = driverRes.rows[0];
    if (!d) {
      throw new Error('Driver profile not found.');
    }

    await client.query(
      `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status, responded_at)
       VALUES ($1, $2, 0, 'rejected', NOW())
       ON CONFLICT (booking_id, driver_id)
       DO UPDATE SET status = 'rejected', responded_at = NOW()`,
      [params.bookingId, d.id]
    );

    await releaseDriversToPool([d.id], client);
    return d;
  });

  await releaseDriversToPool([driver.id]).catch(() => { });

  const next = await dispatchNextDriverForBooking(params.bookingId);
  return {
    rejected: true,
    reofferedCount: next.dispatched ? 1 : 0,
  };
}

export async function expireTimedOutDispatchOffers(params?: {
  bookingId?: string;
  timeoutSeconds?: number;
}): Promise<{ expiredCount: number; reofferedCount: number }> {
  const timeoutSec = Math.max(0, params?.timeoutSeconds ?? env.driverOfferTimeoutSeconds);
  const useExplicitTimeout = params?.timeoutSeconds !== undefined;

  const expiredRes = await withTransaction(async (client) => {
    const values: unknown[] = [String(timeoutSec)];
    let bookingFilter = '';
    if (params?.bookingId) {
      values.push(params.bookingId);
      bookingFilter = `AND rd.booking_id = $2`;
    }

    const timeCondition = useExplicitTimeout
      ? `rd.offered_at <= NOW() - ($1 || ' seconds')::interval`
      : `(
          (rd.expires_at IS NOT NULL AND rd.expires_at <= NOW())
          OR (rd.expires_at IS NULL AND rd.offered_at <= NOW() - ($1 || ' seconds')::interval)
        )`;

    const res = await client.query<{ booking_id: string; driver_id: string }>(
      `UPDATE ride_dispatches rd
       SET status = 'expired', responded_at = NOW()
       FROM bookings b
       WHERE rd.booking_id = b.id
         AND rd.status = 'offered'
         AND rd.reserved_until IS NOT NULL
         AND b.driver_id IS NULL
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Preparing', 'Ready for Pickup'))
         )
         AND ${timeCondition}
         ${bookingFilter}
       RETURNING rd.booking_id, rd.driver_id`,
      values
    );

    if (res.rows.length > 0) {
      await releaseDriversToPool(
        res.rows.map((r) => r.driver_id),
        client
      );
    }

    return res.rows;
  });

  if (expiredRes.length > 0) {
    await releaseDriversToPool(expiredRes.map((r) => r.driver_id)).catch(() => { });
  }

  const affectedBookings = new Set<string>();
  for (const row of expiredRes) {
    affectedBookings.add(row.booking_id);
    ioInstance?.to(`driver:${row.driver_id}`).emit('driver:ride:offer:closed', {
      bookingId: row.booking_id,
      reason: 'expired',
    });
  }

  let reofferedCount = 0;
  for (const bId of affectedBookings) {
    const next = await dispatchNextDriverForBooking(bId);
    if (next.dispatched) {
      reofferedCount++;
    }
  }

  return {
    expiredCount: expiredRes.length,
    reofferedCount,
  };
}

export async function markDriverArrived(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const res = await query<{
    id: string;
    customer_id: string;
    driver_id: string;
    restaurant_id: string | null;
    service_type: string;
  }>(
    `UPDATE bookings b
     SET status = 'Arrived', progress_step = 3, eta_mins = 0, updated_at = NOW()
     FROM drivers d
     WHERE b.id = $1 AND b.driver_id = d.id AND d.user_id = $2
       AND b.status IN ('Rider Assigned', 'Preparing', 'Ready for Pickup')
     RETURNING b.id, b.customer_id, b.driver_id, b.restaurant_id, b.service_type`,
    [params.bookingId, params.driverUserId]
  );

  if (res.rowCount === 0) {
    throw new Error('Cannot mark arrived: invalid booking state or driver mismatch.');
  }

  const booking = (await getBookingByIdForApi(params.bookingId))!;
  ioInstance?.to(`booking:${booking.id}`).emit('booking:status:updated', booking);
  ioInstance?.to(`user:${res.rows[0].customer_id}`).emit('booking:status:updated', booking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', booking);
  ioInstance?.to(`driver:${res.rows[0].driver_id}`).emit('booking:status:updated', booking);
  if (res.rows[0].restaurant_id) {
    ioInstance?.to(`restaurant:${res.rows[0].restaurant_id}`).emit('merchant:order:updated', booking);
    void notifyRestaurantOwner({
      restaurantId: res.rows[0].restaurant_id,
      bookingId: booking.id,
      eventType: 'rider_arrived',
      title: 'Rider Arrived at Restaurant',
      body: `Delivery rider has arrived to collect order ${booking.id}.`,
    });
  }
  if (res.rows[0].service_type === 'Parcel Delivery') {
    await query(
      `UPDATE parcel_deliveries
       SET lifecycle_stage = 'ARRIVED_AT_PICKUP', updated_at = NOW()
       WHERE booking_id = $1`,
      [booking.id]
    ).catch(() => { });
    await recordParcelHistory({
      bookingId: booking.id,
      fromStage: 'RIDER_ACCEPTED',
      toStage: 'ARRIVED_AT_PICKUP',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: 'Courier rider arrived at pickup point.',
    }).catch(() => { });
    void notifyUser({
      userId: res.rows[0].customer_id,
      bookingId: booking.id,
      roleTarget: 'customer',
      eventType: 'parcel_arrived_pickup',
      title: 'Rider Arrived at Pickup',
      body: `Your courier rider has arrived at pickup for ${booking.id}. Share the Pickup OTP to hand over the parcel.`,
      data: { bookingId: booking.id },
    });
  }
  return booking;
}

export async function startRideTrip(params: {
  bookingId: string;
  driverUserId: string;
  pickupOtp?: string;
  parcelCondition?: string;
}): Promise<BookingApiRecord> {
  const parcelCheck = await query<{ booking_id: string }>(
    `SELECT booking_id FROM parcel_deliveries WHERE booking_id = $1 LIMIT 1`,
    [params.bookingId]
  );
  if (parcelCheck.rows[0]) {
    return confirmParcelPickup({
      bookingId: params.bookingId,
      driverUserId: params.driverUserId,
      pickupOtp: params.pickupOtp,
      parcelCondition: params.parcelCondition,
    });
  }

  const booking = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      restaurant_id: string | null;
      service_type: string;
      current_lat: number | null;
      current_lng: number | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
      dest_lat: number | null;
      dest_lng: number | null;
    }>(
      `UPDATE bookings b
       SET status = 'On the Way',
           progress_step = 4,
           started_at = NOW(),
           picked_up_at = NOW(),
           actual_distance_km = 0,
           eta_mins = GREATEST(2, ROUND((COALESCE(NULLIF(b.estimated_distance_km, 0), 2.5) / 24.0) * 60)::int),
           updated_at = NOW()
       FROM drivers d
       WHERE b.id = $1 AND b.driver_id = d.id AND d.user_id = $2
         AND b.status = 'Arrived'
       RETURNING b.id, b.customer_id, b.driver_id, b.restaurant_id, b.service_type, d.current_lat, d.current_lng, b.pickup_lat, b.pickup_lng, b.dest_lat, b.dest_lng`,
      [params.bookingId, params.driverUserId]
    );

    if (res.rowCount === 0) {
      throw new Error('Cannot start trip: driver must mark arrived at pickup first.');
    }

    const row = res.rows[0];
    await recalculateDriverAvailability(row.driver_id, client);
    const seedLat = row.current_lat ?? row.pickup_lat;
    const seedLng = row.current_lng ?? row.pickup_lng;
    if (seedLat !== null && seedLng !== null) {
      await client.query(
        `INSERT INTO ride_gps_breadcrumbs (
          booking_id, driver_id, lat, lng, speed_kmh, heading, accuracy_m, incremental_km, cumulative_distance_km
        ) VALUES ($1, $2, $3, $4, 0, 0, 10, 0, 0)`,
        [row.id, row.driver_id, seedLat, seedLng]
      );
    }

    return row;
  });

  await syncDriverPoolSnapshot(booking.driver_id).catch(() => { });

  if (
    booking.service_type === 'Food Delivery' &&
    booking.pickup_lat !== null &&
    booking.pickup_lng !== null &&
    booking.dest_lat !== null &&
    booking.dest_lng !== null
  ) {
    try {
      const road = await computeRoute(
        Number(booking.pickup_lat),
        Number(booking.pickup_lng),
        Number(booking.dest_lat),
        Number(booking.dest_lng)
      );
      await query(
        'UPDATE bookings SET eta_mins = $2, route_polyline = $3::jsonb WHERE id = $1',
        [booking.id, road.estimatedMinutes, JSON.stringify(road.polyline)]
      );
    } catch { }
  }

  const apiBooking = (await getBookingByIdForApi(booking.id))!;
  ioInstance?.to(`booking:${booking.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${booking.customer_id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${booking.driver_id}`).emit('booking:status:updated', apiBooking);
  if (booking.restaurant_id) {
    ioInstance?.to(`restaurant:${booking.restaurant_id}`).emit('merchant:order:updated', apiBooking);
  }
  if (booking.service_type === 'Food Delivery') {
    void notifyUser({
      userId: booking.customer_id,
      bookingId: booking.id,
      roleTarget: 'customer',
      eventType: 'food_picked_up',
      title: 'Order Picked Up',
      body: `Your rider has picked up order ${booking.id} and is on the way!`,
    });
  }
  return apiBooking;
}

export async function recordTripGpsPoint(params: {
  bookingId: string;
  driverId: string;
  lat: number;
  lng: number;
  speedKmh: number;
  heading: number;
  accuracyM: number;
}): Promise<{
  accepted: boolean;
  reason?: string;
  actualDistanceKm: number;
  distanceToPickupKm?: number;
  elapsedSeconds: number;
  runningTotalLKR: number;
  estimatedSavingsLKR: number;
  etaMins: number;
}> {
  const result = await withTransaction(async (client) => {
    const bRes = await client.query<{
      id: string;
      customer_id: string;
      status: string;
      booking_mode: string;
      vehicle_type: string | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
      dest_lat: number | null;
      dest_lng: number | null;
      trip_type: string | null;
      current_leg: string | null;
      return_dest_lat: number | null;
      return_dest_lng: number | null;
      actual_distance_km: string;
      total_paid_lkr: number;
      savings_earned_lkr: number;
      started_at: Date | null;
    }>(
      `SELECT id, customer_id, status, booking_mode, vehicle_type,
              pickup_lat, pickup_lng, dest_lat, dest_lng,
              trip_type, current_leg, return_dest_lat, return_dest_lng,
              actual_distance_km, total_paid_lkr, savings_earned_lkr, started_at
       FROM bookings
       WHERE id = $1 AND driver_id = $2
         AND status IN ('Rider Assigned', 'Arrived', 'On the Way', 'Waiting for Return')
       FOR UPDATE`,
      [params.bookingId, params.driverId]
    );

    const booking = bRes.rows[0];
    if (!booking) {
      return null;
    }

    // Pre-pickup tracking (driver heading to pickup or arrived at pickup)
    if (booking.status === 'Rider Assigned' || booking.status === 'Arrived') {
      if (params.accuracyM > 75) {
        return {
          customerId: booking.customer_id,
          status: booking.status,
          accepted: false,
          reason: `Low GPS accuracy (${params.accuracyM.toFixed(0)}m > 75m)`,
          actualDistanceKm: 0,
          distanceToPickupKm: 0,
          elapsedSeconds: 0,
          runningTotalLKR: booking.total_paid_lkr,
          estimatedSavingsLKR: booking.savings_earned_lkr,
          etaMins: 0,
        };
      }

      let distToPickupKm = 0;
      let etaMins = 0;
      if (booking.pickup_lat !== null && booking.pickup_lng !== null) {
        distToPickupKm = Number(
          calculateHaversineKm(
            params.lat,
            params.lng,
            Number(booking.pickup_lat),
            Number(booking.pickup_lng)
          ).toFixed(2)
        );
        const speedKmh = Math.max(params.speedKmh, 22);
        etaMins =
          booking.status === 'Arrived'
            ? 0
            : Math.max(1, Math.round((distToPickupKm / speedKmh) * 60));
        await client.query(
          `UPDATE bookings SET eta_mins = $2, updated_at = NOW() WHERE id = $1`,
          [params.bookingId, etaMins]
        );
      }

      return {
        customerId: booking.customer_id,
        status: booking.status,
        accepted: true,
        actualDistanceKm: 0,
        distanceToPickupKm: distToPickupKm,
        elapsedSeconds: 0,
        runningTotalLKR: booking.total_paid_lkr,
        estimatedSavingsLKR: booking.savings_earned_lkr,
        etaMins,
      };
    }

    const prevRes = await client.query<{
      lat: number;
      lng: number;
      cumulative_distance_km: number;
      recorded_at: Date;
    }>(
      `SELECT lat, lng, cumulative_distance_km, recorded_at
       FROM ride_gps_breadcrumbs
       WHERE booking_id = $1
       ORDER BY id DESC
       LIMIT 1`,
      [params.bookingId]
    );

    const prev = prevRes.rows[0];
    const validation = validateGpsBreadcrumb({
      prevLat: prev ? Number(prev.lat) : null,
      prevLng: prev ? Number(prev.lng) : null,
      prevTimestampMs: prev ? new Date(prev.recorded_at).getTime() : null,
      lat: params.lat,
      lng: params.lng,
      timestampMs: Date.now(),
      accuracyM: params.accuracyM,
    });

    const prevCumulative = prev
      ? Number(prev.cumulative_distance_km)
      : Number(booking.actual_distance_km);
    const elapsedSeconds = booking.started_at
      ? Math.max(0, Math.round((Date.now() - new Date(booking.started_at).getTime()) / 1000))
      : 0;

    if (!validation.accepted) {
      return {
        customerId: booking.customer_id,
        status: booking.status,
        accepted: false,
        reason: validation.reason,
        actualDistanceKm: Number(prevCumulative.toFixed(3)),
        elapsedSeconds,
        runningTotalLKR: booking.total_paid_lkr,
        estimatedSavingsLKR: booking.savings_earned_lkr,
        etaMins: 0,
      };
    }

    const newCumulativeKm = Number((prevCumulative + validation.incrementalKm).toFixed(4));

    await client.query(
      `INSERT INTO ride_gps_breadcrumbs (
        booking_id, driver_id, lat, lng, speed_kmh, heading, accuracy_m, incremental_km, cumulative_distance_km
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
      [
        params.bookingId,
        params.driverId,
        params.lat,
        params.lng,
        params.speedKmh,
        params.heading,
        params.accuracyM,
        validation.incrementalKm,
        newCumulativeKm,
      ]
    );

    let runningTotalLKR = booking.total_paid_lkr;
    let estimatedSavingsLKR = booking.savings_earned_lkr;
    let etaMins = 0;

    const targetDestLat =
      booking.trip_type === 'return' &&
        booking.current_leg === 'return' &&
        booking.return_dest_lat !== null
        ? booking.return_dest_lat
        : booking.dest_lat;
    const targetDestLng =
      booking.trip_type === 'return' &&
        booking.current_leg === 'return' &&
        booking.return_dest_lng !== null
        ? booking.return_dest_lng
        : booking.dest_lng;

    if (booking.booking_mode === 'flexible' && booking.vehicle_type) {
      const [vRes, rideRates] = await Promise.all([
        client.query<VehicleTierRow>(
          'SELECT * FROM vehicle_types WHERE id = $1',
          [booking.vehicle_type]
        ),
        getRideRatesConfig(client),
      ]);
      const savingsPct = rideRates.savingsPct;
      if (vRes.rows[0]) {
        const flex = calculateFlexibleRideFare(
          vRes.rows[0],
          newCumulativeKm,
          elapsedSeconds,
          savingsPct
        );
        runningTotalLKR = flex.runningTotalLKR;
        estimatedSavingsLKR = flex.estimatedSavingsLKR;
      }
    } else if (targetDestLat !== null && targetDestLng !== null) {
      const remKm = calculateHaversineKm(
        params.lat,
        params.lng,
        Number(targetDestLat),
        Number(targetDestLng)
      );
      const speedKmh = Math.max(params.speedKmh, 22);
      etaMins = Math.max(1, Math.round((remKm / speedKmh) * 60));
    }

    await client.query(
      `UPDATE bookings
       SET actual_distance_km = $2,
           elapsed_seconds = $3,
           total_paid_lkr = $4,
           subtotal_lkr = CASE WHEN booking_mode = 'flexible' THEN $4 ELSE subtotal_lkr END,
           savings_earned_lkr = $5,
           eta_mins = $6,
           updated_at = NOW()
       WHERE id = $1`,
      [
        params.bookingId,
        newCumulativeKm,
        elapsedSeconds,
        runningTotalLKR,
        estimatedSavingsLKR,
        etaMins,
      ]
    );

    return {
      customerId: booking.customer_id,
      status: booking.status,
      accepted: true,
      actualDistanceKm: Number(newCumulativeKm.toFixed(2)),
      elapsedSeconds,
      runningTotalLKR,
      estimatedSavingsLKR,
      etaMins,
    };
  });

  if (!result) {
    return {
      accepted: false,
      reason: 'Booking is not currently active',
      actualDistanceKm: 0,
      elapsedSeconds: 0,
      runningTotalLKR: 0,
      estimatedSavingsLKR: 0,
      etaMins: 0,
    };
  }

  const telemetryPayload = {
    bookingId: params.bookingId,
    driverId: params.driverId,
    status: result.status,
    lat: params.lat,
    lng: params.lng,
    heading: params.heading,
    speedKmh: params.speedKmh,
    actualDistanceKm: result.actualDistanceKm,
    distanceToPickupKm: result.distanceToPickupKm,
    elapsedSeconds: result.elapsedSeconds,
    runningTotalLKR: result.runningTotalLKR,
    estimatedSavingsLKR: result.estimatedSavingsLKR,
    etaMins: result.etaMins,
  };

  ioInstance?.to(`booking:${params.bookingId}`).emit('booking:location:updated', telemetryPayload);
  ioInstance?.to(`user:${result.customerId}`).emit('booking:location:updated', telemetryPayload);

  return {
    accepted: result.accepted,
    reason: result.reason,
    actualDistanceKm: result.actualDistanceKm,
    distanceToPickupKm: result.distanceToPickupKm,
    elapsedSeconds: result.elapsedSeconds,
    runningTotalLKR: result.runningTotalLKR,
    estimatedSavingsLKR: result.estimatedSavingsLKR,
    etaMins: result.etaMins,
  };
}

export async function completeOutboundLeg(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const outcome = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      trip_type: string;
      return_mode: string | null;
      current_leg: string | null;
      return_scheduled_at: Date | null;
      status: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.trip_type, b.return_mode, b.current_leg,
              b.return_scheduled_at, b.status
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       WHERE b.id = $1 AND d.user_id = $2
       FOR UPDATE`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) throw new Error('Booking not found for this driver.');
    if (b.trip_type !== 'return') {
      throw new Error('Only return trips support completing the outbound leg separately.');
    }
    if (b.current_leg !== 'outbound' || b.status !== 'On the Way') {
      throw new Error(`Outbound leg cannot be completed from status "${b.status}".`);
    }

    const msUntilScheduledReturn = b.return_scheduled_at
      ? new Date(b.return_scheduled_at).getTime() - Date.now()
      : 0;
    const isScheduledFar =
      b.return_mode === 'scheduled_return' && msUntilScheduledReturn > 25 * 60 * 1000;
    const nextStatus = isScheduledFar ? 'Return Scheduled' : 'Waiting for Return';

    await client.query(
      `UPDATE bookings
       SET status = $2,
           current_leg = 'waiting_return',
           progress_step = 4,
           outbound_completed_at = NOW(),
           wait_started_at = NULL,
           wait_ended_at = NULL,
           wait_minutes = 0,
           wait_seconds = 0,
           wait_fee_lkr = 0,
           return_driver_id = $3,
           driver_id = CASE WHEN $4 THEN NULL ELSE driver_id END,
           eta_mins = 0,
           updated_at = NOW()
       WHERE id = $1`,
      [b.id, nextStatus, b.driver_id, isScheduledFar]
    );

    if (isScheduledFar) {
      await releaseDriversToPool([b.driver_id], client);
    } else {
      await recalculateDriverAvailability(b.driver_id, client);
    }

    return {
      bookingId: b.id,
      customerId: b.customer_id,
      driverId: b.driver_id,
      nextStatus,
      isScheduledFar,
      returnScheduledAt: b.return_scheduled_at
        ? new Date(b.return_scheduled_at).toISOString()
        : null,
    };
  });

  await syncDriverPoolSnapshot(outcome.driverId).catch(() => { });
  const apiBooking = (await getBookingByIdForApi(outcome.bookingId))!;
  ioInstance?.to(`booking:${outcome.bookingId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${outcome.customerId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${outcome.driverId}`).emit('booking:status:updated', apiBooking);

  void notifyUser({
    userId: outcome.customerId,
    bookingId: outcome.bookingId,
    roleTarget: 'customer',
    eventType: outcome.isScheduledFar
      ? 'return_outbound_scheduled'
      : 'return_waiting_for_customer',
    title: outcome.isScheduledFar
      ? 'Outbound Trip Completed · Return Scheduled'
      : 'Driver Waiting for Your Return Trip',
    body: outcome.isScheduledFar
      ? `Outbound leg completed. We will auto-dispatch your driver before your scheduled return.`
      : `Your driver arrived at the outbound destination and is ready when you are for the return leg.`,
  });

  return apiBooking;
}

export async function startReturnWaitingTimer(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const started = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      trip_type: string;
      status: string;
      wait_started_at: Date | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.trip_type, b.status, b.wait_started_at
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       WHERE b.id = $1 AND d.user_id = $2
       FOR UPDATE OF b`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) throw new Error('Booking not found for this driver.');
    if (b.trip_type !== 'return') {
      throw new Error('Waiting timer is only applicable to Return Trips.');
    }
    if (b.status !== 'Waiting for Return') {
      throw new Error(
        `Waiting timer can only be started after arriving at the Stop location (current status: "${b.status}").`
      );
    }

    if (!b.wait_started_at) {
      await client.query(
        `UPDATE bookings
         SET wait_started_at = NOW(),
             updated_at = NOW()
         WHERE id = $1`,
        [b.id]
      );
    }
    return b;
  });

  const apiBooking = (await getBookingByIdForApi(started.id))!;
  ioInstance?.to(`booking:${started.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${started.customer_id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${started.driver_id}`).emit('booking:status:updated', apiBooking);

  if (!started.wait_started_at) {
    void notifyUser({
      userId: started.customer_id,
      bookingId: started.id,
      roleTarget: 'customer',
      eventType: 'return_wait_timer_started',
      title: 'Waiting Timer Started',
      body: `Your driver has started the waiting timer at the Stop location (LKR ${apiBooking.perMinWaitLKR}/min).`,
    });
  }

  return apiBooking;
}

export async function startReturnLeg(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const started = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      trip_type: string;
      current_leg: string | null;
      status: string;
      vehicle_type: string | null;
      return_distance_km: string | number | null;
      outbound_fare_lkr: number | null;
      return_fare_lkr: number | null;
      discount_lkr: number | null;
      subtotal_lkr: number;
      total_paid_lkr: number;
      wait_started_at: Date | null;
      wait_ended_at: Date | null;
      wait_minutes: number | null;
      wait_seconds: number | null;
      wait_fee_lkr: number | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.trip_type, b.current_leg,
              b.status, b.vehicle_type, b.return_distance_km,
              b.outbound_fare_lkr, b.return_fare_lkr, b.discount_lkr,
              b.subtotal_lkr, b.total_paid_lkr,
              b.wait_started_at, b.wait_ended_at, b.wait_minutes, b.wait_seconds, b.wait_fee_lkr
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       WHERE b.id = $1 AND d.user_id = $2
       FOR UPDATE OF b`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) throw new Error('Booking not found for this driver.');
    if (b.trip_type !== 'return') {
      throw new Error('Booking is not a return trip.');
    }
    if (
      b.status !== 'Waiting for Return' &&
      b.status !== 'Arrived' &&
      b.status !== 'Rider Assigned' &&
      b.status !== 'Return Scheduled'
    ) {
      throw new Error(`Cannot start return trip from status "${b.status}".`);
    }

    const estMins = Math.max(
      2,
      Math.round((Math.max(1, Number(b.return_distance_km ?? 2.5)) / 24.0) * 60)
    );

    let waitSeconds = Number(b.wait_seconds ?? 0);
    let waitMinutes = Number(b.wait_minutes ?? 0);
    let waitFeeLKR = Number(b.wait_fee_lkr ?? 0);
    let nextSubtotal = Number(b.subtotal_lkr);
    let nextTotal = Number(b.total_paid_lkr);

    if (b.wait_started_at && !b.wait_ended_at) {
      const [vRes, rideRates] = await Promise.all([
        b.vehicle_type
          ? client.query<{ per_min_wait_lkr: number }>(
            'SELECT per_min_wait_lkr FROM vehicle_types WHERE id = $1 LIMIT 1',
            [b.vehicle_type]
          )
          : Promise.resolve({ rows: [] as Array<{ per_min_wait_lkr: number }> }),
        getRideRatesConfig(client),
      ]);

      const perMinWaitLkr = Math.max(0, Number(vRes.rows[0]?.per_min_wait_lkr ?? 12));
      const elapsedSec = Math.max(
        0,
        Math.floor((Date.now() - new Date(b.wait_started_at).getTime()) / 1000)
      );
      waitSeconds = elapsedSec;
      waitMinutes = elapsedSec > 0 ? Math.max(1, Math.round(elapsedSec / 60)) : 0;
      waitFeeLKR = elapsedSec > 0 ? Math.round((elapsedSec / 60) * perMinWaitLkr) : 0;

      const outFare = Number(b.outbound_fare_lkr ?? 0);
      const retFare = Number(b.return_fare_lkr ?? 0);
      const baseLegSum = outFare + retFare > 0 ? outFare + retFare : Number(b.subtotal_lkr);
      nextSubtotal = baseLegSum + waitFeeLKR;
      const discount = Math.max(0, Number(b.discount_lkr ?? 0));
      nextTotal = Math.max(0, nextSubtotal - discount);

      const savingsPct = rideRates.savingsPct;
      const nextSavings = Math.round(nextTotal * (savingsPct / 100));
      const commissionPct = rideRates.platformCommissionPct;
      const nextCommission = Math.round((nextTotal * commissionPct) / 100);
      const nextRiderEarnings = Math.max(0, nextTotal - nextCommission);

      await client.query(
        `UPDATE bookings
         SET status = 'On the Way',
             current_leg = 'return',
             progress_step = 4,
             return_started_at = NOW(),
             wait_ended_at = NOW(),
             wait_seconds = $2,
             wait_minutes = $3,
             wait_fee_lkr = $4,
             subtotal_lkr = $5,
             total_paid_lkr = $6,
             savings_earned_lkr = $7,
             platform_commission_lkr = $8,
             rider_earnings_lkr = $9,
             eta_mins = $10,
             updated_at = NOW()
         WHERE id = $1`,
        [
          b.id,
          waitSeconds,
          waitMinutes,
          waitFeeLKR,
          nextSubtotal,
          nextTotal,
          nextSavings,
          nextCommission,
          nextRiderEarnings,
          estMins,
        ]
      );

      await client.query(
        `UPDATE payment_transactions
         SET amount_lkr = $2::integer,
             authorized_amount_lkr = CASE WHEN authorized_amount_lkr IS NOT NULL THEN $2::integer ELSE NULL END
         WHERE booking_id = $1 AND status IN ('pending', 'authorized')`,
        [b.id, nextTotal]
      );
    } else {
      await client.query(
        `UPDATE bookings
         SET status = 'On the Way',
             current_leg = 'return',
             progress_step = 4,
             return_started_at = NOW(),
             eta_mins = $2,
             updated_at = NOW()
         WHERE id = $1`,
        [b.id, estMins]
      );
    }

    await recalculateDriverAvailability(b.driver_id, client);
    return b;
  });

  await syncDriverPoolSnapshot(started.driver_id).catch(() => { });
  const apiBooking = (await getBookingByIdForApi(started.id))!;
  ioInstance?.to(`booking:${started.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${started.customer_id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${started.driver_id}`).emit('booking:status:updated', apiBooking);

  void notifyUser({
    userId: started.customer_id,
    bookingId: started.id,
    roleTarget: 'customer',
    eventType: 'return_leg_started',
    title: 'Return Journey Started',
    body: `Your driver has started the return leg for ${started.id}.`,
  });

  return apiBooking;
}

export async function dispatchScheduledReturnTrips(
  targetBookingId?: string,
  options?: { force?: boolean }
): Promise<{ dispatchedCount: number; bookingIds: string[] }> {
  const candidates = await query<{ id: string; customer_id: string }>(
    `SELECT id, customer_id
     FROM bookings
     WHERE trip_type = 'return'
       AND status IN ('Return Scheduled', 'Waiting for Return')
       AND ($1::text IS NULL OR id = $1)
       AND (
         $2::boolean = TRUE
         OR (
           status = 'Return Scheduled'
           AND return_dispatched_at IS NULL
           AND (return_scheduled_at IS NULL OR return_scheduled_at <= NOW() + INTERVAL '15 minutes')
         )
       )
     ORDER BY return_scheduled_at ASC NULLS FIRST
     LIMIT 20`,
    [targetBookingId ?? null, Boolean(options?.force)]
  );

  const dispatchedIds: string[] = [];
  for (const row of candidates.rows) {
    await withTransaction(async (client) => {
      const cur = await client.query<{ driver_id: string | null }>(
        `SELECT driver_id FROM bookings WHERE id = $1 FOR UPDATE`,
        [row.id]
      );
      const prevDriverId = cur.rows[0]?.driver_id ?? null;
      await client.query(
        `UPDATE ride_dispatches
         SET status = 'expired', responded_at = NOW()
         WHERE booking_id = $1 AND status = 'offered'`,
        [row.id]
      );
      await client.query(
        `UPDATE bookings
         SET status = 'Searching',
             current_leg = 'return',
             progress_step = 2,
             driver_id = NULL,
             return_dispatched_at = NOW(),
             updated_at = NOW()
         WHERE id = $1`,
        [row.id]
      );
      if (prevDriverId) {
        await releaseDriversToPool([prevDriverId], client);
      }
    });

    await dispatchNextDriverForBooking(row.id, {
      excludePreviousRejections: false,
    }).catch(() => { });

    const updated = await getBookingByIdForApi(row.id);
    if (updated) {
      ioInstance?.to(`booking:${row.id}`).emit('booking:status:updated', updated);
      ioInstance?.to(`user:${row.customer_id}`).emit('booking:status:updated', updated);
    }
    void notifyUser({
      userId: row.customer_id,
      bookingId: row.id,
      roleTarget: 'customer',
      eventType: 'return_dispatch_started',
      title: 'Assigning Driver for Return Trip',
      body: `Searching for an available driver for your return leg (${row.id}).`,
    });
    dispatchedIds.push(row.id);
  }

  return { dispatchedCount: dispatchedIds.length, bookingIds: dispatchedIds };
}

export async function completeRideTrip(params: {
  bookingId: string;
  driverUserId: string;
  paymentMethod?: string;
  deliveryOtp?: string;
  recipientVerifiedName?: string;
}): Promise<BookingApiRecord> {
  const parcelCheck = await query<{ booking_id: string }>(
    `SELECT booking_id FROM parcel_deliveries WHERE booking_id = $1 LIMIT 1`,
    [params.bookingId]
  );
  if (parcelCheck.rows[0]) {
    return completeParcelDelivery({
      bookingId: params.bookingId,
      driverUserId: params.driverUserId,
      deliveryOtp: params.deliveryOtp,
      recipientVerifiedName: params.recipientVerifiedName,
      paymentMethod: params.paymentMethod,
    });
  }

  const legCheck = await query<{
    trip_type: string | null;
    current_leg: string | null;
    status: string;
  }>(
    `SELECT trip_type, current_leg, status FROM bookings WHERE id = $1 LIMIT 1`,
    [params.bookingId]
  );
  if (
    legCheck.rows[0]?.trip_type === 'return' &&
    legCheck.rows[0]?.current_leg === 'outbound' &&
    legCheck.rows[0]?.status === 'On the Way'
  ) {
    return completeOutboundLeg({
      bookingId: params.bookingId,
      driverUserId: params.driverUserId,
    });
  }

  const completed = await withTransaction(async (client) => {
    const bRes = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      restaurant_id: string | null;
      title: string;
      service_type: string;
      booking_mode: string;
      vehicle_type: string | null;
      status: string;
      payment_method: string;
      subtotal_lkr: number;
      delivery_or_service_fee_lkr: number;
      service_fee_lkr: number;
      total_paid_lkr: number;
      savings_earned_lkr: number;
      rider_earnings_lkr: number;
      platform_commission_lkr: number;
      actual_distance_km: string;
      estimated_distance_km: string;
      started_at: Date | null;
      driver_vehicle_type: string;
      driver_online: boolean;
      driver_lat: number | null;
      driver_lng: number | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.restaurant_id, b.title, b.service_type, b.booking_mode, b.vehicle_type,
              b.status, b.payment_method, b.subtotal_lkr, b.delivery_or_service_fee_lkr, b.service_fee_lkr,
              b.total_paid_lkr, b.savings_earned_lkr, b.rider_earnings_lkr, b.platform_commission_lkr,
              b.actual_distance_km, b.estimated_distance_km, b.started_at,
              d.vehicle_type AS driver_vehicle_type, d.is_online AS driver_online,
              d.current_lat AS driver_lat, d.current_lng AS driver_lng
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       WHERE b.id = $1 AND d.user_id = $2
       FOR UPDATE`,
      [params.bookingId, params.driverUserId]
    );

    const b = bRes.rows[0];
    if (!b) {
      throw new Error('Booking not found for this driver.');
    }
    if (b.status !== 'On the Way') {
      throw new Error(
        `Cannot complete ride in status "${b.status}". Trip must be started ("On the Way") first.`
      );
    }

    const elapsedSeconds = b.started_at
      ? Math.max(0, Math.round((Date.now() - new Date(b.started_at).getTime()) / 1000))
      : 0;

    let finalTotalLKR = b.total_paid_lkr;
    let finalSubtotalLKR = b.subtotal_lkr;
    let finalSavingsLKR = b.savings_earned_lkr;
    const distanceKm =
      Number(b.actual_distance_km) > 0
        ? Number(b.actual_distance_km)
        : Number(b.estimated_distance_km);

    const isRideService =
      b.service_type === 'Ride Booking' || b.service_type === 'Flexible Ride';
    const rideRates = isRideService ? await getRideRatesConfig(client) : null;

    if (b.booking_mode === 'flexible' && b.vehicle_type) {
      const vRes = await client.query<VehicleTierRow>(
        'SELECT * FROM vehicle_types WHERE id = $1',
        [b.vehicle_type]
      );
      const savingsPct = rideRates!.savingsPct;
      if (vRes.rows[0]) {
        const flex = calculateFlexibleRideFare(
          vRes.rows[0],
          distanceKm,
          elapsedSeconds,
          savingsPct
        );
        finalTotalLKR = flex.runningTotalLKR;
        finalSubtotalLKR = flex.runningTotalLKR;
        finalSavingsLKR = flex.estimatedSavingsLKR;
      }
    }

    let finalCommissionLKR = Number(b.platform_commission_lkr ?? 0);
    let finalRiderEarningsLKR = Number(b.rider_earnings_lkr ?? 0);
    if (b.service_type === 'Food Delivery') {
      let restCommissionPct = 15;
      if (b.restaurant_id) {
        const rComm = await client.query<{ commission_pct: string | number }>(
          'SELECT commission_pct FROM restaurants WHERE id = $1 LIMIT 1',
          [b.restaurant_id]
        );
        if (rComm.rows[0]?.commission_pct != null) {
          restCommissionPct = Math.max(0, Math.min(50, Number(rComm.rows[0].commission_pct)));
        }
      }
      finalCommissionLKR =
        Math.round((finalSubtotalLKR * restCommissionPct) / 100) + Number(b.service_fee_lkr ?? 0);
      finalRiderEarningsLKR = Math.max(0, Number(b.delivery_or_service_fee_lkr ?? 0));
    } else if (isRideService) {
      // Ride Booking & Flexible Ride: deduct both configured platform commission % and customer savings %
      // (e.g. LKR 500 fare with 10% commission + 10% savings -> LKR 50 commission, LKR 50 savings, LKR 400 net driver payout)
      const rideCommPct = rideRates?.platformCommissionPct ?? 10;
      const rideSavPct = rideRates?.savingsPct ?? 10;
      finalSavingsLKR = Math.round((finalTotalLKR * rideSavPct) / 100);
      finalCommissionLKR = Math.round((finalTotalLKR * rideCommPct) / 100);
      finalRiderEarningsLKR = Math.max(
        0,
        finalTotalLKR - finalCommissionLKR - finalSavingsLKR
      );
    } else if (
      b.booking_mode === 'flexible' ||
      (finalTotalLKR > 0 && finalCommissionLKR === 0 && finalRiderEarningsLKR === 0)
    ) {
      const commCfgRes = await client.query<{ platform_commission_pct: string | number }>(
        `SELECT platform_commission_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
      );
      const commissionPct = Math.max(
        0,
        Math.min(45, Number(commCfgRes.rows[0]?.platform_commission_pct ?? 15))
      );
      finalCommissionLKR = Math.round((finalTotalLKR * commissionPct) / 100);
      finalRiderEarningsLKR = Math.max(0, finalTotalLKR - finalCommissionLKR);
    }

    const payMethod = params.paymentMethod || b.payment_method;
    const completedStatus =
      b.service_type === 'Food Delivery' || b.service_type === 'Parcel Delivery'
        ? 'Delivered'
        : 'Completed';

    const activeSavingsPct = isRideService
      ? rideRates!.savingsPct
      : b.service_type === 'Parcel Delivery'
        ? Math.max(
          0,
          Math.min(
            100,
            Number(
              (
                await client.query<{ savings_pct?: string | number }>(
                  `SELECT savings_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
                )
              ).rows[0]?.savings_pct ?? 10
            )
          )
        )
        : Math.max(
          0,
          Math.min(
            100,
            Number(
              (
                await client.query<{ savings_pct?: string | number }>(
                  `SELECT savings_pct FROM delivery_config WHERE id = 'default' LIMIT 1`
                )
              ).rows[0]?.savings_pct ?? 10
            )
          )
        );

    await client.query(
      `UPDATE bookings
       SET status = $6,
           progress_step = 5,
           current_leg = 'completed',
           eta_mins = 0,
           elapsed_seconds = $2,
           subtotal_lkr = $3,
           total_paid_lkr = $4,
           savings_earned_lkr = $5,
           rider_earnings_lkr = $7,
           platform_commission_lkr = $8,
           return_completed_at = CASE WHEN trip_type = 'return' THEN NOW() ELSE return_completed_at END,
           share_token = NULL,
           share_expires_at = NULL,
           completed_at = NOW(),
           updated_at = NOW()
       WHERE id = $1`,
      [
        b.id,
        elapsedSeconds,
        finalSubtotalLKR,
        finalTotalLKR,
        finalSavingsLKR,
        completedStatus,
        finalRiderEarningsLKR,
        finalCommissionLKR,
      ]
    );

    await client.query(
      `UPDATE drivers
       SET total_trips = total_trips + 1, updated_at = NOW()
       WHERE id = $1`,
      [b.driver_id]
    );
    const drivingLimit = await recordCompletedTripDrivingSeconds(
      client,
      b.driver_id,
      elapsedSeconds
    );
    await releaseDriversToPool([b.driver_id], client);

    await captureBookingPayment(client, {
      bookingId: b.id,
      userId: b.customer_id,
      driverId: b.driver_id,
      paymentMethod: payMethod,
      totalAmountLkr: finalTotalLKR,
      riderEarningsLkr: finalRiderEarningsLKR,
      serviceType: b.service_type,
      bookingTitle: b.title,
      savingsEligibleAmountLkr:
        b.service_type === 'Food Delivery'
          ? Number(b.delivery_or_service_fee_lkr ?? 0)
          : finalTotalLKR,
      savingsEarnedLkr: finalSavingsLKR,
      savingsPct: activeSavingsPct,
      platformCommissionLkr: finalCommissionLKR,
      commissionPct: isRideService ? (rideRates?.platformCommissionPct ?? 10) : undefined,
    });

    return {
      ...b,
      drivingLimitReached: drivingLimit.limitReached,
      offlineCooldownUntil: drivingLimit.offlineCooldownUntil,
    };
  });

  await releaseDriversToPool([completed.driver_id]).catch(() => { });
  if (completed.drivingLimitReached) {
    await removeDriverFromGeoIndex(completed.driver_id, completed.driver_vehicle_type).catch(
      () => { }
    );
    ioInstance?.to(`driver:${completed.driver_id}`).emit('driver:driving_limit_reached', {
      driverId: completed.driver_id,
      cooldownUntil: completed.offlineCooldownUntil?.toISOString() ?? null,
    });
    void notifyUser({
      userId: params.driverUserId,
      bookingId: completed.id,
      roleTarget: 'driver',
      eventType: 'driving_limit_reached',
      title: '12-Hour Driving Limit Reached',
      body: 'For your safety, you have been placed offline for a mandatory 6-hour rest period.',
    });
  }

  const apiBooking = (await getBookingByIdForApi(completed.id))!;
  ioInstance?.to(`booking:${completed.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${completed.customer_id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`driver:${completed.driver_id}`).emit('booking:status:updated', apiBooking);
  if (completed.restaurant_id) {
    ioInstance?.to(`restaurant:${completed.restaurant_id}`).emit('merchant:order:updated', apiBooking);
    void notifyRestaurantOwner({
      restaurantId: completed.restaurant_id,
      bookingId: completed.id,
      eventType: 'food_delivered_merchant',
      title: 'Order Delivered',
      body: `Order ${completed.id} has been delivered to customer.`,
    });
  }
  if (completed.service_type === 'Food Delivery') {
    void notifyUser({
      userId: completed.customer_id,
      bookingId: completed.id,
      roleTarget: 'customer',
      eventType: 'food_delivered',
      title: 'Order Delivered',
      body: `Enjoy your meal! Order ${completed.id} was delivered.`,
    });
  }
  return apiBooking;
}

export async function cancelBooking(params: {
  bookingId: string;
  userId: string;
  reason?: string;
  adminOverride?: boolean;
}): Promise<BookingApiRecord> {
  const cancelled = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string | null;
      driver_user_id: string | null;
      driver_vehicle_type: string | null;
      driver_online: boolean | null;
      driver_lat: number | null;
      driver_lng: number | null;
      restaurant_id: string | null;
      restaurant_owner_id: string | null;
      service_type: string;
      booking_mode: string;
      vehicle_type: string | null;
      pickup_address: string;
      pickup_lat: number | null;
      pickup_lng: number | null;
      destination_address: string;
      dest_lat: number | null;
      dest_lng: number | null;
      estimated_distance_km: string;
      total_paid_lkr: number;
      payment_method: string;
      parcel_note: string | null;
      status: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, d.user_id AS driver_user_id,
              d.vehicle_type AS driver_vehicle_type, d.is_online AS driver_online,
              d.current_lat AS driver_lat, d.current_lng AS driver_lng,
              b.restaurant_id,
              r.owner_user_id AS restaurant_owner_id,
              b.service_type, b.booking_mode, b.vehicle_type,
              b.pickup_address, b.pickup_lat, b.pickup_lng,
              b.destination_address, b.dest_lat, b.dest_lng,
              b.estimated_distance_km, b.total_paid_lkr, b.payment_method, b.parcel_note, b.status
       FROM bookings b
       LEFT JOIN drivers d ON d.id = b.driver_id
       LEFT JOIN restaurants r ON r.id = b.restaurant_id
       WHERE b.id = $1
         AND (b.customer_id = $2 OR d.user_id = $2 OR r.owner_user_id = $2)
       FOR UPDATE OF b`,
      [params.bookingId, params.userId]
    );

    const b = res.rows[0];
    if (!b) throw new Error('Booking not found.');
    if (b.status === 'Completed' || b.status === 'Delivered') {
      throw new Error('Completed bookings cannot be cancelled.');
    }
    if (b.status === 'Cancelled') {
      return {
        ...b,
        wasRequeued: false,
        expiredDriverIds: [] as string[],
        settlementAction: 'voided' as const,
        capturedFeeLkr: 0,
        refundedLkr: 0,
      };
    }
    if (
      b.service_type === 'Food Delivery' &&
      b.status === 'On the Way' &&
      b.customer_id === params.userId &&
      b.restaurant_owner_id !== params.userId &&
      b.driver_user_id !== params.userId
    ) {
      throw new Error('Food order is already picked up and out for delivery; cancellation is not allowed after pickup.');
    }
    if (
      !params.adminOverride &&
      b.service_type === 'Parcel Delivery' &&
      ['On the Way', 'Delivery Failed', 'Return Initiated', 'Returned to Sender'].includes(b.status) &&
      b.customer_id === params.userId &&
      b.driver_user_id !== params.userId
    ) {
      throw new Error('Parcel has already been picked up; customer cancellation is not allowed after collection.');
    }

    // If the assigned driver cancels BEFORE picking up the passenger/parcel/food,
    // free the driver, mark their dispatch rejected, and automatically re-dispatch to the next eligible driver!
    const isDriverCancellingBeforePickup =
      b.driver_user_id === params.userId &&
      b.customer_id !== params.userId &&
      (b.status === 'Rider Assigned' || b.status === 'Arrived');

    if (isDriverCancellingBeforePickup && b.driver_id) {
      const nextStatus = b.service_type === 'Food Delivery' ? 'Preparing' : 'Searching';
      const nextStep = b.service_type === 'Food Delivery' ? 2 : 1;
      await client.query(
        `UPDATE bookings
         SET driver_id = NULL,
             status = $2,
             progress_step = $3,
             updated_at = NOW()
         WHERE id = $1`,
        [b.id, nextStatus, nextStep]
      );
      if (b.service_type === 'Parcel Delivery') {
        await client.query(
          `UPDATE parcel_deliveries
           SET lifecycle_stage = 'SEARCHING_FOR_RIDER', updated_at = NOW()
           WHERE booking_id = $1`,
          [b.id]
        );
        await recordParcelHistory({
          client,
          bookingId: b.id,
          fromStage: 'RIDER_ACCEPTED',
          toStage: 'RIDER_CANCELLED',
          actorUserId: params.userId,
          actorRole: 'driver',
          notes: params.reason?.trim() || 'Rider released parcel before pickup; re-dispatching.',
        });
      }
      await client.query(
        `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status, responded_at)
         VALUES ($1, $2, 0, 'rejected', NOW())
         ON CONFLICT (booking_id, driver_id)
         DO UPDATE SET status = 'rejected', responded_at = NOW()`,
        [b.id, b.driver_id]
      );
      await releaseDriversToPool([b.driver_id], client);
      return {
        ...b,
        status: nextStatus,
        wasRequeued: true,
        expiredDriverIds: [] as string[],
        settlementAction: 'voided' as const,
        capturedFeeLkr: 0,
        refundedLkr: 0,
      };
    }

    let cancelFeeLkr = 0;
    const isCashPayment = b.payment_method.toLowerCase().includes('cash');
    if (
      b.service_type === 'Parcel Delivery' &&
      (b.status === 'Rider Assigned' || b.status === 'Arrived') &&
      b.customer_id === params.userId
    ) {
      const hasStructuredParcel = await client.query<{ booking_id: string }>(
        `SELECT booking_id FROM parcel_deliveries WHERE booking_id = $1 LIMIT 1`,
        [b.id]
      );
      if (hasStructuredParcel.rows[0]) {
        const cfg = await getParcelConfig(client);
        cancelFeeLkr = isCashPayment
          ? 0
          : Math.min(b.total_paid_lkr, Math.max(0, cfg.cancel_fee_after_assign_lkr));
      }
    } else if (
      (b.service_type === 'Ride Booking' || b.service_type === 'Flexible Ride') &&
      b.status === 'Arrived' &&
      b.driver_id &&
      b.customer_id === params.userId &&
      !isCashPayment
    ) {
      // Industry standard: free cancel before arrival; arrival compensation fee only after driver arrives at pickup
      cancelFeeLkr = b.total_paid_lkr > 0 ? Math.min(b.total_paid_lkr, 100) : 100;
    }

    const settlement = await settleCancelledOrFailedPayment(client, {
      bookingId: b.id,
      totalAmountLkr: b.total_paid_lkr,
      cancellationFeeLkr: cancelFeeLkr,
      paymentMethod: b.payment_method,
      reasonNote: params.reason?.trim() || 'Cancelled by user',
    });

    const feeRiderShare =
      settlement.capturedFeeLkr > 0 && b.driver_id
        ? Math.round(settlement.capturedFeeLkr * 0.85)
        : 0;
    const feeCommission = Math.max(0, settlement.capturedFeeLkr - feeRiderShare);

    await client.query(
      `UPDATE bookings
       SET status = 'Cancelled',
           rider_earnings_lkr = $3,
           platform_commission_lkr = $4,
           eta_mins = 0,
           cancelled_reason = $2,
           share_token = NULL,
           share_expires_at = NULL,
           updated_at = NOW()
       WHERE id = $1`,
      [b.id, params.reason?.trim() || 'Cancelled by user', feeRiderShare, feeCommission]
    );

    if (b.service_type === 'Parcel Delivery') {
      await client.query(
        `UPDATE parcel_deliveries
         SET lifecycle_stage = 'CUSTOMER_CANCELLED', updated_at = NOW()
         WHERE booking_id = $1`,
        [b.id]
      );
      await recordParcelHistory({
        client,
        bookingId: b.id,
        fromStage: b.status,
        toStage: 'CUSTOMER_CANCELLED',
        actorUserId: params.userId,
        actorRole: 'customer',
        notes:
          settlement.action === 'fee_captured'
            ? `Cancelled after rider assignment (cancellation fee LKR ${settlement.capturedFeeLkr} captured; remaining hold released).`
            : settlement.action === 'refunded'
              ? `Cancelled after rider assignment (fee LKR ${settlement.capturedFeeLkr}, refund LKR ${settlement.refundedLkr}).`
              : (params.reason?.trim() || 'Cancelled by sender; payment authorization released.'),
      });
    }

    const expRes = await client.query<{ driver_id: string }>(
      `UPDATE ride_dispatches
       SET status = 'expired', responded_at = NOW()
       WHERE booking_id = $1 AND status = 'offered'
       RETURNING driver_id`,
      [b.id]
    );
    const expiredDriverIds = expRes.rows.map((r) => r.driver_id);

    const driversToRelease = [
      ...expiredDriverIds,
      ...(b.driver_id ? [b.driver_id] : []),
    ];
    await releaseDriversToPool(driversToRelease, client);

    return {
      ...b,
      status: 'Cancelled',
      wasRequeued: false,
      expiredDriverIds,
      settlementAction: settlement.action,
      capturedFeeLkr: settlement.capturedFeeLkr,
      refundedLkr: settlement.refundedLkr,
    };
  });

  const allReleasedDrivers = [
    ...cancelled.expiredDriverIds,
    ...(cancelled.driver_id ? [cancelled.driver_id] : []),
  ];
  await releaseDriversToPool(allReleasedDrivers).catch(() => { });

  for (const expDriverId of cancelled.expiredDriverIds) {
    ioInstance?.to(`driver:${expDriverId}`).emit('driver:ride:offer:closed', {
      bookingId: cancelled.id,
      reason: 'cancelled_by_customer',
    });
  }

  if (cancelled.wasRequeued) {
    await dispatchNextDriverForBooking(cancelled.id);
  }

  const apiBooking = (await getBookingByIdForApi(cancelled.id))!;
  ioInstance?.to(`booking:${cancelled.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${cancelled.customer_id}`).emit('booking:status:updated', apiBooking);
  if (cancelled.driver_user_id) {
    ioInstance?.to(`user:${cancelled.driver_user_id}`).emit('booking:status:updated', apiBooking);
  }
  if (cancelled.driver_id) {
    ioInstance?.to(`driver:${cancelled.driver_id}`).emit('booking:status:updated', apiBooking);
  }
  if (cancelled.restaurant_id) {
    ioInstance?.to(`restaurant:${cancelled.restaurant_id}`).emit('merchant:order:updated', apiBooking);
    void notifyRestaurantOwner({
      restaurantId: cancelled.restaurant_id,
      bookingId: cancelled.id,
      eventType: cancelled.wasRequeued ? 'food_driver_reassigned' : 'food_order_cancelled',
      title: cancelled.wasRequeued ? 'Driver Released Pickup' : 'Order Cancelled',
      body: cancelled.wasRequeued
        ? `Previous driver released order ${cancelled.id}; dispatching another rider.`
        : `Order ${cancelled.id} was cancelled.`,
    });
  }
  if (cancelled.status === 'Cancelled') {
    const cancelBody =
      cancelled.settlementAction === 'fee_captured'
        ? `Booking ${cancelled.id} was cancelled. Arrival fee of LKR ${cancelled.capturedFeeLkr} captured; remaining hold released.`
        : cancelled.settlementAction === 'refunded'
          ? `Booking ${cancelled.id} has been cancelled and LKR ${cancelled.refundedLkr} refunded.`
          : `Booking ${cancelled.id} was cancelled. Any authorized payment hold was released with no charge.`;
    void notifyUser({
      userId: cancelled.customer_id,
      bookingId: cancelled.id,
      roleTarget: 'customer',
      eventType: 'booking_cancelled',
      title: cancelled.settlementAction === 'refunded' ? 'Booking Cancelled & Refunded' : 'Booking Cancelled',
      body: cancelBody,
    });
  }
  return apiBooking;
}

export async function expireUnacceptedRestaurantOrders(params?: {
  bookingId?: string;
  timeoutSeconds?: number;
}): Promise<{ expiredCount: number }> {
  const timeoutSec = Math.max(
    5,
    params?.timeoutSeconds ?? env.restaurantAcceptTimeoutSeconds
  );
  const timedOutRows = await withTransaction(async (client) => {
    const values: unknown[] = [String(timeoutSec)];
    const extraFilter = params?.bookingId ? 'AND id = $2' : '';
    if (params?.bookingId) {
      values.push(params.bookingId);
    }

    const res = await client.query<{
      id: string;
      customer_id: string;
      restaurant_id: string | null;
      total_paid_lkr: number;
      payment_method: string;
    }>(
      `UPDATE bookings
       SET status = 'Cancelled',
           cancelled_reason = 'Restaurant did not accept order within configured timeout',
           eta_mins = 0,
           share_token = NULL,
           share_expires_at = NULL,
           updated_at = NOW()
       WHERE service_type = 'Food Delivery'
         AND status = 'Confirmed'
         AND driver_id IS NULL
         AND created_at <= NOW() - ($1 || ' seconds')::interval
         ${extraFilter}
       RETURNING id, customer_id, restaurant_id, total_paid_lkr, payment_method`,
      values
    );

    const enriched: Array<{
      id: string;
      customer_id: string;
      restaurant_id: string | null;
      action: 'voided' | 'fee_captured' | 'refunded';
    }> = [];
    for (const row of res.rows) {
      const settlement = await settleCancelledOrFailedPayment(client, {
        bookingId: row.id,
        totalAmountLkr: row.total_paid_lkr,
        cancellationFeeLkr: 0,
        paymentMethod: row.payment_method,
        reasonNote: 'Restaurant did not accept order within configured timeout',
      });
      enriched.push({
        id: row.id,
        customer_id: row.customer_id,
        restaurant_id: row.restaurant_id,
        action: settlement.action,
      });
    }
    return enriched;
  });

  for (const row of timedOutRows) {
    const apiBooking = await getBookingByIdForApi(row.id);
    if (apiBooking) {
      ioInstance?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
      ioInstance?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
      if (row.restaurant_id) {
        ioInstance?.to(`restaurant:${row.restaurant_id}`).emit('merchant:order:updated', apiBooking);
      }
    }
    void notifyUser({
      userId: row.customer_id,
      bookingId: row.id,
      roleTarget: 'customer',
      eventType: 'restaurant_accept_timeout',
      title: 'Order Auto-Cancelled',
      body:
        row.action === 'refunded'
          ? `Restaurant did not respond in time for ${row.id}. Full refund issued.`
          : `Restaurant did not respond in time for ${row.id}. Your payment hold was released with no charge.`,
    });
    if (row.restaurant_id) {
      void notifyRestaurantOwner({
        restaurantId: row.restaurant_id,
        bookingId: row.id,
        eventType: 'restaurant_accept_timeout_merchant',
        title: 'Missed Order Timed Out',
        body: `Order ${row.id} timed out awaiting acceptance.`,
      });
    }
  }

  return { expiredCount: timedOutRows.length };
}

export async function expandRideSearchVehicles(params: {
  bookingId: string;
  customerId: string;
  vehicleTypes: string[];
}): Promise<{
  booking: BookingApiRecord;
  dispatch: {
    dispatched: boolean;
    driverId: string | null;
    matchedRadiusKm: number;
    noDriverReason: string | null;
  };
  searchedVehicleTypes: string[];
}> {
  const uniqueTypes = Array.from(
    new Set(params.vehicleTypes.map((t) => normalizeVehicleCategory(t)))
  );
  if (uniqueTypes.length === 0) {
    throw new Error('Select at least one vehicle type.');
  }

  const bRes = await query<{
    id: string;
    customer_id: string;
    service_type: string;
    booking_mode: string;
    trip_type: string | null;
    status: string;
    driver_id: string | null;
    vehicle_type: string | null;
    pickup_lat: number | null;
    pickup_lng: number | null;
    estimated_distance_km: string | number | null;
    outbound_distance_km: string | number | null;
    return_distance_km: string | number | null;
    wait_minutes: number | null;
    discount_lkr: number | null;
  }>(
    `SELECT id, customer_id, service_type, booking_mode, trip_type, status, driver_id,
            vehicle_type, pickup_lat, pickup_lng, estimated_distance_km,
            outbound_distance_km, return_distance_km, wait_minutes, discount_lkr
     FROM bookings WHERE id = $1 LIMIT 1`,
    [params.bookingId]
  );
  const b = bRes.rows[0];
  if (!b) throw new Error('Booking not found.');
  if (b.customer_id !== params.customerId) throw new Error('Forbidden.');
  if (b.status !== 'Searching' || b.driver_id) {
    throw new Error(`Cannot change vehicle search while status is "${b.status}".`);
  }

  // Pick the best target vehicle type: if an available driver exists in any of the
  // selected types, prefer the nearest one; otherwise keep current if included or first selected.
  let chosenType =
    b.vehicle_type && uniqueTypes.includes(normalizeVehicleCategory(b.vehicle_type))
      ? normalizeVehicleCategory(b.vehicle_type)
      : uniqueTypes[0];

  if (b.pickup_lat !== null && b.pickup_lng !== null) {
    const nearbyAll = await findNearbyDrivers({
      lat: Number(b.pickup_lat),
      lng: Number(b.pickup_lng),
      radiusKm: env.dispatchMaxRadiusKm,
      serviceType: b.service_type,
      limit: 20,
      maxLocationAgeSeconds: env.driverLocationMaxAgeSeconds,
    });
    const bestMatch = nearbyAll.find((d) =>
      uniqueTypes.includes(normalizeVehicleCategory(d.vehicleType))
    );
    if (bestMatch) {
      chosenType = normalizeVehicleCategory(bestMatch.vehicleType);
    }
  }

  // Expire any stale pending offers from a previous vehicle type and update booking tier/fare
  await withTransaction(async (client) => {
    const expiredOffers = await client.query<{ driver_id: string }>(
      `UPDATE ride_dispatches
       SET status = 'expired', responded_at = NOW()
       WHERE booking_id = $1 AND status = 'offered'
       RETURNING driver_id`,
      [b.id]
    );
    if (expiredOffers.rows.length > 0) {
      await releaseDriversToPool(
        expiredOffers.rows.map((r) => r.driver_id),
        client
      );
    }

    if (chosenType !== b.vehicle_type) {
      const vRes = await client.query<VehicleTierRow>(
        'SELECT * FROM vehicle_types WHERE id = $1 LIMIT 1',
        [chosenType]
      );
      const vehicle = vRes.rows[0];
      if (vehicle && b.booking_mode === 'p2p') {
        const isParcelBooking = b.service_type === 'Parcel Delivery';
        const cfgRes = await client.query<{ savings_pct?: string | number }>(
          isParcelBooking
            ? `SELECT savings_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
            : `SELECT savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
        );
        const savingsPct = Math.max(
          0,
          Math.min(100, Number(cfgRes.rows[0]?.savings_pct ?? 10))
        );
        const outKm = Number(b.outbound_distance_km ?? b.estimated_distance_km ?? 1);
        const retKm = Number(b.return_distance_km ?? 0);
        const isRet = !isParcelBooking && b.trip_type === 'return' && retKm > 0;
        const fare = isRet
          ? calculateReturnTripFare(
            vehicle,
            outKm,
            retKm,
            null,
            Number(b.wait_minutes ?? 0),
            savingsPct
          )
          : calculatePointToPointFare(vehicle, outKm, isParcelBooking, null, savingsPct);
        const discount = Math.min(Number(b.discount_lkr ?? 0), fare.subtotalLKR);
        const totalPaid = Math.max(0, fare.subtotalLKR - discount);
        const newSavings = Math.round(totalPaid * (savingsPct / 100));
        await client.query(
          `UPDATE bookings
           SET vehicle_type = $2,
               subtotal_lkr = $3,
               total_paid_lkr = $4,
               savings_earned_lkr = $5,
               no_driver_reason = NULL,
               updated_at = NOW()
           WHERE id = $1`,
          [b.id, chosenType, fare.subtotalLKR, totalPaid, newSavings]
        );
      } else {
        await client.query(
          `UPDATE bookings
           SET vehicle_type = $2, no_driver_reason = NULL, updated_at = NOW()
           WHERE id = $1`,
          [b.id, chosenType]
        );
      }
    } else {
      await client.query(
        `UPDATE bookings SET no_driver_reason = NULL, updated_at = NOW() WHERE id = $1`,
        [b.id]
      );
    }
  });

  const dispatch = await dispatchNextDriverForBooking(b.id, {
    excludePreviousRejections: false,
  });
  const booking = (await getBookingByIdForApi(b.id))!;
  ioInstance?.to(`booking:${b.id}`).emit('booking:status:updated', booking);
  ioInstance?.to(`user:${b.customer_id}`).emit('booking:status:updated', booking);
  return { booking, dispatch, searchedVehicleTypes: uniqueTypes };
}
