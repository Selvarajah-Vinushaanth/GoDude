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

export async function settlePendingDriverSavingsDebt(
  client: PoolClient,
  driverId: string
): Promise<{ recoveredLkr: number; settledBookings: string[] }> {
  const dRes = await client.query<{
    id: string;
    wallet_balance_lkr: number;
    pending_savings_debt_lkr: number;
  }>(
    `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr
     FROM drivers
     WHERE id = $1
     FOR UPDATE`,
    [driverId]
  );
  const drv = dRes.rows[0];
  if (!drv) return { recoveredLkr: 0, settledBookings: [] };

  let available = Math.max(0, Number(drv.wallet_balance_lkr ?? 0));
  let totalDebt = Math.max(0, Number(drv.pending_savings_debt_lkr ?? 0));
  if (available <= 0 || totalDebt <= 0) {
    return { recoveredLkr: 0, settledBookings: [] };
  }

  const pendingRes = await client.query<{
    id: string;
    booking_id: string | null;
    shortfall_lkr: number;
    requested_amount_lkr: number;
  }>(
    `SELECT id, booking_id, shortfall_lkr, requested_amount_lkr
     FROM driver_wallet_transactions
     WHERE driver_id = $1
       AND tx_type = 'cash_savings_deduction'
       AND status IN ('Pending Recovery', 'Partial')
       AND shortfall_lkr > 0
     ORDER BY created_at ASC
     FOR UPDATE`,
    [driverId]
  );

  let recoveredTotal = 0;
  const settledBookings: string[] = [];

  for (const row of pendingRes.rows) {
    if (available <= 0) break;
    const due = Math.max(0, Number(row.shortfall_lkr));
    if (due <= 0) continue;

    const recoverNow = Math.min(available, due);
    const remainingShortfall = due - recoverNow;
    const balBefore = available;
    const balAfter = available - recoverNow;
    available = balAfter;
    totalDebt = Math.max(0, totalDebt - recoverNow);
    recoveredTotal += recoverNow;

    const nextRowStatus = remainingShortfall === 0 ? 'Completed' : 'Partial';
    await client.query(
      `UPDATE driver_wallet_transactions
       SET shortfall_lkr = $2,
           status = $3,
           updated_at = NOW(),
           note = COALESCE(note, '') || $4
       WHERE id = $1`,
      [
        row.id,
        remainingShortfall,
        nextRowStatus,
        ` | Recovered LKR ${recoverNow}`,
      ]
    );

    const recTxId = `DW-REC-${crypto.randomInt(100000, 999999)}-${Date.now().toString().slice(-4)}`;
    await client.query(
      `INSERT INTO driver_wallet_transactions (
         id, driver_id, booking_id, tx_type, amount_lkr,
         requested_amount_lkr, shortfall_lkr, balance_before_lkr, balance_after_lkr,
         payment_method, status, note
       ) VALUES ($1, $2, $3, 'debt_recovery_deduction', $4, $5, $6, $7, $8, 'Wallet Recovery', 'Completed', $9)`,
      [
        recTxId,
        driverId,
        row.booking_id,
        -recoverNow,
        due,
        remainingShortfall,
        balBefore,
        balAfter,
        `Recovered cash savings shortfall for booking ${row.booking_id ?? row.id}`,
      ]
    );

    if (remainingShortfall === 0 && row.booking_id) {
      await client.query(
        `UPDATE savings_transactions
         SET status = 'Completed',
             recipient_details = 'Cash savings contribution settled from rider wallet recovery'
         WHERE reference_id = $1
           AND type IN ('credit_order', 'credit_ride')
           AND status = 'Pending'`,
        [row.booking_id]
      );
      settledBookings.push(row.booking_id);
    }
  }

  if (recoveredTotal > 0) {
    await client.query(
      `UPDATE drivers
       SET wallet_balance_lkr = $2,
           pending_savings_debt_lkr = $3,
           updated_at = NOW()
       WHERE id = $1`,
      [driverId, available, totalDebt]
    );
  }

  return { recoveredLkr: recoveredTotal, settledBookings };
}

export async function adjustDriverWalletBalance(
  client: PoolClient,
  params: {
    driverId: string;
    bookingId?: string | null;
    txType: 'earning_credit' | 'wallet_topup' | 'payout_withdrawal';
    amountLkr: number;
    paymentMethod: string;
    note?: string;
  }
): Promise<{
  applied: boolean;
  walletBalanceLkr: number;
  pendingSavingsDebtLkr: number;
  recoveredDebtLkr: number;
}> {
  const delta = Math.round(params.amountLkr);
  const dRes = await client.query<{
    id: string;
    wallet_balance_lkr: number;
    pending_savings_debt_lkr: number;
  }>(
    `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr
     FROM drivers
     WHERE id = $1
     FOR UPDATE`,
    [params.driverId]
  );
  const drv = dRes.rows[0];
  if (!drv) {
    throw new Error('Driver wallet not found.');
  }

  if (params.bookingId) {
    const dupRes = await client.query<{ id: string }>(
      `SELECT id
       FROM driver_wallet_transactions
       WHERE booking_id = $1 AND tx_type = $2 AND status != 'Reversed'
       LIMIT 1`,
      [params.bookingId, params.txType]
    );
    if (dupRes.rows[0]) {
      return {
        applied: false,
        walletBalanceLkr: Number(drv.wallet_balance_lkr),
        pendingSavingsDebtLkr: Number(drv.pending_savings_debt_lkr),
        recoveredDebtLkr: 0,
      };
    }
  }

  const balBefore = Number(drv.wallet_balance_lkr ?? 0);
  if (delta < 0 && balBefore + delta < 0) {
    throw new Error(
      `Insufficient rider wallet balance (available LKR ${balBefore}, requested LKR ${Math.abs(delta)}).`
    );
  }
  const balAfter = balBefore + delta;

  const txId = `DW-${crypto.randomInt(100000, 999999)}-${Date.now().toString().slice(-4)}`;
  await client.query(
    `INSERT INTO driver_wallet_transactions (
       id, driver_id, booking_id, tx_type, amount_lkr,
       requested_amount_lkr, shortfall_lkr, balance_before_lkr, balance_after_lkr,
       payment_method, status, note
     ) VALUES ($1, $2, $3, $4, $5, $6, 0, $7, $8, $9, 'Completed', $10)`,
    [
      txId,
      params.driverId,
      params.bookingId ?? null,
      params.txType,
      delta,
      Math.abs(delta),
      balBefore,
      balAfter,
      params.paymentMethod,
      params.note ?? '',
    ]
  );

  await client.query(
    `UPDATE drivers
     SET wallet_balance_lkr = $2, updated_at = NOW()
     WHERE id = $1`,
    [params.driverId, balAfter]
  );

  let recoveredDebtLkr = 0;
  let finalBalance = balAfter;
  let finalDebt = Number(drv.pending_savings_debt_lkr ?? 0);
  if (delta > 0 && finalDebt > 0) {
    const recovery = await settlePendingDriverSavingsDebt(client, params.driverId);
    recoveredDebtLkr = recovery.recoveredLkr;
    const latest = await client.query<{
      wallet_balance_lkr: number;
      pending_savings_debt_lkr: number;
    }>(
      `SELECT wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1`,
      [params.driverId]
    );
    if (latest.rows[0]) {
      finalBalance = Number(latest.rows[0].wallet_balance_lkr);
      finalDebt = Number(latest.rows[0].pending_savings_debt_lkr);
    }
  }

  return {
    applied: true,
    walletBalanceLkr: finalBalance,
    pendingSavingsDebtLkr: finalDebt,
    recoveredDebtLkr,
  };
}

export async function captureBookingPayment(
  client: PoolClient,
  params: {
    bookingId: string;
    userId: string;
    driverId?: string | null;
    paymentMethod: string;
    totalAmountLkr: number;
    riderEarningsLkr?: number;
    serviceType: string;
    bookingTitle?: string;
    savingsEligibleAmountLkr?: number;
    savingsEarnedLkr?: number;
    savingsPct?: number;
    platformCommissionLkr?: number;
    commissionPct?: number;
  }
): Promise<void> {
  // Lock booking and inspect existing payment transaction to enforce strict idempotency
  const bCheckRes = await client.query<{
    status: string;
    driver_id: string | null;
    delivery_or_service_fee_lkr: number;
    rider_earnings_lkr: number;
    savings_earned_lkr: number;
    platform_commission_lkr: number;
  }>(
    `SELECT status, driver_id, delivery_or_service_fee_lkr, rider_earnings_lkr,
            savings_earned_lkr, platform_commission_lkr
     FROM bookings
     WHERE id = $1
     FOR UPDATE`,
    [params.bookingId]
  );
  const bRow = bCheckRes.rows[0];
  if (bRow?.status === 'Cancelled' || bRow?.status === 'Returned to Sender') {
    return;
  }

  const existingTxRes = await client.query<{
    status: string;
    captured_at: Date | null;
  }>(
    `SELECT status, captured_at
     FROM payment_transactions
     WHERE booking_id = $1
     ORDER BY created_at DESC
     LIMIT 1
     FOR UPDATE`,
    [params.bookingId]
  );
  const existingTx = existingTxRes.rows[0];
  if (existingTx && (existingTx.status === 'refunded' || existingTx.status === 'voided')) {
    return;
  }

  const capturedAmount = Math.max(0, Math.round(params.totalAmountLkr));
  const resolvedDriverId = params.driverId ?? bRow?.driver_id ?? null;
  const resolvedRiderEarnings = Math.max(
    0,
    Math.round(params.riderEarningsLkr ?? bRow?.rider_earnings_lkr ?? 0)
  );
  const isCash = params.paymentMethod.toLowerCase().includes('cash');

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
     ) VALUES ($1, $2, $3, $4, 'verified', $5, $4, NOW(), $6)
     ON CONFLICT (idempotency_key)
     DO UPDATE SET
       method = EXCLUDED.method,
       amount_lkr = EXCLUDED.amount_lkr,
       status = 'verified',
       captured_amount_lkr = EXCLUDED.amount_lkr,
       captured_at = COALESCE(payment_transactions.captured_at, NOW()),
       lifecycle_note = EXCLUDED.lifecycle_note`,
    [
      params.bookingId,
      params.userId,
      params.paymentMethod,
      capturedAmount,
      `pay-${params.bookingId}`,
      isCash
        ? `Cash collected by rider; ${Number(params.savingsPct ?? 10)}% savings deducted from rider balance`
        : 'Card/QR payment captured upon successful completion',
    ]
  );

  // Delivery fee is strictly the savings base on Food Delivery (never total order value)
  const deliveryFeeBase = Math.max(
    0,
    Math.round(
      params.serviceType === 'Food Delivery'
        ? Number(bRow?.delivery_or_service_fee_lkr ?? params.savingsEligibleAmountLkr ?? 0)
        : (params.savingsEligibleAmountLkr ?? capturedAmount)
    )
  );
  const pct = Math.max(0, Math.min(100, Number(params.savingsPct ?? 10)));
  const rawExpectedSavings = Math.round(deliveryFeeBase * (pct / 100));
  const savingsEarned =
    params.serviceType === 'Food Delivery'
      ? Math.max(0, Math.min(rawExpectedSavings, Math.round(params.savingsEarnedLkr ?? rawExpectedSavings)))
      : Math.max(0, Math.round(params.savingsEarnedLkr ?? rawExpectedSavings));

  const isFood = params.serviceType === 'Food Delivery';
  const isRideService =
    params.serviceType === 'Ride Booking' || params.serviceType === 'Flexible Ride';
  const commissionLkr = isRideService
    ? Math.max(0, Math.round(params.platformCommissionLkr ?? bRow?.platform_commission_lkr ?? 0))
    : 0;
  const commPct =
    params.commissionPct !== undefined
      ? Math.max(0, Math.min(100, Number(params.commissionPct)))
      : capturedAmount > 0 && commissionLkr > 0
        ? Math.round((commissionLkr / capturedAmount) * 1000) / 10
        : 0;
  const txType = isFood ? 'credit_order' : 'credit_ride';
  const title = isFood
    ? `${pct}% Savings · ${params.bookingTitle || 'Food Order'}`
    : `${pct}% Savings · ${params.serviceType}`;

  if (!isCash) {
    // CARD / LANKAPAY QR: platform collected customer funds -> credit customer savings & net rider payout
    if (savingsEarned > 0) {
      const savId = `SAV-${crypto.randomInt(100000, 999999)}`;
      await client.query(
        `INSERT INTO savings_transactions (
          id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status
        ) VALUES ($1, $2, $3, $4, $5, $6, $7, 'Completed')
        ON CONFLICT (reference_id, type, user_id) DO NOTHING`,
        [savId, params.userId, txType, title, params.bookingId, deliveryFeeBase, savingsEarned]
      );
    }

    if (resolvedDriverId && resolvedRiderEarnings > 0) {
      const creditNote = isRideService
        ? `Gross ride fare LKR ${capturedAmount} · Less ${commPct}% commission (LKR ${commissionLkr}) & ${pct}% customer savings (LKR ${savingsEarned}) → Net withdrawable LKR ${resolvedRiderEarnings}`
        : `Net rider earnings credited for ${params.serviceType} (${params.paymentMethod})`;
      await adjustDriverWalletBalance(client, {
        driverId: resolvedDriverId,
        bookingId: params.bookingId,
        txType: 'earning_credit',
        amountLkr: resolvedRiderEarnings,
        paymentMethod: params.paymentMethod,
        note: creditNote,
      });
    }
    return;
  }

  // CASH PAYMENT: customer paid rider directly in cash
  // - Ride Booking & Flexible Ride: deduct both platform commission + customer savings (e.g. 10% + 10% = 20%)
  // - Food Delivery & Parcel Delivery: deduct configured customer savings %
  const totalCashDeduction = isRideService ? commissionLkr + savingsEarned : savingsEarned;
  if (totalCashDeduction > 0) {
    if (resolvedDriverId) {
      const existingDeduction = await client.query<{ id: string }>(
        `SELECT id
         FROM driver_wallet_transactions
         WHERE booking_id = $1 AND tx_type = 'cash_savings_deduction' AND status != 'Reversed'
         LIMIT 1`,
        [params.bookingId]
      );
      if (existingDeduction.rows[0]) {
        // Already deducted & handled once for this booking
        return;
      }

      const dRes = await client.query<{
        id: string;
        wallet_balance_lkr: number;
        pending_savings_debt_lkr: number;
      }>(
        `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr
         FROM drivers
         WHERE id = $1
         FOR UPDATE`,
        [resolvedDriverId]
      );
      const drv = dRes.rows[0];
      if (!drv) {
        throw new Error('Assigned rider wallet record not found for cash deduction.');
      }

      const balBefore = Number(drv.wallet_balance_lkr ?? 0);
      const coveredLkr = Math.max(0, Math.min(balBefore, totalCashDeduction));
      const shortfallLkr = totalCashDeduction - coveredLkr;
      const balAfter = balBefore - coveredLkr;
      const newDebt = Number(drv.pending_savings_debt_lkr ?? 0) + shortfallLkr;

      await client.query(
        `UPDATE drivers
         SET wallet_balance_lkr = $2,
             pending_savings_debt_lkr = $3,
             updated_at = NOW()
         WHERE id = $1`,
        [resolvedDriverId, balAfter, newDebt]
      );

      const dwId = `DW-SAV-${crypto.randomInt(100000, 999999)}-${Date.now().toString().slice(-4)}`;
      const dwStatus =
        shortfallLkr === 0
          ? 'Completed'
          : coveredLkr > 0
            ? 'Partial'
            : 'Pending Recovery';
      const deductionLabel = isRideService && commissionLkr > 0
        ? `${commPct}% commission (LKR ${commissionLkr}) + ${pct}% customer savings (LKR ${savingsEarned}) = LKR ${totalCashDeduction}`
        : `${pct}% Cash savings contribution (LKR ${savingsEarned})`;
      const dwNote =
        shortfallLkr === 0
          ? `${deductionLabel} deducted from rider wallet.`
          : `Insufficient rider balance (LKR ${balBefore}): deducted LKR ${coveredLkr} of ${deductionLabel}, shortfall LKR ${shortfallLkr} queued for auto-recovery.`;

      await client.query(
        `INSERT INTO driver_wallet_transactions (
           id, driver_id, booking_id, tx_type, amount_lkr,
           requested_amount_lkr, shortfall_lkr, balance_before_lkr, balance_after_lkr,
           payment_method, status, note
         ) VALUES ($1, $2, $3, 'cash_savings_deduction', $4, $5, $6, $7, $8, $9, $10, $11)`,
        [
          dwId,
          resolvedDriverId,
          params.bookingId,
          -coveredLkr,
          totalCashDeduction,
          shortfallLkr,
          balBefore,
          balAfter,
          params.paymentMethod,
          dwStatus,
          dwNote,
        ]
      );

      if (savingsEarned > 0) {
        const savId = `SAV-${crypto.randomInt(100000, 999999)}`;
        const savStatus = shortfallLkr === 0 ? 'Completed' : 'Pending';
        const savNote =
          shortfallLkr === 0
            ? 'Funded by rider cash trip settlement'
            : `Pending rider balance recovery (LKR ${shortfallLkr} remaining)`;

        await client.query(
          `INSERT INTO savings_transactions (
            id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status, recipient_details
          ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
          ON CONFLICT (reference_id, type, user_id) DO NOTHING`,
          [
            savId,
            params.userId,
            txType,
            title,
            params.bookingId,
            deliveryFeeBase,
            savingsEarned,
            savStatus,
            savNote,
          ]
        );
      }
    }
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

  // Reverse any non-reversed driver wallet entries associated with this booking idempotently
  const dwRows = await client.query<{
    id: string;
    driver_id: string;
    tx_type: string;
    amount_lkr: number;
    shortfall_lkr: number;
  }>(
    `SELECT id, driver_id, tx_type, amount_lkr, shortfall_lkr
     FROM driver_wallet_transactions
     WHERE booking_id = $1 AND status != 'Reversed'
     FOR UPDATE`,
    [params.bookingId]
  );
  for (const dw of dwRows.rows) {
    await client.query(
      `UPDATE driver_wallet_transactions
       SET status = 'Reversed',
           shortfall_lkr = 0,
           updated_at = NOW(),
           note = COALESCE(note, '') || ' | Reversed due to cancellation/refund'
       WHERE id = $1`,
      [dw.id]
    );
    await client.query(
      `UPDATE drivers
       SET wallet_balance_lkr = wallet_balance_lkr - $2,
           pending_savings_debt_lkr = GREATEST(0, pending_savings_debt_lkr - $3),
           updated_at = NOW()
       WHERE id = $1`,
      [dw.driver_id, Number(dw.amount_lkr), Math.max(0, Number(dw.shortfall_lkr))]
    );
  }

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
