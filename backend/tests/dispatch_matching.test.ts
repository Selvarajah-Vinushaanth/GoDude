import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { Server as SocketIOServer } from 'socket.io';
import { io as ioClient, Socket as ClientSocket } from 'socket.io-client';
import { createApp } from '../src/app.js';
import { closeRedis, initRedis } from '../src/config/redis.js';
import { normalizeVehicleCategory } from '../src/config/vehicles.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool, query } from '../src/db/pool.js';
import { runCatalogSeed } from '../src/db/seed.js';
import { signAccessToken } from '../src/services/auth.service.js';
import { expireTimedOutDispatchOffers } from '../src/services/dispatch.service.js';
import { createSocketServer } from '../src/websocket/socket.js';

let server: http.Server;
let ioServer: SocketIOServer;
let baseUrl: string;

const createdUserIds: string[] = [];

async function resetAllDriversOfflineForIsolation() {
  await query(
    `UPDATE bookings
     SET status = 'Cancelled', updated_at = NOW()
     WHERE status IN ('Searching', 'Preparing', 'Confirmed', 'Ready for Pickup', 'Rider Assigned', 'Arrived', 'On the Way')`
  );
  await query(
    `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW() WHERE status = 'offered'`
  );
  await query(
    `UPDATE drivers SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE'`
  );
}

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();
  await resetAllDriversOfflineForIsolation();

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

test.beforeEach(async () => {
  await resetAllDriversOfflineForIsolation();
});

test.after(async () => {
  await resetAllDriversOfflineForIsolation();
  await ioServer?.close();
  server?.closeAllConnections?.();
  server?.close();
  await closeRedis();
  await pool.end();
});

async function api(
  path: string,
  options: {
    method?: string;
    token?: string;
    body?: unknown;
    headers?: Record<string, string>;
  } = {}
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

async function createUser(role: 'customer' | 'driver', fullName: string) {
  const suffix = Math.floor(1000000 + Math.random() * 8999999);
  const phone = `+947${role === 'driver' ? '1' : '7'}${suffix}`;
  const accountId = `GD-T-${Math.floor(100000 + Math.random() * 899999)}`;
  const res = await query<{ id: string; account_id: string; phone: string; role: string }>(
    `INSERT INTO users (account_id, phone, full_name, role, member_since)
     VALUES ($1, $2, $3, $4, '2026-11')
     RETURNING id, account_id, phone, role`,
    [accountId, phone, fullName, role]
  );
  const user = res.rows[0];
  createdUserIds.push(user.id);
  const token = signAccessToken({
    sub: user.id,
    accountId: user.account_id,
    phone: user.phone,
    role: user.role,
  });
  return {
    userId: user.id,
    token,
  };
}

let driverPlateSeq = 1;
async function createOnlineDriver(params: {
  name: string;
  vehicleType: string;
  lat: number;
  lng: number;
}) {
  const u = await createUser('driver', params.name);
  const plate = `NP DM-${process.pid}-${driverPlateSeq++}-${Math.floor(10 + Math.random() * 89)}`;
  const reg = await api('/api/driver/register', {
    method: 'POST',
    token: u.token,
    body: {
      vehicleType: params.vehicleType,
      vehicleName: `${params.name} Vehicle`,
      plateNumber: plate,
      licenseNumber: 'DL-TEST-1234',
    },
  });
  assert.equal(reg.status, 201);
  const driverId = (reg.json.driver as { id: string }).id;

  const adminToken = signAccessToken({
    sub: 'ADM-ALLOWLIST',
    accountId: 'ADM-ALLOWLIST',
    phone: '',
    role: 'admin',
    adminBridge: true,
  });
  const appr = await api(`/api/admin/drivers/${driverId}/approval`, {
    method: 'PATCH',
    token: adminToken,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(appr.status, 200);

  const avail = await api('/api/driver/availability', {
    method: 'PATCH',
    token: u.token,
    body: {
      isOnline: true,
      lat: params.lat,
      lng: params.lng,
      accuracyM: 8,
    },
  });
  assert.equal(avail.status, 200);
  return { ...u, driverId, availJson: avail.json };
}

async function connectSocket(token: string): Promise<ClientSocket> {
  const socket = ioClient(baseUrl, { auth: { token } });
  await new Promise<void>((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Socket timeout')), 5000);
    socket.once('connect', () => {
      clearTimeout(timer);
      resolve();
    });
  });
  return socket;
}

test('Scenario 1 & 2: Strict vehicle category matching & centralized alias normalization (no cross-tier mismatch)', async () => {
  assert.equal(normalizeVehicleCategory('motorbike'), 'bike');
  assert.equal(normalizeVehicleCategory('scooter'), 'bike');
  assert.equal(normalizeVehicleCategory('bicycle'), 'bike');
  assert.equal(normalizeVehicleCategory('Three-Wheeler'), 'tuktuk');
  assert.equal(normalizeVehicleCategory('auto'), 'tuktuk');
  assert.equal(normalizeVehicleCategory('AC Sedan'), 'car');

  const cust = await createUser('customer', 'Vino Customer');
  const tukDrv = await createOnlineDriver({
    name: 'TukTuk Only',
    vehicleType: 'auto',
    lat: 9.6615,
    lng: 80.0255,
  });
  const carDrv = await createOnlineDriver({
    name: 'Car Only',
    vehicleType: 'sedan',
    lat: 9.6618,
    lng: 80.0258,
  });

  // Customer books a 'motorbike' -> MUST NEVER match tuktuk or car drivers
  const bikeRide = await api('/api/rides', {
    method: 'POST',
    token: cust.token,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'motorbike',
      pickupAddress: 'Hospital St, Jaffna',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Nallur Temple, Jaffna',
      destLat: 9.6744,
      destLng: 80.0294,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(bikeRide.status, 201);
  assert.equal(bikeRide.json.dispatchedDriversCount, 0);
  assert.ok(String(bikeRide.json.noDriverReason).toLowerCase().includes('bike'));
  const bikeBookingId = (bikeRide.json.booking as { id: string }).id;

  // Neither tuk nor car sees the bike offer
  const tukReqs = await api('/api/driver/requests', { token: tukDrv.token });
  const carReqs = await api('/api/driver/requests', { token: carDrv.token });
  assert.equal((tukReqs.json.offers as unknown[]).length, 0);
  assert.equal((carReqs.json.offers as unknown[]).length, 0);

  // Even if tuk/car driver directly hits accept endpoint, backend returns 400 VehicleMismatchError
  const mismatchTuk = await api(`/api/driver/rides/${bikeBookingId}/accept`, {
    method: 'POST',
    token: tukDrv.token,
  });
  assert.equal(mismatchTuk.status, 400);
  assert.ok(String(mismatchTuk.json.error).toLowerCase().includes('mismatch'));

  const mismatchCar = await api(`/api/driver/rides/${bikeBookingId}/accept`, {
    method: 'POST',
    token: carDrv.token,
  });
  assert.equal(mismatchCar.status, 400);

  // Bring online an eligible scooter ('bike') driver -> retry-dispatch matches strictly
  const bikeDrv = await createOnlineDriver({
    name: 'Bike Eligible',
    vehicleType: 'scooter',
    lat: 9.662,
    lng: 80.026,
  });
  const retryRes = await api(`/api/rides/${bikeBookingId}/retry-dispatch`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(retryRes.status, 200);
  assert.equal((retryRes.json.dispatch as { dispatched: boolean }).dispatched, true);

  const acceptOk = await api(`/api/driver/rides/${bikeBookingId}/accept`, {
    method: 'POST',
    token: bikeDrv.token,
  });
  assert.equal(acceptOk.status, 200);
});

test('Scenario 3 & 8: Automatic GPS reverse-geocodes operating city and rejects invalid GPS or missing GPS when going online', async () => {
  const newDrv = await createUser('driver', 'No GPS Driver');
  const newDrvReg = await api('/api/driver/register', {
    method: 'POST',
    token: newDrv.token,
    body: {
      vehicleType: 'tuktuk',
      vehicleName: 'Green Bajaj RE',
      plateNumber: `NP NG-${Math.floor(1000 + Math.random() * 8999)}`,
    },
  });
  const newDrvId = (newDrvReg.json.driver as { id: string }).id;

  // Trying to go online BEFORE admin approval returns 403
  const unapprovedOnline = await api('/api/driver/availability', {
    method: 'PATCH',
    token: newDrv.token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  assert.equal(unapprovedOnline.status, 403);

  const adminBridgeToken = signAccessToken({
    sub: 'ADM-ALLOWLIST',
    accountId: 'ADM-ALLOWLIST',
    phone: '',
    role: 'admin',
    adminBridge: true,
  });
  await api(`/api/admin/drivers/${newDrvId}/approval`, {
    method: 'PATCH',
    token: adminBridgeToken,
    body: { approvalStatus: 'approved' },
  });

  // Trying to go online WITHOUT live GPS coordinates returns 400
  const missingGps = await api('/api/driver/availability', {
    method: 'PATCH',
    token: newDrv.token,
    body: { isOnline: true },
  });
  assert.equal(missingGps.status, 400);

  // Trying to send (0, 0) or invalid coordinates returns 400
  const zeroGps = await api('/api/driver/availability', {
    method: 'PATCH',
    token: newDrv.token,
    body: { isOnline: true, lat: 0, lng: 0 },
  });
  assert.equal(zeroGps.status, 400);

  const invalidPost = await api('/api/driver/location', {
    method: 'POST',
    token: newDrv.token,
    body: { lat: 0, lng: 0 },
  });
  assert.equal(invalidPost.status, 400);

  // Real Jaffna GPS automatically sets operatingCity without manual dropdown
  const jaffnaOnline = await api('/api/driver/availability', {
    method: 'PATCH',
    token: newDrv.token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255, accuracyM: 6 },
  });
  assert.equal(jaffnaOnline.status, 200);
  assert.equal(jaffnaOnline.json.driverState, 'AVAILABLE');
  assert.ok(String(jaffnaOnline.json.operatingCity).toLowerCase().includes('jaffna'));
});

test('Scenario 4, 5, 6, 7: Offline, Stale GPS, ON_TRIP, and Unapproved vehicle drivers are excluded; Trip completion restores AVAILABLE', async () => {
  const cust = await createUser('customer', 'Filter Customer');

  const offlineDrv = await createOnlineDriver({
    name: 'Offline Drv',
    vehicleType: 'car',
    lat: 9.6615,
    lng: 80.0255,
  });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: offlineDrv.token,
    body: { isOnline: false },
  });

  const staleDrv = await createOnlineDriver({
    name: 'Stale GPS Drv',
    vehicleType: 'car',
    lat: 9.6616,
    lng: 80.0256,
  });
  await query(
    `UPDATE drivers SET last_location_at = NOW() - INTERVAL '10 minutes' WHERE id = $1`,
    [staleDrv.driverId]
  );

  const unapprovedDrv = await createOnlineDriver({
    name: 'Unapproved Drv',
    vehicleType: 'car',
    lat: 9.6617,
    lng: 80.0257,
  });
  await query(`UPDATE drivers SET vehicle_approved = FALSE WHERE id = $1`, [
    unapprovedDrv.driverId,
  ]);

  // Booking fails to find any eligible car driver despite 3 drivers at pickup coordinates
  const noMatch = await api('/api/rides', {
    method: 'POST',
    token: cust.token,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'car',
      pickupAddress: 'Jaffna Town',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Chavakachcheri',
      destLat: 9.661,
      destLng: 80.165,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(noMatch.status, 201);
  assert.equal(noMatch.json.dispatchedDriversCount, 0);

  // Now bring eligible Car Driver A online -> match & accept -> ON_TRIP
  const activeDrv = await createOnlineDriver({
    name: 'Eligible Car A',
    vehicleType: 'car',
    lat: 9.6619,
    lng: 80.0259,
  });
  const bookingId1 = (noMatch.json.booking as { id: string }).id;
  await api(`/api/rides/${bookingId1}/retry-dispatch`, {
    method: 'POST',
    token: cust.token,
  });
  const acc1 = await api(`/api/driver/rides/${bookingId1}/accept`, {
    method: 'POST',
    token: activeDrv.token,
  });
  assert.equal(acc1.status, 200);

  // While Car A is ON_TRIP, nearby query excludes Car A and a 2nd customer cannot get Car A
  const nearbyDuringTrip = await api(
    `/api/drivers/nearby?lat=9.6615&lng=80.0255&radiusKm=5&vehicleType=car`,
    { token: cust.token }
  );
  assert.equal((nearbyDuringTrip.json.drivers as unknown[]).length, 0);

  // Complete Car A's trip -> driver_state becomes AVAILABLE again
  await api(`/api/driver/rides/${bookingId1}/arrive`, { method: 'POST', token: activeDrv.token });
  await api(`/api/driver/rides/${bookingId1}/start`, { method: 'POST', token: activeDrv.token });
  const comp = await api(`/api/driver/rides/${bookingId1}/complete`, {
    method: 'POST',
    token: activeDrv.token,
  });
  assert.equal(comp.status, 200);

  const reqsAfter = await api('/api/driver/requests', { token: activeDrv.token });
  assert.equal(reqsAfter.json.driverState, 'AVAILABLE');

  const nearbyAfter = await api(
    `/api/drivers/nearby?lat=9.6615&lng=80.0255&radiusKm=5&vehicleType=car`,
    { token: cust.token }
  );
  assert.equal((nearbyAfter.json.drivers as Array<{ driverId: string }>).length, 1);
  assert.equal(
    (nearbyAfter.json.drivers as Array<{ driverId: string }>)[0].driverId,
    activeDrv.driverId
  );
});

test('Scenario 9, 10, 11: Jaffna/Colombo locality, two-stage road ETA ranking & progressive radius stops at first non-empty ring', async () => {
  const cust = await createUser('customer', 'Colombo Customer');

  // D_far at ~14 km (Moratuwa), D_mid at ~3.8 km (Dehiwala), D_colombo at ~0.5 km (Kollupitiya)
  // Plus a Jaffna driver 300 km away
  const jaffnaDrv = await createOnlineDriver({
    name: 'Jaffna Tuk',
    vehicleType: 'tuktuk',
    lat: 9.6615,
    lng: 80.0255,
  });
  const farDrv = await createOnlineDriver({
    name: 'Moratuwa Tuk',
    vehicleType: 'tuktuk',
    lat: 6.79,
    lng: 79.88,
  });
  const midDrv = await createOnlineDriver({
    name: 'Dehiwala Tuk',
    vehicleType: 'tuktuk',
    lat: 6.878,
    lng: 79.861,
  });
  const nearDrv = await createOnlineDriver({
    name: 'Kollupitiya Tuk',
    vehicleType: 'tuktuk',
    lat: 6.918,
    lng: 79.852,
  });

  // Nearby API sorts closest first
  const nearby = await api(
    `/api/drivers/nearby?lat=6.9147&lng=79.8501&radiusKm=10&vehicleType=tuktuk`,
    { token: cust.token }
  );
  const drivers = nearby.json.drivers as Array<{ driverId: string; distanceKm: number; etaMins: number }>;
  assert.equal(drivers.length, 2); // Kollupitiya + Dehiwala (Moratuwa > 10 km, Jaffna ~300 km)
  assert.equal(drivers[0].driverId, nearDrv.driverId);
  assert.equal(drivers[1].driverId, midDrv.driverId);

  // Booking 1: nearDrv is within Ring 1 (2 km) -> stops at Ring 1, mid/far/jaffna NOT offered
  const r1 = await api('/api/rides', {
    method: 'POST',
    token: cust.token,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Kollupitiya Junction',
      pickupLat: 6.9147,
      pickupLng: 79.8501,
      destinationAddress: 'Galle Face Green',
      destLat: 6.9271,
      destLng: 79.8448,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(r1.status, 201);
  assert.equal(r1.json.matchedRadiusKm, 2);

  // Put nearDrv offline (releases r1), now Ring 2 (5 km) finds midDrv (Dehiwala ~4.2km), farDrv (~14km) NOT notified
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: nearDrv.token,
    body: { isOnline: false },
  });

  const midReqs = await api('/api/driver/requests', { token: midDrv.token });
  const farReqs = await api('/api/driver/requests', { token: farDrv.token });
  const jaffnaReqs = await api('/api/driver/requests', { token: jaffnaDrv.token });
  assert.equal((midReqs.json.offers as unknown[]).length, 1);
  assert.equal((farReqs.json.offers as unknown[]).length, 0);
  assert.equal((jaffnaReqs.json.offers as unknown[]).length, 0);

  // Confirm matchedRadiusKm updated to 5
  const bState = await api(`/api/bookings/${(r1.json.booking as { id: string }).id}`, {
    token: cust.token,
  });
  assert.equal((bState.json.booking as { searchRadiusKm: number }).searchRadiusKm, 5);
});

test('Scenario 12: Max radius stops at 20 km and emits driver:unavailable + noDriverReason', async () => {
  const cust = await createUser('customer', 'Remote Customer');
  const custSocket = await connectSocket(cust.token);

  try {
    // Only driver online is 45 km away in Negombo (pickup is Colombo)
    await createOnlineDriver({
      name: 'Far Negombo Bike',
      vehicleType: 'bike',
      lat: 7.2088,
      lng: 79.8358,
    });

    const unavailablePromise = new Promise<Record<string, unknown>>((resolve) => {
      custSocket.once('driver:unavailable', (data) => resolve(data as Record<string, unknown>));
    });

    const rideRes = await api('/api/rides', {
      method: 'POST',
      token: cust.token,
      body: {
        bookingMode: 'p2p',
        isParcel: false,
        vehicleType: 'bike',
        pickupAddress: 'Kollupitiya, Colombo',
        pickupLat: 6.9147,
        pickupLng: 79.8501,
        destinationAddress: 'Bambalapitiya',
        destLat: 6.893,
        destLng: 79.855,
        paymentMethod: 'Cash',
      },
    });
    assert.equal(rideRes.status, 201);
    assert.equal(rideRes.json.dispatchedDriversCount, 0);
    assert.equal(rideRes.json.matchedRadiusKm, 20);
    assert.ok(rideRes.json.noDriverReason);

    const unavailableEvent = await unavailablePromise;
    assert.equal(unavailableEvent.bookingId, (rideRes.json.booking as { id: string }).id);
    assert.equal(unavailableEvent.maxRadiusKm, 20);
  } finally {
    custSocket.disconnect();
  }
});

test('Scenario 13: Simultaneous 2 customers -> 1 driver enforces exclusive atomic RESERVED lock (zero double offer)', async () => {
  const cust1 = await createUser('customer', 'Concurrent Cust 1');
  const cust2 = await createUser('customer', 'Concurrent Cust 2');

  const soloDrv = await createOnlineDriver({
    name: 'Solo Jaffna Bike',
    vehicleType: 'bike',
    lat: 9.6615,
    lng: 80.0255,
  });

  const payload = {
    bookingMode: 'p2p',
    isParcel: false,
    vehicleType: 'bike',
    pickupAddress: 'Hospital Rd, Jaffna',
    pickupLat: 9.6615,
    pickupLng: 80.0255,
    destinationAddress: 'Nallur Kovil',
    destLat: 9.6744,
    destLng: 80.0294,
    paymentMethod: 'Cash',
  };

  const [res1, res2] = await Promise.all([
    api('/api/rides', { method: 'POST', token: cust1.token, body: payload }),
    api('/api/rides', { method: 'POST', token: cust2.token, body: payload }),
  ]);

  assert.equal(res1.status, 201);
  assert.equal(res2.status, 201);

  const counts = [
    res1.json.dispatchedDriversCount as number,
    res2.json.dispatchedDriversCount as number,
  ].sort();
  assert.deepEqual(counts, [0, 1]);

  // Verify DB holds ONLY ONE active 'offered' dispatch for soloDrv
  const activeOffersDb = await query<{ count: string }>(
    `SELECT COUNT(*)::text AS count
     FROM ride_dispatches
     WHERE driver_id = $1 AND status = 'offered'`,
    [soloDrv.driverId]
  );
  assert.equal(Number(activeOffersDb.rows[0].count), 1);

  const soloReqs = await api('/api/driver/requests', { token: soloDrv.token });
  assert.equal(soloReqs.json.driverState, 'RESERVED');
  assert.equal((soloReqs.json.offers as unknown[]).length, 1);
});

test('Scenario 14, 15, 16: Reject escalation, background timeout sweep & offer expiry never re-offers rejected/expired drivers', async () => {
  const cust = await createUser('customer', 'Cascade Customer');

  const d1 = await createOnlineDriver({
    name: 'Bike D1 Nearest',
    vehicleType: 'bike',
    lat: 9.6615,
    lng: 80.0255,
  });
  const d2 = await createOnlineDriver({
    name: 'Bike D2 Mid',
    vehicleType: 'bike',
    lat: 9.68,
    lng: 80.03,
  });
  const d3 = await createOnlineDriver({
    name: 'Bike D3 Outer',
    vehicleType: 'bike',
    lat: 9.72,
    lng: 80.05,
  });

  const d2Socket = await connectSocket(d2.token);
  try {
    const ride = await api('/api/rides', {
      method: 'POST',
      token: cust.token,
      body: {
        bookingMode: 'p2p',
        isParcel: false,
        vehicleType: 'bike',
        pickupAddress: 'Jaffna Town',
        pickupLat: 9.6615,
        pickupLng: 80.0255,
        destinationAddress: 'Kondavil',
        destLat: 9.705,
        destLng: 80.028,
        paymentMethod: 'Cash',
      },
    });
    const bookingId = (ride.json.booking as { id: string }).id;

    // D1 received the offer; D1 declines -> auto-escalates to D2
    const rej1 = await api(`/api/driver/rides/${bookingId}/reject`, {
      method: 'POST',
      token: d1.token,
    });
    assert.equal(rej1.status, 200);
    assert.equal(rej1.json.reofferedCount, 1);

    // D1 state is AVAILABLE again, and D1 is NOT re-offered this booking
    const d1Reqs = await api('/api/driver/requests', { token: d1.token });
    assert.equal(d1Reqs.json.driverState, 'AVAILABLE');
    assert.equal((d1Reqs.json.offers as unknown[]).length, 0);

    // Simulate background offer timeout sweep for D2
    const closedPromise = new Promise<Record<string, unknown>>((resolve) => {
      d2Socket.once('driver:ride:offer:closed', (payload) =>
        resolve(payload as Record<string, unknown>)
      );
    });
    await query(
      `UPDATE ride_dispatches
       SET expires_at = NOW() - INTERVAL '5 seconds'
       WHERE booking_id = $1 AND driver_id = $2`,
      [bookingId, d2.driverId]
    );
    const sweepResult = await expireTimedOutDispatchOffers();
    assert.equal(sweepResult.expiredCount, 1);
    assert.equal(sweepResult.reofferedCount, 1);

    const closedPayload = await closedPromise;
    assert.equal(closedPayload.bookingId, bookingId);
    assert.equal(closedPayload.reason, 'expired');

    // D2 cannot accept expired offer; D3 holds offer and accepts
    const d2Late = await api(`/api/driver/rides/${bookingId}/accept`, {
      method: 'POST',
      token: d2.token,
    });
    assert.equal(d2Late.status, 409);

    const d3Acc = await api(`/api/driver/rides/${bookingId}/accept`, {
      method: 'POST',
      token: d3.token,
    });
    assert.equal(d3Acc.status, 200);
    assert.equal((d3Acc.json.booking as { driverOrRider: { id: string } }).driverOrRider.id, d3.driverId);
  } finally {
    d2Socket.disconnect();
  }
});

test('Scenario 17 & 18: Customer cancel while Searching frees RESERVED driver; Assigned driver pre-pickup cancel reassigns to next driver', async () => {
  const cust1 = await createUser('customer', 'Cancel Cust 1');
  const cust2 = await createUser('customer', 'Reassign Cust 2');

  const d1 = await createOnlineDriver({
    name: 'Cancel Test D1',
    vehicleType: 'tuktuk',
    lat: 9.6615,
    lng: 80.0255,
  });

  const ride1 = await api('/api/rides', {
    method: 'POST',
    token: cust1.token,
    body: {
      bookingMode: 'flexible',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Jaffna Library',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      paymentMethod: 'Cash',
    },
  });
  const b1Id = (ride1.json.booking as { id: string }).id;
  const reqBeforeCancel = await api('/api/driver/requests', { token: d1.token });
  assert.equal(reqBeforeCancel.json.driverState, 'RESERVED');

  // Customer 1 cancels while Searching -> D1 returns to AVAILABLE
  const cancelRes = await api(`/api/bookings/${b1Id}/cancel`, {
    method: 'POST',
    token: cust1.token,
    body: { reason: 'No longer needed' },
  });
  assert.equal(cancelRes.status, 200);
  const reqAfterCancel = await api('/api/driver/requests', { token: d1.token });
  assert.equal(reqAfterCancel.json.driverState, 'AVAILABLE');

  // Now bring D2 online slightly further away, cust2 creates ride2 -> D1 accepts then releases before pickup -> D2 gets & accepts ride2
  const d2 = await createOnlineDriver({
    name: 'Reassign Target D2',
    vehicleType: 'tuktuk',
    lat: 9.69,
    lng: 80.04,
  });

  const ride2 = await api('/api/rides', {
    method: 'POST',
    token: cust2.token,
    body: {
      bookingMode: 'flexible',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Jaffna Town',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      paymentMethod: 'Cash',
    },
  });
  const b2Id = (ride2.json.booking as { id: string }).id;

  const d1Accept2 = await api(`/api/driver/rides/${b2Id}/accept`, {
    method: 'POST',
    token: d1.token,
  });
  assert.equal(d1Accept2.status, 200);

  // D1 releases pre-pickup -> D1 marked rejected, booking re-queued to D2
  const d1Cancel = await api(`/api/bookings/${b2Id}/cancel`, {
    method: 'POST',
    token: d1.token,
    body: { reason: 'Flat tire' },
  });
  assert.equal(d1Cancel.status, 200);
  assert.equal((d1Cancel.json.booking as { status: string }).status, 'Searching');

  const d1State = await api('/api/driver/requests', { token: d1.token });
  assert.equal(d1State.json.driverState, 'AVAILABLE');

  const d2Accept2 = await api(`/api/driver/rides/${b2Id}/accept`, {
    method: 'POST',
    token: d2.token,
  });
  assert.equal(d2Accept2.status, 200);
});

test('Scenario 19 & 20: Idempotent ride creation (idempotencyKey) & idempotent driver acceptance', async () => {
  const cust = await createUser('customer', 'Idempotent Customer');
  const drv = await createOnlineDriver({
    name: 'Idempotent Driver',
    vehicleType: 'car',
    lat: 9.6615,
    lng: 80.0255,
  });

  const idemKey = `idem-${Date.now()}-${Math.random()}`;
  const body = {
    bookingMode: 'p2p',
    isParcel: false,
    vehicleType: 'car',
    pickupAddress: 'Jaffna Fort',
    pickupLat: 9.662,
    pickupLng: 80.008,
    destinationAddress: 'Point Pedro',
    destLat: 9.8167,
    destLng: 80.2333,
    paymentMethod: 'Card (PayHere)',
    idempotencyKey: idemKey,
  };

  const first = await api('/api/rides', { method: 'POST', token: cust.token, body });
  const second = await api('/api/rides', { method: 'POST', token: cust.token, body });
  assert.equal(first.status, 201);
  assert.equal(second.status, 200);
  assert.equal(second.json.deduplicated, true);
  assert.equal(
    (first.json.booking as { id: string }).id,
    (second.json.booking as { id: string }).id
  );

  const bookingId = (first.json.booking as { id: string }).id;

  // Driver double-taps accept -> both succeed idempotently with same booking and driver remains ON_TRIP
  const acc1 = await api(`/api/driver/rides/${bookingId}/accept`, {
    method: 'POST',
    token: drv.token,
  });
  const acc2 = await api(`/api/driver/rides/${bookingId}/accept`, {
    method: 'POST',
    token: drv.token,
  });
  assert.equal(acc1.status, 200);
  assert.equal(acc2.status, 200);
  assert.equal((acc2.json.booking as { status: string }).status, 'Rider Assigned');
});

test('Scenario 12: Online driver polling /requests keepalive & availability toggle keeps GPS fresh in dispatch pool', async () => {
  const drv = await createOnlineDriver({
    name: 'Keepalive Driver',
    vehicleType: 'car',
    lat: 9.6615,
    lng: 80.0255,
  });

  // Simulate transient stale timestamp then polling /requests with valid GPS keepalive
  await query(
    `UPDATE drivers SET last_location_at = NOW() - INTERVAL '10 minutes' WHERE id = $1`,
    [drv.driverId]
  );

  const reqStale = await api('/api/driver/requests', { token: drv.token });
  assert.equal(reqStale.status, 200);
  assert.equal(reqStale.json.isLocationFresh, false);

  const reqKeepalive = await api(
    '/api/driver/requests?lat=9.6615&lng=80.0255',
    { token: drv.token }
  );
  assert.equal(reqKeepalive.status, 200);
  assert.equal(reqKeepalive.json.isLocationFresh, true);
});

test('Scenario 21: 12-hour max driving time & 6-hour mandatory offline rest enforcement', async () => {
  const cust = await createUser('customer', 'Driving Limit Customer');
  const drv = await createOnlineDriver({
    name: 'Long Shift Driver',
    vehicleType: 'tuktuk',
    lat: 9.6615,
    lng: 80.0255,
  });

  // Fresh driver starts with full 12 hr (43200s) driving time and 0s offline cooldown
  const initialDt = await api('/api/driver/driving-time', { token: drv.token });
  assert.equal(initialDt.status, 200);
  const dt0 = initialDt.json.drivingTime as {
    maxDrivingSeconds: number;
    requiredOfflineSeconds: number;
    drivingSecondsRemaining: number;
    offlineSecondsRemaining: number;
    isCooldownActive: boolean;
  };
  assert.equal(dt0.maxDrivingSeconds, 43200);
  assert.equal(dt0.requiredOfflineSeconds, 21600);
  assert.equal(dt0.drivingSecondsRemaining, 43200);
  assert.equal(dt0.offlineSecondsRemaining, 0);
  assert.equal(dt0.isCooldownActive, false);

  // Simulate driver has accumulated 11h 55m (42900s) of prior active trip driving
  await query(
    `UPDATE drivers SET driving_seconds_used = 42900 WHERE id = $1`,
    [drv.driverId]
  );

  // Create and complete a ride whose active trip lasted 10 minutes (600s) -> pushes total over 12h
  const ride = await api('/api/rides', {
    method: 'POST',
    token: cust.token,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Hospital Rd, Jaffna',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Nallur Kovil',
      destLat: 9.6744,
      destLng: 80.0294,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(ride.status, 201);
  const bookingId = (ride.json.booking as { id: string }).id;

  assert.equal(
    (await api(`/api/driver/rides/${bookingId}/accept`, { method: 'POST', token: drv.token })).status,
    200
  );
  assert.equal(
    (await api(`/api/driver/rides/${bookingId}/arrive`, { method: 'POST', token: drv.token })).status,
    200
  );
  assert.equal(
    (await api(`/api/driver/rides/${bookingId}/start`, { method: 'POST', token: drv.token })).status,
    200
  );
  // Backdate started_at by 10 minutes so active trip duration pushes driver past 12h cap
  await query(
    `UPDATE bookings SET started_at = NOW() - INTERVAL '10 minutes' WHERE id = $1`,
    [bookingId]
  );

  const compRes = await api(`/api/driver/rides/${bookingId}/complete`, {
    method: 'POST',
    token: drv.token,
    body: { paymentMethod: 'Cash' },
  });
  assert.equal(compRes.status, 200);

  // Driver must now be automatically placed OFFLINE with a 6-hour mandatory rest cooldown
  const dtAfter = await api('/api/driver/driving-time', { token: drv.token });
  assert.equal(dtAfter.status, 200);
  const dt1 = dtAfter.json.drivingTime as {
    drivingSecondsUsed: number;
    drivingSecondsRemaining: number;
    offlineSecondsRemaining: number;
    isCooldownActive: boolean;
    canGoOnline: boolean;
  };
  assert.equal(dt1.drivingSecondsUsed, 43200);
  assert.equal(dt1.drivingSecondsRemaining, 0);
  assert.equal(dt1.isCooldownActive, true);
  assert.equal(dt1.canGoOnline, false);
  assert.ok(dt1.offlineSecondsRemaining > 21000 && dt1.offlineSecondsRemaining <= 21600);

  // Attempting to go back online during 6-hour cooldown must be rejected with 403
  const blockedOnline = await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv.token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  assert.equal(blockedOnline.status, 403);
  assert.equal(blockedOnline.json.code, 'DRIVING_TIME_LIMIT_REACHED');

  // After 6 hours offline cooldown elapses, driver automatically resets to 12 hr 0 min and can go online
  await query(
    `UPDATE drivers
     SET offline_cooldown_until = NOW() - INTERVAL '1 minute',
         last_offline_at = NOW() - INTERVAL '6 hours 1 minute'
     WHERE id = $1`,
    [drv.driverId]
  );

  const onlineAfterRest = await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv.token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  assert.equal(onlineAfterRest.status, 200);
  const dtReset = onlineAfterRest.json.drivingTime as {
    drivingSecondsUsed: number;
    drivingSecondsRemaining: number;
    offlineSecondsRemaining: number;
    isCooldownActive: boolean;
  };
  assert.equal(dtReset.drivingSecondsUsed, 0);
  assert.equal(dtReset.drivingSecondsRemaining, 43200);
  assert.equal(dtReset.offlineSecondsRemaining, 0);
  assert.equal(dtReset.isCooldownActive, false);
});

test('Scenario 22: Real demand heatmap, hourly trends, driver opportunities & safety settings endpoints', async () => {
  const drv = await createOnlineDriver({
    name: 'Video UX Driver',
    vehicleType: 'bike',
    lat: 6.9147,
    lng: 79.8501,
  });

  // 1. Demand heatmap + 24h real hourly trends
  const hmRes = await api('/api/driver/demand-heatmap?lat=6.9147&lng=79.8501', {
    token: drv.token,
  });
  assert.equal(hmRes.status, 200);
  assert.ok(Array.isArray(hmRes.json.zones));
  assert.ok(Array.isArray(hmRes.json.hourlyTrends));
  assert.equal((hmRes.json.hourlyTrends as unknown[]).length, 24);

  // 2. Discover / Opportunities endpoint & persisted save toggle
  const oppRes = await api('/api/driver/opportunities', { token: drv.token });
  assert.equal(oppRes.status, 200);
  assert.ok(Array.isArray(oppRes.json.opportunities));
  const oppList = oppRes.json.opportunities as Array<{ key: string }>;
  if (oppList.length > 0) {
    const saveRes = await api(
      `/api/driver/opportunities/${encodeURIComponent(oppList[0].key)}/save`,
      { method: 'POST', token: drv.token }
    );
    assert.equal(saveRes.status, 200);
    assert.equal(saveRes.json.saved, true);

    const savedFilterRes = await api('/api/driver/opportunities?savedOnly=true', {
      token: drv.token,
    });
    assert.equal(savedFilterRes.status, 200);
    assert.ok(
      (savedFilterRes.json.opportunities as Array<{ key: string }>).some(
        (o) => o.key === oppList[0].key
      )
    );
  }

  // 3. Safety toolkit audio setting persistence
  const safetyRes = await api('/api/driver/safety-settings', {
    method: 'PATCH',
    token: drv.token,
    body: { audioRecordingEnabled: true, emergencyContactPhone: '+94771234567' },
  });
  assert.equal(safetyRes.status, 200);
  assert.equal(safetyRes.json.audioRecordingEnabled, true);
  assert.equal(safetyRes.json.emergencyContactPhone, '+94771234567');

  const walletRes = await api('/api/driver/wallet', { token: drv.token });
  assert.equal(walletRes.status, 200);
  assert.equal(walletRes.json.safetyAudioRecordingEnabled, true);
});
