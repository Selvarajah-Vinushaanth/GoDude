import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { withTransaction } from '../db/pool.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { dispatchNextDriverForBooking, getSocketIo } from '../services/dispatch.service.js';
import { notifyUser } from '../services/notification.service.js';
import { captureBookingPayment } from '../services/payment_lifecycle.service.js';

export const paymentsRouter = Router();

/**
 * PayHere Sri Lanka Server-to-Server IPN Webhook
 * Validates md5sig = MD5(merchant_id + order_id + payhere_amount + payhere_currency + status_code + MD5(secret).toUpperCase()).toUpperCase()
 * Enforces webhook idempotency & reconciles payment/order totals.
 */
paymentsRouter.post('/payhere/notify', async (req, res) => {
  try {
    const body = req.body as Record<string, string>;
    const {
      merchant_id,
      order_id,
      payment_id,
      payhere_amount,
      payhere_currency,
      status_code,
      md5sig,
    } = body;

    if (!env.payhereMerchantId || !env.payhereMerchantSecret) {
      res.status(503).json({ error: 'PayHere gateway credentials not configured' });
      return;
    }

    const secretHash = crypto
      .createHash('md5')
      .update(env.payhereMerchantSecret)
      .digest('hex')
      .toUpperCase();

    const expectedSig = crypto
      .createHash('md5')
      .update(
        `${merchant_id}${order_id}${payhere_amount}${payhere_currency}${status_code}${secretHash}`
      )
      .digest('hex')
      .toUpperCase();

    if (expectedSig !== (md5sig ?? '').toUpperCase()) {
      res.status(400).json({ error: 'Invalid PayHere signature' });
      return;
    }

    const webhookEventId = `payhere:${order_id}:${payment_id ?? 'none'}:${status_code}`;
    const verified = status_code === '2';

    const outcome = await withTransaction(async (client) => {
      const dupRes = await client.query<{ id: string }>(
        `SELECT id FROM payment_transactions WHERE webhook_event_id = $1 LIMIT 1`,
        [webhookEventId]
      );
      if (dupRes.rows[0]) {
        return { deduplicated: true, customerId: null as string | null, status: 'unchanged' };
      }

      const bRes = await client.query<{
        id: string;
        customer_id: string;
        driver_id: string | null;
        total_paid_lkr: number;
        rider_earnings_lkr: number;
        savings_earned_lkr: number;
        subtotal_lkr: number;
        delivery_or_service_fee_lkr: number;
        title: string;
        service_type: string;
        status: string;
      }>(
        `SELECT id, customer_id, driver_id, total_paid_lkr, rider_earnings_lkr, savings_earned_lkr, subtotal_lkr, delivery_or_service_fee_lkr, title, service_type, status
         FROM bookings WHERE id = $1 FOR UPDATE`,
        [order_id]
      );
      const booking = bRes.rows[0];
      if (!booking) {
        throw new Error(`Order ${order_id} not found for payment webhook.`);
      }

      const numericAmount = Number(payhere_amount);
      if (
        verified &&
        !Number.isNaN(numericAmount) &&
        Math.abs(numericAmount - Number(booking.total_paid_lkr)) > 1
      ) {
        throw new Error(
          `Payment amount mismatch for ${order_id}: expected LKR ${booking.total_paid_lkr}, received ${payhere_amount}.`
        );
      }

      const isAlreadyCompleted =
        booking.status === 'Completed' || booking.status === 'Delivered';

      await client.query(
        `UPDATE payment_transactions
         SET status = $2,
             gateway_ref = $3,
             webhook_event_id = $4,
             raw_payload = $5::jsonb,
             authorized_amount_lkr = COALESCE(authorized_amount_lkr, amount_lkr),
             authorized_at = COALESCE(authorized_at, NOW()),
             lifecycle_note = $6
         WHERE booking_id = $1`,
        [
          order_id,
          verified ? (isAlreadyCompleted ? 'verified' : 'authorized') : 'failed',
          payment_id ?? null,
          webhookEventId,
          JSON.stringify(body),
          verified
            ? isAlreadyCompleted
              ? 'PayHere payment verified and captured on completed order'
              : 'PayHere payment authorized; final capture deferred until delivery completion'
            : 'PayHere gateway authorization failed',
        ]
      );

      if (verified) {
        if (isAlreadyCompleted) {
          const pctTable =
            booking.service_type === 'Food Delivery'
              ? 'delivery_config'
              : booking.service_type === 'Parcel Delivery'
                ? 'parcel_config'
                : 'ride_config';
          const livePctRes = await client.query<{ savings_pct?: string | number }>(
            `SELECT savings_pct FROM ${pctTable} WHERE id = 'default' LIMIT 1`
          );
          const liveSavingsPct = Math.max(
            0,
            Math.min(100, Number(livePctRes.rows[0]?.savings_pct ?? 10))
          );
          await captureBookingPayment(client, {
            bookingId: booking.id,
            userId: booking.customer_id,
            driverId: booking.driver_id,
            paymentMethod: 'PayHere Online Payment',
            totalAmountLkr: booking.total_paid_lkr,
            riderEarningsLkr: booking.rider_earnings_lkr,
            serviceType: booking.service_type,
            bookingTitle: booking.title,
            savingsEligibleAmountLkr: booking.delivery_or_service_fee_lkr,
            savingsEarnedLkr: booking.savings_earned_lkr,
            savingsPct: liveSavingsPct,
          });
        } else {
          await client.query(
            `UPDATE bookings
             SET payment_status = 'Authorized (Hold)',
                 payment_authorized_at = COALESCE(payment_authorized_at, NOW()),
                 updated_at = NOW()
             WHERE id = $1`,
            [order_id]
          );
        }
      } else {
        await client.query(
          `UPDATE bookings
           SET payment_status = 'Payment Failed',
               status = CASE WHEN status IN ('Confirmed', 'Searching') THEN 'Cancelled' ELSE status END,
               cancelled_reason = CASE WHEN status IN ('Confirmed', 'Searching') THEN 'Online payment failed' ELSE cancelled_reason END,
               updated_at = NOW()
           WHERE id = $1`,
          [order_id]
        );
        await client.query(
          `DELETE FROM savings_transactions WHERE reference_id = $1 AND type = 'credit_order'`,
          [order_id]
        );
      }

      const settledTxStatus = verified
        ? isAlreadyCompleted
          ? 'verified'
          : 'authorized'
        : 'failed';
      return {
        deduplicated: false,
        customerId: booking.customer_id,
        serviceType: booking.service_type,
        status: settledTxStatus,
      };
    });

    if (!outcome.deduplicated && outcome.customerId) {
      if (
        (outcome.status === 'authorized' || outcome.status === 'verified') &&
        outcome.serviceType === 'Parcel Delivery'
      ) {
        await dispatchNextDriverForBooking(order_id).catch(() => {});
      }
      const apiBooking = await getBookingByIdForApi(order_id);
      if (apiBooking) {
        getSocketIo()?.to(`booking:${order_id}`).emit('booking:status:updated', apiBooking);
        getSocketIo()?.to(`user:${outcome.customerId}`).emit('booking:status:updated', apiBooking);
      }
      const isOk = outcome.status === 'authorized' || outcome.status === 'verified';
      void notifyUser({
        userId: outcome.customerId,
        bookingId: order_id,
        roleTarget: 'customer',
        eventType: isOk ? 'payment_verified' : 'payment_failed',
        title:
          outcome.status === 'authorized'
            ? 'Payment Authorized'
            : outcome.status === 'verified'
              ? 'Payment Verified'
              : 'Payment Failed',
        body:
          outcome.status === 'authorized'
            ? `Payment authorized for order ${order_id}. Final capture occurs upon delivery.`
            : outcome.status === 'verified'
              ? `Payment captured for order ${order_id}.`
              : `Payment failed for order ${order_id}. Order cancelled.`,
      });
    }

    res.json({
      ok: true,
      deduplicated: outcome.deduplicated,
      verified: outcome.status === 'verified' || outcome.status === 'authorized',
      status: outcome.status,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Payment notification error',
    });
  }
});
