import assert from 'node:assert/strict';
import crypto from 'node:crypto';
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
let parcelPlateSeq = 1;

async function createUserToken(
  role: 'customer' | 'driver' | 'merchant' | 'partner' | 'admin',
  fullName: string
): Promise<{ id: string; token: string }> {
  const phone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const accountId = `PRC-${role.slice(0, 3).toUpperCase()}-${Math.floor(100000 + Math.random() * 899999)}`;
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

async function createOnlineRider(opts: {
  vehicleType: 'bike' | 'tuktuk' | 'car';
  lat: number;
  lng: number;
  name?: string;
}) {
  const drv = await createUserToken('driver', opts.name ?? 'Parcel Rider');
  createdDriverUserIds.push(drv.id);
  const reg = await api('/api/driver/register', {
    method: 'POST',
    token: drv.token,
    body: {
      vehicleType: opts.vehicleType,
      vehicleName: `Parcel ${opts.vehicleType} Unit`,
      plateNumber: `NP PC-${process.pid}-${parcelPlateSeq++}`,
      licenseNumber: '',
    },
  });
  assert.equal(reg.status, 201);
  const driverId = (reg.json.driver as { id: string }).id;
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
  return { userId: drv.id, driverId, token: drv.token };
}

async function setDriversOffline(userIds: string[]) {
  if (userIds.length === 0) return;
  await pool.query(
    `UPDATE drivers
     SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE', updated_at = NOW()
     WHERE user_id = ANY($1::uuid[])`,
    [userIds]
  );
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

function validParcelBody(overrides: Record<string, unknown> = {}) {
  return {
    vehicleType: 'bike',
    senderName: 'Kasun Perera',
    senderPhone: '0771234567',
    pickupAddress: '128 Hospital Rd, Jaffna',
    pickupLat: 9.6615,
    pickupLng: 80.0255,
    recipientName: 'Nimal Fernando',
    recipientPhone: '0719876543',
    destinationAddress: 'Temple Road, Nallur',
    destLat: 9.6742,
    destLng: 80.0294,
    parcelCount: 1,
    weightKg: 2.5,
    paymentMethod: 'Card (PayHere)',
    ...overrides,
  };
}

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();
  env.payhereMerchantId = env.payhereMerchantId || 'TEST_MERCHANT_123';
  env.payhereMerchantSecret = env.payhereMerchantSecret || 'test_payhere_secret_key';

  await pool.query(
    `UPDATE drivers SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE'`
  );
  await pool.query(
    `UPDATE parcel_config SET enforce_service_zones = FALSE, require_pickup_otp = TRUE, require_delivery_otp = TRUE, otp_ttl_minutes = 240, max_otp_attempts = 5 WHERE id = 'default'`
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
  await pool.query(
    `UPDATE parcel_config SET enforce_service_zones = FALSE, require_pickup_otp = TRUE, require_delivery_otp = TRUE, otp_ttl_minutes = 240, max_otp_attempts = 5 WHERE id = 'default'`
  );
  await ioServer?.close();
  server?.closeAllConnections?.();
  server?.close();
  await closeRedis();
  await pool.end();
});

test('Parcel Scenarios 1-6, 10-14: Eligibility, GPS coordinates, zone rules, capacity, prohibited items, phones, dimensions & server pricing', async () => {
  const admin = await createUserToken('admin', 'Parcel Admin');
  const cust = await createUserToken('customer', 'Sender One');

  const cfgRes = await api('/api/parcels/config');
  assert.equal(cfgRes.status, 200);
  assert.ok((cfgRes.json.maxWeightKg as number) > 0);
  assert.ok((cfgRes.json.maxParcelCount as number) >= 1);

  // 1-4: Invalid/missing GPS coordinates
  for (const badCoords of [
    { pickupLat: 0, pickupLng: 0 },
    { destLat: 0, destLng: 0 },
    { pickupLat: 95, pickupLng: 80 },
  ]) {
    const res = await api('/api/parcels', {
      method: 'POST',
      token: cust.token,
      body: validParcelBody(badCoords),
    });
    assert.equal(res.status, 400);
  }

  // 5-6: Pickup / Destination outside serviceable zone when zone enforcement enabled
  await api('/api/admin/parcel-config', {
    method: 'PATCH',
    token: admin.token,
    body: { enforceServiceZones: true },
  });
  const outPickup = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ pickupLat: 8.5874, pickupLng: 81.2152 }), // Trincomalee outside seeded zones
  });
  assert.equal(outPickup.status, 400);
  assert.match(String(outPickup.json.error), /pickup location is outside/i);

  const outDest = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ destLat: 8.5874, destLng: 81.2152 }),
  });
  assert.equal(outDest.status, 400);
  assert.match(String(outDest.json.error), /destination location is outside/i);

  await api('/api/admin/parcel-config', {
    method: 'PATCH',
    token: admin.token,
    body: { enforceServiceZones: false },
  });

  // 10: Parcel exceeds bike capacity (15kg > 8kg Bike max; 4 parcels > Bike limit)
  const overBikeWeight = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: 'bike', weightKg: 15 }),
  });
  assert.equal(overBikeWeight.status, 400);
  assert.match(String(overBikeWeight.json.error), /exceeds.*capacity/i);

  const overBikeCount = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: 'bike', weightKg: 2, parcelCount: 5 }),
  });
  assert.equal(overBikeCount.status, 400);

  // Estimate without pre-selecting bike shows bike compatible=false cleanly while tuktuk/car compatible=true
  const estMixed = await api('/api/parcels/estimate', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: undefined, weightKg: 15 }),
  });
  assert.equal(estMixed.status, 200);
  const estList = estMixed.json.estimates as Array<{
    vehicleType: string;
    compatible: boolean;
    totalFareLKR: number;
  }>;
  assert.equal(estList.find((e) => e.vehicleType === 'bike')?.compatible, false);
  assert.equal(estList.find((e) => e.vehicleType === 'tuktuk')?.compatible, true);

  // 11: Invalid parcel count rejected
  const badCount = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ parcelCount: 0 }),
  });
  assert.equal(badCount.status, 400);

  // 12-13: Invalid phone number & invalid weight
  const badPhone = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ recipientPhone: '12345' }),
  });
  assert.equal(badPhone.status, 400);

  const badWeight = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ weightKg: -2 }),
  });
  assert.equal(badWeight.status, 400);

  // 14: Frontend cannot forge totalFareLKR; booking computes authoritative pricing & snapshot
  const forged = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: { ...validParcelBody({ weightKg: 5, parcelCount: 2 }), totalPaidLKR: 1 },
  });
  assert.equal(forged.status, 201);
  const forgedBooking = forged.json.booking as { id: string; totalPaidLKR: number };
  assert.ok(forgedBooking.totalPaidLKR > 200, 'Backend must ignore client-forged price');
  await api(`/api/bookings/${forgedBooking.id}/cancel`, { method: 'POST', token: cust.token });
});

test('Parcel Scenarios 7-9, 15-24: Duplicate idempotency, payment webhook failures/dupes, dispatch matching, radius expansion, rejections, timeout, offline/stale & concurrency', async () => {
  const cust1 = await createUserToken('customer', 'Concurrent Cust 1');
  const cust2 = await createUserToken('customer', 'Concurrent Cust 2');

  // 15: Duplicate booking request idempotency
  const idemKey = `parcel-idem-${Date.now()}`;
  const b1 = await api('/api/parcels', {
    method: 'POST',
    token: cust1.token,
    body: validParcelBody({ idempotencyKey: idemKey }),
  });
  assert.equal(b1.status, 201);
  const b1Dup = await api('/api/parcels', {
    method: 'POST',
    token: cust1.token,
    body: validParcelBody({ idempotencyKey: idemKey }),
  });
  assert.equal(b1Dup.status, 200);
  assert.equal(b1Dup.json.deduplicated, true);
  assert.equal((b1Dup.json.booking as { id: string }).id, (b1.json.booking as { id: string }).id);
  // 7: No eligible riders nearby -> noDriverReason populated
  assert.ok((b1.json.booking as { noDriverReason?: string }).noDriverReason);
  await api(`/api/bookings/${(b1.json.booking as { id: string }).id}/cancel`, {
    method: 'POST',
    token: cust1.token,
  });

  // 16-17: Deferred online payment -> failed webhook cancels booking; verified webhook dispatches & dedupes duplicate webhook
  const defFail = await api('/api/parcels', {
    method: 'POST',
    token: cust1.token,
    body: validParcelBody({ deferPaymentConfirmation: true }),
  });
  assert.equal(defFail.status, 201);
  const failId = (defFail.json.booking as { id: string }).id;
  const failAmt = (defFail.json.booking as { totalPaidLKR: number }).totalPaidLKR;
  const secretHash = crypto.createHash('md5').update(env.payhereMerchantSecret).digest('hex').toUpperCase();
  const makeSig = (orderId: string, amt: string, code: string) =>
    crypto
      .createHash('md5')
      .update(`${env.payhereMerchantId}${orderId}${amt}LKR${code}${secretHash}`)
      .digest('hex')
      .toUpperCase();

  const whFail = await api('/api/payments/payhere/notify', {
    method: 'POST',
    body: {
      merchant_id: env.payhereMerchantId,
      order_id: failId,
      payment_id: 'PH-PRC-FAIL-1',
      payhere_amount: String(failAmt),
      payhere_currency: 'LKR',
      status_code: '-2',
      md5sig: makeSig(failId, String(failAmt), '-2'),
    },
  });
  assert.equal(whFail.status, 200);
  assert.equal(whFail.json.verified, false);
  const checkFail = await api(`/api/bookings/${failId}`, { token: cust1.token });
  assert.equal((checkFail.json.booking as { status: string }).status, 'Cancelled');

  // Success + duplicate webhook
  const defOk = await api('/api/parcels', {
    method: 'POST',
    token: cust1.token,
    body: validParcelBody({ deferPaymentConfirmation: true }),
  });
  const okId = (defOk.json.booking as { id: string }).id;
  const okAmt = (defOk.json.booking as { totalPaidLKR: number }).totalPaidLKR;
  const okPayload = {
    merchant_id: env.payhereMerchantId,
    order_id: okId,
    payment_id: 'PH-PRC-OK-1',
    payhere_amount: String(okAmt),
    payhere_currency: 'LKR',
    status_code: '2',
    md5sig: makeSig(okId, String(okAmt), '2'),
  };
  const whOk = await api('/api/payments/payhere/notify', { method: 'POST', body: okPayload });
  assert.equal(whOk.json.verified, true);
  assert.equal(whOk.json.deduplicated, false);
  const whOkDup = await api('/api/payments/payhere/notify', { method: 'POST', body: okPayload });
  assert.equal(whOkDup.json.deduplicated, true);
  await api(`/api/bookings/${okId}/cancel`, { method: 'POST', token: cust1.token });

  // 9, 20, 21: Wrong vehicle (tuktuk), offline driver, stale GPS driver are NOT matched to bike parcel!
  const wrongVeh = await createOnlineRider({ vehicleType: 'tuktuk', lat: 9.6615, lng: 80.0255 });
  const staleDrv = await createOnlineRider({ vehicleType: 'bike', lat: 9.6615, lng: 80.0255 });
  await pool.query(
    `UPDATE drivers SET last_location_at = NOW() - INTERVAL '20 minutes' WHERE id = $1`,
    [staleDrv.driverId]
  );
  const offDrv = await createOnlineRider({ vehicleType: 'bike', lat: 9.6615, lng: 80.0255 });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: offDrv.token,
    body: { isOnline: false },
  });

  // 8: Progressive radius expansion (bike at ~7.5km matches inside 10km ring!)
  const farBike = await createOnlineRider({ vehicleType: 'bike', lat: 9.7290, lng: 80.0255 });
  const pRad = await api('/api/parcels', {
    method: 'POST',
    token: cust1.token,
    body: validParcelBody({ vehicleType: 'bike' }),
  });
  assert.equal(pRad.status, 201);
  assert.equal(pRad.json.dispatchedDriversCount, 1);
  assert.equal(pRad.json.matchedRadiusKm, 10);
  const pRadId = (pRad.json.booking as { id: string }).id;

  // 18 & 19: Rider rejects offer -> second rider gets it -> expires on timeout
  const nearBike2 = await createOnlineRider({ vehicleType: 'bike', lat: 9.6620, lng: 80.0260 });
  const rejRes = await api(`/api/driver/rides/${pRadId}/reject`, {
    method: 'POST',
    token: farBike.token,
  });
  assert.equal(rejRes.status, 200);
  assert.equal(rejRes.json.reofferedCount, 1);

  await pool.query(
    `UPDATE ride_dispatches SET offered_at = NOW() - INTERVAL '60 seconds', expires_at = NOW() - INTERVAL '10 seconds' WHERE booking_id = $1 AND status = 'offered'`,
    [pRadId]
  );
  const expRes = await expireTimedOutDispatchOffers({ bookingId: pRadId, timeoutSeconds: 20 });
  assert.equal(expRes.expiredCount, 1);

  await api(`/api/bookings/${pRadId}/cancel`, { method: 'POST', token: cust1.token });
  await setDriversOffline([wrongVeh.userId, staleDrv.userId, offDrv.userId, farBike.userId, nearBike2.userId]);

  // 23: Two concurrent parcel bookings competing for 1 available rider -> only 1 acquires atomic lock
  const singleRider = await createOnlineRider({ vehicleType: 'bike', lat: 9.6618, lng: 80.0255 });
  const [raceA, raceB] = await Promise.all([
    api('/api/parcels', { method: 'POST', token: cust1.token, body: validParcelBody() }),
    api('/api/parcels', { method: 'POST', token: cust2.token, body: validParcelBody() }),
  ]);
  const lockedCount = [raceA, raceB].filter((r) => r.json.dispatchedDriversCount === 1).length;
  assert.equal(lockedCount, 1);
  const idA = (raceA.json.booking as { id: string }).id;
  const idB = (raceB.json.booking as { id: string }).id;

  // 22 & 24: Only the reserved booking can be accepted by singleRider; accepting the other fails 409; once accepted, another rider cannot steal it!
  const otherRider = await createOnlineRider({ vehicleType: 'bike', lat: 9.6620, lng: 80.0258 });
  const reservedId = raceA.json.dispatchedDriversCount === 1 ? idA : idB;
  const unreservedId = reservedId === idA ? idB : idA;

  const stealAttempt = await api(`/api/driver/rides/${reservedId}/accept`, {
    method: 'POST',
    token: otherRider.token,
  });
  assert.equal(stealAttempt.status, 409);

  const winAccept = await api(`/api/driver/rides/${reservedId}/accept`, {
    method: 'POST',
    token: singleRider.token,
  });
  assert.equal(winAccept.status, 200);

  // Rider already has active parcel -> cannot accept second parcel!
  const secondAccept = await api(`/api/driver/rides/${unreservedId}/accept`, {
    method: 'POST',
    token: singleRider.token,
  });
  assert.equal(secondAccept.status, 409);

  await api(`/api/bookings/${reservedId}/cancel`, { method: 'POST', token: singleRider.token });
  await api(`/api/bookings/${reservedId}/cancel`, { method: 'POST', token: cust1.token }).catch(() => {});
  await api(`/api/bookings/${unreservedId}/cancel`, { method: 'POST', token: cust2.token }).catch(() => {});
  await setDriversOffline([singleRider.userId, otherRider.userId]);
});

test('Parcel Scenarios 25-45: Pickup OTP, cancellations/fees, Delivery OTP brute force & expiry, reconnect, failed delivery & return-to-sender, earnings, history & security/admin ACLs', async () => {
  const admin = await createUserToken('admin', 'Ops Admin');
  const cust = await createUserToken('customer', 'Lifecycle Customer');
  const intruder = await createUserToken('customer', 'Nosy Intruder');
  const rider = await createOnlineRider({ vehicleType: 'tuktuk', lat: 9.6615, lng: 80.0255 });

  // 44 & 45: Security ACL checks
  const unauthAdmin = await api('/api/admin/parcel-config', { token: cust.token });
  assert.equal(unauthAdmin.status, 403);

  // Create booking for full lifecycle
  const bookRes = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: 'tuktuk', weightKg: 12 }),
  });
  assert.equal(bookRes.status, 201);
  const bookingId = (bookRes.json.booking as { id: string }).id;
  const pickupOtp = bookRes.json.pickupOtp as string;
  const deliveryOtp = bookRes.json.deliveryOtp as string;
  assert.equal(pickupOtp.length, 6);
  assert.equal(deliveryOtp.length, 6);

  // Ensure security codes endpoint is blocked to intruder & allowed to owner
  const stolenCodes = await api(`/api/parcels/${bookingId}/security-codes`, { token: intruder.token });
  assert.equal(stolenCodes.status, 403);
  const ownerCodes = await api(`/api/parcels/${bookingId}/security-codes`, { token: cust.token });
  assert.equal(ownerCodes.status, 200);
  assert.equal(ownerCodes.json.pickupOtp, pickupOtp);

  const stolenBooking = await api(`/api/bookings/${bookingId}`, { token: intruder.token });
  assert.equal(stolenBooking.status, 403);

  // Rider accepts
  const acc = await api(`/api/driver/rides/${bookingId}/accept`, { method: 'POST', token: rider.token });
  assert.equal(acc.status, 200);

  // 29: Check cancellation fee rule on another parcel cancelled AFTER rider accept (before pickup)
  const r2 = await createOnlineRider({ vehicleType: 'tuktuk', lat: 9.662, lng: 80.026 });
  const cancelFeeTest = await api('/api/parcels', {
    method: 'POST',
    token: intruder.token,
    body: validParcelBody({ vehicleType: 'tuktuk', weightKg: 10 }),
  });
  const cfId = (cancelFeeTest.json.booking as { id: string }).id;
  const r2Acc = await api(`/api/driver/rides/${cfId}/accept`, { method: 'POST', token: r2.token });
  assert.equal(r2Acc.status, 200);
  const custCancelAfterAssign = await api(`/api/bookings/${cfId}/cancel`, {
    method: 'POST',
    token: intruder.token,
  });
  assert.equal(custCancelAfterAssign.status, 200);
  assert.equal((custCancelAfterAssign.json.booking as { cancellationFeeLKR: number }).cancellationFeeLKR, 100);
  await setDriversOffline([r2.userId]);

  // 26: Rider arrives at pickup
  const arr = await api(`/api/driver/rides/${bookingId}/arrive`, { method: 'POST', token: rider.token });
  assert.equal(arr.status, 200);
  assert.equal((arr.json.booking as { status: string }).status, 'Arrived');

  // 27: Invalid pickup OTP fails
  const badPickupOtp = await api(`/api/parcels/${bookingId}/pickup-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { pickupOtp: '000000', parcelCondition: 'Sealed' },
  });
  assert.equal(badPickupOtp.status, 400);

  // 28: Valid pickup OTP succeeds -> status becomes On the Way
  const okPickup = await api(`/api/parcels/${bookingId}/pickup-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { pickupOtp, parcelCondition: 'Intact Box', lat: 9.6615, lng: 80.0255 },
  });
  assert.equal(okPickup.status, 200);
  assert.equal((okPickup.json.booking as { status: string }).status, 'On the Way');

  // 30: Customer cancellation AFTER pickup is blocked
  const postPickupCancel = await api(`/api/bookings/${bookingId}/cancel`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(postPickupCancel.status, 400);
  assert.match(String(postPickupCancel.json.error), /already been picked up/i);

  // 38 & 39: Network disconnect & reconnect during live GPS tracking
  const sock1 = ioClient(baseUrl, { auth: { token: cust.token } });
  await new Promise<void>((resolve) => sock1.on('connect', () => resolve()));
  sock1.disconnect();
  const gpsPush = await api('/api/driver/location', {
    method: 'POST',
    token: rider.token,
    body: { lat: 9.6680, lng: 80.0275, heading: 45, speedKmh: 26, bookingId },
  });
  assert.equal(gpsPush.status, 200);
  const sock2 = ioClient(baseUrl, { auth: { token: cust.token } });
  await new Promise<void>((resolve) => sock2.on('connect', () => resolve()));
  const arrDest = await api(`/api/parcels/${bookingId}/arrived-destination`, {
    method: 'POST',
    token: rider.token,
  });
  assert.equal(arrDest.status, 200);
  assert.equal(
    ((arrDest.json.booking as { parcelDetails: { lifecycleStage: string } }).parcelDetails).lifecycleStage,
    'ARRIVED_AT_DESTINATION'
  );
  sock2.disconnect();

  // 33: Invalid delivery OTP rejected
  const badDelivOtp = await api(`/api/parcels/${bookingId}/deliver-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { deliveryOtp: '000001' },
  });
  assert.equal(badDelivOtp.status, 400);

  // 36, 37, 42, 43: Successful delivery OTP completion, duplicate blocked, exact rider earnings + history
  const okDeliv = await api(`/api/parcels/${bookingId}/deliver-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { deliveryOtp, recipientVerifiedName: 'Nimal Fernando', lat: 9.6742, lng: 80.0294 },
  });
  assert.equal(okDeliv.status, 200);
  const doneB = okDeliv.json.booking as {
    status: string;
    totalPaidLKR: number;
    riderEarningsLKR: number;
    platformCommissionLKR: number;
  };
  assert.equal(doneB.status, 'Delivered');
  assert.equal(doneB.riderEarningsLKR + doneB.platformCommissionLKR, doneB.totalPaidLKR);

  const dupDeliv = await api(`/api/parcels/${bookingId}/deliver-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { deliveryOtp },
  });
  assert.equal(dupDeliv.status, 400);

  // Complete audit history present
  const histRes = await api(`/api/parcels/${bookingId}/history`, { token: cust.token });
  assert.equal(histRes.status, 200);
  const stages = (histRes.json.history as Array<{ toStage: string }>).map((h) => h.toStage);
  assert.ok(stages.includes('SEARCHING_FOR_RIDER'));
  assert.ok(stages.includes('RIDER_ACCEPTED'));
  assert.ok(stages.includes('ARRIVED_AT_PICKUP'));
  assert.ok(stages.includes('PARCEL_PICKED_UP'));
  assert.ok(stages.includes('ARRIVED_AT_DESTINATION'));
  assert.ok(stages.includes('DELIVERED'));

  // 34 & 35: OTP expiration & excessive attempts lockout
  const bruteBook = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: 'tuktuk', weightKg: 4 }),
  });
  const bruteId = (bruteBook.json.booking as { id: string }).id;
  await api(`/api/driver/rides/${bruteId}/accept`, { method: 'POST', token: rider.token });
  await api(`/api/driver/rides/${bruteId}/arrive`, { method: 'POST', token: rider.token });
  await api(`/api/parcels/${bruteId}/pickup-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { pickupOtp: bruteBook.json.pickupOtp },
  });
  for (let i = 0; i < 5; i++) {
    const attempt = await api(`/api/parcels/${bruteId}/deliver-confirm`, {
      method: 'POST',
      token: rider.token,
      body: { deliveryOtp: '000000' },
    });
    assert.equal(attempt.status, 400);
  }
  const lockedAttempt = await api(`/api/parcels/${bruteId}/deliver-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { deliveryOtp: bruteBook.json.deliveryOtp },
  });
  assert.equal(lockedAttempt.status, 400);
  assert.match(String(lockedAttempt.json.error), /maximum delivery otp attempts exceeded/i);

  // 25, 31, 32, 40: Failed delivery & Return-to-Sender workflow
  const failDeliv = await api(`/api/parcels/${bruteId}/delivery-failed`, {
    method: 'POST',
    token: rider.token,
    body: { reason: 'Recipient refused parcel / OTP locked', initiateReturn: true },
  });
  assert.equal(failDeliv.status, 200);
  assert.equal((failDeliv.json.booking as { status: string }).status, 'Return Initiated');

  const retDone = await api(`/api/parcels/${bruteId}/return-complete`, {
    method: 'POST',
    token: rider.token,
    body: { notes: 'Returned intact to sender gate' },
  });
  assert.equal(retDone.status, 200);
  assert.equal((retDone.json.booking as { status: string }).status, 'Returned to Sender');

  // Expired OTP check
  const expBook = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: validParcelBody({ vehicleType: 'tuktuk', weightKg: 3 }),
  });
  const expId = (expBook.json.booking as { id: string }).id;
  await api(`/api/driver/rides/${expId}/accept`, { method: 'POST', token: rider.token });
  await api(`/api/driver/rides/${expId}/arrive`, { method: 'POST', token: rider.token });
  await pool.query(
    `UPDATE parcel_deliveries SET pickup_otp_expires_at = NOW() - INTERVAL '5 minutes' WHERE booking_id = $1`,
    [expId]
  );
  const expPickup = await api(`/api/parcels/${expId}/pickup-confirm`, {
    method: 'POST',
    token: rider.token,
    body: { pickupOtp: expBook.json.pickupOtp },
  });
  assert.equal(expPickup.status, 400);
  assert.match(String(expPickup.json.error), /expired/i);

  // Admin Ops: list parcels, manual reassign, & audit logs
  const adminParcels = await api('/api/admin/parcels', { token: admin.token });
  assert.equal(adminParcels.status, 200);
  assert.ok((adminParcels.json.parcels as unknown[]).length >= 3);

  const reassignRes = await api(`/api/admin/parcels/${expId}/reassign`, {
    method: 'POST',
    token: admin.token,
    body: { reason: 'Sender requested faster courier' },
  });
  assert.equal(reassignRes.status, 200);

  const auditRes = await api('/api/admin/audit-logs', { token: admin.token });
  assert.equal(auditRes.status, 200);
  assert.ok((auditRes.json.logs as unknown[]).length >= 1);

  await api(`/api/admin/bookings/${expId}/cancel`, {
    method: 'POST',
    token: admin.token,
    body: { reason: 'Test cleanup' },
  });
  await setDriversOffline([rider.userId]);
});

test('Parcel Scenarios 41-42: PickMe parcel metadata (deliveryType, direction, itemTypes, payerSide, POD, multi-drop) + expand-vehicles & cancel reason', async () => {
  const cust = await createUserToken('customer', 'PickMe Parcel Tester');
  const pickRes = await api('/api/parcels', {
    method: 'POST',
    token: cust.token,
    body: {
      ...validParcelBody({ vehicleType: 'bike', weightKg: 2.0 }),
      deliveryType: 'instant',
      parcelDirection: 'send',
      itemTypes: ['Documents', 'Groceries'],
      payerSide: 'recipient',
      proofOfDeliveryRequired: true,
      parcelNote: 'Leave with security desk if unavailable',
      additionalDrops: [
        {
          address: 'Bambalapitiya Junction, Colombo 04',
          lat: 6.8942,
          lng: 79.8558,
          contactName: 'Sunil Perera',
          contactPhone: '0772223344',
          note: 'Drop 2 gate code 4421',
          proofOfDelivery: false,
        },
      ],
    },
  });
  assert.equal(pickRes.status, 201);
  const booking = pickRes.json.booking as {
    id: string;
    subtitle: string;
    itemsSummary: string[];
  };
  assert.match(booking.subtitle, /\+1 drop/);
  assert.ok(
    booking.itemsSummary.some((s) => s.includes('Documents, Groceries')),
    'Expected selected itemTypes in itemsSummary'
  );
  assert.ok(
    booking.itemsSummary.some((s) => s.includes('Payer: Recipient')),
    'Expected recipient payer in itemsSummary'
  );
  assert.ok(
    booking.itemsSummary.some((s) => s.includes('POD Required')),
    'Expected POD indicator in itemsSummary'
  );

  // Expand vehicle search on searching parcel booking (re-prices via parcel_config + isParcel=true)
  const expandRes = await api(`/api/rides/${booking.id}/expand-vehicles`, {
    method: 'POST',
    token: cust.token,
    body: { vehicleTypes: ['tuktuk', 'car'] },
  });
  assert.equal(expandRes.status, 200);
  const expanded = expandRes.json.booking as { vehicleType: string };
  assert.ok(['tuktuk', 'car'].includes(expanded.vehicleType));

  // Cancel with PickMe reason
  const cancelRes = await api(`/api/bookings/${booking.id}/cancel`, {
    method: 'POST',
    token: cust.token,
    body: { reason: 'Booked by mistake' },
  });
  assert.equal(cancelRes.status, 200);
  assert.equal((cancelRes.json.booking as { status: string }).status, 'Cancelled');
});
