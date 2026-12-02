import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { Server as SocketIOServer } from 'socket.io';
import { io as ioClient } from 'socket.io-client';
import { createApp } from '../src/app.js';
import { closeRedis, initRedis } from '../src/config/redis.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool } from '../src/db/pool.js';
import { runCatalogSeed } from '../src/db/seed.js';
import { signAccessToken } from '../src/services/auth.service.js';
import { createSocketServer } from '../src/websocket/socket.js';

let server: http.Server;
let ioServer: SocketIOServer;
let baseUrl: string;
let sharedCustomerToken = '';
let sharedDriverToken = '';
let sharedDriverPhone = '';
let sharedMerchantToken = '';
let sharedAdminToken = '';

async function getAdminToken(): Promise<string> {
  if (sharedAdminToken) return sharedAdminToken;
  const adminPhone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const accountId = `ADM-${Math.floor(100000 + Math.random() * 899999)}`;
  const ins = await pool.query<{ id: string; account_id: string; phone: string; role: string }>(
    `INSERT INTO users (account_id, full_name, phone, role)
     VALUES ($1, 'E2E Admin', $2, 'admin')
     RETURNING id, account_id, phone, role`,
    [accountId, adminPhone]
  );
  const u = ins.rows[0];
  sharedAdminToken = signAccessToken({
    sub: u.id,
    accountId: u.account_id,
    phone: u.phone,
    role: u.role,
  });
  return sharedAdminToken;
}

async function approveRestaurant(restaurantId: string): Promise<void> {
  const token = await getAdminToken();
  const res = await api(`/api/admin/restaurants/${restaurantId}/approval`, {
    method: 'PATCH',
    token,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(res.status, 200);
}

async function approveDriver(driverId: string): Promise<void> {
  const bridgeToken = signAccessToken({
    sub: 'ADM-ALLOWLIST',
    accountId: 'ADM-ALLOWLIST',
    phone: '',
    role: 'admin',
    adminBridge: true,
  });
  const res = await api(`/api/admin/drivers/${driverId}/approval`, {
    method: 'PATCH',
    token: bridgeToken,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(res.status, 200);
}

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();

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
  await ioServer?.close();
  server?.closeAllConnections?.();
  server?.close();
  await closeRedis();
  await pool.end();
});

async function api(
  path: string,
  options: { method?: string; token?: string; body?: unknown } = {}
) {
  const res = await fetch(`${baseUrl}${path}`, {
    method: options.method ?? 'GET',
    headers: {
      'Content-Type': 'application/json',
      ...(options.token ? { Authorization: `Bearer ${options.token}` } : {}),
    },
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  const json = (await res.json()) as Record<string, unknown>;
  return { status: res.status, json };
}

test('Full end-to-end ride hailing + GPS tracking + Eats + 10% Savings flow', async () => {
  // 1. Health check
  const health = await api('/health');
  assert.equal(health.status, 200);
  assert.equal(health.json.postgres, 'connected');

  // 2. Bootstrap catalog
  const boot = await api('/api/bootstrap');
  assert.equal(boot.status, 200);
  assert.ok((boot.json.locations as unknown[]).length >= 9);
  assert.ok((boot.json.vehicles as unknown[]).length === 3);
  assert.ok(Array.isArray(boot.json.restaurants));
  assert.ok(Array.isArray(boot.json.offers));

  // 3. Authenticate Customer & Driver via OTP
  const custPhone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const drvPhone = `+9471${Math.floor(1000000 + Math.random() * 8999999)}`;

  const custOtpReq = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: custPhone },
  });
  assert.equal(custOtpReq.status, 200);
  const custAuth = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: {
      phone: custPhone,
      otp: custOtpReq.json.devOtp,
      fullName: 'Kasun Perera',
      email: 'kasun@godude.lk',
    },
  });
  assert.equal(custAuth.status, 200);
  const custToken = custAuth.json.accessToken as string;

  const drvOtpReq = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: drvPhone },
  });
  const drvAuth = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: {
      phone: drvPhone,
      otp: drvOtpReq.json.devOtp,
      fullName: 'Nuwan Kumara',
      role: 'driver',
    },
  });
  assert.equal(drvAuth.status, 200);
  const drvToken = drvAuth.json.accessToken as string;

  // 4. Register Driver -> blocked from going online until approved by Admin -> then goes online
  const drvReg = await api('/api/driver/register', {
    method: 'POST',
    token: drvToken,
    body: {
      vehicleType: 'tuktuk',
      vehicleName: 'Bajaj RE 4S Tuk-Tuk',
      plateNumber: `WP-TEST-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: 'B1234567',
    },
  });
  assert.equal(drvReg.status, 201);
  const regDriverObj = drvReg.json.driver as { id: string; isVerified: boolean; vehicleApproved: boolean };
  assert.equal(regDriverObj.isVerified, false);
  assert.equal(regDriverObj.vehicleApproved, false);

  const blockedOnline = await api('/api/driver/availability', {
    method: 'PATCH',
    token: drvToken,
    body: { isOnline: true, lat: 6.915, lng: 79.8505 },
  });
  assert.equal(blockedOnline.status, 403);

  await approveDriver(regDriverObj.id);

  const onlineRes = await api('/api/driver/availability', {
    method: 'PATCH',
    token: drvToken,
    body: { isOnline: true, lat: 6.915, lng: 79.8505 },
  });
  assert.equal(onlineRes.status, 200);

  // 5. Connect WebSockets for both Customer and Driver
  const drvSocket = ioClient(baseUrl, { auth: { token: drvToken } });
  const custSocket = ioClient(baseUrl, { auth: { token: custToken } });

  try {
    await Promise.all([
      new Promise<void>((resolve) => drvSocket.on('connect', () => resolve())),
      new Promise<void>((resolve) => custSocket.on('connect', () => resolve())),
    ]);

    // 6. Nearby drivers query returns the online Tuk-Tuk
    const nearby = await api('/api/drivers/nearby?lat=6.9147&lng=79.8501&radiusKm=5&vehicleType=tuktuk', {
      token: custToken,
    });
    assert.equal(nearby.status, 200);
    assert.ok((nearby.json.drivers as unknown[]).length >= 1);

    // 7. Ride estimate
    const est = await api('/api/rides/estimate', {
      method: 'POST',
      token: custToken,
      body: {
        originLat: 6.9147,
        originLng: 79.8501,
        destLat: 6.9328,
        destLng: 79.8438,
        isParcel: false,
      },
    });
    assert.equal(est.status, 200);
    assert.ok((est.json.distanceKm as number) > 1.5);
    assert.ok((est.json.polyline as unknown[]).length >= 2);

    // 8. Customer books Flexible Ride -> Driver receives offer via Socket.IO
    const offerPromise = new Promise<Record<string, unknown>>((resolve) => {
      drvSocket.once('driver:ride:offer', (payload) => resolve(payload));
    });

    const bookRes = await api('/api/rides', {
      method: 'POST',
      token: custToken,
      body: {
        bookingMode: 'flexible',
        isParcel: false,
        vehicleType: 'tuktuk',
        pickupAddress: '42 Galle Road, Kollupitiya, Colombo 03',
        pickupLat: 6.9147,
        pickupLng: 79.8501,
        paymentMethod: 'LankaPay QR',
      },
    });
    assert.equal(bookRes.status, 201);
    const bookingId = (bookRes.json.booking as { id: string }).id;

    const offer = await offerPromise;
    assert.equal(offer.bookingId, bookingId);

    // Customer subscribes to live booking updates and waits for room join ack
    await new Promise<void>((resolve) => {
      custSocket.once('booking:subscribed', () => resolve());
      custSocket.emit('booking:subscribe', { bookingId });
    });

    // 9. Driver accepts, arrives, starts trip
    const acceptRes = await api(`/api/driver/rides/${bookingId}/accept`, {
      method: 'POST',
      token: drvToken,
    });
    assert.equal(acceptRes.status, 200);
    assert.equal((acceptRes.json.booking as { status: string }).status, 'Rider Assigned');

    const arriveRes = await api(`/api/driver/rides/${bookingId}/arrive`, {
      method: 'POST',
      token: drvToken,
    });
    assert.equal(arriveRes.status, 200);

    const startRes = await api(`/api/driver/rides/${bookingId}/start`, {
      method: 'POST',
      token: drvToken,
    });
    assert.equal(startRes.status, 200);
    assert.equal((startRes.json.booking as { status: string }).status, 'On the Way');

    // 10. Driver emits real GPS breadcrumbs via WebSocket; Customer receives live distance + fare!
    const locUpdatePromise = new Promise<Record<string, unknown>>((resolve) => {
      custSocket.on('booking:location:updated', (p) => {
        if ((p.actualDistanceKm as number) > 0.02) resolve(p);
      });
    });

    await new Promise<void>((resolve) => setTimeout(resolve, 1200));

    await new Promise<void>((resolve) => {
      drvSocket.emit(
        'driver:location:update',
        { lat: 6.9153, lng: 79.8505, speedKmh: 32, heading: 0, accuracyM: 6, bookingId },
        () => resolve()
      );
    });

    const liveTelemetry = await locUpdatePromise;
    assert.ok((liveTelemetry.actualDistanceKm as number) > 0.02);
    assert.ok((liveTelemetry.runningTotalLKR as number) >= 160);

    // 11. Complete trip -> 10% Savings Wallet credited
    const completeRes = await api(`/api/driver/rides/${bookingId}/complete`, {
      method: 'POST',
      token: drvToken,
    });
    assert.equal(completeRes.status, 200);
    const completedBooking = completeRes.json.booking as {
      status: string;
      savingsEarnedLKR: number;
    };
    assert.equal(completedBooking.status, 'Completed');
    assert.ok(completedBooking.savingsEarnedLKR > 0);

    // 12. Register a real restaurant + menu item and place GoDude Eats order (no premature savings before delivery)
    const eatsMerchPhone = `+9475${Math.floor(1000000 + Math.random() * 8999999)}`;
    const eatsMerchOtp = await api('/api/auth/request-otp', {
      method: 'POST',
      body: { phone: eatsMerchPhone },
    });
    const eatsMerchAuth = await api('/api/auth/verify-otp', {
      method: 'POST',
      body: {
        phone: eatsMerchPhone,
        otp: eatsMerchOtp.json.devOtp,
        fullName: 'Jaffna Partner Kitchen Owner',
        role: 'merchant',
      },
    });
    const eatsMerchToken = eatsMerchAuth.json.accessToken as string;

    sharedCustomerToken = custToken;
    sharedDriverToken = drvToken;
    sharedDriverPhone = drvPhone;
    sharedMerchantToken = eatsMerchToken;

    const restCreate = await api('/api/merchant/restaurant', {
      method: 'POST',
      token: eatsMerchToken,
      body: {
        name: 'E2E Test Sri Lankan Kitchen',
        city: 'Colombo',
        address: '42 Galle Road, Colombo 03',
        deliveryTimeMins: 22,
        deliveryFeeLKR: 140,
      },
    });
    assert.equal(restCreate.status, 201);
    const createdRestId = (restCreate.json.restaurant as { id: string }).id;
    await approveRestaurant(createdRestId);

    const dishCreate = await api('/api/merchant/menu', {
      method: 'POST',
      token: eatsMerchToken,
      body: {
        name: 'E2E Creamy Cheese Kottu',
        category: 'Kottu & Roti',
        description: 'Test dish for E2E order',
        priceLKR: 1580,
      },
    });
    assert.equal(dishCreate.status, 201);
    const createdFoodId = (dishCreate.json.item as { id: string }).id;

    const foodOrderRes = await api('/api/foods/orders', {
      method: 'POST',
      token: custToken,
      body: {
        restaurantId: createdRestId,
        deliveryAddress: '42 Galle Road, Kollupitiya, Colombo 03',
        paymentMethod: 'Card (PayHere)',
        items: [
          {
            foodItemId: createdFoodId,
            quantity: 2,
            portion: 'Large',
            spiceLevel: 'Medium Spicy',
            addonIds: [],
          },
        ],
      },
    });
    assert.equal(foodOrderRes.status, 201);

    // Complete a longer inter-city P2P ride (Colombo -> Kalutara ~38 km) so customer has > LKR 400 verified savings
    const longRideRes = await api('/api/rides', {
      method: 'POST',
      token: custToken,
      body: {
        bookingMode: 'p2p',
        isParcel: false,
        vehicleType: 'tuktuk',
        pickupAddress: '42 Galle Road, Kollupitiya, Colombo 03',
        pickupLat: 6.9147,
        pickupLng: 79.8501,
        destinationAddress: 'Kalutara Bodhiya, Kalutara',
        destLat: 6.5854,
        destLng: 79.9607,
        paymentMethod: 'Visa •••• 4521',
      },
    });
    assert.equal(longRideRes.status, 201);
    const longRideId = (longRideRes.json.booking as { id: string }).id;
    await api(`/api/driver/rides/${longRideId}/accept`, { method: 'POST', token: drvToken });
    await api(`/api/driver/rides/${longRideId}/arrive`, { method: 'POST', token: drvToken });
    await api(`/api/driver/rides/${longRideId}/start`, { method: 'POST', token: drvToken });
    const longDone = await api(`/api/driver/rides/${longRideId}/complete`, { method: 'POST', token: drvToken });
    assert.equal(longDone.status, 200);

    // 13. Verify Savings Wallet balance & monthly withdrawal enforcement
    const savRes = await api('/api/savings/summary', { token: custToken });
    assert.equal(savRes.status, 200);
    const balance = (savRes.json.summary as { totalBalanceLKR: number }).totalBalanceLKR;
    assert.ok(balance >= 400, `Expected savings balance >= 400, got ${balance}`);

    const bankRes = await api('/api/me/bank-accounts', {
      method: 'POST',
      token: custToken,
      body: {
        bankName: 'Commercial Bank of Ceylon PLC',
        branchName: 'Kollupitiya',
        accountHolder: 'Kasun Perera',
        accountNumber: '800412347821',
      },
    });
    assert.equal(bankRes.status, 201);
    const bankId = bankRes.json.id as string;

    const w1 = await api('/api/savings/withdraw', {
      method: 'POST',
      token: custToken,
      body: { amountLKR: 200, bankAccountId: bankId },
    });
    assert.equal(w1.status, 201);

    // Second withdrawal in same month must fail
    const w2 = await api('/api/savings/withdraw', {
      method: 'POST',
      token: custToken,
      body: { amountLKR: 200, bankAccountId: bankId },
    });
    assert.equal(w2.status, 400);

    // Donate remaining savings to 1990 Suwa Seriya
    const don = await api('/api/savings/donate', {
      method: 'POST',
      token: custToken,
      body: { amountLKR: 100, charityId: 'char-suwaseriya' },
    });
    assert.equal(don.status, 201);
  } finally {
    drvSocket.disconnect();
    custSocket.disconnect();
  }
});

test('Merchant / Restaurant Partner API: register restaurant, add menu item, receive & advance order', async () => {
  const merchPhone = `+9476${Math.floor(1000000 + Math.random() * 8999999)}`;
  const merchOtp = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: merchPhone },
  });
  const merchAuth = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: {
      phone: merchPhone,
      otp: merchOtp.json.devOtp,
      fullName: 'Kandy Kitchen Partner',
      role: 'merchant',
    },
  });
  assert.equal(merchAuth.status, 200);
  const merchToken = merchAuth.json.accessToken as string;

  const regRest = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merchToken,
    body: {
      name: 'Colombo Kottu Partner Hub',
      city: 'Colombo',
      address: '101 Galle Road, Colombo 03',
      deliveryTimeMins: 20,
      deliveryFeeLKR: 120,
    },
  });
  assert.equal(regRest.status, 201);
  const restId = (regRest.json.restaurant as { id: string }).id;
  await approveRestaurant(restId);

  const addItem = await api('/api/merchant/menu', {
    method: 'POST',
    token: merchToken,
    body: {
      name: 'Partner Special Kottu',
      category: 'Kottu & Roti',
      description: 'Freshly prepared partner special kottu',
      priceLKR: 1350,
    },
  });
  assert.equal(addItem.status, 201);
  const itemId = (addItem.json.item as { id: string }).id;

  const merchSocket = ioClient(baseUrl, { auth: { token: merchToken } });
  await new Promise<void>((resolve) => merchSocket.on('connect', () => resolve()));

  const newOrderPromise = new Promise<Record<string, unknown>>((resolve) => {
    merchSocket.once('merchant:order:new', (p) => resolve(p));
  });

  // Customer places order at this new restaurant
  const custToken = sharedCustomerToken;

  const orderRes = await api('/api/foods/orders', {
    method: 'POST',
    token: custToken,
    body: {
      restaurantId: restId,
      deliveryAddress: '10 Liberty Plaza, Colombo 03',
      paymentMethod: 'Visa •••• 4242',
      items: [
        {
          foodItemId: itemId,
          quantity: 1,
          portion: 'Regular',
          spiceLevel: 'Medium Spicy',
          addonIds: [],
        },
      ],
    },
  });
  assert.equal(orderRes.status, 201);
  const orderId = (orderRes.json.booking as { id: string }).id;

  const socketOrder = await newOrderPromise;
  assert.equal(socketOrder.id, orderId);

  const prepRes = await api(`/api/merchant/orders/${orderId}/status`, {
    method: 'POST',
    token: merchToken,
    body: { status: 'Preparing', estimatedPrepTimeMins: 15 },
  });
  assert.equal(prepRes.status, 200);
  assert.equal((prepRes.json.order as { status: string }).status, 'Preparing');

  // Merchant must not bypass rider pickup directly into Delivered
  const invalidDelivRes = await api(`/api/merchant/orders/${orderId}/status`, {
    method: 'POST',
    token: merchToken,
    body: { status: 'Delivered' },
  });
  assert.equal(invalidDelivRes.status, 400);

  const readyRes = await api(`/api/merchant/orders/${orderId}/status`, {
    method: 'POST',
    token: merchToken,
    body: { status: 'Ready for Pickup' },
  });
  assert.equal(readyRes.status, 200);
  assert.equal((readyRes.json.order as { status: string }).status, 'Ready for Pickup');

  // Clean up test order so sharedDriverToken's dispatch reservation is released for later tests
  await api(`/api/merchant/orders/${orderId}/status`, {
    method: 'POST',
    token: merchToken,
    body: { status: 'Cancelled' },
  });

  merchSocket.disconnect();
});

test('Islandwide bootstrap includes Jaffna and /api/auth/google validates ID tokens', async () => {
  const boot = await api('/api/bootstrap');
  assert.equal(boot.status, 200);
  const locs = boot.json.locations as Array<{ id: string; city: string }>;
  assert.ok(locs.some((l) => l.id === 'loc-jaffna' && l.city === 'Jaffna'));

  const badGoogle = await api('/api/auth/google', {
    method: 'POST',
    body: { idToken: 'invalid_google_token_string_123456' },
  });
  assert.equal(badGoogle.status, 401);
});

test('IDOR protection blocks unauthorized users from viewing other users bookings or GPS breadcrumbs', async () => {
  const victimToken = sharedCustomerToken;
  const attackerToken = sharedDriverToken;

  const ride = await api('/api/rides', {
    method: 'POST',
    token: victimToken,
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
  assert.equal(ride.status, 201);
  const bookingId = (ride.json.booking as { id: string }).id;

  const stolenBooking = await api(`/api/bookings/${bookingId}`, { token: attackerToken });
  assert.equal(stolenBooking.status, 403);

  const stolenCrumbs = await api(`/api/rides/${bookingId}/breadcrumbs`, { token: attackerToken });
  assert.equal(stolenCrumbs.status, 403);
});

test('Closed restaurants disappear from customer catalog in real time and reject new orders', async () => {
  const merchPhone = `+9476${Math.floor(1000000 + Math.random() * 8999999)}`;
  const merchOtp = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: merchPhone },
  });
  const merchAuth = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: { phone: merchPhone, otp: merchOtp.json.devOtp, role: 'merchant' },
  });
  assert.equal(merchAuth.status, 200);
  const merchToken = merchAuth.json.accessToken as string;

  const regRest = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merchToken,
    body: {
      name: 'Toggle Open Kitchen',
      city: 'Jaffna',
      address: '15 Hospital Road, Jaffna',
    },
  });
  assert.equal(regRest.status, 201);
  const restId = (regRest.json.restaurant as { id: string }).id;
  await approveRestaurant(restId);

  const addItem = await api('/api/merchant/menu', {
    method: 'POST',
    token: merchToken,
    body: {
      name: 'Toggle Kottu',
      category: 'Kottu & Roti',
      description: 'Spicy toggle test kottu',
      priceLKR: 1100,
    },
  });
  assert.equal(addItem.status, 201);
  const itemId = (addItem.json.item as { id: string }).id;

  const bootOpen = await api('/api/bootstrap');
  assert.ok(
    (bootOpen.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId)
  );
  assert.ok(
    (bootOpen.json.foodItems as Array<{ id: string }>).some((f) => f.id === itemId)
  );

  // Connect a customer socket and wait for real-time catalog:updated on store close
  const custToken = sharedCustomerToken;

  const custSocket = ioClient(baseUrl, { auth: { token: custToken } });
  try {
    await new Promise<void>((resolve) => custSocket.on('connect', () => resolve()));
    const catalogUpdatedPromise = new Promise<Record<string, unknown>>((resolve) => {
      custSocket.once('catalog:updated', (p) => resolve(p));
    });

    const closeRes = await api('/api/merchant/restaurant', {
      method: 'PATCH',
      token: merchToken,
      body: { isOpen: false },
    });
    assert.equal(closeRes.status, 200);
    const catalogEvent = await catalogUpdatedPromise;
    assert.equal(catalogEvent.restaurantId, restId);
    assert.equal(catalogEvent.isOpen, false);

    // Closed restaurant remains browsable in /api/bootstrap & /api/foods/restaurants with isOpen=false and storeStatus=CLOSED
    const bootClosed = await api('/api/bootstrap');
    const bootClosedRest = (
      bootClosed.json.restaurants as Array<{ id: string; isOpen: boolean; storeStatus?: string }>
    ).find((r) => r.id === restId);
    assert.ok(bootClosedRest, 'Closed approved restaurant should stay browsable with Closed badge');
    assert.equal(bootClosedRest.isOpen, false);
    assert.equal(bootClosedRest.storeStatus, 'CLOSED');

    const foodsClosed = await api('/api/foods/restaurants', { token: custToken });
    assert.equal(foodsClosed.status, 200);
    const foodsClosedRest = (
      foodsClosed.json.restaurants as Array<{ id: string; isOpen: boolean; storeStatus?: string }>
    ).find((r) => r.id === restId);
    assert.ok(foodsClosedRest);
    assert.equal(foodsClosedRest.isOpen, false);

    // Orders against closed restaurant must fail
    const blockedOrder = await api('/api/foods/orders', {
      method: 'POST',
      token: custToken,
      body: {
        restaurantId: restId,
        deliveryAddress: '10 Jaffna Town',
        paymentMethod: 'Cash',
        items: [
          {
            foodItemId: itemId,
            quantity: 1,
            portion: 'Regular',
            spiceLevel: 'Medium Spicy',
            addonIds: [],
          },
        ],
      },
    });
    assert.equal(blockedOrder.status, 400);

    // Re-opening restores visibility
    const reopenRes = await api('/api/merchant/restaurant', {
      method: 'PATCH',
      token: merchToken,
      body: { isOpen: true },
    });
    assert.equal(reopenRes.status, 200);
    const bootReopened = await api('/api/bootstrap');
    assert.ok(
      (bootReopened.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId)
    );
  } finally {
    custSocket.disconnect();
  }
});

test('Strict portal isolation prevents cross-access between Driver and Restaurant accounts and blocks dual-partner switching', async () => {
  const drvPhone = sharedDriverPhone;
  const drvToken = sharedDriverToken;
  const merchToken = sharedMerchantToken;

  // Driver cannot access Restaurant Partner routes
  const drvToMerchant = await api('/api/merchant/restaurant', { token: drvToken });
  assert.equal(drvToMerchant.status, 403);
  const drvToMerchantEarnings = await api('/api/merchant/earnings', { token: drvToken });
  assert.equal(drvToMerchantEarnings.status, 403);

  // Existing Driver logging in while picking Merchant role is rejected cleanly
  const crossOtp = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: drvPhone },
  });
  assert.equal(crossOtp.status, 200);
  const crossLogin = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: { phone: drvPhone, otp: crossOtp.json.devOtp, role: 'merchant' },
  });
  assert.equal(crossLogin.status, 400);

  // Separate Merchant cannot access Driver Partner routes
  const merchToDriver = await api('/api/driver/requests', { token: merchToken });
  assert.equal(merchToDriver.status, 403);

  // Dual Partner switching is disabled for all roles (customer, driver, merchant)
  for (const token of [sharedCustomerToken, drvToken, merchToken]) {
    const dualAttempt = await api('/api/me/enable-dual-partner', {
      method: 'POST',
      token,
    });
    assert.equal(dualAttempt.status, 403);
  }

  // Driver and Merchant cannot access Admin routes
  const drvAdminAttempt = await api('/api/admin/overview', { token: drvToken });
  assert.equal(drvAdminAttempt.status, 403);
  const merchAdminAttempt = await api('/api/admin/overview', { token: merchToken });
  assert.equal(merchAdminAttempt.status, 403);
});

test('Driver registration without licenseNumber, location search/reverse geocode, Parcel Delivery, 3-party Food Delivery, Cancellations, Coupons & Admin Dashboard', async () => {
  const custToken = sharedCustomerToken;
  const drvToken = sharedDriverToken;
  const merchToken = sharedMerchantToken;

  // 1. Driver registration with empty licenseNumber ("") succeeds (regression test for screenshot bug)
  const drvRegEmptyLicense = await api('/api/driver/register', {
    method: 'POST',
    token: drvToken,
    body: {
      vehicleType: 'tuktuk',
      vehicleName: 'Blue Bajaj RE Tuk-Tuk',
      plateNumber: `WP ABG-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: '',
    },
  });
  assert.equal(drvRegEmptyLicense.status, 201);
  await approveDriver((drvRegEmptyLicense.json.driver as { id: string }).id);

  // Ensure driver is online at Kollupitiya
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drvToken,
    body: { isOnline: true, lat: 6.9147, lng: 79.8501 },
  });

  // 2. Location search & reverse geocode + multi-point road route polyline
  const locSearch = await api('/api/locations/search?q=Jaffna');
  assert.equal(locSearch.status, 200);
  assert.ok((locSearch.json.locations as unknown[]).length >= 1);

  const locRev = await api('/api/locations/reverse?lat=6.9147&lng=79.8501');
  assert.equal(locRev.status, 200);
  assert.ok((locRev.json.location as { city: string }).city.length > 0);

  const routeEst = await api('/api/rides/estimate', {
    method: 'POST',
    token: custToken,
    body: {
      originLat: 6.9147,
      originLng: 79.8501,
      destLat: 6.9344,
      destLng: 79.8428,
      isParcel: true,
    },
  });
  assert.equal(routeEst.status, 200);
  assert.ok((routeEst.json.polyline as unknown[]).length > 2);

  // 3. Complete Parcel Delivery Flow + Driver Pre-Pickup Release & Re-Accept
  const parcelCreate = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: true,
      vehicleType: 'tuktuk',
      pickupAddress: 'Kollupitiya Junction, Colombo 03',
      pickupLat: 6.9147,
      pickupLng: 79.8501,
      destinationAddress: 'World Trade Center, Colombo 01',
      destLat: 6.9344,
      destLng: 79.8428,
      parcelNote: 'Fragile electronics box - call recipient',
      paymentMethod: 'Cash',
    },
  });
  assert.equal(parcelCreate.status, 201);
  const parcelId = (parcelCreate.json.booking as { id: string }).id;
  assert.ok(
    ((parcelCreate.json.booking as { routePolyline: unknown[] }).routePolyline ?? []).length > 2
  );

  // Driver accepts parcel and completes Parcel Delivery -> status becomes 'Delivered'
  const parcelAccept1 = await api(`/api/driver/rides/${parcelId}/accept`, {
    method: 'POST',
    token: drvToken,
  });
  assert.equal(parcelAccept1.status, 200);
  await api(`/api/driver/rides/${parcelId}/arrive`, { method: 'POST', token: drvToken });
  await api(`/api/driver/rides/${parcelId}/start`, { method: 'POST', token: drvToken });
  const parcelDone = await api(`/api/driver/rides/${parcelId}/complete`, {
    method: 'POST',
    token: drvToken,
  });
  assert.equal(parcelDone.status, 200);
  assert.equal((parcelDone.json.booking as { status: string }).status, 'Delivered');

  // 4. Complete 3-Party Food Delivery Flow (Customer -> Restaurant -> Driver -> Customer)
  const merchRest = await api('/api/merchant/restaurant', { token: merchToken });
  const restId = (merchRest.json.restaurant as { id: string }).id;
  const merchMenu = await api('/api/merchant/menu', { token: merchToken });
  const foodId = ((merchMenu.json.items as Array<{ id: string }>)[0]).id;

  const foodOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: custToken,
    body: {
      restaurantId: restId,
      deliveryAddress: 'Galle Face Terrace, Colombo 03',
      deliveryLat: 6.9238,
      deliveryLng: 79.8449,
      paymentMethod: 'Cash',
      items: [
        {
          foodItemId: foodId,
          quantity: 2,
          portion: 'Large',
          spiceLevel: 'Sri Lankan Fiery',
          addonIds: [],
        },
      ],
    },
  });
  assert.equal(foodOrder.status, 201);
  const foodBookingId = (foodOrder.json.booking as { id: string }).id;
  assert.ok(
    ((foodOrder.json.booking as { routePolyline: unknown[] }).routePolyline ?? []).length > 2
  );

  // Restaurant accepts & prepares -> dispatches nearby driver
  const restPrep = await api(`/api/merchant/orders/${foodBookingId}/status`, {
    method: 'POST',
    token: merchToken,
    body: { status: 'Preparing' },
  });
  assert.equal(restPrep.status, 200);

  // Driver accepts food delivery, arrives at restaurant, collects food, and delivers to customer
  const drvFoodAccept = await api(`/api/driver/rides/${foodBookingId}/accept`, {
    method: 'POST',
    token: drvToken,
  });
  assert.equal(drvFoodAccept.status, 200);
  assert.equal((drvFoodAccept.json.booking as { status: string }).status, 'Rider Assigned');

  await api(`/api/driver/rides/${foodBookingId}/arrive`, { method: 'POST', token: drvToken });
  await api(`/api/driver/rides/${foodBookingId}/start`, { method: 'POST', token: drvToken });
  const drvFoodDeliver = await api(`/api/driver/rides/${foodBookingId}/complete`, {
    method: 'POST',
    token: drvToken,
  });
  assert.equal(drvFoodDeliver.status, 200);
  assert.equal((drvFoodDeliver.json.booking as { status: string }).status, 'Delivered');

  // Verify Restaurant Earnings reflects the completed food order with real PostgreSQL data
  const merchEarnRes = await api('/api/merchant/earnings', { token: merchToken });
  assert.equal(merchEarnRes.status, 200);
  const weekly = merchEarnRes.json.weeklyEarnings as {
    ordersCount: number;
    grossSalesLKR: number;
    totalLKR: number;
    dailyBars: Array<{ amountLKR: number }>;
  };
  assert.ok(weekly.ordersCount >= 1);
  assert.ok(weekly.grossSalesLKR > 0);
  assert.ok(weekly.totalLKR > 0);
  assert.equal(weekly.dailyBars.length, 7);

  // 5. Offers & Coupon Validation + Admin Operations Dashboard
  const pubOffer = await api('/api/offers', {
    method: 'POST',
    token: merchToken,
    body: {
      title: 'Live Launch 20% Off',
      businessName: 'Colombo Kitchen',
      category: 'Restaurants',
      city: 'Colombo',
      discountLabel: '20% OFF',
      promoCode: 'LAUNCH20',
      minSpendLKR: 1000,
      maxDiscountLKR: 500,
      validUntil: '2027-12-31',
    },
  });
  assert.equal(pubOffer.status, 201);
  const offerId = (pubOffer.json.offer as { id: string }).id;
  assert.equal((pubOffer.json.offer as { approvalStatus: string }).approvalStatus, 'pending');

  // Pending offers cannot be validated by customers until Admin approves
  const valPending = await api('/api/offers/validate', {
    method: 'POST',
    token: custToken,
    body: { promoCode: 'LAUNCH20', subtotalLKR: 2000 },
  });
  assert.equal(valPending.status, 400);

  // Admin approves the offer with first-100 customer cap & 15 km radius
  const adminToken = await getAdminToken();
  const approveOffer = await api(`/api/admin/offers/${offerId}/approval`, {
    method: 'PATCH',
    token: adminToken,
    body: { approvalStatus: 'approved', maxRedemptions: 100, radiusKm: 15 },
  });
  assert.equal(approveOffer.status, 200);

  const valOk = await api('/api/offers/validate', {
    method: 'POST',
    token: custToken,
    body: { promoCode: 'LAUNCH20', subtotalLKR: 2000 },
  });
  assert.equal(valOk.status, 200);
  assert.equal(valOk.json.valid, true);
  assert.equal(valOk.json.discountLKR, 400);
  assert.equal(valOk.json.maxRedemptions, 100);

  // Verify long-distance parcel pricing produces distinct vehicle tiers (Bike < Tuk-Tuk < Car)
  const longParcelEst = await api('/api/parcels/estimate', {
    method: 'POST',
    token: custToken,
    body: {
      pickupLat: 6.9271,
      pickupLng: 79.8612,
      destLat: 9.6615,
      destLng: 80.0255,
      parcelCount: 1,
      weightKg: 1.5,
    },
  });
  assert.equal(longParcelEst.status, 200);
  const longEsts = longParcelEst.json.estimates as Array<{
    vehicleType: string;
    totalFareLKR: number;
  }>;
  const bikeLong = longEsts.find((e) => e.vehicleType === 'bike')!.totalFareLKR;
  const tukLong = longEsts.find((e) => e.vehicleType === 'tuktuk')!.totalFareLKR;
  const carLong = longEsts.find((e) => e.vehicleType === 'car')!.totalFareLKR;
  assert.ok(bikeLong < tukLong && tukLong < carLong, `Expected distinct long-distance parcel fares: bike=${bikeLong}, tuk=${tukLong}, car=${carLong}`);

  const valLow = await api('/api/offers/validate', {
    method: 'POST',
    token: custToken,
    body: { promoCode: 'LAUNCH20', subtotalLKR: 500 },
  });
  assert.equal(valLow.status, 400);

  // Admin overview blocked for customer, allowed strictly for Admin
  const custAdminAttempt = await api('/api/admin/overview', { token: custToken });
  assert.equal(custAdminAttempt.status, 403);

  const adminOverview = await api('/api/admin/overview', { token: adminToken });
  assert.equal(adminOverview.status, 200);
  assert.ok((adminOverview.json.metrics as Record<string, unknown>).revenue);

  // Clean up test offer via Admin DELETE so catalog stays clean
  const delOffer = await api(`/api/admin/offers/${offerId}`, {
    method: 'DELETE',
    token: adminToken,
  });
  assert.equal(delOffer.status, 200);

  // 6. Restaurant menu item with short description (< 4 chars) & empty category succeeds
  const shortMenuRes = await api('/api/merchant/menu', {
    method: 'POST',
    token: merchToken,
    body: {
      name: 'Tea',
      category: '',
      description: 'Hot',
      priceLKR: 120,
    },
  });
  assert.equal(shortMenuRes.status, 201);

  // 7. Jaffna Customer books a 'car' ride while 1 matching 'car' Driver is online -> matched & accepted
  const jaffnaDrvReg = await api('/api/driver/register', {
    method: 'POST',
    token: drvToken,
    body: {
      vehicleType: 'car',
      vehicleName: 'Blue Sedan',
      plateNumber: `NP CAA-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: '',
    },
  });
  assert.equal(jaffnaDrvReg.status, 201);
  await approveDriver((jaffnaDrvReg.json.driver as { id: string }).id);
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drvToken,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });

  const jaffnaRide = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'car',
      pickupAddress: 'Jaffna Town · Hospital St',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Nallur Kandaswamy Kovil, Jaffna',
      destLat: 9.6744,
      destLng: 80.0294,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(jaffnaRide.status, 201);
  const jaffnaRideId = (jaffnaRide.json.booking as { id: string }).id;

  const drvReqs = await api('/api/driver/requests', { token: drvToken });
  assert.equal(drvReqs.status, 200);
  assert.ok(
    (drvReqs.json.offers as Array<{ id: string }>).some((o) => o.id === jaffnaRideId)
  );

  const jaffnaAccept = await api(`/api/driver/rides/${jaffnaRideId}/accept`, {
    method: 'POST',
    token: drvToken,
  });
  assert.equal(jaffnaAccept.status, 200);
  assert.equal((jaffnaAccept.json.booking as { status: string }).status, 'Rider Assigned');
  await api(`/api/driver/rides/${jaffnaRideId}/arrive`, { method: 'POST', token: drvToken });
  await api(`/api/driver/rides/${jaffnaRideId}/start`, { method: 'POST', token: drvToken });
  await api(`/api/driver/rides/${jaffnaRideId}/complete`, {
    method: 'POST',
    token: drvToken,
  });
});

test('Passenger Ride Scenarios B, C, D, E, F: rejection & reassignment, timeout expiration, WebSocket reconnect recovery, concurrency locks & strict state transitions', async () => {
  const custToken = sharedCustomerToken;
  const drv1Token = sharedDriverToken;

  // Register a second online driver (Driver 2) in Jaffna
  const drv2Phone = `+9471${Math.floor(1000000 + Math.random() * 8999999)}`;
  const drv2Otp = await api('/api/auth/request-otp', {
    method: 'POST',
    body: { phone: drv2Phone },
  });
  const drv2Auth = await api('/api/auth/verify-otp', {
    method: 'POST',
    body: {
      phone: drv2Phone,
      otp: drv2Otp.json.devOtp,
      fullName: 'Suresh Jaffna Driver',
      role: 'driver',
    },
  });
  assert.equal(drv2Auth.status, 200);
  const drv2Token = drv2Auth.json.accessToken as string;

  const drv2BikeReg = await api('/api/driver/register', {
    method: 'POST',
    token: drv2Token,
    body: {
      vehicleType: 'bike',
      vehicleName: 'Yamaha FZ Bike',
      plateNumber: `NP BBB-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: 'NP998877',
    },
  });
  await approveDriver((drv2BikeReg.json.driver as { id: string }).id);

  // Put Driver 1 closer (9.6615, 80.0255) with 'bike' and Driver 2 slightly further (9.72, 80.08 ~ 8.8km away) with 'bike'
  const drv1BikeReg = await api('/api/driver/register', {
    method: 'POST',
    token: drv1Token,
    body: {
      vehicleType: 'bike',
      vehicleName: 'Honda Dio Scooter',
      plateNumber: `NP AAA-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: 'NP112233',
    },
  });
  await approveDriver((drv1BikeReg.json.driver as { id: string }).id);
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv1Token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv2Token,
    body: { isOnline: true, lat: 9.72, lng: 80.08 },
  });

  // --- SCENARIO B: Driver 1 rejects -> Driver 2 automatically notified & accepts; Driver 1 cannot accept after rejecting ---
  const rideBRes = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'bike',
      pickupAddress: '128 Hospital Rd, Jaffna 40000',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Manipay, Jaffna',
      destLat: 9.7294,
      destLng: 79.9922,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(rideBRes.status, 201);
  const rideBId = (rideBRes.json.booking as { id: string }).id;

  // Driver 1 rejects
  const rejRes = await api(`/api/driver/rides/${rideBId}/reject`, {
    method: 'POST',
    token: drv1Token,
  });
  assert.equal(rejRes.status, 200);
  assert.equal(rejRes.json.rejected, true);

  // Driver 1 cannot accept after rejecting
  const drv1LateAccept = await api(`/api/driver/rides/${rideBId}/accept`, {
    method: 'POST',
    token: drv1Token,
  });
  assert.equal(drv1LateAccept.status, 409);

  // Driver 2 accepts Ride B
  const drv2AcceptB = await api(`/api/driver/rides/${rideBId}/accept`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(drv2AcceptB.status, 200);
  assert.equal((drv2AcceptB.json.booking as { status: string }).status, 'Rider Assigned');

  // Strict state machine: cannot complete before starting, and cannot start before arriving
  const prematureComplete = await api(`/api/driver/rides/${rideBId}/complete`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(prematureComplete.status, 400);

  const prematureStart = await api(`/api/driver/rides/${rideBId}/start`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(prematureStart.status, 400);

  // Pre-pickup live GPS update from Driver 2 updates ETA and broadcasts to Customer
  const prePickupLoc = await api('/api/driver/location', {
    method: 'POST',
    token: drv2Token,
    body: {
      lat: 9.665,
      lng: 80.028,
      heading: 180,
      speedKmh: 28,
      accuracyM: 8,
      bookingId: rideBId,
    },
  });
  assert.equal(prePickupLoc.status, 200);
  assert.equal((prePickupLoc.json.tripTelemetry as { accepted: boolean }).accepted, true);

  // --- SCENARIO E: Concurrency — Driver 2 already has Ride B active, so Driver 2 CANNOT accept a second ride ---
  const rideConcurrentRes = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'bike',
      pickupAddress: 'Nallur, Jaffna',
      pickupLat: 9.6744,
      pickupLng: 80.0294,
      destinationAddress: 'Jaffna Fort',
      destLat: 9.662,
      destLng: 80.008,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(rideConcurrentRes.status, 201);
  const rideConcurrentId = (rideConcurrentRes.json.booking as { id: string }).id;

  const drv2SecondRideAttempt = await api(`/api/driver/rides/${rideConcurrentId}/accept`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(drv2SecondRideAttempt.status, 409);

  // Cancel rideConcurrentId and complete Ride B properly
  const cancelConc = await api(`/api/bookings/${rideConcurrentId}/cancel`, {
    method: 'POST',
    token: custToken,
  });
  assert.equal(cancelConc.status, 200);
  assert.equal((cancelConc.json.booking as { status: string }).status, 'Cancelled');

  await api(`/api/driver/rides/${rideBId}/arrive`, { method: 'POST', token: drv2Token });
  await api(`/api/driver/rides/${rideBId}/start`, { method: 'POST', token: drv2Token });
  const completeB = await api(`/api/driver/rides/${rideBId}/complete`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(completeB.status, 200);
  assert.equal((completeB.json.booking as { status: string }).status, 'Completed');

  // Completed ride cannot be completed again or cancelled
  const doubleComplete = await api(`/api/driver/rides/${rideBId}/complete`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(doubleComplete.status, 400);

  const cancelCompleted = await api(`/api/bookings/${rideBId}/cancel`, {
    method: 'POST',
    token: custToken,
  });
  assert.equal(cancelCompleted.status, 400);

  // --- SCENARIO C: Driver timeout -> Offer expires -> Expired driver cannot accept -> Next driver accepts ---
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv1Token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv2Token,
    body: { isOnline: true, lat: 9.75, lng: 80.09 },
  });

  const rideCRes = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'bike',
      pickupAddress: 'Jaffna Teaching Hospital',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Chunnakam, Jaffna',
      destLat: 9.738,
      destLng: 80.024,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(rideCRes.status, 201);
  const rideCId = (rideCRes.json.booking as { id: string }).id;

  // Expire current offer (Driver 1 did not respond)
  const expRes = await api(`/api/rides/${rideCId}/expire-offers`, {
    method: 'POST',
    token: custToken,
    body: { timeoutSeconds: 0 },
  });
  assert.equal(expRes.status, 200);
  assert.ok((expRes.json.expiredCount as number) >= 1);

  // Expired Driver 1 cannot accept the expired offer
  const expiredAccept = await api(`/api/driver/rides/${rideCId}/accept`, {
    method: 'POST',
    token: drv1Token,
  });
  assert.equal(expiredAccept.status, 409);

  // Driver 2 accepts Ride C
  const drv2AcceptC = await api(`/api/driver/rides/${rideCId}/accept`, {
    method: 'POST',
    token: drv2Token,
  });
  assert.equal(drv2AcceptC.status, 200);

  // --- SCENARIO D & E: Simultaneous driver acceptance race + WebSocket reconnect state recovery ---
  // Customer cancels Ride C after driver assignment -> Driver 2 freed
  const cancelAfterAssign = await api(`/api/bookings/${rideCId}/cancel`, {
    method: 'POST',
    token: custToken,
    body: { reason: 'Change of travel plan' },
  });
  assert.equal(cancelAfterAssign.status, 200);
  assert.equal((cancelAfterAssign.json.booking as { status: string }).status, 'Cancelled');
  const postAssignCancelPayStatus = (cancelAfterAssign.json.booking as { paymentStatus: string }).paymentStatus;
  assert.ok(
    postAssignCancelPayStatus === 'Authorization Voided' || postAssignCancelPayStatus === 'Cancelled (Unpaid)',
    `Expected released pre-capture payment status, got ${postAssignCancelPayStatus}`
  );

  // Put both drivers at the same spot & same vehicle type ('tuktuk'), then test concurrent acceptance
  const r1Tuk = await api('/api/driver/register', {
    method: 'POST',
    token: drv1Token,
    body: {
      vehicleType: 'tuktuk',
      vehicleName: 'Green Tuk 1',
      plateNumber: `NP RCE-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: '',
    },
  });
  await approveDriver((r1Tuk.json.driver as { id: string }).id);
  const r2Tuk = await api('/api/driver/register', {
    method: 'POST',
    token: drv2Token,
    body: {
      vehicleType: 'tuktuk',
      vehicleName: 'Green Tuk 2',
      plateNumber: `NP RCF-${Math.floor(1000 + Math.random() * 8999)}`,
      licenseNumber: '',
    },
  });
  await approveDriver((r2Tuk.json.driver as { id: string }).id);
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv1Token,
    body: { isOnline: true, lat: 9.6615, lng: 80.0255 },
  });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: drv2Token,
    body: { isOnline: true, lat: 9.6616, lng: 80.0256 },
  });

  const raceRideRes = await api('/api/rides', {
    method: 'POST',
    token: custToken,
    body: {
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Jaffna Central Bus Stand',
      pickupLat: 9.6615,
      pickupLng: 80.0255,
      destinationAddress: 'Nallur Kovil',
      destLat: 9.6744,
      destLng: 80.0294,
      paymentMethod: 'Cash',
    },
  });
  assert.equal(raceRideRes.status, 201);
  const raceRideId = (raceRideRes.json.booking as { id: string }).id;

  const [race1, race2] = await Promise.all([
    api(`/api/driver/rides/${raceRideId}/accept`, { method: 'POST', token: drv1Token }),
    api(`/api/driver/rides/${raceRideId}/accept`, { method: 'POST', token: drv2Token }),
  ]);
  const statuses = [race1.status, race2.status].sort();
  assert.deepEqual(statuses, [200, 409]);

  const winnerToken = race1.status === 200 ? drv1Token : drv2Token;

  // WebSocket reconnect recovery: connect a fresh customer socket and emit booking:subscribe -> immediately receives booking:status:updated
  const reconnectedCustSocket = ioClient(baseUrl, { auth: { token: custToken } });
  try {
    await new Promise<void>((resolve) => reconnectedCustSocket.on('connect', () => resolve()));
    const snapshotPromise = new Promise<Record<string, unknown>>((resolve) => {
      reconnectedCustSocket.once('booking:status:updated', (b) => resolve(b));
    });
    reconnectedCustSocket.emit('booking:subscribe', { bookingId: raceRideId });
    const recoveredBooking = await snapshotPromise;
    assert.equal(recoveredBooking.id, raceRideId);
    assert.equal(recoveredBooking.status, 'Rider Assigned');
  } finally {
    reconnectedCustSocket.disconnect();
  }

  // Finish raceRideId
  await api(`/api/driver/rides/${raceRideId}/arrive`, { method: 'POST', token: winnerToken });
  await api(`/api/driver/rides/${raceRideId}/start`, { method: 'POST', token: winnerToken });
  const doneRace = await api(`/api/driver/rides/${raceRideId}/complete`, {
    method: 'POST',
    token: winnerToken,
  });
  assert.equal(doneRace.status, 200);
});
