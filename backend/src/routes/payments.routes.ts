import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { withTransaction } from '../db/pool.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { dispatchNextDriverForBooking, getSocketIo } from '../services/dispatch.service.js';
import { notifyUser } from '../services/notification.service.js';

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
        total_paid_lkr: number;
        savings_earned_lkr: number;
        subtotal_lkr: number;
        delivery_or_service_fee_lkr: number;
        title: string;
        service_type: string;
        status: string;
      }>(
        `SELECT id, customer_id, total_paid_lkr, savings_earned_lkr, subtotal_lkr, delivery_or_service_fee_lkr, title, service_type, status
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

      await client.query(
        `UPDATE payment_transactions
         SET status = $2,
             gateway_ref = $3,
             webhook_event_id = $4,
             raw_payload = $5::jsonb
         WHERE booking_id = $1`,
        [
          order_id,
          verified ? 'verified' : 'failed',
          payment_id ?? null,
          webhookEventId,
          JSON.stringify(body),
        ]
      );

      if (verified) {
        await client.query(
          `UPDATE bookings
           SET payment_status = 'Paid (Verified)', updated_at = NOW()
           WHERE id = $1`,
          [order_id]
        );
        if (booking.savings_earned_lkr > 0 && booking.service_type === 'Food Delivery') {
          const savId = `SAV-${crypto.randomInt(100000, 999999)}`;
          await client.query(
            `INSERT INTO savings_transactions (
              id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status
            ) VALUES ($1, $2, 'credit_order', $3, $4, $5, $6, 'Completed')
            ON CONFLICT (reference_id, type, user_id) DO NOTHING`,
            [
              savId,
              booking.customer_id,
              `10% Savings · ${booking.title}`,
              booking.id,
              booking.delivery_or_service_fee_lkr,
              booking.savings_earned_lkr,
            ]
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

      return {
        deduplicated: false,
        customerId: booking.customer_id,
        serviceType: booking.service_type,
        status: verified ? 'verified' : 'failed',
      };
    });

    if (!outcome.deduplicated && outcome.customerId) {
      if (outcome.status === 'verified' && outcome.serviceType === 'Parcel Delivery') {
        await dispatchNextDriverForBooking(order_id).catch(() => {});
      }
      const apiBooking = await getBookingByIdForApi(order_id);
      if (apiBooking) {
        getSocketIo()?.to(`booking:${order_id}`).emit('booking:status:updated', apiBooking);
        getSocketIo()?.to(`user:${outcome.customerId}`).emit('booking:status:updated', apiBooking);
      }
      void notifyUser({
        userId: outcome.customerId,
        bookingId: order_id,
        roleTarget: 'customer',
        eventType: outcome.status === 'verified' ? 'payment_verified' : 'payment_failed',
        title: outcome.status === 'verified' ? 'Payment Verified' : 'Payment Failed',
        body:
          outcome.status === 'verified'
            ? `Payment confirmed for order ${order_id}.`
            : `Payment failed for order ${order_id}. Order cancelled.`,
      });
    }

    res.json({
      ok: true,
      deduplicated: outcome.deduplicated,
      verified: outcome.status === 'verified',
      status: outcome.status,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Payment notification error',
    });
  }
});
