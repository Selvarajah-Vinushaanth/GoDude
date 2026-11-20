import crypto from 'node:crypto';
import type { PoolClient } from 'pg';

export interface InitialPaymentState {
  bookingPaymentStatus: string;
  txStatus: 'pending' | 'authorized';
  isCash: boolean;
  isAuthorized: boolean;
}

export function resolveInitialPaymentState(params: {
  paymentMethod: string;
  bookingMode?: string;
  deferPaymentConfirmation?: boolean;
  isDelivery?: boolean;
}): InitialPaymentState {
  const isCash = params.paymentMethod.toLowerCase().includes('cash');
  if (params.bookingMode === 'flexible') {
    return {
      bookingPaymentStatus: isCash ? 'Cash on Completion (Pending)' : 'Authorized (Metered)',
      txStatus: isCash ? 'pending' : 'authorized',
      isCash,
      isAuthorized: !isCash,
    };
  }
  if (params.deferPaymentConfirmation) {
    return {
      bookingPaymentStatus: 'Payment Pending',
      txStatus: 'pending',
      isCash,
      isAuthorized: false,
    };
  }
  if (isCash) {
    return {
      bookingPaymentStatus: params.isDelivery
        ? 'Cash on Delivery (Pending)'
        : 'Cash on Completion (Pending)',
      txStatus: 'pending',
      isCash: true,
      isAuthorized: false,
    };
  }
  return {
    bookingPaymentStatus: 'Authorized (Hold)',
    txStatus: 'authorized',
    isCash: false,
    isAuthorized: true,
  };
}

export async function recordBookingAuthorization(
  client: PoolClient,
  params: {
    bookingId: string;
    userId: string;
    paymentMethod: string;
    amountLkr: number;
    bookingMode?: string;
    deferPaymentConfirmation?: boolean;
    isDelivery?: boolean;
  }
): Promise<InitialPaymentState> {
  const state = resolveInitialPaymentState({
    paymentMethod: params.paymentMethod,
    bookingMode: params.bookingMode,
    deferPaymentConfirmation: params.deferPaymentConfirmation,
    isDelivery: params.isDelivery,
  });

  const authorizedAmount = state.isAuthorized ? Math.max(0, Math.round(params.amountLkr)) : null;
  const note = state.isAuthorized
    ? params.bookingMode === 'flexible'
      ? 'Metered fare hold authorized; final amount captured at trip completion.'
      : 'Payment authorized (held); final capture happens after completion/delivery.'
    : state.isCash
      ? 'Cash payment due upon completion/delivery.'
      : 'Awaiting online gateway authorization.';

  await client.query(
    `UPDATE bookings
     SET payment_authorized_at = CASE WHEN $2 THEN COALESCE(payment_authorized_at, NOW()) ELSE payment_authorized_at END
     WHERE id = $1`,
    [params.bookingId, state.isAuthorized]
  );

  await client.query(
    `INSERT INTO payment_transactions (
       booking_id, user_id, method, amount_lkr, status, idempotency_key,
       authorized_amount_lkr, authorized_at, lifecycle_note
     ) VALUES ($1, $2, $3, $4, $5, $6, $7, CASE WHEN $8 THEN NOW() ELSE NULL END, $9)
     ON CONFLICT (idempotency_key)
     DO UPDATE SET
       method = EXCLUDED.method,
       amount_lkr = EXCLUDED.amount_lkr,
       status = EXCLUDED.status,
       authorized_amount_lkr = COALESCE(payment_transactions.authorized_amount_lkr, EXCLUDED.authorized_amount_lkr),
       authorized_at = COALESCE(payment_transactions.authorized_at, EXCLUDED.authorized_at),
       lifecycle_note = EXCLUDED.lifecycle_note`,
    [
      params.bookingId,
      params.userId,
      params.paymentMethod,
      Math.max(0, Math.round(params.amountLkr)),
      state.txStatus,
      `pay-${params.bookingId}`,
      authorizedAmount,
      state.isAuthorized,
      note,
    ]
  );

  return state;
}

export async function captureBookingPayment(
  client: PoolClient,
  params: {
    bookingId: string;
    userId: string;
    paymentMethod: string;
    totalAmountLkr: number;
    serviceType: string;
    bookingTitle?: string;
    savingsEligibleAmountLkr?: number;
    savingsEarnedLkr?: number;
    savingsPct?: number;
  }
): Promise<void> {
  const capturedAmount = Math.max(0, Math.round(params.totalAmountLkr));

  await client.query(
    `UPDATE bookings
     SET payment_method = $2,
         payment_status = 'Paid (Verified)',
         payment_captured_at = COALESCE(payment_captured_at, NOW()),
         updated_at = NOW()
     WHERE id = $1`,
    [params.bookingId, params.paymentMethod]
  );

  await client.query(
    `INSERT INTO payment_transactions (
       booking_id, user_id, method, amount_lkr, status, idempotency_key,
       captured_amount_lkr, captured_at, lifecycle_note
     ) VALUES ($1, $2, $3, $4, 'verified', $5, $4, NOW(), 'Captured upon successful completion')
     ON CONFLICT (idempotency_key)
     DO UPDATE SET
       method = EXCLUDED.method,
       amount_lkr = EXCLUDED.amount_lkr,
       status = 'verified',
       captured_amount_lkr = EXCLUDED.amount_lkr,
       captured_at = COALESCE(payment_transactions.captured_at, NOW()),
       lifecycle_note = 'Captured upon successful completion'`,
    [params.bookingId, params.userId, params.paymentMethod, capturedAmount, `pay-${params.bookingId}`]
  );

  const savingsEarned = Math.max(0, Math.round(params.savingsEarnedLkr ?? 0));
  if (savingsEarned > 0) {
    const isFood = params.serviceType === 'Food Delivery';
    const txType = isFood ? 'credit_order' : 'credit_ride';
    const pct = Math.max(0, Math.min(100, Number(params.savingsPct ?? 10)));
    const title = isFood
      ? `${pct}% Savings · ${params.bookingTitle || 'Food Order'}`
      : `${pct}% Savings · ${params.serviceType}`;
    const eligibleBase = Math.max(0, Math.round(params.savingsEligibleAmountLkr ?? capturedAmount));
    const savId = `SAV-${crypto.randomInt(100000, 999999)}`;

    await client.query(
      `INSERT INTO savings_transactions (
        id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, 'Completed')
      ON CONFLICT (reference_id, type, user_id) DO NOTHING`,
      [savId, params.userId, txType, title, params.bookingId, eligibleBase, savingsEarned]
    );
  }
}

export interface CancellationSettlementResult {
  action: 'voided' | 'fee_captured' | 'refunded';
  bookingPaymentStatus: string;
  capturedFeeLkr: number;
  refundedLkr: number;
}

export async function settleCancelledOrFailedPayment(
  client: PoolClient,
  params: {
    bookingId: string;
    totalAmountLkr: number;
    cancellationFeeLkr?: number;
    paymentMethod?: string | null;
    reasonNote?: string;
  }
): Promise<CancellationSettlementResult> {
  const txRes = await client.query<{
    id: string;
    status: string;
    method: string;
    amount_lkr: number;
  }>(
    `SELECT id, status, method, amount_lkr
     FROM payment_transactions
     WHERE booking_id = $1
     ORDER BY created_at DESC
     LIMIT 1
     FOR UPDATE`,
    [params.bookingId]
  );
  const tx = txRes.rows[0];
  const isCash = (tx?.method ?? params.paymentMethod ?? '').toLowerCase().includes('cash');
  const rawTotal = Math.max(0, Math.round(tx?.amount_lkr ?? params.totalAmountLkr));
  const cancelFeeLkr = Math.min(rawTotal, Math.max(0, Math.round(params.cancellationFeeLkr ?? 0)));

  // Reverse any savings if ever present
  await client.query(
    `DELETE FROM savings_transactions WHERE reference_id = $1 AND type IN ('credit_order', 'credit_ride')`,
    [params.bookingId]
  );

  // If payment had already been captured earlier -> issue real refund
  if (tx && (tx.status === 'verified' || tx.status === 'captured')) {
    const netRefundLkr = Math.max(0, rawTotal - cancelFeeLkr);
    const bookingPaymentStatus = cancelFeeLkr > 0 ? 'Partial Refund' : 'Refunded';
    const note =
      params.reasonNote ||
      (cancelFeeLkr > 0
        ? `Partial refund LKR ${netRefundLkr} issued after LKR ${cancelFeeLkr} cancellation fee.`
        : `Full refund LKR ${netRefundLkr} issued for captured payment.`);

    await client.query(
      `UPDATE payment_transactions
       SET status = 'refunded',
           refund_amount_lkr = $2,
           refunded_at = NOW(),
           lifecycle_note = $3
       WHERE id = $1`,
      [tx.id, netRefundLkr, note]
    );
    await client.query(
      `UPDATE bookings
       SET payment_status = $2,
           cancellation_fee_lkr = $3,
           updated_at = NOW()
       WHERE id = $1`,
      [params.bookingId, bookingPaymentStatus, cancelFeeLkr]
    );
    return {
      action: 'refunded',
      bookingPaymentStatus,
      capturedFeeLkr: cancelFeeLkr,
      refundedLkr: netRefundLkr,
    };
  }

  // Uncaptured authorization with cancellation fee > 0 (e.g., cancelled after driver arrival)
  if (cancelFeeLkr > 0 && !isCash && tx && tx.status === 'authorized') {
    const releasedLkr = Math.max(0, rawTotal - cancelFeeLkr);
    const bookingPaymentStatus = 'Cancellation Fee Captured';
    const note =
      params.reasonNote ||
      `Captured cancellation fee LKR ${cancelFeeLkr}; remaining authorized hold LKR ${releasedLkr} voided.`;

    await client.query(
      `UPDATE payment_transactions
       SET status = 'verified',
           amount_lkr = $2,
           captured_amount_lkr = $2,
           refund_amount_lkr = 0,
           captured_at = NOW(),
           voided_at = NOW(),
           lifecycle_note = $3
       WHERE id = $1`,
      [tx.id, cancelFeeLkr, note]
    );
    await client.query(
      `UPDATE bookings
       SET payment_status = $2,
           cancellation_fee_lkr = $3,
           payment_captured_at = NOW(),
           payment_voided_at = NOW(),
           updated_at = NOW()
       WHERE id = $1`,
      [params.bookingId, bookingPaymentStatus, cancelFeeLkr]
    );
    return {
      action: 'fee_captured',
      bookingPaymentStatus,
      capturedFeeLkr: cancelFeeLkr,
      refundedLkr: 0,
    };
  }

  // Standard pre-capture void (no charge to customer, zero refund needed)
  const bookingPaymentStatus =
    isCash || tx?.status === 'pending' ? 'Cancelled (Unpaid)' : 'Authorization Voided';
  const note =
    params.reasonNote ||
    (isCash
      ? 'Order cancelled before collection; cash payment cancelled.'
      : 'Authorization hold voided prior to capture; customer not charged.');

  if (tx) {
    await client.query(
      `UPDATE payment_transactions
       SET status = 'voided',
           captured_amount_lkr = 0,
           refund_amount_lkr = 0,
           voided_at = NOW(),
           lifecycle_note = $2
       WHERE id = $1`,
      [tx.id, note]
    );
  }
  await client.query(
    `UPDATE bookings
     SET payment_status = $2,
         cancellation_fee_lkr = $3,
         payment_voided_at = NOW(),
         updated_at = NOW()
     WHERE id = $1`,
    [params.bookingId, bookingPaymentStatus, cancelFeeLkr]
  );
  return {
    action: 'voided',
    bookingPaymentStatus,
    capturedFeeLkr: cancelFeeLkr,
    refundedLkr: 0,
  };
}
