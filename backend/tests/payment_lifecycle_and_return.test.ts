import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import test from 'node:test';
import { resolveInitialPaymentState } from '../src/services/payment_lifecycle.service.js';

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

test('Migration 018 includes Waiting for Return & Return Scheduled in bookings_status_check and authorized/voided in payment_transactions', () => {
  const sql = readFileSync(
    resolve(process.cwd(), 'src/db/migrations/018_payment_lifecycle_and_return_status.sql'),
    'utf8'
  );
  assert.ok(sql.includes("'Waiting for Return'"));
  assert.ok(sql.includes("'Return Scheduled'"));
  assert.ok(sql.includes("'authorized'"));
  assert.ok(sql.includes("'voided'"));
});
