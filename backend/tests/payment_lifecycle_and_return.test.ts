import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import test from 'node:test';
import { closeRedis, initRedis } from '../src/config/redis.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool, withTransaction } from '../src/db/pool.js';
import { runCatalogSeed } from '../src/db/seed.js';
import { findNearbyDrivers } from '../src/services/geo.service.js';
import { startReturnLeg, startReturnWaitingTimer } from '../src/services/dispatch.service.js';
import {
  captureBookingPayment,
  recordBookingAuthorization,
  resolveInitialPaymentState,
  settleCancelledOrFailedPayment,
} from '../src/services/payment_lifecycle.service.js';
import { getSavingsLedgerForUser, withdrawSavingsToBank } from '../src/services/savings.service.js';

const cleanupUserIds: string[] = [];
const cleanupBookingIds: string[] = [];

test.before(async () => {
  await runMigrations();
  await runCatalogSeed();
  await initRedis();
});

test.after(async () => {
  if (cleanupBookingIds.length > 0) {
    await pool.query(`DELETE FROM driver_wallet_transactions WHERE booking_id = ANY($1::text[])`, [cleanupBookingIds]);
    await pool.query(`DELETE FROM payment_transactions WHERE booking_id = ANY($1::text[])`, [cleanupBookingIds]);
    await pool.query(`DELETE FROM savings_transactions WHERE reference_id = ANY($1::text[])`, [cleanupBookingIds]);
    await pool.query(`DELETE FROM bookings WHERE id = ANY($1::text[])`, [cleanupBookingIds]);
  }
  if (cleanupUserIds.length > 0) {
    await pool.query(`DELETE FROM savings_transactions WHERE user_id = ANY($1::uuid[])`, [cleanupUserIds]);
    await pool.query(`DELETE FROM drivers WHERE user_id = ANY($1::uuid[])`, [cleanupUserIds]);
    await pool.query(`DELETE FROM users WHERE id = ANY($1::uuid[])`, [cleanupUserIds]);
  }
  await closeRedis().catch(() => {});
  await pool.end();
});

async function createTestUser(role: 'customer' | 'driver'): Promise<{ id: string; accountId: string }> {
  const rand = `${Date.now().toString().slice(-5)}${Math.floor(1000 + Math.random() * 8999)}`;
  const accountId = `TST-${role.toUpperCase().slice(0, 3)}-${rand}`;
  const phone = `+9475${rand.slice(0, 7).padEnd(7, '1')}`;
  const res = await pool.query<{ id: string; account_id: string }>(
    `INSERT INTO users (account_id, full_name, phone, role)
     VALUES ($1, $2, $3, $4)
     RETURNING id, account_id`,
    [accountId, `Test ${role} ${rand}`, phone, role]
  );
  cleanupUserIds.push(res.rows[0].id);
  return { id: res.rows[0].id, accountId: res.rows[0].account_id };
}

async function createTestDriver(walletBalanceLkr: number): Promise<{ driverId: string; userId: string }> {
  const user = await createTestUser('driver');
  const plate = `WP-T${Math.floor(100000 + Math.random() * 899999)}`;
  const res = await pool.query<{ id: string }>(
    `INSERT INTO drivers (
       user_id, vehicle_type, vehicle_name, plate_number, license_number,
       is_verified, vehicle_approved, is_online, is_available,
       wallet_balance_lkr, pending_savings_debt_lkr
     )
     VALUES ($1, 'tuktuk', 'Test Bajaj RE', $2, 'LIC-TEST-01', TRUE, TRUE, TRUE, TRUE, $3, 0)
     RETURNING id`,
    [user.id, plate, walletBalanceLkr]
  );
  return { driverId: res.rows[0].id, userId: user.id };
}

async function insertBookingFixture(params: {
  id: string;
  customerId: string;
  driverId: string | null;
  serviceType: 'Ride Booking' | 'Parcel Delivery' | 'Flexible Ride' | 'Food Delivery';
  bookingMode: 'p2p' | 'flexible' | 'food';
  status: string;
  paymentMethod: string;
  subtotalLkr: number;
  deliveryOrServiceFeeLkr: number;
  totalPaidLkr: number;
  riderEarningsLkr: number;
  savingsEarnedLkr?: number;
  tripType?: 'one_way' | 'return';
}): Promise<void> {
  cleanupBookingIds.push(params.id);
  const initialState = resolveInitialPaymentState({
    paymentMethod: params.paymentMethod,
    bookingMode: params.bookingMode,
    isDelivery: params.serviceType === 'Food Delivery' || params.serviceType === 'Parcel Delivery',
  });
  await pool.query(
    `INSERT INTO bookings (
       id, customer_id, driver_id, service_type, booking_mode, title, subtitle,
       status, progress_step, payment_method, payment_status,
       pickup_address, pickup_lat, pickup_lng, destination_address, dest_lat, dest_lng,
       vehicle_type, trip_type, return_pickup_address, return_destination_address,
       return_pickup_lat, return_pickup_lng, return_dest_lat, return_dest_lng,
       outbound_distance_km, return_distance_km, outbound_fare_lkr, return_fare_lkr,
       subtotal_lkr, delivery_or_service_fee_lkr, discount_lkr, total_paid_lkr,
       rider_earnings_lkr, savings_earned_lkr
     )
     VALUES (
       $1, $2, $3, $4, $5, $6, 'Colombo Test',
       $7, 4, $8, $9,
       'Kollupitiya', 6.9147, 79.8501, 'Pettah', 6.9355, 79.8495,
       'tuktuk', $10, 'Pettah', 'Kollupitiya',
       6.9355, 79.8495, 6.9147, 79.8501,
       4.0, 4.0, 400, 350,
       $11, $12, 0, $13, $14, $15
     )`,
    [
      params.id,
      params.customerId,
      params.driverId,
      params.serviceType,
      params.bookingMode,
      `${params.serviceType} Test`,
      params.status,
      params.paymentMethod,
      initialState.bookingPaymentStatus,
      params.tripType ?? 'one_way',
      params.subtotalLkr,
      params.deliveryOrServiceFeeLkr,
      params.totalPaidLkr,
      params.riderEarningsLkr,
      params.savingsEarnedLkr ?? 0,
    ]
  );

  await withTransaction(async (client) => {
    await recordBookingAuthorization(client, {
      bookingId: params.id,
      userId: params.customerId,
      paymentMethod: params.paymentMethod,
      amountLkr: params.totalPaidLkr,
      serviceType: params.serviceType,
      bookingMode: params.bookingMode,
    });
  });
}

test('resolveInitialPaymentState enforces authorize-first (no premature capture) across all flows', () => {
  const cardRide = resolveInitialPaymentState({
    paymentMethod: 'Visa •••• 4521',
    bookingMode: 'p2p',
    isDelivery: false,
  });
  assert.equal(cardRide.bookingPaymentStatus, 'Authorized (Hold)');
  assert.equal(cardRide.txStatus, 'authorized');
  assert.equal(cardRide.isAuthorized, true);
  assert.equal(cardRide.isCash, false);

  const meteredRide = resolveInitialPaymentState({
    paymentMethod: 'GoDude Wallet',
    bookingMode: 'flexible',
    isDelivery: false,
  });
  assert.equal(meteredRide.bookingPaymentStatus, 'Authorized (Metered)');
  assert.equal(meteredRide.txStatus, 'authorized');
  assert.equal(meteredRide.isAuthorized, true);

  const cashParcel = resolveInitialPaymentState({
    paymentMethod: 'Cash on Delivery',
    bookingMode: 'p2p',
    isDelivery: true,
  });
  assert.equal(cashParcel.bookingPaymentStatus, 'Cash on Delivery (Pending)');
  assert.equal(cashParcel.txStatus, 'pending');
  assert.equal(cashParcel.isCash, true);
  assert.equal(cashParcel.isAuthorized, false);

  const cashRide = resolveInitialPaymentState({
    paymentMethod: 'Cash',
    bookingMode: 'p2p',
    isDelivery: false,
  });
  assert.equal(cashRide.bookingPaymentStatus, 'Cash on Completion (Pending)');
  assert.equal(cashRide.txStatus, 'pending');
  assert.equal(cashRide.isCash, true);

  const deferredPayhere = resolveInitialPaymentState({
    paymentMethod: 'PayHere Online Payment',
    bookingMode: 'food',
    deferPaymentConfirmation: true,
    isDelivery: true,
  });
  assert.equal(deferredPayhere.bookingPaymentStatus, 'Payment Pending');
  assert.equal(deferredPayhere.txStatus, 'pending');
  assert.equal(deferredPayhere.isAuthorized, false);
});

test('Migrations 018 and 019 include return wait columns, driver wallet columns & ledger', () => {
  const sql018 = readFileSync(
    resolve(process.cwd(), 'src/db/migrations/018_payment_lifecycle_and_return_status.sql'),
    'utf8'
  );
  assert.ok(sql018.includes("'Waiting for Return'"));
  assert.ok(sql018.includes("'Return Scheduled'"));
  assert.ok(sql018.includes("'authorized'"));
  assert.ok(sql018.includes("'voided'"));

  const sql019 = readFileSync(
    resolve(process.cwd(), 'src/db/migrations/019_return_wait_timer_and_driver_wallet.sql'),
    'utf8'
  );
  assert.ok(sql019.includes('wait_started_at'));
  assert.ok(sql019.includes('wait_seconds'));
  assert.ok(sql019.includes('wallet_balance_lkr'));
  assert.ok(sql019.includes('pending_savings_debt_lkr'));
  assert.ok(sql019.includes('driver_wallet_transactions'));
});

test('Cash & Card Food Delivery 10% savings uses strictly delivery_or_service_fee_lkr and updates rider wallet accurately', async () => {
  const customer = await createTestUser('customer');
  const driver = await createTestDriver(500);

  const cashOrderId = `ORD-CASH-${Date.now()}`;
  await insertBookingFixture({
    id: cashOrderId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Food Delivery',
    bookingMode: 'food',
    status: 'Delivered',
    paymentMethod: 'Cash on Delivery',
    subtotalLkr: 2000,
    deliveryOrServiceFeeLkr: 300,
    totalPaidLkr: 2300,
    riderEarningsLkr: 300,
  });

  // Cash capture + idempotent retry (must deduct LKR 30 = 10% of 300, NOT 230, and only ONCE)
  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cashOrderId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash on Delivery',
      totalAmountLkr: 2300,
      riderEarningsLkr: 300,
      serviceType: 'Food Delivery',
      bookingTitle: 'Cash Food Order',
    })
  );
  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cashOrderId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash on Delivery',
      totalAmountLkr: 2300,
      riderEarningsLkr: 300,
      serviceType: 'Food Delivery',
      bookingTitle: 'Cash Food Order Duplicate Retry',
    })
  );

  const drvAfterCash = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvAfterCash.rows[0].wallet_balance_lkr, 470);
  assert.equal(drvAfterCash.rows[0].pending_savings_debt_lkr, 0);

  const cashSav = await pool.query<{ amount_lkr: number; eligible_base_amount_lkr: number; status: string }>(
    `SELECT amount_lkr, eligible_base_amount_lkr, status FROM savings_transactions WHERE reference_id = $1`,
    [cashOrderId]
  );
  assert.equal(cashSav.rows.length, 1);
  assert.equal(cashSav.rows[0].amount_lkr, 30);
  assert.equal(cashSav.rows[0].eligible_base_amount_lkr, 300);
  assert.equal(cashSav.rows[0].status, 'Completed');

  // Card Food Delivery credits +300 rider earnings to driver wallet and +30 savings to customer
  const cardOrderId = `ORD-CARD-${Date.now()}`;
  await insertBookingFixture({
    id: cardOrderId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Food Delivery',
    bookingMode: 'food',
    status: 'Delivered',
    paymentMethod: 'Visa Card',
    subtotalLkr: 2000,
    deliveryOrServiceFeeLkr: 300,
    totalPaidLkr: 2300,
    riderEarningsLkr: 300,
  });

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cardOrderId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Visa Card',
      totalAmountLkr: 2300,
      riderEarningsLkr: 300,
      serviceType: 'Food Delivery',
      bookingTitle: 'Card Food Order',
    })
  );

  const drvAfterCard = await pool.query<{ wallet_balance_lkr: number }>(
    `SELECT wallet_balance_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvAfterCard.rows[0].wallet_balance_lkr, 770);
});

test('Insufficient rider balance records Partial debt + Pending savings (non-withdrawable), then FIFO recovers on Card earnings', async () => {
  const customer = await createTestUser('customer');
  const driver = await createTestDriver(10); // Only LKR 10 in wallet

  const cashRideId = `RID-LOWBAL-${Date.now()}`;
  await insertBookingFixture({
    id: cashRideId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Completed',
    paymentMethod: 'Cash',
    subtotalLkr: 2500,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 2500,
    riderEarningsLkr: 2125,
  });

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cashRideId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash',
      totalAmountLkr: 2500,
      riderEarningsLkr: 2125,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 2500,
      savingsEarnedLkr: 250,
    })
  );

  const drvDebt = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvDebt.rows[0].wallet_balance_lkr, 0);
  assert.equal(drvDebt.rows[0].pending_savings_debt_lkr, 240);

  const ledgerPending = await getSavingsLedgerForUser(customer.id);
  assert.equal(ledgerPending.summary.totalBalanceLKR, 0);
  assert.equal(ledgerPending.summary.pendingBalanceLKR, 250);

  const bankRes = await pool.query<{ id: string }>(
    `INSERT INTO bank_accounts (user_id, bank_name, branch_name, account_holder, account_number_masked, is_verified)
     VALUES ($1, 'HNB', 'Colombo 03', 'Test Customer', '•••• 3456', TRUE)
     RETURNING id`,
    [customer.id]
  );
  const bankAccountId = bankRes.rows[0].id;

  await assert.rejects(
    withdrawSavingsToBank({
      userId: customer.id,
      amountLKR: 250,
      bankAccountId,
    }),
    /exceeds available savings balance of LKR 0/i
  );

  // Driver completes a Card ride earning LKR 400 -> automatically repays LKR 240 debt and flips customer Pending -> Completed
  const cardRideId = `RID-REC-${Date.now()}`;
  await insertBookingFixture({
    id: cardRideId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Completed',
    paymentMethod: 'Card',
    subtotalLkr: 500,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 500,
    riderEarningsLkr: 400,
  });

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cardRideId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Card',
      totalAmountLkr: 500,
      riderEarningsLkr: 400,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 500,
      savingsEarnedLkr: 50,
    })
  );

  const drvRecovered = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvRecovered.rows[0].pending_savings_debt_lkr, 0);
  assert.equal(drvRecovered.rows[0].wallet_balance_lkr, 160);

  const ledgerRecovered = await getSavingsLedgerForUser(customer.id);
  assert.equal(ledgerRecovered.summary.pendingBalanceLKR, 0);
  assert.equal(ledgerRecovered.summary.totalBalanceLKR, 300); // 250 recovered + 50 new card trip

  // Now withdrawal of LKR 250 succeeds
  const wRes = await withdrawSavingsToBank({
    userId: customer.id,
    amountLKR: 250,
    bankAccountId,
  });
  assert.equal(wRes.amountLKR, 250);
  const ledgerAfterWithdraw = await getSavingsLedgerForUser(customer.id);
  assert.equal(ledgerAfterWithdraw.summary.totalBalanceLKR, 50);
});

test('Cancellation reverses Cash deduction idempotently and blocks subsequent capture', async () => {
  const customer = await createTestUser('customer');
  const driver = await createTestDriver(300);

  const bookingId = `RID-REV-${Date.now()}`;
  await insertBookingFixture({
    id: bookingId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Completed',
    paymentMethod: 'Cash',
    subtotalLkr: 400,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 400,
    riderEarningsLkr: 340,
  });

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash',
      totalAmountLkr: 400,
      riderEarningsLkr: 340,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 400,
      savingsEarnedLkr: 40,
    })
  );

  await withTransaction((client) =>
    settleCancelledOrFailedPayment(client, {
      bookingId,
      totalAmountLkr: 400,
      cancellationFeeLkr: 0,
      paymentMethod: 'Cash',
      reasonNote: 'Test full refund/reversal',
    })
  );

  const drvAfterRev = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvAfterRev.rows[0].wallet_balance_lkr, 300);
  assert.equal(drvAfterRev.rows[0].pending_savings_debt_lkr, 0);

  // Subsequent capture attempt after refund/void must be ignored
  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash',
      totalAmountLkr: 400,
      riderEarningsLkr: 340,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 400,
      savingsEarnedLkr: 40,
    })
  );

  const drvAfterRetry = await pool.query<{ wallet_balance_lkr: number }>(
    `SELECT wallet_balance_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvAfterRetry.rows[0].wallet_balance_lkr, 300);
});

test('Return Trip driver startReturnWaitingTimer + startReturnLeg computes wait fee automatically from vehicle per_min_wait_lkr', async () => {
  const customer = await createTestUser('customer');
  const driver = await createTestDriver(200);

  const retBookingId = `RID-WAIT-${Date.now()}`;
  await insertBookingFixture({
    id: retBookingId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Waiting for Return',
    paymentMethod: 'Cash',
    subtotalLkr: 750,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 750,
    riderEarningsLkr: 638,
    savingsEarnedLkr: 75,
    tripType: 'return',
  });

  const waitStartedBooking = await startReturnWaitingTimer({
    bookingId: retBookingId,
    driverUserId: driver.userId,
  });
  assert.ok(waitStartedBooking.waitStartedAt);

  // Backdate wait_started_at by 180 seconds (3 minutes)
  await pool.query(
    `UPDATE bookings SET wait_started_at = NOW() - INTERVAL '180 seconds' WHERE id = $1`,
    [retBookingId]
  );

  const vRes = await pool.query<{ per_min_wait_lkr: number }>(
    `SELECT per_min_wait_lkr FROM vehicle_types WHERE id = 'tuktuk' LIMIT 1`
  );
  const perMinWait = Number(vRes.rows[0].per_min_wait_lkr);

  const startedReturn = await startReturnLeg({
    bookingId: retBookingId,
    driverUserId: driver.userId,
  });
  assert.equal(startedReturn.status, 'On the Way');
  assert.equal(startedReturn.currentLeg, 'return');
  assert.ok(startedReturn.waitSeconds >= 180);
  const expectedWaitFee = Math.round((startedReturn.waitSeconds / 60) * perMinWait);
  assert.equal(startedReturn.waitFeeLKR, expectedWaitFee);
  assert.equal(startedReturn.totalPaidLKR, 750 + expectedWaitFee);
});

test('Migration 020 & findNearbyDrivers enforce driver service preferences and min-one constraint', async () => {
  const sql020 = readFileSync(
    resolve(process.cwd(), 'src/db/migrations/020_driver_service_preferences.sql'),
    'utf8'
  );
  assert.ok(sql020.includes('accepts_rides'));
  assert.ok(sql020.includes('accepts_parcels'));
  assert.ok(sql020.includes('accepts_deliveries'));

  const dNoParcel = await createTestDriver(0);
  const dAcceptsParcel = await createTestDriver(0);

  await pool.query(
    `UPDATE drivers
     SET is_online = TRUE, is_available = TRUE, driver_state = 'AVAILABLE',
         current_lat = 6.9147, current_lng = 79.8501,
         current_geom = ST_SetSRID(ST_MakePoint(79.8501, 6.9147), 4326)::geography,
         last_location_at = NOW(),
         accepts_parcels = FALSE
     WHERE id = $1`,
    [dNoParcel.driverId]
  );
  await pool.query(
    `UPDATE drivers
     SET is_online = TRUE, is_available = TRUE, driver_state = 'AVAILABLE',
         current_lat = 6.9150, current_lng = 79.8504,
         current_geom = ST_SetSRID(ST_MakePoint(79.8504, 6.9150), 4326)::geography,
         last_location_at = NOW(),
         accepts_parcels = TRUE
     WHERE id = $1`,
    [dAcceptsParcel.driverId]
  );

  const parcelDrivers = await findNearbyDrivers({
    lat: 6.9147,
    lng: 79.8501,
    radiusKm: 5,
    vehicleType: 'tuktuk',
    serviceType: 'Parcel Delivery',
  });
  assert.ok(!parcelDrivers.some((d) => d.driverId === dNoParcel.driverId));
  assert.ok(parcelDrivers.some((d) => d.driverId === dAcceptsParcel.driverId));

  // Driver accepting Ride + Parcel ONLY (Food Delivery disabled) gets Rides & Parcels, NOT Food Delivery
  const prefDriver = await createTestDriver(0);
  await pool.query(
    `UPDATE drivers
     SET is_online = TRUE, is_available = TRUE, driver_state = 'AVAILABLE',
         current_lat = 6.9147, current_lng = 79.8501,
         current_geom = ST_SetSRID(ST_MakePoint(79.8501, 6.9147), 4326)::geography,
         last_location_at = NOW(),
         accepts_rides = TRUE, accepts_parcels = TRUE, accepts_deliveries = FALSE
     WHERE id = $1`,
    [prefDriver.driverId]
  );

  const ridesForPref = await findNearbyDrivers({
    lat: 6.9147,
    lng: 79.8501,
    radiusKm: 5,
    vehicleType: 'tuktuk',
    serviceType: 'Ride Booking',
  });
  const parcelsForPref = await findNearbyDrivers({
    lat: 6.9147,
    lng: 79.8501,
    radiusKm: 5,
    vehicleType: 'tuktuk',
    serviceType: 'Parcel Delivery',
  });
  const foodForPref = await findNearbyDrivers({
    lat: 6.9147,
    lng: 79.8501,
    radiusKm: 5,
    vehicleType: 'tuktuk',
    serviceType: 'Food Delivery',
  });
  assert.ok(ridesForPref.some((d) => d.driverId === prefDriver.driverId));
  assert.ok(parcelsForPref.some((d) => d.driverId === prefDriver.driverId));
  assert.ok(!foodForPref.some((d) => d.driverId === prefDriver.driverId));

  // Database CHECK constraint must reject disabling all three services simultaneously
  await assert.rejects(
    pool.query(
      `UPDATE drivers SET accepts_rides = FALSE, accepts_parcels = FALSE, accepts_deliveries = FALSE WHERE id = $1`,
      [dNoParcel.driverId]
    )
  );
});

test('Migration 024 & ride_config apply dedicated ride commission and savings rates to Ride bookings', async () => {
  const { createRideBooking } = await import('../src/services/dispatch.service.js');
  const origRes = await pool.query<{ platform_commission_pct: string; savings_pct: string }>(
    `SELECT platform_commission_pct, savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
  );
  const origComm = Number(origRes.rows[0]?.platform_commission_pct ?? 15);
  const origSav = Number(origRes.rows[0]?.savings_pct ?? 10);

  const cust = await createTestUser('customer');
  try {
    await pool.query(
      `UPDATE ride_config SET platform_commission_pct = 20.00, savings_pct = 12.00 WHERE id = 'default'`
    );
    const created = await createRideBooking({
      customerId: cust.id,
      bookingMode: 'p2p',
      isParcel: false,
      vehicleType: 'tuktuk',
      pickupAddress: 'Kollupitiya Junction',
      pickupLat: 6.9147,
      pickupLng: 79.8501,
      destinationAddress: 'Bambalapitiya',
      destLat: 6.8935,
      destLng: 79.8551,
      paymentMethod: 'Cash',
    });
    cleanupBookingIds.push(created.booking.id);

    const expectedSavings = Math.round(created.booking.subtotalLKR * 0.12);
    const expectedCommission = Math.round(created.booking.totalPaidLKR * 0.2);
    assert.equal(created.booking.savingsEarnedLKR, expectedSavings);
    assert.equal(created.booking.platformCommissionLKR, expectedCommission);
    assert.equal(
      created.booking.riderEarningsLKR,
      Math.max(0, created.booking.totalPaidLKR - expectedCommission - expectedSavings)
    );
  } finally {
    await pool.query(
      `UPDATE ride_config SET platform_commission_pct = $1, savings_pct = $2 WHERE id = 'default'`,
      [origComm, origSav]
    );
  }
});

test('Ride Booking LKR 500 split (10% commission + 10% customer savings = 20% deducted, 80% net driver payout) works for both Card and Cash', async () => {
  const customer = await createTestUser('customer');
  const driver = await createTestDriver(0); // Start with LKR 0 wallet balance

  // 1. Card Ride (LKR 500): Customer savings +50, Platform commission 50, Driver net wallet +400
  const cardRideId = `RID-500-CARD-${Date.now()}`;
  await insertBookingFixture({
    id: cardRideId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Completed',
    paymentMethod: 'Card (PayHere)',
    subtotalLkr: 500,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 500,
    riderEarningsLkr: 400,
  });
  await pool.query(
    `UPDATE bookings SET platform_commission_lkr = 50, savings_earned_lkr = 50 WHERE id = $1`,
    [cardRideId]
  );

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cardRideId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Card (PayHere)',
      totalAmountLkr: 500,
      riderEarningsLkr: 400,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 500,
      savingsEarnedLkr: 50,
      savingsPct: 10,
      platformCommissionLkr: 50,
      commissionPct: 10,
    })
  );

  const drvAfterCard = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  assert.equal(drvAfterCard.rows[0].wallet_balance_lkr, 400);
  assert.equal(drvAfterCard.rows[0].pending_savings_debt_lkr, 0);

  // 2. Cash Ride (LKR 500): Driver collects 500 cash -> deducts full 20% (50 commission + 50 savings = 100) from wallet -> 300 remaining
  const cashRideId = `RID-500-CASH-${Date.now()}`;
  await insertBookingFixture({
    id: cashRideId,
    customerId: customer.id,
    driverId: driver.driverId,
    serviceType: 'Ride Booking',
    bookingMode: 'p2p',
    status: 'Completed',
    paymentMethod: 'Cash',
    subtotalLkr: 500,
    deliveryOrServiceFeeLkr: 0,
    totalPaidLkr: 500,
    riderEarningsLkr: 400,
  });
  await pool.query(
    `UPDATE bookings SET platform_commission_lkr = 50, savings_earned_lkr = 50 WHERE id = $1`,
    [cashRideId]
  );

  await withTransaction((client) =>
    captureBookingPayment(client, {
      bookingId: cashRideId,
      userId: customer.id,
      driverId: driver.driverId,
      paymentMethod: 'Cash',
      totalAmountLkr: 500,
      riderEarningsLkr: 400,
      serviceType: 'Ride Booking',
      savingsEligibleAmountLkr: 500,
      savingsEarnedLkr: 50,
      savingsPct: 10,
      platformCommissionLkr: 50,
      commissionPct: 10,
    })
  );

  const drvAfterCash = await pool.query<{ wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
    `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
    [driver.driverId]
  );
  // 400 from card ride - 100 (20% of cash ride) = 300 withdrawable; total driver net = 500 cash + 300 = 800 (80% of 1000)
  assert.equal(drvAfterCash.rows[0].wallet_balance_lkr, 300);
  assert.equal(drvAfterCash.rows[0].pending_savings_debt_lkr, 0);

  const ledger = await getSavingsLedgerForUser(customer.id);
  assert.equal(ledger.summary.totalBalanceLKR, 100); // +50 from card ride + 50 from cash ride
});
