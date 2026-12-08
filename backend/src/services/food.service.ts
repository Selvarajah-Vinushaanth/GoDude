import { env } from '../config/env.js';
import { PoolClient, query } from '../db/pool.js';
import {
  assertValidGpsCoordinates,
  calculateHaversineKm,
  computeRoute,
  LatLngPoint,
} from './geo.service.js';
import {
  assertPromoOfferEligible,
  calculatePromoDiscount,
  calculateSavingsAllocation,
  isPromoOfferExpired,
  PromoOfferRow,
} from './pricing.service.js';
import { resolveImageUrl, sampleFilter } from './media.service.js';

export interface OperatingHoursConfig {
  open: string; // "HH:mm"
  close: string; // "HH:mm"
  timezone?: string;
  days?: number[]; // 0 = Sun .. 6 = Sat
}

export interface RestaurantRow {
  id: string;
  name: string;
  tagline: string;
  city: string;
  address: string;
  lat: number;
  lng: number;
  rating: string | number;
  review_count: number;
  delivery_time_mins: number;
  delivery_fee_lkr: number;
  distance_km: string | number;
  is_open: boolean;
  store_status?: string;
  approval_status?: string;
  delivery_radius_km?: string | number;
  min_order_lkr?: number;
  prep_time_mins?: number;
  contact_phone?: string;
  logo_url?: string;
  cover_url?: string;
  logo_object_path?: string | null;
  cover_object_path?: string | null;
  is_sample?: boolean;
  operating_hours?: OperatingHoursConfig | null;
  commission_pct?: string | number;
  rejection_reason?: string | null;
  featured_promo: string | null;
  cuisine_tags: string[] | null;
  banner_color: string;
  illustration_type: string;
  owner_user_id?: string | null;
}

export interface DeliveryConfigRow {
  id: string;
  base_fee_lkr: number;
  base_km: string | number;
  per_km_fee_lkr: number;
  min_fee_lkr: number;
  max_fee_lkr: number;
  service_fee_lkr: number;
  free_delivery_min_order_lkr: number | null;
  savings_pct?: string | number;
}

export function isRestaurantWithinOperatingHours(
  hours: OperatingHoursConfig | null | undefined,
  now = new Date()
): boolean {
  if (!hours || !hours.open || !hours.close) return true;
  try {
    const formatter = new Intl.DateTimeFormat('en-GB', {
      timeZone: hours.timezone || 'Asia/Colombo',
      weekday: 'short',
      hour: '2-digit',
      minute: '2-digit',
      hour12: false,
    });
    const parts = formatter.formatToParts(now);
    const hh = Number(parts.find((p) => p.type === 'hour')?.value ?? '12');
    const mm = Number(parts.find((p) => p.type === 'minute')?.value ?? '0');
    const dayStr = parts.find((p) => p.type === 'weekday')?.value ?? '';
    const dayMap: Record<string, number> = {
      Sun: 0,
      Mon: 1,
      Tue: 2,
      Wed: 3,
      Thu: 4,
      Fri: 5,
      Sat: 6,
    };
    const dow = dayMap[dayStr];
    if (
      Array.isArray(hours.days) &&
      hours.days.length > 0 &&
      dow !== undefined &&
      !hours.days.includes(dow)
    ) {
      return false;
    }

    const [openH, openM] = hours.open.split(':').map(Number);
    const [closeH, closeM] = hours.close.split(':').map(Number);
    if ([openH, openM, closeH, closeM].some((v) => Number.isNaN(v))) {
      return true;
    }
    const curMins = hh * 60 + mm;
    const openMins = openH * 60 + openM;
    const closeMins = closeH * 60 + closeM;

    if (openMins === closeMins) return true;
    if (openMins < closeMins) {
      return curMins >= openMins && curMins <= closeMins;
    }
    // Overnight window e.g. 18:00 -> 02:00
    return curMins >= openMins || curMins <= closeMins;
  } catch {
    return true;
  }
}

export function getRestaurantEffectiveStatus(
  r: Pick<
    RestaurantRow,
    'is_open' | 'store_status' | 'approval_status' | 'operating_hours'
  >,
  now = new Date()
): {
  effectiveStatus:
    | 'OPEN'
    | 'CLOSED'
    | 'TEMPORARILY_UNAVAILABLE'
    | 'OUTSIDE_HOURS'
    | 'UNAPPROVED'
    | 'SUSPENDED';
  isOrderable: boolean;
  reason?: string;
} {
  const approval = r.approval_status ?? 'approved';
  if (approval === 'suspended' || approval === 'rejected') {
    return {
      effectiveStatus: 'SUSPENDED',
      isOrderable: false,
      reason: `Restaurant is currently ${approval} and cannot accept orders.`,
    };
  }
  if (approval !== 'approved') {
    return {
      effectiveStatus: 'UNAPPROVED',
      isOrderable: false,
      reason: 'Restaurant registration is pending Admin approval.',
    };
  }

  const storeStatus = r.store_status ?? (r.is_open ? 'OPEN' : 'CLOSED');
  if (storeStatus === 'TEMPORARILY_UNAVAILABLE') {
    return {
      effectiveStatus: 'TEMPORARILY_UNAVAILABLE',
      isOrderable: false,
      reason: 'Restaurant is temporarily unavailable for orders.',
    };
  }
  if (!r.is_open || storeStatus === 'CLOSED') {
    return {
      effectiveStatus: 'CLOSED',
      isOrderable: false,
      reason: 'Restaurant is currently closed for new orders.',
    };
  }

  const hours = r.operating_hours;
  const hasRestrictedHours =
    Boolean(hours && hours.open && hours.close) &&
    (hours!.open !== '00:00' ||
      hours!.close !== '23:59' ||
      (Array.isArray(hours!.days) && hours!.days.length > 0 && hours!.days.length < 7));
  if (hasRestrictedHours && !isRestaurantWithinOperatingHours(hours, now)) {
    return {
      effectiveStatus: 'OUTSIDE_HOURS',
      isOrderable: false,
      reason: `Outside operating hours (${hours!.open}–${hours!.close}).`,
    };
  }

  return { effectiveStatus: 'OPEN', isOrderable: true };
}

export function mapRestaurantForApi(
  r: RestaurantRow,
  overrides?: {
    distanceKm?: number;
    deliveryTimeMins?: number;
    deliveryFeeLKR?: number;
  }
) {
  const statusInfo = getRestaurantEffectiveStatus(r);
  return {
    id: r.id,
    name: r.name,
    tagline: r.tagline,
    city: r.city,
    address: r.address,
    lat: Number(r.lat),
    lng: Number(r.lng),
    rating: Number(r.rating),
    reviewCount: Number(r.review_count),
    deliveryTimeMins:
      overrides?.deliveryTimeMins ?? Number(r.delivery_time_mins),
    deliveryFeeLKR: overrides?.deliveryFeeLKR ?? Number(r.delivery_fee_lkr),
    distanceKm: Number((overrides?.distanceKm ?? Number(r.distance_km)).toFixed(2)),
    isOpen: statusInfo.isOrderable,
    storeStatus: r.store_status ?? (r.is_open ? 'OPEN' : 'CLOSED'),
    effectiveStatus: statusInfo.effectiveStatus,
    statusReason: statusInfo.reason ?? null,
    approvalStatus: r.approval_status ?? 'approved',
    deliveryRadiusKm: Number(r.delivery_radius_km ?? 10),
    minOrderLKR: Number(r.min_order_lkr ?? 0),
    prepTimeMins: Number(r.prep_time_mins ?? r.delivery_time_mins ?? 25),
    contactPhone: r.contact_phone ?? '',
    logoUrl: resolveImageUrl(r.logo_object_path, r.logo_url),
    coverUrl: resolveImageUrl(r.cover_object_path, r.cover_url),
    operatingHours: r.operating_hours ?? {
      open: '00:00',
      close: '23:59',
      timezone: 'Asia/Colombo',
      days: [0, 1, 2, 3, 4, 5, 6],
    },
    featuredPromo: r.featured_promo,
    cuisineTags: Array.isArray(r.cuisine_tags) ? r.cuisine_tags : [],
    bannerColor: r.banner_color,
    illustrationType: r.illustration_type,
    rejectionReason: r.rejection_reason ?? null,
  };
}

export async function getDeliveryConfig(client?: PoolClient): Promise<DeliveryConfigRow> {
  const exec = client ? client.query.bind(client) : query;
  const res = await exec<DeliveryConfigRow>(
    `SELECT * FROM delivery_config WHERE id = 'default' LIMIT 1`
  );
  return (
    res.rows[0] ?? {
      id: 'default',
      base_fee_lkr: 100,
      base_km: 2.0,
      per_km_fee_lkr: 35,
      min_fee_lkr: 100,
      max_fee_lkr: 600,
      service_fee_lkr: 0,
      free_delivery_min_order_lkr: null,
      savings_pct: 10,
    }
  );
}

export interface RequestedOrderItemInput {
  foodItemId: string;
  quantity: number;
  portion: 'Regular' | 'Large';
  spiceLevel: string;
  addonIds: string[];
  specialInstructions?: string;
}

export interface ValidatedOrderLine {
  foodItemId: string;
  foodName: string;
  quantity: number;
  portion: 'Regular' | 'Large';
  spiceLevel: string;
  addons: Array<{ id: string; label: string; priceLKR: number }>;
  specialInstructions: string;
  unitTotalLKR: number;
}

export async function validateAndPriceFoodOrder(params: {
  client?: PoolClient;
  restaurantId: string;
  fulfillmentType?: 'delivery' | 'self_pickup';
  deliveryLat?: number;
  deliveryLng?: number;
  promoCode?: string;
  items: RequestedOrderItemInput[];
}): Promise<{
  restaurant: RestaurantRow;
  lineRecords: ValidatedOrderLine[];
  itemsSummary: string[];
  subtotalLKR: number;
  discountLKR: number;
  deliveryFeeLKR: number;
  serviceFeeLKR: number;
  finalPayableLKR: number;
  savingsCreditLKR: number;
  savingsEligibleAmountLKR: number;
  savingsPct: number;
  routeDistanceKm: number;
  deliveryEtaMins: number;
  routePolyline: LatLngPoint[];
}> {
  const exec = params.client ? params.client.query.bind(params.client) : query;

  const restRes = await exec<RestaurantRow>(
    'SELECT * FROM restaurants WHERE id = $1 LIMIT 1',
    [params.restaurantId]
  );
  const restaurant = restRes.rows[0];
  if (!restaurant) {
    throw new Error('Selected restaurant not found.');
  }

  const effective = getRestaurantEffectiveStatus(restaurant);
  if (!effective.isOrderable) {
    throw new Error(effective.reason ?? `${restaurant.name} is not accepting orders right now.`);
  }

  const isSelfPickup = params.fulfillmentType === 'self_pickup';
  let routeDistanceKm = isSelfPickup ? 0 : Number(restaurant.distance_km ?? 2.0);
  let routeTravelMins = isSelfPickup ? 0 : Math.max(8, Math.round((routeDistanceKm / 24) * 60));
  let routePolyline: LatLngPoint[] = [];

  if (!isSelfPickup && (params.deliveryLat !== undefined || params.deliveryLng !== undefined)) {
    if (params.deliveryLat === undefined || params.deliveryLng === undefined) {
      throw new Error('Both deliveryLat and deliveryLng are required together.');
    }
    assertValidGpsCoordinates(params.deliveryLat, params.deliveryLng, 'delivery location');

    const straightKm = calculateHaversineKm(
      Number(restaurant.lat),
      Number(restaurant.lng),
      params.deliveryLat,
      params.deliveryLng
    );
    const maxAllowedKm = Math.min(
      env.foodMaxDeliveryRadiusKm,
      Number(restaurant.delivery_radius_km ?? 10)
    );
    if (straightKm > maxAllowedKm) {
      throw new Error(
        `Delivery location is ${straightKm.toFixed(1)} km away, outside ${restaurant.name}'s ${maxAllowedKm.toFixed(1)} km delivery coverage.`
      );
    }

    const computed = await computeRoute(
      Number(restaurant.lat),
      Number(restaurant.lng),
      params.deliveryLat,
      params.deliveryLng
    );
    routeDistanceKm = computed.distanceKm;
    routeTravelMins = computed.estimatedMinutes;
    routePolyline = computed.polyline;
  }

  let subtotalLKR = 0;
  const itemsSummary: string[] = [];
  const lineRecords: ValidatedOrderLine[] = [];

  for (const item of params.items) {
    if (item.quantity <= 0 || !Number.isInteger(item.quantity)) {
      throw new Error('Item quantity must be a positive integer.');
    }

    const fRes = await exec<{
      id: string;
      name: string;
      price_lkr: number;
      promo_price_lkr: number | null;
      large_price_delta_lkr: number;
      is_available: boolean;
      is_deleted: boolean;
      min_addons: number;
      max_addons: number;
    }>(
      `SELECT id, name, price_lkr, promo_price_lkr, large_price_delta_lkr,
              is_available, is_deleted, min_addons, max_addons
       FROM food_items
       WHERE id = $1 AND restaurant_id = $2
       LIMIT 1`,
      [item.foodItemId, restaurant.id]
    );
    const food = fRes.rows[0];
    if (!food || food.is_deleted) {
      throw new Error(`Food item ${item.foodItemId} does not belong to ${restaurant.name}.`);
    }
    if (!food.is_available) {
      throw new Error(`"${food.name}" is currently unavailable at ${restaurant.name}.`);
    }

    const requestedAddonIds = Array.from(new Set(item.addonIds));
    const minAddons = Number(food.min_addons ?? 0);
    const maxAddons = Math.max(minAddons, Number(food.max_addons ?? 10));
    if (requestedAddonIds.length < minAddons || requestedAddonIds.length > maxAddons) {
      throw new Error(
        `"${food.name}" requires between ${minAddons} and ${maxAddons} add-on selections.`
      );
    }

    const addons: Array<{ id: string; label: string; priceLKR: number }> = [];
    if (requestedAddonIds.length > 0) {
      const aRes = await exec<{
        id: string;
        label: string;
        price_lkr: number;
        is_available: boolean;
      }>(
        `SELECT id, label, price_lkr, is_available
         FROM food_addons
         WHERE food_item_id = $1 AND id = ANY($2)`,
        [food.id, requestedAddonIds]
      );
      if (aRes.rows.length !== requestedAddonIds.length) {
        throw new Error(`Invalid customization add-on selected for "${food.name}".`);
      }
      for (const a of aRes.rows) {
        if (!a.is_available) {
          throw new Error(`Customization "${a.label}" is currently unavailable.`);
        }
        addons.push({
          id: a.id,
          label: a.label,
          priceLKR: Number(a.price_lkr),
        });
      }
    }

    const baseUnitPrice =
      food.promo_price_lkr !== null &&
      food.promo_price_lkr > 0 &&
      food.promo_price_lkr < Number(food.price_lkr)
        ? Number(food.promo_price_lkr)
        : Number(food.price_lkr);

    const unitTotalLKR =
      baseUnitPrice +
      (item.portion === 'Large' ? Number(food.large_price_delta_lkr) : 0) +
      addons.reduce((s, a) => s + a.priceLKR, 0);

    subtotalLKR += unitTotalLKR * item.quantity;
    itemsSummary.push(`${item.quantity}x ${food.name} (${item.portion})`);
    lineRecords.push({
      foodItemId: food.id,
      foodName: food.name,
      quantity: item.quantity,
      portion: item.portion,
      spiceLevel: item.spiceLevel,
      addons,
      specialInstructions: (item.specialInstructions ?? '').trim(),
      unitTotalLKR,
    });
  }

  const minOrderLKR = Number(restaurant.min_order_lkr ?? 0);
  if (minOrderLKR > 0 && subtotalLKR < minOrderLKR) {
    throw new Error(
      `Minimum order for ${restaurant.name} is LKR ${minOrderLKR} (current subtotal LKR ${subtotalLKR}).`
    );
  }

  let promoOffer: PromoOfferRow | null = null;
  if (params.promoCode?.trim()) {
    const pRes = await exec<PromoOfferRow>(
      `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until,
              approval_status, max_redemptions, redemption_count, radius_km, lat, lng
       FROM promotional_offers
       WHERE UPPER(promo_code) = UPPER($1)`,
      [params.promoCode.trim()]
    );
    const rawPromo = pRes.rows[0] ?? null;
    if (!rawPromo) {
      throw new Error(`Promo code "${params.promoCode.trim()}" is invalid.`);
    }
    assertPromoOfferEligible(rawPromo, {
      lat: params.deliveryLat ?? Number(restaurant.lat),
      lng: params.deliveryLng ?? Number(restaurant.lng),
    });
    promoOffer = rawPromo;
    if (subtotalLKR < promoOffer.min_spend_lkr) {
      throw new Error(
        `Promo code "${promoOffer.promo_code}" requires a minimum spend of LKR ${promoOffer.min_spend_lkr}.`
      );
    }
  }

  const discountLKR = calculatePromoDiscount(subtotalLKR, promoOffer);
  const netFoodLKR = Math.max(0, subtotalLKR - discountLKR);

  const config = await getDeliveryConfig(params.client);
  let zoneBaseFee: number | null = null;
  let zonePerKmFee: number | null = null;
  const zoneRes = await exec<{
    base_fee_lkr: number | null;
    per_km_fee_lkr: number | null;
  }>(
    `SELECT base_fee_lkr, per_km_fee_lkr
     FROM delivery_zones
     WHERE is_active = TRUE
       AND geom IS NOT NULL
       AND ST_DWithin(
         geom,
         ST_SetSRID(ST_MakePoint($2, $1), 4326)::geography,
         radius_km * 1000
       )
     ORDER BY ST_Distance(geom, ST_SetSRID(ST_MakePoint($2, $1), 4326)::geography) ASC
     LIMIT 1`,
    [Number(restaurant.lat), Number(restaurant.lng)]
  );
  if (zoneRes.rows[0]) {
    zoneBaseFee = zoneRes.rows[0].base_fee_lkr;
    zonePerKmFee = zoneRes.rows[0].per_km_fee_lkr;
  }

  const baseKm = Number(config.base_km ?? 2.0);
  const baseFee = Math.max(
    config.min_fee_lkr,
    Number(zoneBaseFee ?? config.base_fee_lkr)
  );
  const perKmFee = Number(zonePerKmFee ?? config.per_km_fee_lkr);

  let deliveryFeeLKR = isSelfPickup
    ? 0
    : params.deliveryLat !== undefined
      ? Math.round(baseFee + Math.max(0, routeDistanceKm - baseKm) * perKmFee)
      : baseFee;

  if (!isSelfPickup && params.deliveryLat !== undefined) {
    deliveryFeeLKR = Math.max(config.min_fee_lkr, deliveryFeeLKR);
  }
  if (
    !isSelfPickup &&
    config.free_delivery_min_order_lkr !== null &&
    config.free_delivery_min_order_lkr > 0 &&
    subtotalLKR >= config.free_delivery_min_order_lkr
  ) {
    deliveryFeeLKR = 0;
  }
  if (!isSelfPickup && promoOffer?.discount_label?.toUpperCase().includes('FREE DELIVERY')) {
    deliveryFeeLKR = 0;
  }

  const serviceFeeLKR = Math.max(0, Number(config.service_fee_lkr ?? 0));
  const finalPayableLKR = netFoodLKR + deliveryFeeLKR + serviceFeeLKR;
  // Savings on food delivery is calculated ONLY from the delivery fee (Delivery Fee × configured %)
  const savingsPct = Math.max(0, Math.min(100, Number(config.savings_pct ?? 10)));
  const savings = calculateSavingsAllocation(deliveryFeeLKR, savingsPct);
  const prepMins = Number(restaurant.prep_time_mins ?? restaurant.delivery_time_mins ?? 20);
  const deliveryEtaMins = isSelfPickup
    ? prepMins
    : params.deliveryLat !== undefined
      ? prepMins + routeTravelMins
      : Number(restaurant.delivery_time_mins ?? 25);

  return {
    restaurant,
    lineRecords,
    itemsSummary,
    subtotalLKR,
    discountLKR,
    deliveryFeeLKR,
    serviceFeeLKR,
    finalPayableLKR,
    savingsCreditLKR: savings.savingsCreditLKR,
    savingsEligibleAmountLKR: savings.eligibleAmountLKR,
    savingsPct,
    routeDistanceKm: Number(routeDistanceKm.toFixed(2)),
    deliveryEtaMins,
    routePolyline,
  };
}

export async function discoverRestaurants(params: {
  lat?: number;
  lng?: number;
  city?: string;
  sortBy?: 'rating' | 'distance' | 'eta';
  includeUnavailable?: boolean;
}) {
  const hasGps =
    params.lat !== undefined &&
    params.lng !== undefined &&
    !Number.isNaN(params.lat) &&
    !Number.isNaN(params.lng);

  if (hasGps) {
    assertValidGpsCoordinates(params.lat!, params.lng!, 'customer location');
  }

  const includeUnavailable = params.includeUnavailable ?? true;
  const cityFilter = params.city && params.city !== 'All' ? params.city : null;
  const values: unknown[] = [];
  let whereClauses = `WHERE r.approval_status = 'approved' AND ${sampleFilter('r')}`;
  if (!includeUnavailable) {
    whereClauses += ` AND r.is_open = TRUE AND r.store_status = 'OPEN'`;
  }
  if (cityFilter && !hasGps) {
    values.push(cityFilter);
    whereClauses += ` AND LOWER(r.city) = LOWER($${values.length})`;
  }

  let selectDist = `r.distance_km AS calc_distance_km`;
  if (hasGps) {
    values.push(params.lng!, params.lat!);
    const lngIdx = values.length - 1;
    const latIdx = values.length;
    selectDist = `ROUND((ST_Distance(
      COALESCE(r.geom, ST_SetSRID(ST_MakePoint(r.lng, r.lat), 4326)::geography),
      ST_SetSRID(ST_MakePoint($${lngIdx}, $${latIdx}), 4326)::geography
    ) / 1000.0)::numeric, 2) AS calc_distance_km`;
    whereClauses += ` AND ST_DWithin(
      COALESCE(r.geom, ST_SetSRID(ST_MakePoint(r.lng, r.lat), 4326)::geography),
      ST_SetSRID(ST_MakePoint($${lngIdx}, $${latIdx}), 4326)::geography,
      LEAST(COALESCE(r.delivery_radius_km, 10), ${env.foodMaxDeliveryRadiusKm}) * 1000
    )`;
  }

  const orderSql =
    params.sortBy === 'distance' && hasGps
      ? 'ORDER BY r.is_open DESC, calc_distance_km ASC, r.rating DESC'
      : params.sortBy === 'eta'
        ? 'ORDER BY r.is_open DESC, (COALESCE(r.prep_time_mins, r.delivery_time_mins) + (calc_distance_km * 2.5)) ASC, r.rating DESC'
        : 'ORDER BY r.is_open DESC, r.rating DESC, r.review_count DESC';

  const res = await query<RestaurantRow & { calc_distance_km: string | number }>(
    `SELECT r.*, ${selectDist}
     FROM restaurants r
     ${whereClauses}
     ${orderSql}`,
    values
  );

  const config = await getDeliveryConfig();

  const mapped = res.rows
    .map((r) => {
      const distKm = Number(r.calc_distance_km ?? r.distance_km ?? 2.0);
      const travelMins = Math.max(6, Math.round((distKm / 24) * 60));
      const prepMins = Number(r.prep_time_mins ?? r.delivery_time_mins ?? 20);
      const dynamicEta = hasGps ? prepMins + travelMins : Number(r.delivery_time_mins);
      const baseKm = Number(config.base_km ?? 2.0);
      const baseFee = Math.max(config.min_fee_lkr, Number(config.base_fee_lkr));
      const dynamicFee = hasGps
        ? Math.max(
            config.min_fee_lkr,
            Math.round(baseFee + Math.max(0, distKm - baseKm) * config.per_km_fee_lkr)
          )
        : baseFee;
      return mapRestaurantForApi(r, {
        distanceKm: distKm,
        deliveryTimeMins: dynamicEta,
        deliveryFeeLKR: dynamicFee,
      });
    })
    .filter((r) => includeUnavailable || r.isOpen);

  return mapped;
}

export interface FoodCategoryApi {
  id: string;
  name: string;
  query: string;
  illustrationType: string;
  imageUrl: string;
}

/** Active food categories for the apps, in the order set by sort_order. */
export async function listFoodCategories(): Promise<FoodCategoryApi[]> {
  const res = await query<{
    id: string;
    name: string;
    search_query: string;
    illustration_type: string;
    image_object_path: string | null;
  }>(
    `SELECT id, name, search_query, illustration_type, image_object_path
     FROM food_categories
     WHERE is_active = TRUE AND ${sampleFilter('food_categories')}
     ORDER BY sort_order ASC, name ASC`
  );
  return res.rows.map((c) => ({
    id: c.id,
    name: c.name,
    query: c.search_query || c.name,
    illustrationType: c.illustration_type,
    imageUrl: resolveImageUrl(c.image_object_path),
  }));
}

/** Named app image slots (slot -> /api/media URL) for active, non-sample media. */
export async function listAppImages(): Promise<Record<string, string>> {
  const res = await query<{ slot: string; image_object_path: string }>(
    `SELECT a.slot, a.image_object_path
     FROM app_images a
     INNER JOIN media_assets m ON m.object_path = a.image_object_path
     WHERE a.is_active = TRUE AND ${sampleFilter('m')}`
  );
  const out: Record<string, string> = {};
  for (const r of res.rows) out[r.slot] = resolveImageUrl(r.image_object_path);
  return out;
}
