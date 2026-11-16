import crypto from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env.js';
import { query } from '../db/pool.js';

export const paymentsRouter = Router();

/**
 * PayHere Sri Lanka Server-to-Server IPN Webhook
 * Validates md5sig = MD5(merchant_id + order_id + payhere_amount + payhere_currency + status_code + MD5(secret).toUpperCase()).toUpperCase()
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

    const verified = status_code === '2';
    await query(
      `UPDATE payment_transactions
       SET status = $2, gateway_ref = $3, raw_payload = $4::jsonb
       WHERE booking_id = $1`,
      [order_id, verified ? 'verified' : 'failed', payment_id ?? null, JSON.stringify(body)]
    );

    if (verified) {
      await query(
        `UPDATE bookings SET payment_status = 'Paid (Verified)', updated_at = NOW() WHERE id = $1`,
        [order_id]
      );
    }

    res.json({ ok: true });
  } catch (err) {
    res.status(500).json({
      error: err instanceof Error ? err.message : 'Payment notification error',
    });
  }
});
