import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import { getSocketIo } from '../services/dispatch.service.js';
import {
  calculatePromoDiscount,
  isPromoOfferExpired,
  PromoOfferRow,
} from '../services/pricing.service.js';

export const offersRouter = Router();

offersRouter.get('/', async (_req, res) => {
  const rows = await query(
    'SELECT * FROM promotional_offers ORDER BY is_sponsored DESC, created_at DESC'
  );
  res.json({
    offers: rows.rows.map((o) => ({
      id: o.id,
      title: o.title,
      businessName: o.business_name,
      category: o.category,
      city: o.city,
      discountLabel: o.discount_label,
      promoCode: o.promo_code,
      description: o.description,
      minSpendLKR: Number(o.min_spend_lkr),
      maxDiscountLKR: Number(o.max_discount_lkr),
      validUntil: o.valid_until,
      isSponsored: Boolean(o.is_sponsored),
      accentColor: o.accent_color,
    })),
  });
});

const createOfferSchema = z.object({
  title: z.string().min(3).max(120),
  businessName: z.string().min(2).max(100),
  category: z.enum(['Restaurants', 'Hotels & Stays', 'Local Businesses', 'Ride Deals']),
  city: z.string().min(2).max(60),
  discountLabel: z.string().min(2).max(30),
  promoCode: z.string().min(3).max(24),
  description: z.string().max(300).optional().default('Exclusive deal on GO dUDe.'),
  minSpendLKR: z.number().int().min(0).optional().default(1000),
  maxDiscountLKR: z.number().int().min(50).optional().default(500),
  validUntil: z.string().optional().default('2027-12-31'),
});

offersRouter.post('/', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = createOfferSchema.parse(req.body);
    const id = `off-${crypto.randomUUID().slice(0, 8)}`;
    const code = data.promoCode.trim().toUpperCase();

    const ins = await query(
      `INSERT INTO promotional_offers (
        id, title, business_name, category, city, discount_label, promo_code,
        description, min_spend_lkr, max_discount_lkr, valid_until, is_sponsored,
        accent_color, created_by_user_id
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, TRUE, '#0284c7', $12)
      RETURNING *`,
      [
        id,
        data.title,
        data.businessName,
        data.category,
        data.city,
        data.discountLabel,
        code,
        data.description,
        data.minSpendLKR,
        data.maxDiscountLKR,
        data.validUntil,
        req.user!.sub,
      ]
    );
    const o = ins.rows[0];
    getSocketIo()?.emit('catalog:updated', {
      reason: 'offer_created',
      offerId: o.id,
    });
    res.status(201).json({
      offer: {
        id: o.id,
        title: o.title,
        businessName: o.business_name,
        category: o.category,
        city: o.city,
        discountLabel: o.discount_label,
        promoCode: o.promo_code,
        description: o.description,
        minSpendLKR: Number(o.min_spend_lkr),
        maxDiscountLKR: Number(o.max_discount_lkr),
        validUntil: o.valid_until,
        isSponsored: Boolean(o.is_sponsored),
        accentColor: o.accent_color,
      },
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to publish promotional offer',
    });
  }
});

const validateOfferSchema = z.object({
  promoCode: z.string().trim().min(2).max(40),
  subtotalLKR: z.number().min(0),
});

offersRouter.post('/validate', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = validateOfferSchema.parse(req.body);
    const r = await query<PromoOfferRow>(
      `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until
       FROM promotional_offers
       WHERE UPPER(promo_code) = UPPER($1)
       LIMIT 1`,
      [data.promoCode]
    );
    const offer = r.rows[0];
    if (!offer) {
      res.status(404).json({ valid: false, error: 'Promo code not found.' });
      return;
    }
    if (isPromoOfferExpired(offer.valid_until)) {
      res.status(400).json({ valid: false, error: 'This promo code has expired.' });
      return;
    }
    if (data.subtotalLKR < Number(offer.min_spend_lkr)) {
      res.status(400).json({
        valid: false,
        error: `Minimum spend of LKR ${offer.min_spend_lkr} required for ${offer.promo_code}.`,
      });
      return;
    }
    const discountLKR = calculatePromoDiscount(data.subtotalLKR, offer);
    res.json({
      valid: true,
      promoCode: offer.promo_code,
      discountLabel: offer.discount_label,
      discountLKR,
      minSpendLKR: Number(offer.min_spend_lkr),
      maxDiscountLKR: Number(offer.max_discount_lkr),
      validUntil: offer.valid_until,
    });
  } catch (err) {
    res.status(400).json({
      valid: false,
      error: err instanceof Error ? err.message : 'Failed to validate promo code',
    });
  }
});
