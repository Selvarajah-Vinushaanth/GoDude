import { PoolClient } from 'pg';
import { Server as SocketIOServer } from 'socket.io';
import { env } from '../config/env.js';
import { query, withTransaction } from '../db/pool.js';
import { removeDriverFromGeoIndex, updateDriverGeoLocation } from './geo.service.js';

export type UnifiedDriverState =
  | 'OFFLINE'
  | 'AVAILABLE'
  | 'RESERVED'
  | 'ASSIGNED'
  | 'ON_RIDE'
  | 'ON_FOOD_DELIVERY'
  | 'ON_PARCEL_DELIVERY'
  | 'ON_TRIP'
  | 'UNAVAILABLE';

let ioInstance: SocketIOServer | null = null;

export function registerAvailabilityIo(io: SocketIOServer): void {
  ioInstance = io;
}

export function deriveBusyStateForBooking(
  serviceType: string | null | undefined,
  bookingStatus: string
): UnifiedDriverState {
  if (bookingStatus === 'On the Way') {
    if (serviceType === 'Food Delivery') return 'ON_FOOD_DELIVERY';
    if (serviceType === 'Parcel Delivery') return 'ON_PARCEL_DELIVERY';
    return 'ON_RIDE';
  }
  return 'ASSIGNED';
}

export function isBusyDriverState(state: string | null | undefined): boolean {
  return (
    state === 'RESERVED' ||
    state === 'ASSIGNED' ||
    state === 'ON_RIDE' ||
    state === 'ON_FOOD_DELIVERY' ||
    state === 'ON_PARCEL_DELIVERY' ||
    state === 'ON_TRIP'
  );
}

export interface RecalculatedDriverAvailability {
  driverId: string;
  userId: string;
  vehicleType: string;
  isOnline: boolean;
  isAvailable: boolean;
  driverState: UnifiedDriverState;
  activeBookingId: string | null;
  activeServiceType: string | null;
  currentLat: number | null;
  currentLng: number | null;
  lastLocationAt: string | null;
  isLocationFresh: boolean;
}

async function applyRecalculationOnClient(
  driverId: string,
  client: PoolClient,
  options?: { preserveUnavailable?: boolean }
): Promise<RecalculatedDriverAvailability | null> {
  const driverRes = await client.query<{
    id: string;
    user_id: string;
    vehicle_type: string;
    is_online: boolean;
    is_verified: boolean;
    vehicle_approved: boolean;
    driver_state: UnifiedDriverState;
    current_lat: number | null;
    current_lng: number | null;
    last_location_at: Date | null;
    is_location_fresh: boolean;
  }>(
    `SELECT id, user_id, vehicle_type, is_online, is_verified, vehicle_approved, driver_state,
            current_lat, current_lng, last_location_at,
            (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh
     FROM drivers
     WHERE id = $1
     FOR UPDATE`,
    [driverId, String(env.driverLocationMaxAgeSeconds)]
  );

  const driver = driverRes.rows[0];
  if (!driver) return null;

  const [activeBookingRes, activeOfferRes] = await Promise.all([
    client.query<{ id: string; service_type: string; status: string }>(
      `SELECT id, service_type, status
       FROM bookings
       WHERE driver_id = $1
         AND status IN ('Rider Assigned', 'Arrived', 'On the Way', 'Waiting for Return')
       ORDER BY updated_at DESC
       LIMIT 1`,
      [driverId]
    ),
    client.query<{ booking_id: string; service_type: string }>(
      `SELECT rd.booking_id, b.service_type
       FROM ride_dispatches rd
       JOIN bookings b ON b.id = rd.booking_id
       WHERE rd.driver_id = $1
         AND rd.status = 'offered'
         AND rd.reserved_until IS NOT NULL
         AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
         AND b.driver_id IS NULL
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Preparing', 'Ready for Pickup'))
         )
       ORDER BY rd.offered_at DESC
       LIMIT 1`,
      [driverId]
    ),
  ]);

  const activeBooking = activeBookingRes.rows[0];
  const activeOffer = activeOfferRes.rows[0];

  let nextState: UnifiedDriverState;
  let isAvailable = false;
  let activeBookingId: string | null = null;
  let activeServiceType: string | null = null;

  if (activeBooking) {
    nextState = deriveBusyStateForBooking(activeBooking.service_type, activeBooking.status);
    isAvailable = false;
    activeBookingId = activeBooking.id;
    activeServiceType = activeBooking.service_type;
  } else if (activeOffer) {
    nextState = 'RESERVED';
    isAvailable = false;
    activeBookingId = null;
    activeServiceType = activeOffer.service_type;
  } else if (!driver.is_verified || !driver.vehicle_approved) {
    nextState = driver.driver_state === 'UNAVAILABLE' ? 'UNAVAILABLE' : 'OFFLINE';
    isAvailable = false;
  } else if (!driver.is_online) {
    nextState = 'OFFLINE';
    isAvailable = false;
  } else if (options?.preserveUnavailable && driver.driver_state === 'UNAVAILABLE') {
    nextState = 'UNAVAILABLE';
    isAvailable = false;
  } else {
    nextState = 'AVAILABLE';
    isAvailable = true;
  }

  await client.query(
    `UPDATE drivers
     SET driver_state = $2,
         is_available = $3,
         active_booking_id = $4,
         active_service_type = $5,
         last_state_changed_at = CASE WHEN driver_state IS DISTINCT FROM $2 THEN NOW() ELSE last_state_changed_at END,
         updated_at = NOW()
     WHERE id = $1`,
    [driverId, nextState, isAvailable, activeBookingId, activeServiceType]
  );

  return {
    driverId: driver.id,
    userId: driver.user_id,
    vehicleType: driver.vehicle_type,
    isOnline: driver.is_online,
    isAvailable,
    driverState: nextState,
    activeBookingId,
    activeServiceType,
    currentLat: driver.current_lat !== null ? Number(driver.current_lat) : null,
    currentLng: driver.current_lng !== null ? Number(driver.current_lng) : null,
    lastLocationAt: driver.last_location_at ? new Date(driver.last_location_at).toISOString() : null,
    isLocationFresh: driver.is_location_fresh,
  };
}

export async function syncDriverGeoAndSockets(
  state: RecalculatedDriverAvailability
): Promise<void> {
  if (
    state.isOnline &&
    state.isAvailable &&
    state.driverState === 'AVAILABLE' &&
    state.activeBookingId === null &&
    state.currentLat !== null &&
    state.currentLng !== null &&
    state.isLocationFresh
  ) {
    await updateDriverGeoLocation({
      driverId: state.driverId,
      vehicleType: state.vehicleType,
      lat: state.currentLat,
      lng: state.currentLng,
      heading: 0,
      speedKmh: 0,
      isOnline: true,
      isAvailable: true,
      driverState: state.driverState,
      activeBookingId: null,
    }).catch(() => {});
  } else {
    await removeDriverFromGeoIndex(state.driverId, state.vehicleType).catch(() => {});
  }

  if (ioInstance) {
    const payload = {
      driverId: state.driverId,
      isOnline: state.isOnline,
      isAvailable: state.isAvailable,
      driverState: state.driverState,
      activeBookingId: state.activeBookingId,
      activeServiceType: state.activeServiceType,
      updatedAt: new Date().toISOString(),
    };
    ioInstance.to(`driver:${state.driverId}`).emit('driver:availability:updated', payload);
    ioInstance.to(`user:${state.userId}`).emit('driver:availability:updated', payload);
    ioInstance.to('admin:operations').emit('admin:driver:updated', payload);
  }
}

export async function recalculateDriverAvailability(
  driverId: string,
  client?: PoolClient,
  options?: { preserveUnavailable?: boolean }
): Promise<RecalculatedDriverAvailability | null> {
  if (client) {
    return applyRecalculationOnClient(driverId, client, options);
  }

  const result = await withTransaction(async (txClient) =>
    applyRecalculationOnClient(driverId, txClient, options)
  );
  if (result) {
    await syncDriverGeoAndSockets(result);
  }
  return result;
}

export async function recalculateManyDriversAvailability(
  driverIds: string[],
  client?: PoolClient
): Promise<RecalculatedDriverAvailability[]> {
  const uniqueIds = Array.from(new Set(driverIds.filter(Boolean)));
  const results: RecalculatedDriverAvailability[] = [];
  for (const id of uniqueIds) {
    const res = await recalculateDriverAvailability(id, client, { preserveUnavailable: true });
    if (res) results.push(res);
  }
  return results;
}

export async function syncDriverPoolSnapshot(driverId: string): Promise<void> {
  const res = await query<{
    id: string;
    user_id: string;
    vehicle_type: string;
    is_online: boolean;
    is_available: boolean;
    driver_state: UnifiedDriverState;
    active_booking_id: string | null;
    active_service_type: string | null;
    current_lat: number | null;
    current_lng: number | null;
    last_location_at: Date | null;
    is_location_fresh: boolean;
  }>(
    `SELECT id, user_id, vehicle_type, is_online, is_available, driver_state,
            active_booking_id, active_service_type, current_lat, current_lng, last_location_at,
            (last_location_at IS NOT NULL AND last_location_at >= NOW() - ($2 || ' seconds')::interval) AS is_location_fresh
     FROM drivers
     WHERE id = $1`,
    [driverId, String(env.driverLocationMaxAgeSeconds)]
  );
  const d = res.rows[0];
  if (!d) return;
  await syncDriverGeoAndSockets({
    driverId: d.id,
    userId: d.user_id,
    vehicleType: d.vehicle_type,
    isOnline: d.is_online,
    isAvailable: d.is_available,
    driverState: d.driver_state,
    activeBookingId: d.active_booking_id,
    activeServiceType: d.active_service_type,
    currentLat: d.current_lat !== null ? Number(d.current_lat) : null,
    currentLng: d.current_lng !== null ? Number(d.current_lng) : null,
    lastLocationAt: d.last_location_at ? new Date(d.last_location_at).toISOString() : null,
    isLocationFresh: d.is_location_fresh,
  });
}
