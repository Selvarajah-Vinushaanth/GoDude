import crypto from 'node:crypto';
import { Server as SocketIOServer } from 'socket.io';
import { query, withTransaction } from '../db/pool.js';
import {
  calculateHaversineKm,
  computeRoute,
  findNearbyDrivers,
  validateGpsBreadcrumb,
} from './geo.service.js';
import {
  calculateFlexibleRideFare,
  calculatePointToPointFare,
  isPromoOfferExpired,
  PromoOfferRow,
  VehicleTierRow,
} from './pricing.service.js';
import { BookingApiRecord, getBookingByIdForApi } from './bookings.service.js';

let ioInstance: SocketIOServer | null = null;

export function registerSocketIo(io: SocketIOServer): void {
  ioInstance = io;
}

export function getSocketIo(): SocketIOServer | null {
  return ioInstance;
}

export function generateBookingRef(prefix: 'RID' | 'PAR' | 'FLX' | 'ORD'): string {
  const num = crypto.randomInt(100000, 999999);
  return `${prefix}-GD-${num}`;
}

export async function createRideBooking(params: {
  customerId: string;
  bookingMode: 'p2p' | 'flexible';
  isParcel: boolean;
  vehicleType: 'bike' | 'tuktuk' | 'car';
  pickupAddress: string;
  pickupLat: number;
  pickupLng: number;
  destinationAddress?: string;
  destLat?: number;
  destLng?: number;
  parcelNote?: string;
  paymentMethod: string;
  promoCode?: string;
}): Promise<{
  booking: BookingApiRecord;
  dispatchedDriversCount: number;
}> {
  const vehicleRes = await query<VehicleTierRow>(
    'SELECT * FROM vehicle_types WHERE id = $1',
    [params.vehicleType]
  );
  const vehicle = vehicleRes.rows[0];
  if (!vehicle) {
    throw new Error(`Unsupported vehicle type: ${params.vehicleType}`);
  }

  let promoOffer: PromoOfferRow | null = null;
  if (params.promoCode?.trim()) {
    const promoRes = await query<PromoOfferRow>(
      `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until
       FROM promotional_offers
       WHERE UPPER(promo_code) = UPPER($1)`,
      [params.promoCode.trim()]
    );
    promoOffer = promoRes.rows[0] ?? null;
    if (!promoOffer) {
      throw new Error(`Promo code "${params.promoCode.trim()}" is invalid.`);
    }
    if (isPromoOfferExpired(promoOffer.valid_until)) {
      throw new Error(`Promo code "${promoOffer.promo_code}" has expired.`);
    }
  }

  let routeDistanceKm = 0;
  let routeEtaMins = vehicle.eta_mins;
  let polyline: Array<{ lat: number; lng: number }> = [
    { lat: params.pickupLat, lng: params.pickupLng },
  ];

  let subtotalLKR = vehicle.base_fare_lkr;
  let serviceFeeLKR = 0;
  let discountLKR = 0;
  let totalPaidLKR = vehicle.base_fare_lkr;
  let savingsEarnedLKR = Math.round(vehicle.base_fare_lkr * 0.1);

  if (params.bookingMode === 'p2p') {
    if (params.destLat === undefined || params.destLng === undefined) {
      throw new Error('Destination coordinates are required for Point-to-Point bookings.');
    }
    const route = await computeRoute(
      params.pickupLat,
      params.pickupLng,
      params.destLat,
      params.destLng
    );
    routeDistanceKm = route.distanceKm;
    routeEtaMins = route.estimatedMinutes;
    polyline = route.polyline;

    const fare = calculatePointToPointFare(
      vehicle,
      routeDistanceKm,
      params.isParcel,
      promoOffer
    );
    subtotalLKR = fare.subtotalLKR;
    serviceFeeLKR = fare.parcelHandlingFeeLKR;
    discountLKR = fare.discountLKR;
    totalPaidLKR = fare.totalFareLKR;
    savingsEarnedLKR = fare.savingsAllocationLKR;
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
        : `Ride · ${vehicle.name}`;

  const destLabel =
    params.bookingMode === 'flexible'
      ? 'Flexible Open Destination'
      : params.destinationAddress || 'Selected Pin';

  const subtitle =
    params.bookingMode === 'flexible'
      ? `${params.pickupAddress.split(',')[0]} · Metered Open Trip`
      : `${params.pickupAddress.split(',')[0]} → ${destLabel.split(',')[0]}`;

  const itemsSummary: string[] =
    params.bookingMode === 'flexible'
      ? ['Mode: Flexible GPS-Metered Ride (Open Destination)']
      : [
          `Mode: Point-to-Point (${routeDistanceKm} km, ~${routeEtaMins} mins)`,
          ifNote(params.isParcel, params.parcelNote),
        ].filter((x): x is string => Boolean(x));

  await withTransaction(async (client) => {
    await client.query(
      `INSERT INTO bookings (
        id, customer_id, service_type, booking_mode, title, subtitle, status, progress_step,
        payment_method, payment_status, pickup_address, pickup_lat, pickup_lng,
        destination_address, dest_lat, dest_lng, vehicle_type, parcel_note, route_polyline,
        subtotal_lkr, delivery_or_service_fee_lkr, discount_lkr, total_paid_lkr,
        savings_earned_lkr, eta_mins, estimated_distance_km, items_summary
      ) VALUES (
        $1, $2, $3, $4, $5, $6, 'Searching', 1,
        $7, $8, $9, $10, $11,
        $12, $13, $14, $15, $16, $17::jsonb,
        $18, $19, $20, $21,
        $22, $23, $24, $25::jsonb
      )`,
      [
        bookingId,
        params.customerId,
        serviceType,
        params.bookingMode,
        title,
        subtitle,
        params.paymentMethod,
        params.bookingMode === 'flexible' ? 'Authorized (Metered)' : 'Paid (Verified)',
        params.pickupAddress,
        params.pickupLat,
        params.pickupLng,
        destLabel,
        params.destLat ?? null,
        params.destLng ?? null,
        params.vehicleType,
        params.parcelNote?.trim() || null,
        JSON.stringify(polyline),
        subtotalLKR,
        serviceFeeLKR,
        discountLKR,
        totalPaidLKR,
        savingsEarnedLKR,
        routeEtaMins,
        routeDistanceKm,
        JSON.stringify(itemsSummary),
      ]
    );

    if (params.bookingMode === 'p2p') {
      await client.query(
        `INSERT INTO payment_transactions (booking_id, user_id, method, amount_lkr, status, idempotency_key)
         VALUES ($1, $2, $3, $4, 'verified', $5)`,
        [bookingId, params.customerId, params.paymentMethod, totalPaidLKR, `pay-${bookingId}`]
      );
    }
  });

  // Progressive distance-ring driver discovery:
  // Ring 1: 5 km (exact vehicle type)
  // Ring 2: 15 km (exact vehicle type)
  // Ring 3: 25 km (same city/district radius, exact vehicle type then any vehicle tier)
  let candidates = await findNearbyDrivers({
    lat: params.pickupLat,
    lng: params.pickupLng,
    radiusKm: 5,
    vehicleType: params.vehicleType,
    limit: 10,
  });

  if (candidates.length === 0) {
    candidates = await findNearbyDrivers({
      lat: params.pickupLat,
      lng: params.pickupLng,
      radiusKm: 15,
      vehicleType: params.vehicleType,
      limit: 10,
    });
  }

  if (candidates.length === 0) {
    candidates = await findNearbyDrivers({
      lat: params.pickupLat,
      lng: params.pickupLng,
      radiusKm: 25,
      vehicleType: params.vehicleType,
      limit: 10,
    });
  }

  if (candidates.length === 0) {
    candidates = await findNearbyDrivers({
      lat: params.pickupLat,
      lng: params.pickupLng,
      radiusKm: 25,
      limit: 10,
    });
  }

  // Ring 4 fallback: if 0 online drivers exist within 25 km (e.g. desktop test with default city or single online driver),
  // expand to islandwide online & available drivers sorted by road/geodesic distance
  if (candidates.length === 0) {
    candidates = await findNearbyDrivers({
      lat: params.pickupLat,
      lng: params.pickupLng,
      radiusKm: 500,
      limit: 10,
    });
  }

  for (const d of candidates) {
    await query(
      `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status)
       VALUES ($1, $2, $3, 'offered')
       ON CONFLICT (booking_id, driver_id) DO NOTHING`,
      [bookingId, d.driverId, d.distanceKm]
    );

    ioInstance?.to(`driver:${d.driverId}`).emit('driver:ride:offer', {
      bookingId,
      serviceType,
      bookingMode: params.bookingMode,
      vehicleType: params.vehicleType,
      pickupAddress: params.pickupAddress,
      pickupLat: params.pickupLat,
      pickupLng: params.pickupLng,
      destinationAddress: destLabel,
      destLat: params.destLat ?? null,
      destLng: params.destLng ?? null,
      distanceKm: routeDistanceKm,
      estimatedFareLKR: totalPaidLKR,
      distanceToPickupKm: d.distanceKm,
      etaMins: d.etaMins,
      parcelNote: params.parcelNote ?? null,
    });
  }

  const booking = (await getBookingByIdForApi(bookingId))!;
  ioInstance?.to(`user:${params.customerId}`).emit('booking:status:updated', booking);

  return { booking, dispatchedDriversCount: candidates.length };
}

function ifNote(isParcel: boolean, note?: string): string | null {
  if (!isParcel || !note?.trim()) return null;
  return `Parcel Note: ${note.trim()}`;
}

export async function acceptRideDispatch(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const booking = await withTransaction(async (client) => {
    const driverRes = await client.query<{
      id: string;
      vehicle_type: string;
      current_lat: number | null;
      current_lng: number | null;
    }>('SELECT id, vehicle_type, current_lat, current_lng FROM drivers WHERE user_id = $1 FOR UPDATE', [
      params.driverUserId,
    ]);
    const driver = driverRes.rows[0];
    if (!driver) {
      throw new Error('Driver profile not found. Please register as a driver first.');
    }

    const updated = await client.query<{
      id: string;
      customer_id: string;
      pickup_lat: number | null;
      pickup_lng: number | null;
    }>(
      `UPDATE bookings
       SET driver_id = $2,
           status = 'Rider Assigned',
           progress_step = 3,
           updated_at = NOW()
       WHERE id = $1
         AND driver_id IS NULL
         AND (
           status = 'Searching'
           OR (service_type = 'Food Delivery' AND status IN ('Confirmed', 'Preparing', 'Ready for Pickup', 'Rider Assigned'))
         )
       RETURNING id, customer_id, pickup_lat, pickup_lng`,
      [params.bookingId, driver.id]
    );

    if (updated.rowCount === 0) {
      throw new Error('Ride was already accepted by another driver or cancelled.');
    }

    await client.query(
      `UPDATE drivers SET is_available = FALSE, updated_at = NOW() WHERE id = $1`,
      [driver.id]
    );

    await client.query(
      `UPDATE ride_dispatches
       SET status = CASE WHEN driver_id = $2 THEN 'accepted' ELSE 'expired' END,
           responded_at = NOW()
       WHERE booking_id = $1`,
      [params.bookingId, driver.id]
    );

    if (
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
      const etaToPickup = Math.max(2, Math.round((distKm / 24) * 60) + 1);
      await client.query('UPDATE bookings SET eta_mins = $2 WHERE id = $1', [
        params.bookingId,
        etaToPickup,
      ]);
    }

    return updated.rows[0];
  });

  const apiBooking = (await getBookingByIdForApi(booking.id))!;
  ioInstance?.to(`booking:${booking.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${booking.customer_id}`).emit('booking:status:updated', apiBooking);
  return apiBooking;
}

export async function rejectRideDispatch(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<{ rejected: boolean; reofferedCount: number }> {
  const driverRes = await query<{ id: string }>(
    'SELECT id FROM drivers WHERE user_id = $1 LIMIT 1',
    [params.driverUserId]
  );
  const driver = driverRes.rows[0];
  if (!driver) {
    throw new Error('Driver profile not found.');
  }

  await query(
    `UPDATE ride_dispatches
     SET status = 'rejected', responded_at = NOW()
     WHERE booking_id = $1 AND driver_id = $2 AND status = 'offered'`,
    [params.bookingId, driver.id]
  );

  // If no remaining offered dispatches exist and booking is still unassigned, expand radius to 25km
  const remainingRes = await query<{ cnt: string }>(
    `SELECT COUNT(*) AS cnt FROM ride_dispatches WHERE booking_id = $1 AND status = 'offered'`,
    [params.bookingId]
  );
  const remaining = Number(remainingRes.rows[0]?.cnt ?? 0);
  let reofferedCount = 0;

  if (remaining === 0) {
    const bRes = await query<{
      id: string;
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
      parcel_note: string | null;
      driver_id: string | null;
      status: string;
    }>('SELECT * FROM bookings WHERE id = $1 LIMIT 1', [params.bookingId]);
    const b = bRes.rows[0];
    if (b && !b.driver_id && b.pickup_lat !== null && b.pickup_lng !== null && b.status !== 'Cancelled') {
      const candidates = await findNearbyDrivers({
        lat: Number(b.pickup_lat),
        lng: Number(b.pickup_lng),
        radiusKm: 25,
        vehicleType: b.vehicle_type ?? undefined,
        limit: 12,
      });
      for (const d of candidates) {
        if (d.driverId === driver.id) continue;
        const ins = await query(
          `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status)
           VALUES ($1, $2, $3, 'offered')
           ON CONFLICT (booking_id, driver_id) DO NOTHING
           RETURNING id`,
          [b.id, d.driverId, d.distanceKm]
        );
        if ((ins.rowCount ?? 0) > 0) {
          reofferedCount++;
          ioInstance?.to(`driver:${d.driverId}`).emit('driver:ride:offer', {
            bookingId: b.id,
            serviceType: b.service_type,
            bookingMode: b.booking_mode,
            vehicleType: b.vehicle_type,
            pickupAddress: b.pickup_address,
            pickupLat: Number(b.pickup_lat),
            pickupLng: Number(b.pickup_lng),
            destinationAddress: b.destination_address,
            destLat: b.dest_lat ? Number(b.dest_lat) : null,
            destLng: b.dest_lng ? Number(b.dest_lng) : null,
            distanceKm: Number(b.estimated_distance_km),
            estimatedFareLKR: b.total_paid_lkr,
            distanceToPickupKm: d.distanceKm,
            etaMins: d.etaMins,
            parcelNote: b.parcel_note,
          });
        }
      }
    }
  }

  return { rejected: true, reofferedCount };
}

export async function markDriverArrived(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const res = await query<{ id: string; customer_id: string }>(
    `UPDATE bookings b
     SET status = 'Arrived', progress_step = 3, eta_mins = 0, updated_at = NOW()
     FROM drivers d
     WHERE b.id = $1 AND b.driver_id = d.id AND d.user_id = $2
       AND b.status IN ('Rider Assigned', 'Preparing', 'Ready for Pickup')
     RETURNING b.id, b.customer_id`,
    [params.bookingId, params.driverUserId]
  );

  if (res.rowCount === 0) {
    throw new Error('Cannot mark arrived: invalid booking state or driver mismatch.');
  }

  const booking = (await getBookingByIdForApi(params.bookingId))!;
  ioInstance?.to(`booking:${booking.id}`).emit('booking:status:updated', booking);
  ioInstance?.to(`user:${res.rows[0].customer_id}`).emit('booking:status:updated', booking);
  return booking;
}

export async function startRideTrip(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const booking = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      current_lat: number | null;
      current_lng: number | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
    }>(
      `UPDATE bookings b
       SET status = 'On the Way',
           progress_step = 4,
           started_at = NOW(),
           actual_distance_km = 0,
           updated_at = NOW()
       FROM drivers d
       WHERE b.id = $1 AND b.driver_id = d.id AND d.user_id = $2
         AND b.status IN ('Rider Assigned', 'Arrived')
       RETURNING b.id, b.customer_id, b.driver_id, d.current_lat, d.current_lng, b.pickup_lat, b.pickup_lng`,
      [params.bookingId, params.driverUserId]
    );

    if (res.rowCount === 0) {
      throw new Error('Cannot start trip: invalid booking state or driver mismatch.');
    }

    const row = res.rows[0];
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

  const apiBooking = (await getBookingByIdForApi(booking.id))!;
  ioInstance?.to(`booking:${booking.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${booking.customer_id}`).emit('booking:status:updated', apiBooking);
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
      dest_lat: number | null;
      dest_lng: number | null;
      actual_distance_km: string;
      total_paid_lkr: number;
      savings_earned_lkr: number;
      started_at: Date | null;
    }>(
      `SELECT id, customer_id, status, booking_mode, vehicle_type, dest_lat, dest_lng,
              actual_distance_km, total_paid_lkr, savings_earned_lkr, started_at
       FROM bookings
       WHERE id = $1 AND driver_id = $2 AND status = 'On the Way'
       FOR UPDATE`,
      [params.bookingId, params.driverId]
    );

    const booking = bRes.rows[0];
    if (!booking) {
      return null;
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

    if (booking.booking_mode === 'flexible' && booking.vehicle_type) {
      const vRes = await client.query<VehicleTierRow>(
        'SELECT * FROM vehicle_types WHERE id = $1',
        [booking.vehicle_type]
      );
      if (vRes.rows[0]) {
        const flex = calculateFlexibleRideFare(
          vRes.rows[0],
          newCumulativeKm,
          elapsedSeconds
        );
        runningTotalLKR = flex.runningTotalLKR;
        estimatedSavingsLKR = flex.estimatedSavingsLKR;
      }
    } else if (booking.dest_lat !== null && booking.dest_lng !== null) {
      const remKm = calculateHaversineKm(
        params.lat,
        params.lng,
        Number(booking.dest_lat),
        Number(booking.dest_lng)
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
      reason: 'Booking is not currently in progress',
      actualDistanceKm: 0,
      elapsedSeconds: 0,
      runningTotalLKR: 0,
      estimatedSavingsLKR: 0,
      etaMins: 0,
    };
  }

  ioInstance?.to(`booking:${params.bookingId}`).emit('booking:location:updated', {
    bookingId: params.bookingId,
    driverId: params.driverId,
    lat: params.lat,
    lng: params.lng,
    heading: params.heading,
    speedKmh: params.speedKmh,
    actualDistanceKm: result.actualDistanceKm,
    elapsedSeconds: result.elapsedSeconds,
    runningTotalLKR: result.runningTotalLKR,
    estimatedSavingsLKR: result.estimatedSavingsLKR,
    etaMins: result.etaMins,
  });

  return {
    accepted: result.accepted,
    reason: result.reason,
    actualDistanceKm: result.actualDistanceKm,
    elapsedSeconds: result.elapsedSeconds,
    runningTotalLKR: result.runningTotalLKR,
    estimatedSavingsLKR: result.estimatedSavingsLKR,
    etaMins: result.etaMins,
  };
}

export async function completeRideTrip(params: {
  bookingId: string;
  driverUserId: string;
  paymentMethod?: string;
}): Promise<BookingApiRecord> {
  const completed = await withTransaction(async (client) => {
    const bRes = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      service_type: string;
      booking_mode: string;
      vehicle_type: string | null;
      status: string;
      payment_method: string;
      subtotal_lkr: number;
      total_paid_lkr: number;
      savings_earned_lkr: number;
      actual_distance_km: string;
      estimated_distance_km: string;
      started_at: Date | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.service_type, b.booking_mode, b.vehicle_type,
              b.status, b.payment_method, b.subtotal_lkr, b.total_paid_lkr, b.savings_earned_lkr,
              b.actual_distance_km, b.estimated_distance_km, b.started_at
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
    if (b.status !== 'On the Way' && b.status !== 'Arrived' && b.status !== 'Rider Assigned') {
      throw new Error(`Cannot complete ride in status "${b.status}".`);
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

    if (b.booking_mode === 'flexible' && b.vehicle_type) {
      const vRes = await client.query<VehicleTierRow>(
        'SELECT * FROM vehicle_types WHERE id = $1',
        [b.vehicle_type]
      );
      if (vRes.rows[0]) {
        const flex = calculateFlexibleRideFare(
          vRes.rows[0],
          distanceKm,
          elapsedSeconds
        );
        finalTotalLKR = flex.runningTotalLKR;
        finalSubtotalLKR = flex.runningTotalLKR;
        finalSavingsLKR = flex.estimatedSavingsLKR;
      }
    }

    const payMethod = params.paymentMethod || b.payment_method;
    const completedStatus =
      b.service_type === 'Food Delivery' || b.service_type === 'Parcel Delivery'
        ? 'Delivered'
        : 'Completed';

    await client.query(
      `UPDATE bookings
       SET status = $7,
           progress_step = 5,
           eta_mins = 0,
           elapsed_seconds = $2,
           subtotal_lkr = $3,
           total_paid_lkr = $4,
           savings_earned_lkr = $5,
           payment_method = $6,
           payment_status = 'Paid (Verified)',
           completed_at = NOW(),
           updated_at = NOW()
       WHERE id = $1`,
      [
        b.id,
        elapsedSeconds,
        finalSubtotalLKR,
        finalTotalLKR,
        finalSavingsLKR,
        payMethod,
        completedStatus,
      ]
    );

    await client.query(
      `UPDATE drivers
       SET is_available = TRUE, total_trips = total_trips + 1, updated_at = NOW()
       WHERE id = $1`,
      [b.driver_id]
    );

    if (b.booking_mode === 'flexible') {
      await client.query(
        `INSERT INTO payment_transactions (booking_id, user_id, method, amount_lkr, status, idempotency_key)
         VALUES ($1, $2, $3, $4, 'verified', $5)
         ON CONFLICT (idempotency_key) DO NOTHING`,
        [b.id, b.customer_id, payMethod, finalTotalLKR, `pay-${b.id}`]
      );
    }

    // Credit 10% Savings Wallet atomically for rides/parcels (food orders credit 'credit_order' at order creation)
    if (finalSavingsLKR > 0 && b.service_type !== 'Food Delivery') {
      const savId = `SAV-${crypto.randomInt(100000, 999999)}`;
      await client.query(
        `INSERT INTO savings_transactions (
          id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status
        ) VALUES ($1, $2, 'credit_ride', $3, $4, $5, $6, 'Completed')
        ON CONFLICT (reference_id, type, user_id) DO NOTHING`,
        [
          savId,
          b.customer_id,
          `10% Savings · ${b.service_type}`,
          b.id,
          finalSubtotalLKR,
          finalSavingsLKR,
        ]
      );
    }

    return b;
  });

  const apiBooking = (await getBookingByIdForApi(completed.id))!;
  ioInstance?.to(`booking:${completed.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${completed.customer_id}`).emit('booking:status:updated', apiBooking);
  return apiBooking;
}

export async function cancelBooking(params: {
  bookingId: string;
  userId: string;
  reason?: string;
}): Promise<BookingApiRecord> {
  let reassignedDriverCandidates: Array<{ driverId: string; distanceKm: number; etaMins: number }> = [];

  const cancelled = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string | null;
      driver_user_id: string | null;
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
      parcel_note: string | null;
      status: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, d.user_id AS driver_user_id,
              r.owner_user_id AS restaurant_owner_id,
              b.service_type, b.booking_mode, b.vehicle_type,
              b.pickup_address, b.pickup_lat, b.pickup_lng,
              b.destination_address, b.dest_lat, b.dest_lng,
              b.estimated_distance_km, b.total_paid_lkr, b.parcel_note, b.status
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
    if (b.status === 'Cancelled') return b;

    // If the assigned driver cancels BEFORE picking up the passenger/parcel/food,
    // free the driver and automatically re-queue the booking for other nearby drivers!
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
      await client.query(
        'UPDATE drivers SET is_available = TRUE, updated_at = NOW() WHERE id = $1',
        [b.driver_id]
      );
      await client.query(
        `UPDATE ride_dispatches
         SET status = 'rejected', responded_at = NOW()
         WHERE booking_id = $1 AND driver_id = $2`,
        [b.id, b.driver_id]
      );
      return { ...b, status: nextStatus, wasRequeued: true };
    }

    await client.query(
      `UPDATE bookings
       SET status = 'Cancelled',
           payment_status = 'Refunded',
           eta_mins = 0,
           cancelled_reason = $2,
           updated_at = NOW()
       WHERE id = $1`,
      [b.id, params.reason?.trim() || 'Cancelled by user']
    );

    await client.query(
      `UPDATE payment_transactions SET status = 'refunded' WHERE booking_id = $1`,
      [b.id]
    );

    await client.query(
      `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW() WHERE booking_id = $1 AND status = 'offered'`,
      [b.id]
    );

    // Reverse any pre-credited food order savings when order is cancelled
    await client.query(
      `DELETE FROM savings_transactions WHERE reference_id = $1 AND type IN ('credit_order', 'credit_ride')`,
      [b.id]
    );

    if (b.driver_id) {
      await client.query(
        'UPDATE drivers SET is_available = TRUE, updated_at = NOW() WHERE id = $1',
        [b.driver_id]
      );
    }

    return { ...b, status: 'Cancelled', wasRequeued: false };
  });

  if ((cancelled as { wasRequeued?: boolean }).wasRequeued && cancelled.pickup_lat !== null && cancelled.pickup_lng !== null) {
    const nearby = await findNearbyDrivers({
      lat: Number(cancelled.pickup_lat),
      lng: Number(cancelled.pickup_lng),
      radiusKm: 15,
      vehicleType: cancelled.vehicle_type ?? undefined,
      limit: 10,
    });
    reassignedDriverCandidates = nearby.filter((d) => d.driverId !== cancelled.driver_id);
    for (const d of reassignedDriverCandidates) {
      await query(
        `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status)
         VALUES ($1, $2, $3, 'offered')
         ON CONFLICT (booking_id, driver_id) DO NOTHING`,
        [cancelled.id, d.driverId, d.distanceKm]
      );
      ioInstance?.to(`driver:${d.driverId}`).emit('driver:ride:offer', {
        bookingId: cancelled.id,
        serviceType: cancelled.service_type,
        bookingMode: cancelled.booking_mode,
        vehicleType: cancelled.vehicle_type,
        pickupAddress: cancelled.pickup_address,
        pickupLat: Number(cancelled.pickup_lat),
        pickupLng: Number(cancelled.pickup_lng),
        destinationAddress: cancelled.destination_address,
        destLat: cancelled.dest_lat ? Number(cancelled.dest_lat) : null,
        destLng: cancelled.dest_lng ? Number(cancelled.dest_lng) : null,
        distanceKm: Number(cancelled.estimated_distance_km),
        estimatedFareLKR: cancelled.total_paid_lkr,
        distanceToPickupKm: d.distanceKm,
        etaMins: d.etaMins,
        parcelNote: cancelled.parcel_note,
      });
    }
  }

  const apiBooking = (await getBookingByIdForApi(cancelled.id))!;
  ioInstance?.to(`booking:${cancelled.id}`).emit('booking:status:updated', apiBooking);
  ioInstance?.to(`user:${cancelled.customer_id}`).emit('booking:status:updated', apiBooking);
  return apiBooking;
}
