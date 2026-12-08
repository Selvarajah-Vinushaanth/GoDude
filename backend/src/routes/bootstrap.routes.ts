import { Router } from 'express';
import { query } from '../db/pool.js';
import { listAppImages, listFoodCategories, mapRestaurantForApi, RestaurantRow } from '../services/food.service.js';
import { resolveImageUrl, sampleFilter } from '../services/media.service.js';
import { isPromoOfferExpired } from '../services/pricing.service.js';
import {
  reverseGeocodeSriLanka,
  searchSriLankaLocations,
} from '../services/geo.service.js';

export const bootstrapRouter = Router();

bootstrapRouter.get('/bootstrap', async (_req, res) => {
  try {
    const [
      locationsRes,
      vehiclesRes,
      restaurantsRes,
      foodItemsRes,
      addonsRes,
      charitiesRes,
      offersRes,
      plansRes,
      deliveryCfgRes,
      rideCfgRes,
      parcelCfgRes,
      foodCategories,
      appImages,
    ] = await Promise.all([
      query(
        `SELECT id, name, area, city, address, lat, lng
         FROM locations_catalog
         ORDER BY
           CASE WHEN id = 'loc-kollupitiya' THEN 0 WHEN LOWER(city) = 'colombo' THEN 1 ELSE 2 END,
           name ASC`
      ),
      query('SELECT * FROM vehicle_types ORDER BY base_fare_lkr ASC'),
      query<RestaurantRow>(
        `SELECT * FROM restaurants
         WHERE approval_status = 'approved' AND ${sampleFilter('restaurants')}
         ORDER BY is_open DESC, rating DESC, review_count DESC`
      ),
      query(
        `SELECT fi.*
         FROM food_items fi
         INNER JOIN restaurants r ON r.id = fi.restaurant_id
         WHERE fi.is_available = TRUE
           AND fi.is_deleted = FALSE
           AND r.approval_status = 'approved'
           AND ${sampleFilter('fi')} AND ${sampleFilter('r')}
         ORDER BY fi.is_popular DESC, fi.name ASC`
      ),
      query('SELECT * FROM food_addons WHERE is_available = TRUE'),
      query('SELECT * FROM charity_organizations ORDER BY total_raised_on_platform_lkr DESC'),
      query(
        `SELECT *
         FROM promotional_offers
         WHERE COALESCE(approval_status, 'approved') = 'approved'
           AND (max_redemptions IS NULL OR COALESCE(redemption_count, 0) < max_redemptions)
         ORDER BY is_sponsored DESC, created_at DESC`
      ),
      query('SELECT * FROM business_membership_plans ORDER BY monthly_price_lkr ASC'),
      query<{ savings_pct?: string | number; service_fee_lkr?: number }>(
        `SELECT savings_pct, service_fee_lkr FROM delivery_config WHERE id = 'default' LIMIT 1`
      ),
      query<{ platform_commission_pct?: string | number; savings_pct?: string | number }>(
        `SELECT platform_commission_pct, savings_pct FROM ride_config WHERE id = 'default' LIMIT 1`
      ),
      query<{ platform_commission_pct?: string | number; savings_pct?: string | number }>(
        `SELECT platform_commission_pct, savings_pct FROM parcel_config WHERE id = 'default' LIMIT 1`
      ).catch(() => ({ rows: [] as Array<{ platform_commission_pct?: string | number; savings_pct?: string | number }> })),
      listFoodCategories(),
      listAppImages(),
    ]);

    const addonsByItem = new Map<string, Array<{ id: string; label: string; priceLKR: number }>>();
    for (const a of addonsRes.rows) {
      const list = addonsByItem.get(a.food_item_id as string) ?? [];
      list.push({
        id: a.id as string,
        label: a.label as string,
        priceLKR: Number(a.price_lkr),
      });
      addonsByItem.set(a.food_item_id as string, list);
    }

    res.json({
      locations: locationsRes.rows.map((l) => ({
        id: l.id,
        name: l.name,
        area: l.area,
        city: l.city,
        address: l.address,
        lat: Number(l.lat),
        lng: Number(l.lng),
      })),
      vehicles: vehiclesRes.rows.map((v) => ({
        id: v.id,
        name: v.name,
        sinhalaTamilSub: v.sinhala_tamil_sub,
        description: v.description,
        capacity: v.capacity,
        baseFareLKR: Number(v.base_fare_lkr),
        perKmRateLKR: Number(v.per_km_rate_lkr),
        perMinWaitLKR: Number(v.per_min_wait_lkr),
        parcelHandlingFeeLKR: Number(v.parcel_handling_fee_lkr),
        etaMins: Number(v.eta_mins),
        surgeMultiplier: Number(v.surge_multiplier ?? 1),
        maxParcelWeightKg: Number(v.max_parcel_weight_kg ?? 10),
        maxParcelCount: Number(v.max_parcel_count ?? 3),
        supportsParcel: Boolean(v.supports_parcel ?? true),
      })),
      foodCategories,
      appImages,
      restaurants: restaurantsRes.rows
        .map((r) => mapRestaurantForApi(r))
        .sort((a, b) => (a.isOpen === b.isOpen ? 0 : a.isOpen ? -1 : 1)),
      foodItems: foodItemsRes.rows.map((f) => ({
        id: f.id,
        restaurantId: f.restaurant_id,
        name: f.name,
        category: f.category,
        description: f.description,
        priceLKR: Number(f.price_lkr),
        promoPriceLKR:
          f.promo_price_lkr !== null && f.promo_price_lkr !== undefined
            ? Number(f.promo_price_lkr)
            : null,
        largePriceDeltaLKR: Number(f.large_price_delta_lkr),
        isPopular: Boolean(f.is_popular),
        isSpicy: Boolean(f.is_spicy),
        prepTimeMins: Number(f.prep_time_mins),
        calories: Number(f.calories),
        illustrationType: f.illustration_type,
        imageUrl: resolveImageUrl(f.image_object_path, f.image_url),
        minAddons: Number(f.min_addons ?? 0),
        maxAddons: Number(f.max_addons ?? 10),
        availableAddons: addonsByItem.get(f.id as string) ?? [],
      })),
      charities: charitiesRes.rows.map((c) => ({
        id: c.id,
        name: c.name,
        category: c.category,
        registrationNo: c.registration_no,
        summary: c.summary,
        impactMetric: c.impact_metric,
        totalRaisedOnPlatformLKR: Number(c.total_raised_on_platform_lkr),
        verifiedBadge: Boolean(c.verified_badge),
      })),
      offers: offersRes.rows
        .filter((o) => !isPromoOfferExpired(String(o.valid_until ?? '')))
        .map((o) => ({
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
        maxRedemptions:
          o.max_redemptions !== null && o.max_redemptions !== undefined
            ? Number(o.max_redemptions)
            : null,
        redemptionCount: Number(o.redemption_count ?? 0),
        radiusKm: Number(o.radius_km ?? 15),
        lat: o.lat !== null && o.lat !== undefined ? Number(o.lat) : null,
        lng: o.lng !== null && o.lng !== undefined ? Number(o.lng) : null,
      })),
      membershipPlans: plansRes.rows.map((p) => ({
        id: p.id,
        name: p.name,
        monthlyPriceLKR: Number(p.monthly_price_lkr),
        adSlotsPerMonth: Number(p.ad_slots_per_month),
        reachEstimate: p.reach_estimate,
        features: p.features ?? [],
        recommended: Boolean(p.recommended),
      })),
      savingsConfig: {
        savingsPct: Number(deliveryCfgRes.rows[0]?.savings_pct ?? 10),
        rideSavingsPct: Number(rideCfgRes.rows[0]?.savings_pct ?? 10),
        rideCommissionPct: Number(rideCfgRes.rows[0]?.platform_commission_pct ?? 15),
        parcelSavingsPct: Number(parcelCfgRes.rows[0]?.savings_pct ?? 10),
        parcelCommissionPct: Number(parcelCfgRes.rows[0]?.platform_commission_pct ?? 15),
        serviceFeeLKR: Number(deliveryCfgRes.rows[0]?.service_fee_lkr ?? 0),
        foodBasis: 'delivery_fee',
      },
    });
  } catch (err) {
    res.status(500).json({
      error: err instanceof Error ? err.message : 'Failed to load catalog',
    });
  }
});

bootstrapRouter.get('/locations/search', async (req, res) => {
  try {
    const q = String(req.query.q ?? '');
    const locations = await searchSriLankaLocations(q);
    res.json({ locations });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to search locations',
    });
  }
});

bootstrapRouter.get('/locations/reverse', async (req, res) => {
  try {
    const lat = Number(req.query.lat);
    const lng = Number(req.query.lng);
    if (Number.isNaN(lat) || Number.isNaN(lng)) {
      res.status(400).json({ error: 'lat and lng query parameters are required' });
      return;
    }
    const location = await reverseGeocodeSriLanka(lat, lng);
    res.json({ location });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to reverse geocode location',
    });
  }
});
