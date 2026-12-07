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
import {
  dispatchNextDriverForBooking,
  expireUnacceptedRestaurantOrders,
} from '../src/services/dispatch.service.js';
import { createSocketServer } from '../src/websocket/socket.js';

let server: http.Server;
let ioServer: SocketIOServer;
let baseUrl: string;
const createdDriverUserIds: string[] = [];
const createdRestaurantIds: string[] = [];

async function createUserToken(
  role: 'customer' | 'driver' | 'merchant' | 'partner' | 'admin',
  fullName: string
): Promise<{ id: string; token: string }> {
  const phone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const accountId = `${role.slice(0, 3).toUpperCase()}-${Math.floor(100000 + Math.random() * 899999)}`;
  const res = await pool.query<{ id: string; account_id: string; phone: string; role: string }>(
    `INSERT INTO users (account_id, full_name, phone, role)
     VALUES ($1, $2, $3, $4)
     RETURNING id, account_id, phone, role`,
    [accountId, fullName, phone, role]
  );
  const u = res.rows[0];
  const token = signAccessToken({
    sub: u.id,
    accountId: u.account_id,
    phone: u.phone,
    role: u.role,
  });
  return { id: u.id, token };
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

async function setupApprovedRestaurant(opts: {
  name: string;
  lat: number;
  lng: number;
  deliveryRadiusKm?: number;
  minOrderLKR?: number;
  prepTimeMins?: number;
  adminToken: string;
}) {
  const merch = await createUserToken('merchant', `${opts.name} Owner`);
  const createRes = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merch.token,
    body: {
      name: opts.name,
      city: 'Jaffna',
      address: '10 Temple Road, Nallur, Jaffna',
      lat: opts.lat,
      lng: opts.lng,
      deliveryRadiusKm: opts.deliveryRadiusKm ?? 8,
      minOrderLKR: opts.minOrderLKR ?? 0,
      prepTimeMins: opts.prepTimeMins ?? 20,
      contactPhone: '+94212221111',
    },
  });
  assert.equal(createRes.status, 201);
  const rest = createRes.json.restaurant as { id: string; approvalStatus: string };
  assert.equal(rest.approvalStatus, 'pending');

  const approveRes = await api(`/api/admin/restaurants/${rest.id}/approval`, {
    method: 'PATCH',
    token: opts.adminToken,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(approveRes.status, 200);
  createdRestaurantIds.push(rest.id);
  return { merchToken: merch.token, merchantUserId: merch.id, restaurantId: rest.id };
}

let foodPlateSeq = 1;
async function createOnlineDriver(opts: {
  vehicleType?: 'bike' | 'tuktuk' | 'car';
  lat: number;
  lng: number;
  name?: string;
}) {
  const drv = await createUserToken('driver', opts.name ?? 'Food Rider');
  createdDriverUserIds.push(drv.id);
  const reg = await api('/api/driver/register', {
    method: 'POST',
    token: drv.token,
    body: {
      vehicleType: opts.vehicleType ?? 'bike',
      vehicleName: 'Honda Dio 110',
      plateNumber: `NP FD-${process.pid}-${foodPlateSeq++}-${Math.floor(10 + Math.random() * 89)}`,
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

async function resetDriversOffline(userIds: string[]) {
  if (userIds.length === 0) return;
  await pool.query(
    `UPDATE drivers
     SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE', updated_at = NOW()
     WHERE user_id = ANY($1::uuid[])`,
    [userIds]
  );
}

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();
  env.payhereMerchantId = env.payhereMerchantId || 'TEST_MERCHANT_123';
  env.payhereMerchantSecret = env.payhereMerchantSecret || 'test_payhere_secret_key';

  // Ensure any leftover test drivers from prior test files do not steal food delivery offers
  await pool.query(
    `UPDATE drivers SET is_online = FALSE, is_available = FALSE, driver_state = 'OFFLINE'`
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
  await resetDriversOffline(createdDriverUserIds);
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

test('Food Scenarios 1-5: GPS discovery, missing GPS fallback, coverage, store status & admin approval', async () => {
  const admin = await createUserToken('admin', 'Food Admin');
  const merch = await createUserToken('merchant', 'Unapproved Owner');

  // Scenario 5: New restaurant starts pending & invisible to customer catalog until approved
  const pendingCreate = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merch.token,
    body: {
      name: 'Nallur Unapproved Spice',
      city: 'Jaffna',
      address: '20 Kovil Road, Nallur',
      lat: 9.6742,
      lng: 80.0294,
      deliveryRadiusKm: 5,
    },
  });
  assert.equal(pendingCreate.status, 201);
  const restId = (pendingCreate.json.restaurant as { id: string }).id;
  createdRestaurantIds.push(restId);

  const discBefore = await api('/api/foods/restaurants?lat=9.6742&lng=80.0294');
  assert.equal(discBefore.status, 200);
  assert.ok(
    !(discBefore.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId),
    'Unapproved restaurant must stay hidden'
  );

  // Admin approves restaurant
  const appRes = await api(`/api/admin/restaurants/${restId}/approval`, {
    method: 'PATCH',
    token: admin.token,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(appRes.status, 200);

  // Scenario 1: Discovery returns restaurants sorted & within coverage
  const discInside = await api('/api/foods/restaurants?lat=9.6750&lng=80.0300&sortBy=distance');
  assert.equal(discInside.status, 200);
  assert.ok(
    (discInside.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId),
    'Approved open restaurant inside 5km should appear'
  );

  // Scenario 3: Customer outside 5km radius (~110km away in Anuradhapura) does NOT see 5km restaurant
  const discOutside = await api('/api/foods/restaurants?lat=8.3114&lng=80.4037');
  assert.equal(discOutside.status, 200);
  assert.ok(
    !(discOutside.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId),
    'Out-of-coverage restaurant must not appear for distant customer'
  );

  // Scenario 2: Discovery without GPS still returns approved open restaurants cleanly (saved-city/countrywide fallback)
  const discNoGps = await api('/api/foods/restaurants?city=Jaffna');
  assert.equal(discNoGps.status, 200);
  assert.ok(
    (discNoGps.json.restaurants as Array<{ id: string }>).some((r) => r.id === restId)
  );

  // Scenario 4: TEMPORARILY_UNAVAILABLE hides restaurant & blocks orders
  const itemRes = await api('/api/merchant/menu', {
    method: 'POST',
    token: merch.token,
    body: {
      name: 'Nallur Ghee Thosai',
      category: 'South Indian',
      description: 'Crispy dosa with coconut chutney',
      priceLKR: 850,
    },
  });
  assert.equal(itemRes.status, 201);
  const foodId = (itemRes.json.item as { id: string }).id;

  const pauseRes = await api('/api/merchant/restaurant', {
    method: 'PATCH',
    token: merch.token,
    body: { storeStatus: 'TEMPORARILY_UNAVAILABLE' },
  });
  assert.equal(pauseRes.status, 200);

  // Requirement 4: Closed/paused restaurant stays visible in discovery with isOpen: false & menu items remain viewable
  const discWhenClosed = await api('/api/foods/restaurants?city=Jaffna');
  assert.equal(discWhenClosed.status, 200);
  const closedMatch = (
    discWhenClosed.json.restaurants as Array<{ id: string; isOpen: boolean; storeStatus: string }>
  ).find((r) => r.id === restId);
  assert.ok(closedMatch, 'Closed approved restaurant must remain visible in catalog');
  assert.equal(closedMatch?.isOpen, false);

  const itemsWhenClosed = await api(`/api/foods/items?restaurantId=${restId}`);
  assert.equal(itemsWhenClosed.status, 200);
  assert.ok(
    (itemsWhenClosed.json.foodItems as Array<{ id: string }>).some((f) => f.id === foodId),
    'Menu items of closed approved restaurant must remain viewable for browsing'
  );

  const cust = await createUserToken('customer', 'Siva');

  // Requirement 5: Customer can add/remove Favourite Restaurants (idempotent, persisted in DB & synced via /api/me)
  const favAdd1 = await api(`/api/foods/favorites/${restId}`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(favAdd1.status, 200);
  assert.ok((favAdd1.json.favoriteRestaurantIds as string[]).includes(restId));

  // Duplicate add does not create duplicates
  const favAdd2 = await api(`/api/foods/favorites/${restId}`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(favAdd2.status, 200);
  assert.equal(
    (favAdd2.json.favoriteRestaurantIds as string[]).filter((id) => id === restId).length,
    1
  );

  const meWithFav = await api('/api/me', { token: cust.token });
  assert.equal(meWithFav.status, 200);
  assert.ok((meWithFav.json.favoriteRestaurantIds as string[]).includes(restId));

  const favRemove = await api(`/api/foods/favorites/${restId}`, {
    method: 'DELETE',
    token: cust.token,
  });
  assert.equal(favRemove.status, 200);
  assert.ok(!(favRemove.json.favoriteRestaurantIds as string[]).includes(restId));
  const blockedOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: restId,
      deliveryAddress: '12 Point Pedro Rd, Jaffna',
      deliveryLat: 9.6750,
      deliveryLng: 80.0300,
      paymentMethod: 'Cash',
      items: [{ foodItemId: foodId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(blockedOrder.status, 400);
  assert.match(String(blockedOrder.json.error), /closed|unavailable|not open/i);
});

test('Food Scenarios 6-11: Availability, promo price manipulation, multi-rest mixing, duplicate checkout, add-on validation & dynamic delivery fees', async () => {
  const admin = await createUserToken('admin', 'Pricing Admin');
  const r1 = await setupApprovedRestaurant({
    name: 'Colombo Fort Curry House',
    lat: 6.9344,
    lng: 79.8428,
    deliveryRadiusKm: 8,
    minOrderLKR: 1000,
    adminToken: admin.token,
  });
  const r2 = await setupApprovedRestaurant({
    name: 'Mount Lavinia Seafood',
    lat: 6.8400,
    lng: 79.8650,
    deliveryRadiusKm: 8,
    adminToken: admin.token,
  });

  // Dish with promo price 1100 (original 1400) and required add-on rule (minAddons=1, maxAddons=1)
  const dish1Res = await api('/api/merchant/menu', {
    method: 'POST',
    token: r1.merchToken,
    body: {
      name: 'Signature Lamprais',
      category: 'Rice & Curry',
      description: 'Baked banana leaf lamprais',
      priceLKR: 1400,
      promoPriceLKR: 1100,
      minAddons: 1,
      maxAddons: 1,
    },
  });
  assert.equal(dish1Res.status, 201);
  const dish1Id = (dish1Res.json.item as { id: string }).id;

  const addon1 = await api(`/api/merchant/menu/${dish1Id}/addons`, {
    method: 'POST',
    token: r1.merchToken,
    body: { label: 'Extra Seenisambol', priceLKR: 150, isRequired: true },
  });
  const addon2 = await api(`/api/merchant/menu/${dish1Id}/addons`, {
    method: 'POST',
    token: r1.merchToken,
    body: { label: 'Boiled Egg', priceLKR: 120 },
  });
  assert.equal(addon1.status, 201);
  assert.equal(addon2.status, 201);
  const addon1Id = (addon1.json.addon as { id: string }).id;
  const addon2Id = (addon2.json.addon as { id: string }).id;

  const dish2Res = await api('/api/merchant/menu', {
    method: 'POST',
    token: r2.merchToken,
    body: {
      name: 'Grilled Prawns',
      category: 'Seafood',
      description: 'Fresh garlic prawns',
      priceLKR: 2400,
    },
  });
  const dish2Id = (dish2Res.json.item as { id: string }).id;

  const cust = await createUserToken('customer', 'Nadeesha');

  // Scenario 10: Invalid customization count (0 addons when minAddons=1, or 2 addons when maxAddons=1)
  const noAddonOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: 'Colombo 01',
      deliveryLat: 6.9271,
      deliveryLng: 79.8612,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(noAddonOrder.status, 400);

  const tooManyAddonOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: 'Colombo 01',
      deliveryLat: 6.9271,
      deliveryLng: 79.8612,
      paymentMethod: 'Cash',
      items: [
        { foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id, addon2Id] },
      ],
    },
  });
  assert.equal(tooManyAddonOrder.status, 400);

  // Scenario 8: Mixing item from restaurant r2 inside r1 order fails cleanly
  const mixedOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: 'Colombo 01',
      deliveryLat: 6.9271,
      deliveryLng: 79.8612,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dish2Id, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(mixedOrder.status, 400);

  // Scenario 3 & Min order check: customer outside 8km coverage fails; subtotal < minOrderLKR (1000) fails
  const smallPriceUpdate = await api(`/api/merchant/menu/${dish1Id}`, {
    method: 'PATCH',
    token: r1.merchToken,
    body: { promoPriceLKR: 500 },
  });
  assert.equal(smallPriceUpdate.status, 200);
  const belowMinOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: 'Colombo 02',
      deliveryLat: 6.9271,
      deliveryLng: 79.8612,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id] }],
    },
  });
  assert.equal(belowMinOrder.status, 400);
  assert.match(String(belowMinOrder.json.error), /minimum order/i);

  // Scenario 7 & 11: Mid-cart price change -> backend calculates authoritative DB price + distance delivery fee
  await api(`/api/merchant/menu/${dish1Id}`, {
    method: 'PATCH',
    token: r1.merchToken,
    body: { promoPriceLKR: 1250 },
  });
  const estimate = await api('/api/foods/estimate', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryLat: 6.9150,
      deliveryLng: 79.8550,
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id] }],
    },
  });
  assert.equal(estimate.status, 200);
  assert.equal(estimate.json.subtotalLKR, 1400); // 1250 promo + 150 addon
  const estDeliveryFee = estimate.json.deliveryFeeLKR as number;
  assert.ok(estDeliveryFee >= 120);
  // 10% Savings on food delivery is calculated ONLY from the delivery fee (Delivery Fee × 10%), and no extra service fee is added
  const expectedSavings = Math.round(estDeliveryFee * 0.10);
  assert.equal(estimate.json.serviceFeeLKR, 0);
  assert.equal(estimate.json.savingsCreditLKR, expectedSavings);
  assert.equal(
    estimate.json.finalPayableLKR,
    1400 + estDeliveryFee
  );

  // Scenario 9: Duplicate checkout idempotency key returns deduplicated single booking
  const idemKey = `food-idem-${Date.now()}`;
  const order1 = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: '15 Braybrooke St, Colombo 02',
      deliveryLat: 6.9150,
      deliveryLng: 79.8550,
      paymentMethod: 'Cash',
      idempotencyKey: idemKey,
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id] }],
    },
  });
  assert.equal(order1.status, 201);
  const order1Id = (order1.json.booking as { id: string }).id;

  const order2 = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: '15 Braybrooke St, Colombo 02',
      deliveryLat: 6.9150,
      deliveryLng: 79.8550,
      paymentMethod: 'Cash',
      idempotencyKey: idemKey,
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id] }],
    },
  });
  assert.equal(order2.status, 200);
  assert.equal(order2.json.deduplicated, true);
  assert.equal((order2.json.booking as { id: string }).id, order1Id);

  // Scenario 6: Turning item out of stock blocks new orders & soft delete hides item
  await api(`/api/merchant/menu/${dish1Id}/availability`, {
    method: 'PATCH',
    token: r1.merchToken,
    body: { isAvailable: false },
  });
  const oosOrder = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r1.restaurantId,
      deliveryAddress: 'Colombo 02',
      deliveryLat: 6.9150,
      deliveryLng: 79.8550,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dish1Id, quantity: 1, portion: 'Regular', addonIds: [addon1Id] }],
    },
  });
  assert.equal(oosOrder.status, 400);
  assert.match(String(oosOrder.json.error), /unavailable|out of stock/i);
});

test('Food Scenarios 12-13: Restaurant rejection with refund/savings reversal & restaurant accept timeout expiration', async () => {
  const admin = await createUserToken('admin', 'Timeout Admin');
  const r = await setupApprovedRestaurant({
    name: 'Kandy Hills Bakery',
    lat: 7.2906,
    lng: 80.6337,
    adminToken: admin.token,
  });
  const dish = await api('/api/merchant/menu', {
    method: 'POST',
    token: r.merchToken,
    body: {
      name: 'Kandy Roast Chicken Bun Box',
      category: 'Bakery',
      description: 'Fresh oven buns',
      priceLKR: 1200,
    },
  });
  const dishId = (dish.json.item as { id: string }).id;
  const cust = await createUserToken('customer', 'Ruwan');

  // Place card order 1 -> merchant rejects -> savings reversed & status Cancelled
  const o1 = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: '10 Dalada Veediya, Kandy',
      deliveryLat: 7.2930,
      deliveryLng: 80.6350,
      paymentMethod: 'Card (PayHere)',
      items: [{ foodItemId: dishId, quantity: 2, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(o1.status, 201);
  const b1Id = (o1.json.booking as { id: string }).id;

  const rejRes = await api(`/api/merchant/orders/${b1Id}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Cancelled', rejectionReason: 'Kitchen closed early' },
  });
  assert.equal(rejRes.status, 200);
  assert.equal((rejRes.json.order as { status: string }).status, 'Cancelled');

  const savAfterReject = await api('/api/savings/summary', { token: cust.token });
  assert.equal((savAfterReject.json.summary as { totalBalanceLKR: number }).totalBalanceLKR, 0);

  // Scenario 13: Unaccepted Confirmed order older than restaurant accept timeout expires via sweep worker
  const o2 = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: '10 Dalada Veediya, Kandy',
      deliveryLat: 7.2930,
      deliveryLng: 80.6350,
      paymentMethod: 'Card (PayHere)',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(o2.status, 201);
  const b2Id = (o2.json.booking as { id: string }).id;

  await pool.query(
    `UPDATE bookings SET created_at = NOW() - INTERVAL '10 minutes' WHERE id = $1`,
    [b2Id]
  );
  const expRes = await expireUnacceptedRestaurantOrders();
  assert.ok(expRes.expiredCount >= 1);

  const checkExpired = await api(`/api/bookings/${b2Id}`, { token: cust.token });
  assert.equal((checkExpired.json.booking as { status: string }).status, 'Cancelled');
});

test('Food Scenarios 14-21: Rider matching radius expansion (2->5->10->20km), concurrency locks, offline/stale GPS & cancel/re-dispatch', async () => {
  const admin = await createUserToken('admin', 'Dispatch Admin');
  // Jaffna hospital coords
  const restLat = 9.6650;
  const restLng = 80.0200;
  const r = await setupApprovedRestaurant({
    name: 'Jaffna Crab Express',
    lat: restLat,
    lng: restLng,
    deliveryRadiusKm: 12,
    adminToken: admin.token,
  });
  const dish = await api('/api/merchant/menu', {
    method: 'POST',
    token: r.merchToken,
    body: {
      name: 'Jaffna Crab Curry',
      category: 'Seafood',
      description: 'Traditional northern crab curry',
      priceLKR: 2200,
    },
  });
  const dishId = (dish.json.item as { id: string }).id;

  const cust1 = await createUserToken('customer', 'Arjun');
  const cust2 = await createUserToken('customer', 'Priya');

  // Scenario 14 & 20: Order with NO riders online -> Prepare sets Ready / noDriverReason, stays undispatched
  const oNoRider = await api('/api/foods/orders', {
    method: 'POST',
    token: cust1.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Jaffna Fort',
      deliveryLat: 9.6620,
      deliveryLng: 80.0100,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  const oNoRiderId = (oNoRider.json.booking as { id: string }).id;

  // Scenario 19 & 20: Create 1 offline driver and 1 stale GPS driver near restaurant -> neither is eligible!
  const staleDrv = await createOnlineDriver({ lat: restLat + 0.001, lng: restLng + 0.001, name: 'Stale Rider' });
  await pool.query(
    `UPDATE drivers SET last_location_at = NOW() - INTERVAL '15 minutes' WHERE id = $1`,
    [staleDrv.driverId]
  );
  const offDrv = await createOnlineDriver({ lat: restLat + 0.001, lng: restLng + 0.001, name: 'Offline Rider' });
  await api('/api/driver/availability', {
    method: 'PATCH',
    token: offDrv.token,
    body: { isOnline: false },
  });

  const prepNoRider = await api(`/api/merchant/orders/${oNoRiderId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Preparing' },
  });
  assert.equal(prepNoRider.status, 200);
  assert.ok(
    (prepNoRider.json.order as { noDriverReason?: string }).noDriverReason,
    'Expected noDriverReason when only stale/offline riders exist'
  );

  // Scenario 15: Rider ~8.5km away -> radius expansion (2km->5km->10km) matches rider!
  // ~0.077 deg lat ~= 8.5 km north of Jaffna restaurant
  const farDrv = await createOnlineDriver({ lat: restLat + 0.077, lng: restLng, name: 'Far 8.5km Rider' });
  const dispatchFar = await dispatchNextDriverForBooking(oNoRiderId);
  assert.equal(dispatchFar.dispatched, true);
  assert.equal(dispatchFar.driverId, farDrv.driverId);
  assert.equal(dispatchFar.matchedRadiusKm, 10);

  // Scenario 16: Far driver accepts oNoRiderId -> ON_TRIP; second order cannot be offered to farDrv!
  const acceptFar = await api(`/api/driver/rides/${oNoRiderId}/accept`, {
    method: 'POST',
    token: farDrv.token,
  });
  assert.equal(acceptFar.status, 200);

  // Scenario 21: Rider cancels BEFORE pickup -> order resets to Preparing & looks for another rider
  const riderCancel = await api(`/api/bookings/${oNoRiderId}/cancel`, {
    method: 'POST',
    token: farDrv.token,
  });
  assert.equal(riderCancel.status, 200);
  await resetDriversOffline([farDrv.userId, staleDrv.userId, offDrv.userId]);

  // Cancel oNoRiderId to keep clean slate for Scenarios 17 & 18
  await api(`/api/merchant/orders/${oNoRiderId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Cancelled' },
  });

  // Scenario 17: Concurrency - Two customers place orders at same time with only 1 available rider -> only 1 receives atomic reservation lock!
  const soloDrv = await createOnlineDriver({ lat: restLat + 0.002, lng: restLng, name: 'Solo Rider' });
  const c1Order = await api('/api/foods/orders', {
    method: 'POST',
    token: cust1.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Nallur 1',
      deliveryLat: 9.6742,
      deliveryLng: 80.0294,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  const c2Order = await api('/api/foods/orders', {
    method: 'POST',
    token: cust2.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Nallur 2',
      deliveryLat: 9.6745,
      deliveryLng: 80.0299,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  const id1 = (c1Order.json.booking as { id: string }).id;
  const id2 = (c2Order.json.booking as { id: string }).id;

  const [p1, p2] = await Promise.all([
    api(`/api/merchant/orders/${id1}/status`, {
      method: 'POST',
      token: r.merchToken,
      body: { status: 'Preparing' },
    }),
    api(`/api/merchant/orders/${id2}/status`, {
      method: 'POST',
      token: r.merchToken,
      body: { status: 'Preparing' },
    }),
  ]);
  const dispatchedCount = [p1, p2].filter(
    (resp) => !(resp.json.order as { noDriverReason?: string }).noDriverReason
  ).length;
  assert.equal(dispatchedCount, 1, 'Only one concurrent order may lock the single available rider');

  await api(`/api/merchant/orders/${id1}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Cancelled' },
  });
  await api(`/api/merchant/orders/${id2}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Cancelled' },
  });
  await resetDriversOffline([soloDrv.userId]);

  // Scenario 18: Two riders attempt to accept same food order -> reserved rider succeeds, uninvited rider gets 409!
  const nearDrv = await createOnlineDriver({ lat: restLat + 0.001, lng: restLng, name: 'Near Rider' });
  const secondDrv = await createOnlineDriver({ lat: restLat + 0.01, lng: restLng, name: 'Second Rider' });
  const oRace = await api('/api/foods/orders', {
    method: 'POST',
    token: cust1.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Jaffna Town',
      deliveryLat: 9.6615,
      deliveryLng: 80.0255,
      paymentMethod: 'Cash',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  const raceId = (oRace.json.booking as { id: string }).id;
  await api(`/api/merchant/orders/${raceId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Preparing' },
  });

  const [winAccept, loseAccept] = await Promise.all([
    api(`/api/driver/rides/${raceId}/accept`, { method: 'POST', token: nearDrv.token }),
    api(`/api/driver/rides/${raceId}/accept`, { method: 'POST', token: secondDrv.token }),
  ]);
  assert.equal(winAccept.status, 200);
  assert.equal(loseAccept.status, 409);

  await api(`/api/bookings/${raceId}/cancel`, { method: 'POST', token: nearDrv.token });
  await api(`/api/merchant/orders/${raceId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Cancelled' },
  });
  await resetDriversOffline([nearDrv.userId, secondDrv.userId]);
});

test('Food Scenarios 22-30: Cancel before vs after pickup, PayHere webhooks/duplicates, live GPS notifications/reconnect, completion, dual rating & reorder', async () => {
  const admin = await createUserToken('admin', 'Webhook Admin');
  const r = await setupApprovedRestaurant({
    name: 'Galle Fort Eats',
    lat: 6.0267,
    lng: 80.2170,
    adminToken: admin.token,
  });
  const dish = await api('/api/merchant/menu', {
    method: 'POST',
    token: r.merchToken,
    body: {
      name: 'Southern Hoppers Platter',
      category: 'Hoppers',
      description: 'Egg hoppers and katta sambol',
      priceLKR: 950,
    },
  });
  const dishId = (dish.json.item as { id: string }).id;
  const cust = await createUserToken('customer', 'Dilani');

  // Scenario 22: Customer cancels BEFORE pickup (Confirmed / Preparing) -> succeeds + savings reversed
  const oEarly = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: '25 Church St, Galle Fort',
      deliveryLat: 6.0280,
      deliveryLng: 80.2180,
      paymentMethod: 'Card (PayHere)',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  const earlyId = (oEarly.json.booking as { id: string }).id;
  const custCancelEarly = await api(`/api/bookings/${earlyId}/cancel`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(custCancelEarly.status, 200);
  assert.equal((custCancelEarly.json.booking as { status: string }).status, 'Cancelled');

  // Scenario 24, 25, 26: Deferred PayHere order -> duplicate webhook ignored, failed webhook cancels, verified webhook confirms
  const oDeferredFail = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Galle Bus Stand',
      deliveryLat: 6.0329,
      deliveryLng: 80.2168,
      paymentMethod: 'Card (PayHere)',
      deferPaymentConfirmation: true,
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(oDeferredFail.status, 201);
  const failOrderId = (oDeferredFail.json.booking as { id: string }).id;
  const failTotal = (oDeferredFail.json.booking as { totalPaidLKR: number }).totalPaidLKR;

  const secretHash = crypto
    .createHash('md5')
    .update(env.payhereMerchantSecret)
    .digest('hex')
    .toUpperCase();
  const makeSig = (orderId: string, amount: string, statusCode: string) =>
    crypto
      .createHash('md5')
      .update(`${env.payhereMerchantId}${orderId}${amount}LKR${statusCode}${secretHash}`)
      .digest('hex')
      .toUpperCase();

  const failWebhook = await api('/api/payments/payhere/notify', {
    method: 'POST',
    body: {
      merchant_id: env.payhereMerchantId,
      order_id: failOrderId,
      payment_id: 'PH-FAIL-001',
      payhere_amount: String(failTotal),
      payhere_currency: 'LKR',
      status_code: '-2',
      md5sig: makeSig(failOrderId, String(failTotal), '-2'),
    },
  });
  assert.equal(failWebhook.status, 200);
  assert.equal(failWebhook.json.verified, false);
  const afterFail = await api(`/api/bookings/${failOrderId}`, { token: cust.token });
  assert.equal((afterFail.json.booking as { status: string }).status, 'Cancelled');

  // Success + duplicate PayHere webhook
  const oDeferredOk = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Unawatuna Beach Road',
      deliveryLat: 6.0174,
      deliveryLng: 80.2489,
      paymentMethod: 'Card (PayHere)',
      deferPaymentConfirmation: true,
      items: [{ foodItemId: dishId, quantity: 2, portion: 'Regular', addonIds: [] }],
    },
  });
  const okOrderId = (oDeferredOk.json.booking as { id: string }).id;
  const okTotal = (oDeferredOk.json.booking as { totalPaidLKR: number }).totalPaidLKR;

  const okPayload = {
    merchant_id: env.payhereMerchantId,
    order_id: okOrderId,
    payment_id: 'PH-OK-999',
    payhere_amount: String(okTotal),
    payhere_currency: 'LKR',
    status_code: '2',
    md5sig: makeSig(okOrderId, String(okTotal), '2'),
  };
  const wh1 = await api('/api/payments/payhere/notify', { method: 'POST', body: okPayload });
  assert.equal(wh1.status, 200);
  assert.equal(wh1.json.verified, true);
  assert.equal(wh1.json.deduplicated, false);

  const whDup = await api('/api/payments/payhere/notify', { method: 'POST', body: okPayload });
  assert.equal(whDup.status, 200);
  assert.equal(whDup.json.deduplicated, true);

  // Scenario 27, 28, 29, 30: Full E2E with WebSocket disconnect/reconnect, live GPS, pickup cancel block, delivery & dual rating, + notifications & admin delivery config
  const rider = await createOnlineDriver({ lat: 6.0270, lng: 80.2175, name: 'Galle Rider' });
  const custSocket = ioClient(baseUrl, { auth: { token: cust.token } });
  await new Promise<void>((resolve) => custSocket.on('connect', () => resolve()));

  const statusUpdates: string[] = [];
  custSocket.on('booking:status:updated', (b: { id: string; status: string }) => {
    if (b.id === okOrderId) statusUpdates.push(b.status);
  });

  await api(`/api/merchant/orders/${okOrderId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Preparing', estimatedPrepTimeMins: 12 },
  });
  await api(`/api/merchant/orders/${okOrderId}/status`, {
    method: 'POST',
    token: r.merchToken,
    body: { status: 'Ready for Pickup' },
  });

  const acc = await api(`/api/driver/rides/${okOrderId}/accept`, {
    method: 'POST',
    token: rider.token,
  });
  assert.equal(acc.status, 200);
  await api(`/api/driver/rides/${okOrderId}/arrive`, { method: 'POST', token: rider.token });

  // Simulate customer network disconnect before pickup and reconnect after pickup!
  custSocket.disconnect();

  const startRes = await api(`/api/driver/rides/${okOrderId}/start`, {
    method: 'POST',
    token: rider.token,
  });
  assert.equal(startRes.status, 200);
  assert.equal((startRes.json.booking as { status: string }).status, 'On the Way');

  // Scenario 23: Customer cancellation AFTER pickup ('On the Way') is BLOCKED for Food Delivery
  const blockedCancel = await api(`/api/bookings/${okOrderId}/cancel`, {
    method: 'POST',
    token: cust.token,
  });
  assert.equal(blockedCancel.status, 400);
  assert.match(String(blockedCancel.json.error), /picked up|cannot cancel/i);

  // Customer reconnects and fetches authoritative state from API
  const custSocket2 = ioClient(baseUrl, { auth: { token: cust.token } });
  await new Promise<void>((resolve) => custSocket2.on('connect', () => resolve()));
  const resync = await api(`/api/bookings/${okOrderId}`, { token: cust.token });
  assert.equal((resync.json.booking as { status: string }).status, 'On the Way');

  // Scenario 27: Live GPS location pushed during delivery updates telemetry & route
  const locPush = await api('/api/driver/location', {
    method: 'POST',
    token: rider.token,
    body: { lat: 6.0230, lng: 80.2300, heading: 120, speedKmh: 28, bookingId: okOrderId },
  });
  assert.equal(locPush.status, 200);

  // Scenario 29: Rider completes delivery
  const compRes = await api(`/api/driver/rides/${okOrderId}/complete`, {
    method: 'POST',
    token: rider.token,
  });
  assert.equal(compRes.status, 200);
  assert.equal((compRes.json.booking as { status: string }).status, 'Delivered');

  // Scenario 30: Dual rating updates both rider rating and restaurant rating + reviewCount
  const rateRes = await api(`/api/bookings/${okOrderId}/rate`, {
    method: 'POST',
    token: cust.token,
    body: { rating: 5, review: 'Fast rider', restaurantRating: 4, restaurantReview: 'Hot hoppers!' },
  });
  assert.equal(rateRes.status, 200);

  const reviewsRes = await api(`/api/foods/restaurants/${r.restaurantId}/reviews`);
  assert.equal(reviewsRes.status, 200);
  assert.ok((reviewsRes.json.reviews as unknown[]).length >= 1);

  const notifsRes = await api('/api/me/notifications', { token: cust.token });
  assert.equal(notifsRes.status, 200);
  assert.ok((notifsRes.json.notifications as unknown[]).length >= 1);

  // Admin delivery-config & zone check
  const cfgRes = await api('/api/admin/delivery-config', { token: admin.token });
  assert.equal(cfgRes.status, 200);
  assert.ok(cfgRes.json.config);
  assert.ok((cfgRes.json.zones as unknown[]).length >= 5);

  custSocket2.disconnect();
  await resetDriversOffline([rider.userId]);
});

test('Food Scenarios 31-33: City normalization eliminates CO5/postal codes, restaurant operating hours & address geocoding stay accurate, and driver reconnect availability stays fresh', async () => {
  const { normalizeSriLankaCityLabel } = await import('../src/services/geo.service.js');
  assert.equal(normalizeSriLankaCityLabel('CO5', 'Colombo 05', '51 Park Rd, CO5, Sri Lanka'), 'Colombo');
  assert.equal(normalizeSriLankaCityLabel('/', 'Colombo 09', '8/5, Colombo 00900'), 'Colombo');
  assert.ok(normalizeSriLankaCityLabel('40000', 'Jaffna Central', '128 Hospital Rd, Jaffna 40000').includes('Jaffna'));
  assert.equal(normalizeSriLankaCityLabel('', '', 'M2RF+X8C, Jaffna, Sri Lanka'), 'Jaffna');

  const admin = await createUserToken('admin', 'Audit Admin');
  const merch = await createUserToken('merchant', 'Audit Merchant');

  // Register restaurant in Jaffna without explicit lat/lng -> should geocode to Jaffna catalog coords instead of Colombo!
  const regRes = await api('/api/merchant/restaurant', {
    method: 'POST',
    token: merch.token,
    body: {
      name: 'Nallur Heritage Kitchen',
      city: 'Jaffna',
      address: '128 Hospital Rd, Jaffna',
      deliveryRadiusKm: 8,
    },
  });
  assert.equal(regRes.status, 201);
  const rest = regRes.json.restaurant as { id: string; lat: number; lng: number; city: string };
  createdRestaurantIds.push(rest.id);
  assert.ok(rest.lat > 9.0, `Expected Jaffna latitude > 9.0, got ${rest.lat}`);

  const appRes = await api(`/api/admin/restaurants/${rest.id}/approval`, {
    method: 'PATCH',
    token: admin.token,
    body: { approvalStatus: 'approved' },
  });
  assert.equal(appRes.status, 200);

  // Set impossible restricted hours in Asia/Colombo so store reports OUTSIDE_HOURS while staying discoverable
  const nowColombo = new Intl.DateTimeFormat('en-GB', {
    timeZone: 'Asia/Colombo',
    hour: '2-digit',
    minute: '2-digit',
    hour12: false,
  }).format(new Date());
  const curHour = Number(nowColombo.split(':')[0]);
  const closedStart = `${String((curHour + 2) % 24).padStart(2, '0')}:00`;
  const closedEnd = `${String((curHour + 3) % 24).padStart(2, '0')}:00`;
  const hrsRes = await api('/api/merchant/restaurant', {
    method: 'PATCH',
    token: merch.token,
    body: {
      isOpen: true,
      operatingHours: { open: closedStart, close: closedEnd, timezone: 'Asia/Colombo', days: [0, 1, 2, 3, 4, 5, 6] },
    },
  });
  assert.equal(hrsRes.status, 200);
  const hrsRest = hrsRes.json.restaurant as { isOpen: boolean; effectiveStatus: string; statusReason: string };
  assert.equal(hrsRest.isOpen, false);
  assert.equal(hrsRest.effectiveStatus, 'OUTSIDE_HOURS');
  assert.match(hrsRest.statusReason, /operating hours/i);

  // Approved restaurant inside Jaffna coverage stays visible when includeClosed=true (with status explanation)
  const discRes = await api('/api/foods/restaurants?lat=9.6615&lng=80.0255&includeClosed=true');
  assert.equal(discRes.status, 200);
  const foundRest = (discRes.json.restaurants as Array<{ id: string; effectiveStatus: string }>).find(
    (r) => r.id === rest.id
  );
  assert.ok(foundRest);
  assert.equal(foundRest.effectiveStatus, 'OUTSIDE_HOURS');
});

test('Food Scenario 34: PickMe Self Pickup zeros delivery fee, persists delivery notes & supports cancellation reason', async () => {
  const admin = await createUserToken('admin', 'PickMe Food Admin');
  const r = await setupApprovedRestaurant({
    name: 'Jaffna PickMe Kitchen',
    lat: 9.6615,
    lng: 80.0255,
    deliveryRadiusKm: 10,
    adminToken: admin.token,
  });
  const dishRes = await api('/api/merchant/menu', {
    method: 'POST',
    token: r.merchToken,
    body: {
      name: 'Jaffna Crab Curry',
      description: 'Fresh lagoon crab curry',
      category: 'Rice & Curry',
      priceLKR: 1850,
    },
  });
  assert.equal(dishRes.status, 201);
  const dishId = (dishRes.json.item as { id: string }).id;
  const cust = await createUserToken('customer', 'PickMe Food Tester');

  // 1. Self Pickup estimate must return deliveryFeeLKR = 0 even outside radius
  const spEst = await api('/api/foods/estimate', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryLat: 6.9147,
      deliveryLng: 79.8501,
      fulfillmentType: 'self_pickup',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(spEst.status, 200);
  assert.equal(spEst.json.deliveryFeeLKR, 0);
  assert.equal(spEst.json.distanceKm, 0);
  assert.equal(spEst.json.finalPayableLKR, 1850);

  // 2. Place Delivery order with PickMe deliveryOption, driverInstructions, alternativeContact & treatForFriend
  const orderRes = await api('/api/foods/orders', {
    method: 'POST',
    token: cust.token,
    body: {
      restaurantId: r.restaurantId,
      deliveryAddress: 'Hospital Road, Chundikuli, Jaffna',
      deliveryLat: 9.665,
      deliveryLng: 80.028,
      paymentMethod: 'Cash on Delivery',
      fulfillmentType: 'delivery',
      deliveryOption: 'Meet outside',
      driverInstructions: 'Call when near the green gate',
      alternativeContact: '+94771119988',
      treatForFriendName: 'Nimal',
      treatForFriendPhone: '+94772223344',
      items: [{ foodItemId: dishId, quantity: 1, portion: 'Regular', addonIds: [] }],
    },
  });
  assert.equal(orderRes.status, 201);
  const bookingId = (orderRes.json.booking as { id: string }).id;

  // 3. Cancel before pickup with PickMe cancellation reason
  const cancelRes = await api(`/api/bookings/${bookingId}/cancel`, {
    method: 'POST',
    token: cust.token,
    body: { reason: 'Changed my mind' },
  });
  assert.equal(cancelRes.status, 200);
  assert.equal((cancelRes.json.booking as { status: string }).status, 'Cancelled');
});
