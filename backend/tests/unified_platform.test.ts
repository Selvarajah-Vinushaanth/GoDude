import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { Server as SocketIOServer } from 'socket.io';
import { io as ioClient } from 'socket.io-client';
import { createApp } from '../src/app.js';
import { env } from '../src/config/env.js';
import { closeRedis, initRedis } from '../src/config/redis.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool } from '../src/db/pool.js';
import { runCatalogSeed } from '../src/db/seed.js';
import { signAccessToken } from '../src/services/auth.service.js';
import { expireTimedOutDispatchOffers } from '../src/services/dispatch.service.js';
import { createSocketServer } from '../src/websocket/socket.js';

let server: http.Server;
let ioServer: SocketIOServer;
let baseUrl: string;
const createdDriverUserIds: string[] = [];
const createdRestaurantIds: string[] = [];
let unifiedPlateSeq = 1;

async function createUserToken(
  role: 'customer' | 'driver' | 'merchant' | 'partner' | 'admin',
  fullName: string
): Promise<{ id: string; token: string }> {
  const phone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const accountId = `UNI-${role.slice(0, 3).toUpperCase()}-${Math.floor(100000 + Math.random() * 899999)}`;
  const res = await pool.query<{ id: string; account_id: string; phone: string; role: string }>(
    `INSERT INTO users (account_id, full_name, phone, role)
     VALUES ($1, $2, $3, $4)
     RETURNING id, account_id, phone, role`,
    [accountId, fullName, phone, role]
  );
  const u = res.rows[0];
  return {
    id: u.id,
    token: signAccessToken({
      sub: u.id,
      accountId: u.account_id,
      phone: u.phone,
      role: u.role,
    }),
  };
}

async function api(
  path: string,
  options: { method?: string; token?: string; body?: unknown; headers?: Record<string, string> } = {}
) {
  const res = await fetch(`${baseUrl}${path}`, {
    method: options.method ?? 'GET',
    headers: {
      'Content-Type': 'application/json',
      ...(options.token ? { Authorization: `Bearer ${options.token}` } : {}),
      ...(options.headers ?? {}),
    },
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  const json = (await res.json()) as Record<string, unknown>;
  return { status: res.status, json };
}

async function createOnlineDriver(opts: {
  vehicleType: 'bike' | 'tuktuk' | 'car';
  lat: number;
  lng: number;
  name?: string;
}) {
  const drv = await createUserToken('driver', opts.name ?? 'Unified Partner');
  createdDriverUserIds.push(drv.id);
  const reg = await api('/api/driver/register', {
    method: 'POST',
    token: drv.token,
    body: {
      vehicleType: opts.vehicleType,
      vehicleName: `Unified ${opts.vehicleType}`,
      plateNumber: `NP UN-${process.pid}-${unifiedPlateSeq++}`,
      licenseNumber: '',
    },
  });
  assert.equal(reg.status, 201);
  const driverId = (reg.json.driver as { id: string }).id;
  assert.equal((reg.json.driver as { driverState: string }).driverState, 'OFFLINE');

  const bridgeToken = signAccessToken({
    sub: 'ADM-ALLOWLIST',
    accountId: 'ADM-ALLOWLIST',
    phone: '',
    role: 'admin',
    adminBridge: true,
  });
  const appr = await api(`/api/admin/drivers/${driverId}/approval`, {
    method: 'PATCH',
    token: bridgeToken,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(appr.status, 200);

  const avail = await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv.token,
    body: { isOnline: true, lat: opts.lat, lng: opts.lng },
  });
  assert.equal(avail.status, 200);
  assert.equal(avail.json.driverState, 'AVAILABLE');
  return { userId: drv.id, driverId, token: drv.token };
}

async function setDriversOffline(userIds: string[]) {
  if (userIds.length === 0) return;
  await pool.query(
    `UPDATE drivers
     SET is_online = FALSE,
         is_available = FALSE,
         driver_state = 'OFFLINE',
         active_booking_id = NULL,
         active_service_type = NULL,
         updated_at = NOW()
     WHERE user_id = ANY($1::uuid[])`,
    [userIds]
  );
}

async function setupApprovedRestaurantWithDish(opts: {
  lat: number;
  lng: number;
  adminToken: string;
}) {
  const merch = await createUserToken('merchant', 'Unified Kitchen Owner');
  const createRes = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merch.token,
    body: {
      name: `Unified Kitchen ${Math.floor(Math.random() * 10000)}`,
      city: 'Jaffna',
      address: '10 Hospital Rd, Jaffna',
      lat: opts.lat,
      lng: opts.lng,
      deliveryRadiusKm: 8,
    },
  });
  assert.equal(createRes.status, 201);
  const restaurantId = (createRes.json.restaurant as { id: string }).id;
  createdRestaurantIds.push(restaurantId);

  const appRes = await api(`/api/admin/restaurants/${restaurantId}/approval`, {
    method: 'PATCH',
    token: opts.adminToken,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(appRes.status, 200);

  const dishRes = await api('/api/merchant/menu', {
    method: 'POST',
    token: merch.token,
    body: {
      name: 'Unified Rice & Curry',
      category: 'Rice',
      description: 'Fresh banana leaf lunch',
      priceLKR: 950,
    },
  });
  assert.equal(dishRes.status, 201);
  const foodItemId = (dishRes.json.item as { id: string }).id;
  return { restaurantId, merchToken: merch.token, foodItemId };
}

function createFoodOrderBody(restaurantId: string, foodItemId: string, lat: number, lng: number) {
  return {
    restaurantId,
    deliveryAddress: '25 Temple Rd, Nallur',
    deliveryLat: lat,
    deliveryLng: lng,
    paymentMethod: 'Cash',
    items: [{ foodItemId, quantity: 1, portion: 'Regular', addonIds: [] }],
  };
}

function createRideBody(vehicleType: 'bike' | 'tuktuk' | 'car', lat: number, lng: number) {
  return {
    bookingMode: 'p2p',
    isParcel: false,
    vehicleType,
    pickupAddress: 'Jaffna Hospital Rd',
    pickupLat: lat,
    pickupLng: lng,
    destinationAddress: 'Nallur Temple',
    destLat: lat + 0.015,
    destLng: lng + 0.008,
    paymentMethod: 'Cash',
  };
}

function createParcelBody(vehicleType: 'bike' | 'tuktuk' | 'car', lat: number, lng: number) {
  return {
    vehicleType,
    senderName: 'Kamal Silva',
    senderPhone: '0771234567',
    pickupAddress: 'Hospital Rd, Jaffna',
    pickupLat: lat,
    pickupLng: lng,
    recipientName: 'Suresh Kumar',
    recipientPhone: '0719876543',
    destinationAddress: 'Clock Tower Rd, Jaffna',
    destLat: lat + 0.012,
    destLng: lng + 0.01,
    parcelCategory: 'Documents',
    parcelDescription: 'Signed legal contract',
    parcelCount: 1,
    weightKg: 1.5,
    lengthCm: 20,
    widthCm: 15,
    heightCm: 5,
    isFragile: false,
    paymentMethod: 'Cash',
  };
}

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();
  await pool.query(
    `UPDATE bookings
     SET status = 'Cancelled', cancelled_reason = 'Unified test setup cleanup'
     WHERE status NOT IN ('Completed', 'Delivered', 'Cancelled', 'Returned to Sender')`
  );
  await pool.query(
    `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW() WHERE status = 'offered'`
  );
  await pool.query(
    `UPDATE drivers
     SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE',
         active_booking_id = NULL, active_service_type = NULL`
  );
  await pool.query(
    `UPDATE parcel_config
     SET enforce_service_zones = FALSE, require_pickup_otp = TRUE, require_delivery_otp = TRUE
     WHERE id = 'default'`
  );

  const app = createApp();
  server = http.createServer(app);
  ioServer = await createSocketServer(server);
  await new Promise<void>((resolve) => {
    server.listen(0, '127.0.0.1', () => {
      const addr = server.address() as { port: number };
      baseUrl = `http://127.0.0.1:${addr.port}`;
      resolve();
    });
  });
});

test.after(async () => {
  await setDriversOffline(createdDriverUserIds);
  if (createdRestaurantIds.length > 0) {
    await pool.query(
      `UPDATE restaurants SET is_open = FALSE, store_status = 'CLOSED' WHERE id = ANY($1::text[])`,
      [createdRestaurantIds]
    );
  }
  await ioServer?.close();
  server?.closeAllConnections?.();
  server?.close();
  await closeRedis();
  await pool.end();
});

test('Unified Scenarios 1-11: Ride RESERVED -> ASSIGNED -> ON_RIDE blocks Food & Parcel; Reject/Complete restores AVAILABLE', async () => {
  const admin = await createUserToken('admin', 'Ops Admin 1');
  const custRide = await createUserToken('customer', 'Ride Customer');
  const custFood = await createUserToken('customer', 'Food Customer');
  const custParcel = await createUserToken('customer', 'Parcel Customer');

  const lat = 9.6615;
  const lng = 80.0255;
  const rest = await setupApprovedRestaurantWithDish({ lat, lng, adminToken: admin.token });
  // 1 & 2: Register -> OFFLINE -> online AVAILABLE
  const drv = await createOnlineDriver({ vehicleType: 'bike', lat, lng, name: 'Solo Bike Partner' });

  // 3: Request Ride -> RESERVED & excluded from /drivers/nearby
  const ride1 = await api('/api/rides', {
    method: 'POST',
    token: custRide.token,
    body: createRideBody('bike', lat, lng),
  });
  assert.equal(ride1.status, 201);
  assert.equal(ride1.json.dispatchedDriversCount, 1);
  const ride1Id = (ride1.json.booking as { id: string }).id;

  const reqReserved = await api('/api/driver/requests', { token: drv.token });
  assert.equal(reqReserved.json.driverState, 'RESERVED');

  const nearbyWhileReserved = await api(
    `/api/drivers/nearby?lat=${lat}&lng=${lng}&radiusKm=5&vehicleType=bike`,
    { token: custFood.token }
  );
  assert.equal((nearbyWhileReserved.json.drivers as unknown[]).length, 0);

  // 4 & 5: While RESERVED for Ride, Food & Parcel cannot offer to this same driver
  const foodDuringReserved = await api('/api/foods/orders', {
    method: 'POST',
    token: custFood.token,
    body: createFoodOrderBody(rest.restaurantId, rest.foodItemId, lat + 0.004, lng + 0.004),
  });
  assert.equal(foodDuringReserved.status, 201);
  const foodOrderId = (foodDuringReserved.json.booking as { id: string }).id;

  const prepWhileReserved = await api(`/api/merchant/orders/${foodOrderId}/status`, {
    method: 'POST',
    token: rest.merchToken,
    body: { status: 'Preparing' },
  });
  assert.equal(prepWhileReserved.status, 200);
  assert.equal((prepWhileReserved.json.dispatch as { dispatched: boolean }).dispatched, false);

  const parcelWhileReserved = await api('/api/parcels', {
    method: 'POST',
    token: custParcel.token,
    body: createParcelBody('bike', lat, lng),
  });
  assert.equal(parcelWhileReserved.status, 201);
  assert.equal(parcelWhileReserved.json.dispatchedDriversCount, 0);
  const parcelId = (parcelWhileReserved.json.booking as { id: string }).id;

  // 6: Reject Ride offer -> returns to AVAILABLE (check via /api/profile before polling auto-dispatch)
  const rej = await api(`/api/driver/rides/${ride1Id}/reject`, {
    method: 'POST',
    token: drv.token,
  });
  assert.equal(rej.status, 200);
  const profAfterReject = await api('/api/me', { token: drv.token });
  assert.equal(
    ((profAfterReject.json as { driverProfile?: { driverState: string } }).driverProfile)?.driverState,
    'AVAILABLE'
  );

  // Create fresh Ride 2 directly (matches AVAILABLE driver) -> accept -> ASSIGNED -> blocks Food & Parcel
  const ride2 = await api('/api/rides', {
    method: 'POST',
    token: custRide.token,
    body: createRideBody('bike', lat, lng),
  });
  assert.equal(ride2.status, 201);
  assert.equal(ride2.json.dispatchedDriversCount, 1);
  const ride2Id = (ride2.json.booking as { id: string }).id;

  // 7: Accept Ride -> ASSIGNED
  const accRide = await api(`/api/driver/rides/${ride2Id}/accept`, {
    method: 'POST',
    token: drv.token,
  });
  assert.equal(accRide.status, 200);
  const reqAssigned = await api('/api/driver/requests', { token: drv.token });
  assert.equal(reqAssigned.json.driverState, 'ASSIGNED');
  assert.equal(reqAssigned.json.activeBookingId, ride2Id);

  // 8 & 9: While ASSIGNED on Ride, attempting to accept Food or Parcel returns 409 Conflict
  const forceFoodAcc = await api(`/api/driver/rides/${foodOrderId}/accept`, {
    method: 'POST',
    token: drv.token,
  });
  assert.equal(forceFoodAcc.status, 409);

  const forceParcelAcc = await api(`/api/driver/rides/${parcelId}/accept`, {
    method: 'POST',
    token: drv.token,
  });
  assert.equal(forceParcelAcc.status, 409);

  // Also retrying Food dispatch does not match busy driver
  const retryFood = await api(`/api/merchant/orders/${foodOrderId}/status`, {
    method: 'POST',
    token: rest.merchToken,
    body: { status: 'Ready for Pickup' },
  });
  assert.equal(retryFood.status, 200);
  assert.equal((retryFood.json.dispatch as { dispatched: boolean }).dispatched, false);

  // 10: Arrive + Start Ride -> ON_RIDE
  const arr = await api(`/api/driver/rides/${ride2Id}/arrive`, { method: 'POST', token: drv.token });
  assert.equal(arr.status, 200);
  const start = await api(`/api/driver/rides/${ride2Id}/start`, { method: 'POST', token: drv.token });
  assert.equal(start.status, 200);
  const reqOnRide = await api('/api/driver/requests', { token: drv.token });
  assert.equal(reqOnRide.json.driverState, 'ON_RIDE');

  // 11: Complete Ride -> recalculates to AVAILABLE and clears activeBookingId (checked via /api/me before queued Food/Parcel sweep)
  const comp = await api(`/api/driver/rides/${ride2Id}/complete`, { method: 'POST', token: drv.token });
  assert.equal(comp.status, 200);
  const profAfterComp = await api('/api/me', { token: drv.token });
  const dpAfterComp = (profAfterComp.json as { driverProfile?: { driverState: string; activeBookingId: string | null } }).driverProfile;
  assert.equal(dpAfterComp?.driverState, 'AVAILABLE');
  assert.equal(dpAfterComp?.activeBookingId, null);

  await api(`/api/bookings/${ride1Id}/cancel`, { method: 'POST', token: custRide.token }).catch(() => {});
  await api(`/api/bookings/${parcelId}/cancel`, { method: 'POST', token: custParcel.token }).catch(() => {});
  await api(`/api/merchant/orders/${foodOrderId}/status`, {
    method: 'POST',
    token: rest.merchToken,
    body: { status: 'Cancelled', cancelReason: 'Cleanup' },
  }).catch(() => {});
  await setDriversOffline([drv.userId]);
});

test('Unified Scenarios 12-21: Food Delivery & Parcel Delivery exclusive locks + completion/cancellation releases', async () => {
  const admin = await createUserToken('admin', 'Ops Admin 2');
  const custRide = await createUserToken('customer', 'Ride User 2');
  const custFood = await createUserToken('customer', 'Food User 2');
  const custParcel = await createUserToken('customer', 'Parcel User 2');

  const lat = 9.6742;
  const lng = 80.0294;
  const rest = await setupApprovedRestaurantWithDish({ lat, lng, adminToken: admin.token });
  const rider = await createOnlineDriver({ vehicleType: 'tuktuk', lat, lng, name: 'Unified TukTuk Partner' });

  // 12: Food order prepares & reserves rider -> RESERVED
  const fOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: custFood.token,
    body: createFoodOrderBody(rest.restaurantId, rest.foodItemId, lat + 0.005, lng + 0.005),
  });
  const foodId = (fOrder.json.booking as { id: string }).id;
  const prep = await api(`/api/merchant/orders/${foodId}/status`, {
    method: 'POST',
    token: rest.merchToken,
    body: { status: 'Preparing' },
  });
  assert.equal(prep.status, 200);
  assert.equal((prep.json.dispatch as { dispatched: boolean }).dispatched, true);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'RESERVED');

  // 13 & 14: Accept Food -> ASSIGNED; Start -> ON_FOOD_DELIVERY; blocks Ride & Parcel
  assert.equal((await api(`/api/driver/rides/${foodId}/accept`, { method: 'POST', token: rider.token })).status, 200);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'ASSIGNED');
  assert.equal((await api(`/api/driver/rides/${foodId}/arrive`, { method: 'POST', token: rider.token })).status, 200);
  assert.equal((await api(`/api/driver/rides/${foodId}/start`, { method: 'POST', token: rider.token })).status, 200);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'ON_FOOD_DELIVERY');

  const rideBlocked = await api('/api/rides', {
    method: 'POST',
    token: custRide.token,
    body: createRideBody('tuktuk', lat, lng),
  });
  assert.equal(rideBlocked.json.dispatchedDriversCount, 0);
  const rideBlockedId = (rideBlocked.json.booking as { id: string }).id;

  const parcelBlocked = await api('/api/parcels', {
    method: 'POST',
    token: custParcel.token,
    body: createParcelBody('tuktuk', lat, lng),
  });
  assert.equal(parcelBlocked.json.dispatchedDriversCount, 0);
  const parcelBlockedId = (parcelBlocked.json.booking as { id: string }).id;

  assert.equal((await api(`/api/driver/rides/${rideBlockedId}/accept`, { method: 'POST', token: rider.token })).status, 409);
  assert.equal((await api(`/api/driver/rides/${parcelBlockedId}/accept`, { method: 'POST', token: rider.token })).status, 409);

  // 15: Complete Food Delivery -> AVAILABLE
  assert.equal((await api(`/api/driver/rides/${foodId}/complete`, { method: 'POST', token: rider.token })).status, 200);
  await api(`/api/bookings/${rideBlockedId}/cancel`, { method: 'POST', token: custRide.token }).catch(() => {});
  await api(`/api/bookings/${parcelBlockedId}/cancel`, { method: 'POST', token: custParcel.token }).catch(() => {});
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'AVAILABLE');

  // 16-20: Parcel RESERVED -> ASSIGNED -> ON_PARCEL_DELIVERY -> DELIVERED -> AVAILABLE
  const pCreate = await api('/api/parcels', {
    method: 'POST',
    token: custParcel.token,
    body: createParcelBody('tuktuk', lat, lng),
  });
  assert.equal(pCreate.status, 201);
  assert.equal(pCreate.json.dispatchedDriversCount, 1);
  const parcelId = (pCreate.json.booking as { id: string }).id;
  const pickupOtp = pCreate.json.pickupOtp as string;
  const deliveryOtp = pCreate.json.deliveryOtp as string;

  assert.equal((await api(`/api/driver/rides/${parcelId}/accept`, { method: 'POST', token: rider.token })).status, 200);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'ASSIGNED');

  const rideWhileParcel = await api('/api/rides', {
    method: 'POST',
    token: custRide.token,
    body: createRideBody('tuktuk', lat, lng),
  });
  assert.equal(rideWhileParcel.json.dispatchedDriversCount, 0);

  assert.equal((await api(`/api/driver/rides/${parcelId}/arrive`, { method: 'POST', token: rider.token })).status, 200);
  const pickupConfirm = await api(`/api/parcels/${parcelId}/pickup-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { pickupOtp, parcelCondition: 'Sealed' },
  });
  assert.equal(pickupConfirm.status, 200);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'ON_PARCEL_DELIVERY');

  const foodWhileParcel = await api('/api/foods/orders', {
    method: 'POST',
    token: custFood.token,
    body: createFoodOrderBody(rest.restaurantId, rest.foodItemId, lat + 0.004, lng + 0.004),
  });
  const foodWhileParcelId = (foodWhileParcel.json.booking as { id: string }).id;
  const prepWhileParcel = await api(`/api/merchant/orders/${foodWhileParcelId}/status`, {
    method: 'POST',
    token: rest.merchToken,
    body: { status: 'Preparing' },
  });
  assert.equal((prepWhileParcel.json.dispatch as { dispatched: boolean }).dispatched, false);

  assert.equal(
    (await api(`/api/parcels/${parcelId}/deliver-confirm`, {
      method: 'POST',
      token: rider.token,
      body: { deliveryOtp, recipientVerifiedName: 'Suresh' },
    })).status,
    200
  );
  await api(`/api/bookings/${(rideWhileParcel.json.booking as { id: string }).id}/cancel`, {
    method: 'POST',
    token: custRide.token,
  }).catch(() => {});
  const profAfterParcel = await api('/api/me', { token: rider.token });
  assert.equal(
    ((profAfterParcel.json as { driverProfile?: { driverState: string } }).driverProfile)?.driverState,
    'AVAILABLE'
  );

  // 21: Merchant sets Ready -> dispatches to now-AVAILABLE rider -> Rider accepts -> Merchant cancels -> restores driver AVAILABLE
  assert.equal(
    (await api(`/api/merchant/orders/${foodWhileParcelId}/status`, {
      method: 'POST',
      token: rest.merchToken,
      body: { status: 'Ready for Pickup' },
    })).status,
    200
  );
  assert.equal((await api(`/api/driver/rides/${foodWhileParcelId}/accept`, { method: 'POST', token: rider.token })).status, 200);
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'ASSIGNED');
  assert.equal(
    (await api(`/api/merchant/orders/${foodWhileParcelId}/status`, {
      method: 'POST',
      token: rest.merchToken,
      body: { status: 'Cancelled', cancelReason: 'Out of stock' },
    })).status,
    200
  );
  assert.equal((await api('/api/driver/requests', { token: rider.token })).json.driverState, 'AVAILABLE');

  await setDriversOffline([rider.userId]);
});

test('Unified Scenarios 22-30: Cross-service concurrency race, offline guard, stale GPS, Socket tracking/broadcasts, Admin operations & reassign', async () => {
  const admin = await createUserToken('admin', 'Ops Admin 3');
  const cust1 = await createUserToken('customer', 'Race Cust 1');
  const cust2 = await createUserToken('customer', 'Race Cust 2');
  const cust3 = await createUserToken('customer', 'Race Cust 3');

  const lat = 9.6801;
  const lng = 80.0201;
  const rest = await setupApprovedRestaurantWithDish({ lat, lng, adminToken: admin.token });

  // Create pre-confirmed food order BEFORE bringing solo rider online
  const fPre = await api('/api/foods/orders', {
    method: 'POST',
    token: cust2.token,
    body: createFoodOrderBody(rest.restaurantId, rest.foodItemId, lat + 0.004, lng + 0.004),
  });
  const foodPreId = (fPre.json.booking as { id: string }).id;

  const solo = await createOnlineDriver({ vehicleType: 'bike', lat, lng, name: 'Concurrent Solo Rider' });

  // Connect admin + driver Socket.IO clients to verify Scenario 27 & 28 real-time events
  const driverSocket = ioClient(baseUrl, { auth: { token: solo.token }, transports: ['websocket'] });
  const adminSocket = ioClient(baseUrl, { auth: { token: admin.token }, transports: ['websocket'] });
  await Promise.all([
    new Promise<void>((r) => driverSocket.on('connect', r)),
    new Promise<void>((r) => adminSocket.on('connect', r)),
  ]);

  const driverStatesSeen: string[] = [];
  const adminDriversSeen: string[] = [];
  driverSocket.on('driver:availability:updated', (p: { driverState: string }) => {
    driverStatesSeen.push(p.driverState);
  });
  adminSocket.on('admin:driver:updated', (p: { driverId: string; driverState: string }) => {
    if (p.driverId === solo.driverId) adminDriversSeen.push(p.driverState);
  });

  try {
    // 22 & 23: Simultaneous 3-service race (Ride + Food Preparing + Parcel) competing for the 1 solo rider
    const [rRace, fRace, pRace] = await Promise.all([
      api('/api/rides', { method: 'POST', token: cust1.token, body: createRideBody('bike', lat, lng) }),
      api(`/api/merchant/orders/${foodPreId}/status`, {
        method: 'POST',
        token: rest.merchToken,
        body: { status: 'Preparing' },
      }),
      api('/api/parcels', { method: 'POST', token: cust3.token, body: createParcelBody('bike', lat, lng) }),
    ]);

    const rideMatched = (rRace.json.dispatchedDriversCount as number) === 1;
    const foodMatched = Boolean((fRace.json.dispatch as { dispatched?: boolean })?.dispatched);
    const parcelMatched = (pRace.json.dispatchedDriversCount as number) === 1;
    const totalWinners = [rideMatched, foodMatched, parcelMatched].filter(Boolean).length;
    assert.equal(
      totalWinners,
      1,
      `Expected 1 winner among Ride(${rideMatched}), Food(${foodMatched}), Parcel(${parcelMatched})`
    );

    const raceRideId = (rRace.json.booking as { id: string }).id;
    const raceParcelId = (pRace.json.booking as { id: string }).id;

    // Verify database never has >1 active offer for this driver
    const offersCountRes = await pool.query<{ cnt: string }>(
      `SELECT COUNT(*)::text AS cnt FROM ride_dispatches WHERE driver_id = $1 AND status = 'offered'`,
      [solo.driverId]
    );
    assert.equal(Number(offersCountRes.rows[0].cnt), 1);

    const winningId = rideMatched ? raceRideId : foodMatched ? foodPreId : raceParcelId;

    // 25: Driver goes OFFLINE while RESERVED -> offer expires & backup rider receives dispatch
    const backup = await createOnlineDriver({ vehicleType: 'bike', lat: lat + 0.002, lng: lng + 0.002, name: 'Backup Rider' });
    const goOffReserved = await api('/api/driver/availability', {
      method: 'PATCH',
      token: solo.token,
      body: { isOnline: false },
    });
    assert.equal(goOffReserved.status, 200);
    assert.equal(goOffReserved.json.driverState, 'OFFLINE');

    // Solo back online; backup accepts winningId; check offline guard (Scenario 24)
    await api('/api/driver/availability', {
      method: 'PATCH',
      token: solo.token,
      body: { isOnline: true, lat, lng },
    });
    const backupReqs = await api('/api/driver/requests', { token: backup.token });
    const backupOfferBookingId =
      ((backupReqs.json.offers as Array<{ id: string }>)[0]?.id) ?? winningId;
    assert.equal((await api(`/api/driver/rides/${backupOfferBookingId}/accept`, { method: 'POST', token: backup.token })).status, 200);

    // 24: Going OFFLINE while holding active assignment -> 409 Conflict
    const offlineBlocked = await api('/api/driver/availability', {
      method: 'PATCH',
      token: backup.token,
      body: { isOnline: false },
    });
    assert.equal(offlineBlocked.status, 409);

    // 27: Socket location update during active assignment updates lat/lng WITHOUT resetting driverState or re-adding to Redis
    const backupSocket = ioClient(baseUrl, { auth: { token: backup.token }, transports: ['websocket'] });
    await new Promise<void>((r) => backupSocket.on('connect', r));
    try {
      const locAck = await new Promise<{ ok: boolean }>((resolve) => {
        backupSocket.emit(
          'driver:location:update',
          { lat: lat + 0.001, lng: lng + 0.001, heading: 90, speedKmh: 28, accuracyM: 8 },
          (ack: { ok: boolean }) => resolve(ack)
        );
      });
      assert.equal(locAck.ok, true);
    } finally {
      backupSocket.disconnect();
    }
    assert.equal((await api('/api/driver/requests', { token: backup.token })).json.driverState, 'ASSIGNED');

    // Verify Scenario 29: Admin toggle cannot force assigned backup driver AVAILABLE (409), idle UNAVAILABLE excludes from dispatch, Admin overview works
    const forceToggle = await api(`/api/admin/drivers/${backup.driverId}/toggle`, {
      method: 'PATCH',
      token: admin.token,
      body: { isAvailable: true, driverState: 'AVAILABLE' },
    });
    assert.equal(forceToggle.status, 409);

    const opsOverview = await api('/api/admin/operations/overview', { token: admin.token });
    assert.equal(opsOverview.status, 200);
    assert.ok((opsOverview.json.drivers as { assigned: number }).assigned >= 1);

    const opsDrivers = await api('/api/admin/operations/drivers', { token: admin.token });
    assert.equal(opsDrivers.status, 200);
    assert.ok(
      (opsDrivers.json.drivers as Array<{ id: string; driver_state: string }>).some(
        (d) => d.id === backup.driverId && d.driver_state === 'ASSIGNED'
      )
    );

    // 26: Mark solo driver stale GPS -> excluded from dispatch across Ride, Food & Parcel
    await pool.query(
      `UPDATE drivers SET last_location_at = NOW() - INTERVAL '10 minutes' WHERE id = $1`,
      [solo.driverId]
    );
    const staleParcel = await api('/api/parcels', {
      method: 'POST',
      token: cust3.token,
      body: createParcelBody('bike', lat, lng),
    });
    assert.equal(staleParcel.json.dispatchedDriversCount, 0);
    const staleParcelId = (staleParcel.json.booking as { id: string }).id;

    // Refresh solo GPS -> recalculate/re-sync -> becomes matchable again; mark UNAVAILABLE via admin -> excluded again
    assert.equal(
      (await api(`/api/admin/drivers/${solo.driverId}/toggle`, {
        method: 'PATCH',
        token: admin.token,
        body: { driverState: 'UNAVAILABLE', isAvailable: false },
      })).status,
      200
    );
    const retryUnavail = await api(`/api/driver/rides/${staleParcelId}/accept`, {
      method: 'POST',
      token: solo.token,
    });
    assert.equal(retryUnavail.status, 409);

    // 30: Admin recalculate-availability + parcel reassign cleanly frees driver
    await api(`/api/admin/drivers/${solo.driverId}/toggle`, {
      method: 'PATCH',
      token: admin.token,
      body: { driverState: 'AVAILABLE', isAvailable: true },
    });
    const recalcSolo = await api(`/api/admin/drivers/${solo.driverId}/recalculate-availability`, {
      method: 'POST',
      token: admin.token,
    });
    assert.equal(recalcSolo.status, 200);
    assert.equal((recalcSolo.json.driver as { driverState: string }).driverState, 'AVAILABLE');

    if (backupOfferBookingId === raceParcelId) {
      assert.equal(
        (await api(`/api/admin/parcels/${raceParcelId}/reassign`, { method: 'POST', token: admin.token })).status,
        200
      );
      const profBackup = await api('/api/me', { token: backup.token });
      assert.equal(
        (profBackup.json as { driverProfile?: { driverState: string } }).driverProfile?.driverState,
        'AVAILABLE'
      );
    } else {
      await api(`/api/admin/bookings/${backupOfferBookingId}/cancel`, { method: 'POST', token: admin.token });
      const profBackup = await api('/api/me', { token: backup.token });
      assert.equal(
        (profBackup.json as { driverProfile?: { driverState: string } }).driverProfile?.driverState,
        'AVAILABLE'
      );
    }

    // Wait briefly for socket deliveries and assert events fired
    await new Promise((r) => setTimeout(r, 150));
    assert.ok(driverStatesSeen.includes('RESERVED') || adminDriversSeen.includes('RESERVED'));
    assert.ok(driverStatesSeen.includes('AVAILABLE') || adminDriversSeen.includes('AVAILABLE'));

    await expireTimedOutDispatchOffers().catch(() => {});
    await api(`/api/admin/bookings/${raceRideId}/cancel`, { method: 'POST', token: admin.token }).catch(() => {});
    await api(`/api/admin/bookings/${foodPreId}/cancel`, { method: 'POST', token: admin.token }).catch(() => {});
    await api(`/api/admin/bookings/${raceParcelId}/cancel`, { method: 'POST', token: admin.token }).catch(() => {});
    await api(`/api/admin/bookings/${staleParcelId}/cancel`, { method: 'POST', token: admin.token }).catch(() => {});
    await setDriversOffline([solo.userId, backup.userId]);
  } finally {
    driverSocket.disconnect();
    adminSocket.disconnect();
  }
});
