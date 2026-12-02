import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import { getSocketIo } from '../services/dispatch.service.js';
import { geocodeSriLankaAddress } from '../services/geo.service.js';

function haversineDistanceKm(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const R = 6371;
  const dLat = ((lat2 - lat1) * Math.PI) / 180;
  const dLng = ((lng2 - lng1) * Math.PI) / 180;
  const a =
    Math.sin(dLat / 2) * Math.sin(dLat / 2) +
    Math.cos((lat1 * Math.PI) / 180) *
      Math.cos((lat2 * Math.PI) / 180) *
      Math.sin(dLng / 2) *
      Math.sin(dLng / 2);
  return R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a));
}
import {
  calculatePromoDiscount,
  isPromoOfferExpired,
  PromoOfferRow,
} from '../services/pricing.service.js';

export const offersRouter = Router();

export function mapOfferForApi(
  o: Record<string, unknown>,
  customerCoords?: { lat: number; lng: number } | null
) {
  const maxRedemptions =
    o.max_redemptions !== null && o.max_redemptions !== undefined
      ? Number(o.max_redemptions)
      : null;
  const redemptionCount = Number(o.redemption_count ?? 0);
  const remainingRedemptions =
    maxRedemptions !== null ? Math.max(0, maxRedemptions - redemptionCount) : null;
  const lat = o.lat !== null && o.lat !== undefined ? Number(o.lat) : null;
  const lng = o.lng !== null && o.lng !== undefined ? Number(o.lng) : null;
  const radiusKm = Number(o.radius_km ?? 15);
  const distanceKm =
    customerCoords && lat !== null && lng !== null
      ? Number(
          haversineDistanceKm(customerCoords.lat, customerCoords.lng, lat, lng).toFixed(2)
        )
      : null;

  return {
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
    approvalStatus: String(o.approval_status ?? 'approved'),
    maxRedemptions,
    redemptionCount,
    remainingRedemptions,
    radiusKm,
    lat,
    lng,
    distanceKm,
  };
}

offersRouter.get('/', async (req, res) => {
  const rawLat = req.query.lat !== undefined ? Number(req.query.lat) : NaN;
  const rawLng = req.query.lng !== undefined ? Number(req.query.lng) : NaN;
  const hasCoords = Number.isFinite(rawLat) && Number.isFinite(rawLng);
  const cityQuery = typeof req.query.city === 'string' ? req.query.city.trim().toLowerCase() : '';

  // Customers only ever see admin-approved offers that have remaining redemptions (e.g. first 100)
  const rows = await query(
    `SELECT *
     FROM promotional_offers
     WHERE COALESCE(approval_status, 'approved') = 'approved'
       AND (max_redemptions IS NULL OR COALESCE(redemption_count, 0) < max_redemptions)
     ORDER BY is_sponsored DESC, created_at DESC`
  );

  const customerCoords = hasCoords ? { lat: rawLat, lng: rawLng } : null;
  const mapped = rows.rows
    .filter((o) => !isPromoOfferExpired(String(o.valid_until ?? '')))
    .map((o) => mapOfferForApi(o as Record<string, unknown>, customerCoords))
    .filter((o) => {
      // Enforce geo-radius when customer coordinates & offer coordinates exist
      if (customerCoords && o.distanceKm !== null) {
        return o.distanceKm <= o.radiusKm;
      }
      if (cityQuery && cityQuery !== 'all') {
        const offerCity = String(o.city ?? '').trim().toLowerCase();
        if (
          offerCity === 'all' ||
          offerCity === 'all sri lanka' ||
          offerCity === 'islandwide'
        ) {
          return true;
        }
        return offerCity.includes(cityQuery) || cityQuery.includes(offerCity);
      }
      return true;
    });

  res.json({ offers: mapped });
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
  maxRedemptions: z.number().int().min(1).max(100000).nullable().optional().default(100),
  radiusKm: z.number().min(1).max(150).optional().default(15),
  lat: z.number().min(5.8).max(9.95).optional(),
  lng: z.number().min(79.4).max(82.1).optional(),
});

offersRouter.post('/', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = createOfferSchema.parse(req.body);
    const id = `off-${crypto.randomUUID().slice(0, 8)}`;
    const code = data.promoCode.trim().toUpperCase();
    // Only platform admins can publish immediately; all merchant/partner submissions require admin approval
    const approvalStatus = req.user!.role === 'admin' ? 'approved' : 'pending';

    let lat: number | null = data.lat ?? null;
    let lng: number | null = data.lng ?? null;
    if (lat === null || lng === null) {
      const restRes = await query<{ lat: number; lng: number }>(
        `SELECT lat, lng FROM restaurants WHERE owner_user_id = $1 AND lat IS NOT NULL AND lng IS NOT NULL LIMIT 1`,
        [req.user!.sub]
      );
      if (restRes.rows[0]) {
        lat = Number(restRes.rows[0].lat);
        lng = Number(restRes.rows[0].lng);
      } else {
        const geo = await geocodeSriLankaAddress(data.city, data.city).catch(() => null);
        if (geo) {
          lat = geo.lat;
          lng = geo.lng;
        }
      }
    }

    const approvedBy = approvalStatus === 'approved' ? req.user!.sub : null;
    const approvedAt = approvalStatus === 'approved' ? new Date() : null;

    const ins = await query(
      `INSERT INTO promotional_offers (
        id, title, business_name, category, city, discount_label, promo_code,
        description, min_spend_lkr, max_discount_lkr, valid_until, is_sponsored,
        accent_color, created_by_user_id, approval_status, max_redemptions,
        redemption_count, radius_km, lat, lng, approved_by, approved_at
      ) VALUES (
        $1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, TRUE,
        '#0284c7', $12, $13, $14, 0, $15, $16, $17, $18, $19
      )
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
        approvalStatus,
        data.maxRedemptions ?? null,
        data.radiusKm,
        lat,
        lng,
        approvedBy,
        approvedAt,
      ]
    );
    const o = ins.rows[0] as Record<string, unknown>;
    getSocketIo()?.emit('catalog:updated', {
      reason: approvalStatus === 'approved' ? 'offer_created' : 'offer_pending_approval',
      offerId: o.id,
      approvalStatus,
    });
    res.status(201).json({
      offer: mapOfferForApi(o),
      requiresAdminApproval: approvalStatus !== 'approved',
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
  lat: z.number().optional(),
  lng: z.number().optional(),
});

offersRouter.post('/validate', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = validateOfferSchema.parse(req.body);
    const r = await query<
      PromoOfferRow & {
        approval_status?: string;
        max_redemptions?: number | null;
        redemption_count?: number;
        radius_km?: number;
        lat?: number | null;
        lng?: number | null;
      }
    >(
      `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until,
              approval_status, max_redemptions, redemption_count, radius_km, lat, lng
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
    if ((offer.approval_status ?? 'approved') !== 'approved') {
      res.status(400).json({
        valid: false,
        error: 'This promotional offer is pending admin approval.',
      });
      return;
    }
    if (isPromoOfferExpired(offer.valid_until)) {
      res.status(400).json({ valid: false, error: 'This promo code has expired.' });
      return;
    }
    if (
      offer.max_redemptions !== null &&
      offer.max_redemptions !== undefined &&
      Number(offer.redemption_count ?? 0) >= Number(offer.max_redemptions)
    ) {
      res.status(400).json({
        valid: false,
        error: `This offer was limited to the first ${offer.max_redemptions} customers and is now fully claimed.`,
      });
      return;
    }
    if (
      data.lat !== undefined &&
      data.lng !== undefined &&
      offer.lat !== null &&
      offer.lat !== undefined &&
      offer.lng !== null &&
      offer.lng !== undefined
    ) {
      const dist = haversineDistanceKm(
        data.lat,
        data.lng,
        Number(offer.lat),
        Number(offer.lng)
      );
      const maxRad = Number(offer.radius_km ?? 15);
      if (dist > maxRad) {
        res.status(400).json({
          valid: false,
          error: `This offer is only valid within ${maxRad} km of its service area.`,
        });
        return;
      }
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
      maxRedemptions: offer.max_redemptions ?? null,
      remainingRedemptions:
        offer.max_redemptions !== null && offer.max_redemptions !== undefined
          ? Math.max(0, Number(offer.max_redemptions) - Number(offer.redemption_count ?? 0))
          : null,
    });
  } catch (err) {
    res.status(400).json({
      valid: false,
      error: err instanceof Error ? err.message : 'Failed to validate promo code',
    });
  }
});
