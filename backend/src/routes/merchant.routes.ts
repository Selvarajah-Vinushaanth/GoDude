import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import {
  dispatchNextDriverForBooking,
  getSocketIo,
} from '../services/dispatch.service.js';
import { mapRestaurantForApi, RestaurantRow } from '../services/food.service.js';
import { MEDIA_ROUTE_PREFIX, resolveImageUrl } from '../services/media.service.js';
import {
  assertValidGpsCoordinates,
  geocodeSriLankaAddress,
  normalizeSriLankaCityLabel,
  reverseGeocodeSriLanka,
} from '../services/geo.service.js';
import { notifyUser } from '../services/notification.service.js';
import { settleCancelledOrFailedPayment } from '../services/payment_lifecycle.service.js';
import {
  recalculateManyDriversAvailability,
  syncDriverPoolSnapshot,
} from '../services/availability.service.js';

export const merchantRouter = Router();
merchantRouter.use(requireAuth, requireRole('merchant', 'admin'));

function formatMerchantError(err: unknown, fallback: string): string {
  if (err instanceof z.ZodError) {
    return err.issues
      .map((i) => `${i.path.join('.') || 'field'}: ${i.message}`)
      .join('; ');
  }
  return err instanceof Error ? err.message : fallback;
}

merchantRouter.get('/restaurant', async (req: AuthenticatedRequest, res) => {
  const owned = await query<RestaurantRow>(
    'SELECT * FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
    [req.user!.sub]
  );

  if (owned.rows[0]) {
    res.json({ restaurant: mapRestaurantForApi(owned.rows[0]) });
    return;
  }

  const availableToClaim = await query(
    'SELECT id, name, city, address FROM restaurants WHERE owner_user_id IS NULL ORDER BY name'
  );
  res.json({
    restaurant: null,
    claimableRestaurants: availableToClaim.rows,
  });
});

const operatingHoursSchema = z
  .object({
    open: z.string().regex(/^\d{2}:\d{2}$/),
    close: z.string().regex(/^\d{2}:\d{2}$/),
    timezone: z.string().optional().default('Asia/Colombo'),
    days: z.array(z.number().int().min(0).max(6)).optional(),
  })
  .optional();

/** Images must live in our bucket: only '' (none) or a backend media path is accepted. */
const bucketImageField = z
  .string()
  .max(400)
  .refine((v) => v === '' || v.startsWith(MEDIA_ROUTE_PREFIX), {
    message: 'Images must be uploaded to GO dUDe storage; external image URLs are not allowed',
  });

const registerRestaurantSchema = z.object({
  claimRestaurantId: z.string().optional(),
  name: z
    .string()
    .trim()
    .min(2, 'Restaurant name must be at least 2 characters')
    .max(120)
    .optional(),
  tagline: z.string().trim().max(200).optional().default(''),
  city: z.string().trim().max(80).optional(),
  address: z.string().trim().max(250).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
  deliveryTimeMins: z.number().int().min(10).max(90).optional(),
  deliveryFeeLKR: z.number().int().min(0).max(1500).optional(),
  deliveryRadiusKm: z.number().min(1).max(30).optional().default(10),
  minOrderLKR: z.number().int().min(0).max(20000).optional().default(0),
  prepTimeMins: z.number().int().min(5).max(90).optional().default(20),
  contactPhone: z.string().trim().max(30).optional().default(''),
  logoUrl: bucketImageField.optional().default(''),
  coverUrl: bucketImageField.optional().default(''),
  operatingHours: operatingHoursSchema,
  cuisineTags: z.array(z.string()).optional(),
});

merchantRouter.post('/restaurant', async (req: AuthenticatedRequest, res) => {
  try {
    const data = registerRestaurantSchema.parse(req.body);

    let resolvedLat = data.lat;
    let resolvedLng = data.lng;
    let resolvedCity = data.city?.trim();
    let resolvedAddress = data.address?.trim();

    if (resolvedLat !== undefined || resolvedLng !== undefined) {
      if (resolvedLat === undefined || resolvedLng === undefined) {
        throw new Error('Both lat and lng are required together.');
      }
      assertValidGpsCoordinates(resolvedLat, resolvedLng, 'restaurant GPS');
      if (!resolvedCity || !resolvedAddress) {
        const geo = await reverseGeocodeSriLanka(resolvedLat, resolvedLng).catch(
          () => null
        );
        if (geo) {
          resolvedCity = resolvedCity || geo.city;
          resolvedAddress = resolvedAddress || geo.address;
        }
      }
    }

    const restaurant = await withTransaction(async (client) => {
      await client.query(
        `UPDATE users SET role = 'merchant', updated_at = NOW() WHERE id = $1 AND role = 'customer'`,
        [req.user!.sub]
      );

      if (data.claimRestaurantId) {
        const claimed = await client.query<RestaurantRow>(
          `UPDATE restaurants
           SET owner_user_id = $2
           WHERE id = $1 AND (owner_user_id IS NULL OR owner_user_id = $2)
           RETURNING *`,
          [data.claimRestaurantId, req.user!.sub]
        );
        if (!claimed.rows[0]) {
          throw new Error('Restaurant is already managed by another partner or not found.');
        }
        return claimed.rows[0];
      }

      if (!data.name || !resolvedAddress || resolvedAddress.length < 2) {
        throw new Error('Restaurant name and address are required.');
      }
      let city = normalizeSriLankaCityLabel(resolvedCity, null, resolvedAddress);

      let restLat = resolvedLat;
      let restLng = resolvedLng;
      if (restLat === undefined || restLng === undefined) {
        const geocoded = await geocodeSriLankaAddress(resolvedAddress, resolvedCity);
        if (geocoded) {
          restLat = geocoded.lat;
          restLng = geocoded.lng;
          if (!resolvedCity) city = geocoded.city;
        } else {
          const cityCoords = await client.query<{ lat: number; lng: number; city: string }>(
            'SELECT lat, lng, city FROM locations_catalog WHERE LOWER(city) = LOWER($1) OR LOWER(name) LIKE LOWER($2) LIMIT 1',
            [city, `%${city}%`]
          );
          if (cityCoords.rows[0]) {
            restLat = Number(cityCoords.rows[0].lat);
            restLng = Number(cityCoords.rows[0].lng);
            city = cityCoords.rows[0].city;
          } else {
            restLat = 6.9147;
            restLng = 79.8501;
          }
        }
      }

      const id = `rest-${crypto.randomUUID().slice(0, 8)}`;
      const prepTime = data.prepTimeMins ?? data.deliveryTimeMins ?? 25;
      const inserted = await client.query<RestaurantRow>(
        `INSERT INTO restaurants (
          id, name, tagline, city, address, lat, lng, geom,
          delivery_time_mins, prep_time_mins, delivery_fee_lkr,
          delivery_radius_km, min_order_lkr, contact_phone,
          logo_url, cover_url, operating_hours,
          cuisine_tags, owner_user_id, approval_status, store_status, is_open
        ) VALUES (
          $1, $2, $3, $4, $5, $6, $7,
          ST_SetSRID(ST_MakePoint($7, $6), 4326)::geography,
          $8, $9, $10, $11, $12, $13, $14, $15, $16::jsonb, $17::jsonb, $18,
          'pending', 'OPEN', TRUE
        )
        RETURNING *`,
        [
          id,
          data.name.trim(),
          data.tagline?.trim() || 'Authentic Sri Lankan Kitchen on GO dUDe Eats',
          city,
          resolvedAddress,
          restLat,
          restLng,
          data.deliveryTimeMins ?? prepTime,
          prepTime,
          data.deliveryFeeLKR ?? 150,
          data.deliveryRadiusKm ?? 10,
          data.minOrderLKR ?? 0,
          data.contactPhone ?? '',
          data.logoUrl ?? '',
          data.coverUrl ?? '',
          JSON.stringify(
            data.operatingHours ?? {
              open: '00:00',
              close: '23:59',
              timezone: 'Asia/Colombo',
              days: [0, 1, 2, 3, 4, 5, 6],
            }
          ),
          JSON.stringify(data.cuisineTags ?? ['Sri Lankan']),
          req.user!.sub,
        ]
      );
      return inserted.rows[0];
    });

    getSocketIo()?.emit('catalog:updated', {
      reason: 'restaurant_registered',
      restaurantId: restaurant.id,
    });
    res.status(201).json({ restaurant: mapRestaurantForApi(restaurant) });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to register restaurant'),
    });
  }
});

const updateRestaurantSchema = z.object({
  isOpen: z.boolean().optional(),
  storeStatus: z.enum(['OPEN', 'CLOSED', 'TEMPORARILY_UNAVAILABLE']).optional(),
  deliveryTimeMins: z.number().int().min(10).max(120).optional(),
  prepTimeMins: z.number().int().min(5).max(120).optional(),
  deliveryFeeLKR: z.number().int().min(0).max(2000).optional(),
  deliveryRadiusKm: z.number().min(1).max(30).optional(),
  minOrderLKR: z.number().int().min(0).max(20000).optional(),
  contactPhone: z.string().trim().max(30).optional(),
  logoUrl: bucketImageField.optional(),
  coverUrl: bucketImageField.optional(),
  featuredPromo: z.string().max(120).nullable().optional(),
  tagline: z.string().max(200).optional(),
  address: z.string().trim().min(2).max(250).optional(),
  city: z.string().trim().min(2).max(80).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
  operatingHours: operatingHoursSchema,
});

merchantRouter.patch('/restaurant', async (req: AuthenticatedRequest, res) => {
  try {
    const data = updateRestaurantSchema.parse(req.body);
    if (data.lat !== undefined || data.lng !== undefined) {
      if (data.lat === undefined || data.lng === undefined) {
        throw new Error('Both lat and lng must be provided together.');
      }
      assertValidGpsCoordinates(data.lat, data.lng, 'restaurant location');
    }

    let nextStoreStatus: string | null = data.storeStatus ?? null;
    let nextIsOpen: boolean | null = data.isOpen ?? null;
    if (nextStoreStatus && nextIsOpen === null) {
      nextIsOpen = nextStoreStatus === 'OPEN';
    } else if (nextIsOpen !== null && !nextStoreStatus) {
      nextStoreStatus = nextIsOpen ? 'OPEN' : 'CLOSED';
    }

    let resolvedPatchLat: number | null = data.lat ?? null;
    let resolvedPatchLng: number | null = data.lng ?? null;
    let resolvedPatchCity: string | null = data.city
      ? normalizeSriLankaCityLabel(data.city, null, data.address)
      : null;

    if (
      resolvedPatchLat === null &&
      resolvedPatchLng === null &&
      (data.address !== undefined || data.city !== undefined)
    ) {
      const existing = await query<{ address: string; city: string }>(
        'SELECT address, city FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
        [req.user!.sub]
      );
      if (existing.rows[0]) {
        const targetAddress = data.address?.trim() || existing.rows[0].address;
        const targetCity = resolvedPatchCity || existing.rows[0].city;
        const geocoded = await geocodeSriLankaAddress(targetAddress, targetCity);
        if (geocoded) {
          resolvedPatchLat = geocoded.lat;
          resolvedPatchLng = geocoded.lng;
          if (!resolvedPatchCity) {
            resolvedPatchCity = geocoded.city;
          }
        }
      }
    } else if (resolvedPatchLat !== null && resolvedPatchLng !== null && !resolvedPatchCity) {
      const rev = await reverseGeocodeSriLanka(resolvedPatchLat, resolvedPatchLng).catch(
        () => null
      );
      if (rev) {
        resolvedPatchCity = rev.city;
      }
    }

    const updated = await query<RestaurantRow>(
      `UPDATE restaurants
       SET is_open = COALESCE($2, is_open),
           store_status = COALESCE($3, store_status),
           delivery_time_mins = COALESCE($4, delivery_time_mins),
           prep_time_mins = COALESCE($5, prep_time_mins),
           delivery_fee_lkr = COALESCE($6, delivery_fee_lkr),
           delivery_radius_km = COALESCE($7, delivery_radius_km),
           min_order_lkr = COALESCE($8, min_order_lkr),
           contact_phone = COALESCE($9, contact_phone),
           logo_url = COALESCE($10, logo_url),
           cover_url = COALESCE($11, cover_url),
           -- an explicitly supplied URL replaces any registered GCS image
           logo_object_path = CASE WHEN COALESCE($10::text, '') <> '' THEN NULL ELSE logo_object_path END,
           cover_object_path = CASE WHEN COALESCE($11::text, '') <> '' THEN NULL ELSE cover_object_path END,
           featured_promo = COALESCE($12, featured_promo),
           tagline = COALESCE($13, tagline),
           address = COALESCE($14, address),
           city = COALESCE($15, city),
           lat = COALESCE($16, lat),
           lng = COALESCE($17, lng),
           geom = CASE WHEN $16::double precision IS NOT NULL AND $17::double precision IS NOT NULL
                       THEN ST_SetSRID(ST_MakePoint($17::double precision, $16::double precision), 4326)::geography
                       ELSE geom END,
           operating_hours = COALESCE($18::jsonb, operating_hours),
           updated_at = NOW()
       WHERE owner_user_id = $1
       RETURNING *`,
      [
        req.user!.sub,
        nextIsOpen,
        nextStoreStatus,
        data.deliveryTimeMins ?? null,
        data.prepTimeMins ?? null,
        null, // Delivery fees are strictly admin-controlled via delivery_config
        data.deliveryRadiusKm ?? null,
        data.minOrderLKR ?? null,
        data.contactPhone ?? null,
        data.logoUrl ?? null,
        data.coverUrl ?? null,
        data.featuredPromo === undefined ? null : data.featuredPromo,
        data.tagline ?? null,
        data.address ?? null,
        resolvedPatchCity,
        resolvedPatchLat,
        resolvedPatchLng,
        data.operatingHours ? JSON.stringify(data.operatingHours) : null,
      ]
    );
    if (!updated.rows[0]) {
      res.status(404).json({ error: 'No restaurant registered for this partner account.' });
      return;
    }
    const mapped = mapRestaurantForApi(updated.rows[0]);
    const availabilityPayload = {
      reason: 'restaurant_updated',
      restaurantId: mapped.id,
      isOpen: mapped.isOpen,
      storeStatus: mapped.storeStatus,
      effectiveStatus: mapped.effectiveStatus,
      approvalStatus: mapped.approvalStatus,
      restaurant: mapped,
    };
    getSocketIo()?.emit('catalog:updated', availabilityPayload);
    getSocketIo()?.emit('restaurant:availability:updated', availabilityPayload);
    res.json({ restaurant: mapped });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update restaurant',
    });
  }
});

merchantRouter.get('/menu', async (req: AuthenticatedRequest, res) => {
  const rRes = await query<{ id: string }>(
    'SELECT id FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
    [req.user!.sub]
  );
  const rest = rRes.rows[0];
  if (!rest) {
    res.status(404).json({ error: 'No restaurant registered for this partner account.' });
    return;
  }

  const [items, addonsRes] = await Promise.all([
    query(
      'SELECT * FROM food_items WHERE restaurant_id = $1 AND is_deleted = FALSE ORDER BY is_popular DESC, name ASC',
      [rest.id]
    ),
    query(
      `SELECT fa.* FROM food_addons fa
       JOIN food_items fi ON fi.id = fa.food_item_id
       WHERE fi.restaurant_id = $1`,
      [rest.id]
    ),
  ]);

  const addonsByItem = new Map<string, Array<{ id: string; label: string; priceLKR: number; isAvailable: boolean }>>();
  for (const a of addonsRes.rows) {
    const list = addonsByItem.get(a.food_item_id as string) ?? [];
    list.push({
      id: a.id as string,
      label: a.label as string,
      priceLKR: Number(a.price_lkr),
      isAvailable: Boolean(a.is_available),
    });
    addonsByItem.set(a.food_item_id as string, list);
  }

  res.json({
    items: items.rows.map((f) => ({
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
      isAvailable: Boolean(f.is_available),
      availableAddons: addonsByItem.get(f.id as string) ?? [],
    })),
  });
});

const createMenuItemSchema = z.object({
  name: z.string().trim().min(2, 'Dish name must be at least 2 characters').max(120),
  category: z.string().trim().max(60).optional().default('Main Dishes'),
  description: z.string().trim().max(300).optional().default('Freshly prepared Sri Lankan dish'),
  priceLKR: z.number().int().min(50).max(50000),
  promoPriceLKR: z.number().int().min(50).max(50000).nullable().optional(),
  largePriceDeltaLKR: z.number().int().min(0).max(20000).optional().default(350),
  isPopular: z.boolean().optional().default(false),
  isSpicy: z.boolean().optional().default(false),
  prepTimeMins: z.number().int().min(3).max(90).optional().default(15),
  calories: z.number().int().min(50).max(4000).optional().default(750),
  illustrationType: z.string().optional().default('kottu'),
  imageUrl: bucketImageField.optional().default(''),
  minAddons: z.number().int().min(0).max(10).optional().default(0),
  maxAddons: z.number().int().min(0).max(20).optional().default(10),
});

merchantRouter.post('/menu', async (req: AuthenticatedRequest, res) => {
  try {
    const data = createMenuItemSchema.parse(req.body);
    const rRes = await query<{ id: string }>(
      'SELECT id FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
      [req.user!.sub]
    );
    const rest = rRes.rows[0];
    if (!rest) {
      res.status(404).json({ error: 'Register or claim a restaurant first.' });
      return;
    }

    const id = `food-${crypto.randomUUID().slice(0, 8)}`;
    const ins = await query(
      `INSERT INTO food_items (
        id, restaurant_id, name, category, description, price_lkr, promo_price_lkr,
        large_price_delta_lkr, is_popular, is_spicy, prep_time_mins, calories,
        illustration_type, image_url, min_addons, max_addons
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12, $13, $14, $15, $16)
      RETURNING *`,
      [
        id,
        rest.id,
        data.name.trim(),
        data.category.trim() || 'Main Dishes',
        data.description.trim() || 'Freshly prepared Sri Lankan dish',
        data.priceLKR,
        data.promoPriceLKR ?? null,
        data.largePriceDeltaLKR,
        data.isPopular,
        data.isSpicy,
        data.prepTimeMins,
        data.calories,
        data.illustrationType,
        data.imageUrl,
        data.minAddons,
        data.maxAddons,
      ]
    );

    const f = ins.rows[0];
    getSocketIo()?.emit('catalog:updated', {
      reason: 'menu_item_created',
      restaurantId: f.restaurant_id,
      itemId: f.id,
    });
    res.status(201).json({
      item: {
        id: f.id,
        restaurantId: f.restaurant_id,
        name: f.name,
        category: f.category,
        description: f.description,
        priceLKR: Number(f.price_lkr),
        promoPriceLKR: f.promo_price_lkr !== null ? Number(f.promo_price_lkr) : null,
        largePriceDeltaLKR: Number(f.large_price_delta_lkr),
        isPopular: Boolean(f.is_popular),
        isSpicy: Boolean(f.is_spicy),
        prepTimeMins: Number(f.prep_time_mins),
        calories: Number(f.calories),
        illustrationType: f.illustration_type,
        imageUrl: resolveImageUrl(f.image_object_path, f.image_url),
        minAddons: Number(f.min_addons ?? 0),
        maxAddons: Number(f.max_addons ?? 10),
        isAvailable: Boolean(f.is_available),
        availableAddons: [],
      },
    });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to create menu item'),
    });
  }
});

const updateMenuItemSchema = z.object({
  name: z.string().trim().min(2).max(120).optional(),
  category: z.string().trim().max(60).optional(),
  description: z.string().trim().max(300).optional(),
  priceLKR: z.number().int().min(50).max(50000).optional(),
  promoPriceLKR: z.number().int().min(50).max(50000).nullable().optional(),
  largePriceDeltaLKR: z.number().int().min(0).max(20000).optional(),
  isPopular: z.boolean().optional(),
  isSpicy: z.boolean().optional(),
  prepTimeMins: z.number().int().min(3).max(90).optional(),
  isAvailable: z.boolean().optional(),
  imageUrl: bucketImageField.optional(),
  minAddons: z.number().int().min(0).max(10).optional(),
  maxAddons: z.number().int().min(0).max(20).optional(),
});

merchantRouter.patch('/menu/:itemId', async (req: AuthenticatedRequest, res) => {
  try {
    const data = updateMenuItemSchema.parse(req.body);
    const upd = await query(
      `UPDATE food_items fi
       SET name = COALESCE($3, fi.name),
           category = COALESCE($4, fi.category),
           description = COALESCE($5, fi.description),
           price_lkr = COALESCE($6, fi.price_lkr),
           promo_price_lkr = CASE WHEN $7::boolean THEN $8 ELSE fi.promo_price_lkr END,
           large_price_delta_lkr = COALESCE($9, fi.large_price_delta_lkr),
           is_popular = COALESCE($10, fi.is_popular),
           is_spicy = COALESCE($11, fi.is_spicy),
           prep_time_mins = COALESCE($12, fi.prep_time_mins),
           is_available = COALESCE($13, fi.is_available),
           image_url = COALESCE($14, fi.image_url),
           image_object_path = CASE WHEN COALESCE($14::text, '') <> '' THEN NULL ELSE fi.image_object_path END,
           min_addons = COALESCE($15, fi.min_addons),
           max_addons = COALESCE($16, fi.max_addons),
           updated_at = NOW()
       FROM restaurants r
       WHERE fi.id = $1 AND fi.restaurant_id = r.id AND r.owner_user_id = $2 AND fi.is_deleted = FALSE
       RETURNING fi.*`,
      [
        String(req.params.itemId),
        req.user!.sub,
        data.name ?? null,
        data.category ?? null,
        data.description ?? null,
        data.priceLKR ?? null,
        data.promoPriceLKR !== undefined,
        data.promoPriceLKR ?? null,
        data.largePriceDeltaLKR ?? null,
        data.isPopular ?? null,
        data.isSpicy ?? null,
        data.prepTimeMins ?? null,
        data.isAvailable ?? null,
        data.imageUrl ?? null,
        data.minAddons ?? null,
        data.maxAddons ?? null,
      ]
    );
    if (!upd.rows[0]) {
      res.status(404).json({ error: 'Menu item not found for your restaurant.' });
      return;
    }
    const f = upd.rows[0];
    getSocketIo()?.emit('catalog:updated', {
      reason: 'menu_item_updated',
      restaurantId: f.restaurant_id,
      itemId: f.id,
    });
    res.json({
      item: {
        id: f.id,
        restaurantId: f.restaurant_id,
        name: f.name,
        category: f.category,
        description: f.description,
        priceLKR: Number(f.price_lkr),
        promoPriceLKR: f.promo_price_lkr !== null ? Number(f.promo_price_lkr) : null,
        largePriceDeltaLKR: Number(f.large_price_delta_lkr),
        isPopular: Boolean(f.is_popular),
        isSpicy: Boolean(f.is_spicy),
        prepTimeMins: Number(f.prep_time_mins),
        calories: Number(f.calories),
        illustrationType: f.illustration_type,
        imageUrl: resolveImageUrl(f.image_object_path, f.image_url),
        minAddons: Number(f.min_addons ?? 0),
        maxAddons: Number(f.max_addons ?? 10),
        isAvailable: Boolean(f.is_available),
      },
    });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to update menu item'),
    });
  }
});

merchantRouter.delete('/menu/:itemId', async (req: AuthenticatedRequest, res) => {
  const del = await query(
    `UPDATE food_items fi
     SET is_deleted = TRUE, is_available = FALSE, updated_at = NOW()
     FROM restaurants r
     WHERE fi.id = $1 AND fi.restaurant_id = r.id AND r.owner_user_id = $2
     RETURNING fi.id, fi.restaurant_id`,
    [String(req.params.itemId), req.user!.sub]
  );
  if (!del.rows[0]) {
    res.status(404).json({ error: 'Menu item not found for your restaurant.' });
    return;
  }
  getSocketIo()?.emit('catalog:updated', {
    reason: 'menu_item_deleted',
    restaurantId: del.rows[0].restaurant_id,
    itemId: del.rows[0].id,
  });
  res.json({ deleted: true, id: del.rows[0].id });
});

const createAddonSchema = z.object({
  label: z.string().trim().min(2).max(80),
  priceLKR: z.number().int().min(0).max(10000),
  groupName: z.string().trim().max(60).optional().default('Extras'),
  isRequired: z.boolean().optional().default(false),
});

merchantRouter.post('/menu/:itemId/addons', async (req: AuthenticatedRequest, res) => {
  try {
    const data = createAddonSchema.parse(req.body);
    const owns = await query<{ id: string }>(
      `SELECT fi.id FROM food_items fi
       JOIN restaurants r ON r.id = fi.restaurant_id
       WHERE fi.id = $1 AND r.owner_user_id = $2 AND fi.is_deleted = FALSE`,
      [String(req.params.itemId), req.user!.sub]
    );
    if (!owns.rows[0]) {
      res.status(404).json({ error: 'Menu item not found for your restaurant.' });
      return;
    }

    const addonId = `add-${crypto.randomUUID().slice(0, 8)}`;
    const ins = await query(
      `INSERT INTO food_addons (id, food_item_id, label, price_lkr, group_name, is_required, is_available)
       VALUES ($1, $2, $3, $4, $5, $6, TRUE)
       RETURNING *`,
      [addonId, owns.rows[0].id, data.label, data.priceLKR, data.groupName, data.isRequired]
    );
    getSocketIo()?.emit('catalog:updated', { reason: 'menu_addon_added' });
    const a = ins.rows[0];
    res.status(201).json({
      addon: {
        id: a.id,
        foodItemId: a.food_item_id,
        label: a.label,
        priceLKR: Number(a.price_lkr),
        groupName: a.group_name,
        isRequired: Boolean(a.is_required),
        isAvailable: Boolean(a.is_available),
      },
    });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to add customization option'),
    });
  }
});

merchantRouter.patch('/menu/:itemId/availability', async (req: AuthenticatedRequest, res) => {
  const isAvailable = Boolean((req.body as { isAvailable?: boolean })?.isAvailable);
  const upd = await query(
    `UPDATE food_items fi
     SET is_available = $3, updated_at = NOW()
     FROM restaurants r
     WHERE fi.id = $1 AND fi.restaurant_id = r.id AND r.owner_user_id = $2 AND fi.is_deleted = FALSE
     RETURNING fi.id, fi.is_available`,
    [String(req.params.itemId), req.user!.sub, isAvailable]
  );
  if (!upd.rows[0]) {
    res.status(404).json({ error: 'Menu item not found for your restaurant.' });
    return;
  }
  getSocketIo()?.emit('catalog:updated', {
    reason: 'menu_item_toggled',
    itemId: upd.rows[0].id,
    isAvailable: Boolean(upd.rows[0].is_available),
  });
  res.json({ id: upd.rows[0].id, isAvailable: Boolean(upd.rows[0].is_available) });
});

merchantRouter.get('/orders', async (req: AuthenticatedRequest, res) => {
  const rRes = await query<{ id: string }>(
    'SELECT id FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
    [req.user!.sub]
  );
  const rest = rRes.rows[0];
  if (!rest) {
    res.status(404).json({ error: 'No restaurant registered for this partner account.' });
    return;
  }

  const statusFilter = (req.query.status as string | undefined)?.trim();
  const rows = await query<{ id: string }>(
    statusFilter && statusFilter !== 'all'
      ? `SELECT id FROM bookings
         WHERE restaurant_id = $1 AND service_type = 'Food Delivery' AND status = $2
         ORDER BY created_at DESC LIMIT 60`
      : `SELECT id FROM bookings
         WHERE restaurant_id = $1 AND service_type = 'Food Delivery'
         ORDER BY created_at DESC LIMIT 60`,
    statusFilter && statusFilter !== 'all' ? [rest.id, statusFilter] : [rest.id]
  );

  const orders = (
    await Promise.all(rows.rows.map((r) => getBookingByIdForApi(r.id)))
  ).filter(Boolean);

  res.json({ orders });
});

const orderStatusSchema = z.object({
  status: z.enum([
    'Preparing',
    'Ready for Pickup',
    'Rider Assigned',
    'Delivered',
    'Cancelled',
  ]),
  estimatedPrepTimeMins: z.number().int().min(5).max(120).optional(),
  rejectionReason: z.string().max(240).optional(),
});

const ALLOWED_MERCHANT_TRANSITIONS: Record<string, Set<string>> = {
  Confirmed: new Set(['Preparing', 'Cancelled']),
  Preparing: new Set(['Ready for Pickup', 'Rider Assigned', 'Cancelled']),
  'Ready for Pickup': new Set(['Rider Assigned', 'Cancelled']),
  'Rider Assigned': new Set(['Cancelled']),
  Arrived: new Set(['Cancelled']),
};

merchantRouter.post('/orders/:bookingId/status', async (req: AuthenticatedRequest, res) => {
  try {
    const data = orderStatusSchema.parse(req.body);
    const stepMap: Record<string, number> = {
      Preparing: 2,
      'Ready for Pickup': 2,
      'Rider Assigned': 3,
      Delivered: 5,
      Cancelled: 1,
    };

    const result = await withTransaction(async (client) => {
      const existingRes = await client.query<{
        id: string;
        status: string;
        customer_id: string;
        driver_id: string | null;
        restaurant_id: string;
        estimated_prep_mins: number | null;
        total_paid_lkr: number;
        payment_method: string;
      }>(
        `SELECT b.id, b.status, b.customer_id, b.driver_id, b.restaurant_id, b.estimated_prep_mins,
                b.total_paid_lkr, b.payment_method
         FROM bookings b
         JOIN restaurants r ON r.id = b.restaurant_id
         WHERE b.id = $1 AND r.owner_user_id = $2 AND b.service_type = 'Food Delivery'
         FOR UPDATE OF b`,
        [String(req.params.bookingId), req.user!.sub]
      );
      const current = existingRes.rows[0];
      if (!current) {
        throw new Error('Order not found for your restaurant.');
      }

      if (current.status === data.status) {
        return { row: current, changed: false };
      }

      const allowedNext = ALLOWED_MERCHANT_TRANSITIONS[current.status];
      if (!allowedNext || !allowedNext.has(data.status)) {
        throw new Error(
          `Invalid order transition from "${current.status}" to "${data.status}".`
        );
      }

      // If rider is already assigned, advancing prep stage to 'Ready for Pickup' marks readiness timestamp without clearing rider
      const nextStatus =
        current.driver_id && data.status === 'Ready for Pickup'
          ? current.status
          : data.status;

      const cancelReason =
        data.rejectionReason?.trim() ||
        (current.status === 'Confirmed'
          ? 'Rejected by restaurant'
          : 'Cancelled by restaurant');

      const prepMins = data.estimatedPrepTimeMins ?? current.estimated_prep_mins ?? 20;

      await client.query(
        `UPDATE bookings
         SET status = $2,
             progress_step = GREATEST(progress_step, $3),
             estimated_prep_mins = $4,
             restaurant_accepted_at = CASE WHEN $2 = 'Preparing' AND restaurant_accepted_at IS NULL THEN NOW() ELSE restaurant_accepted_at END,
             ready_for_pickup_at = CASE WHEN $5 = 'Ready for Pickup' AND ready_for_pickup_at IS NULL THEN NOW() ELSE ready_for_pickup_at END,
             cancelled_reason = CASE WHEN $2 = 'Cancelled' THEN $6 ELSE cancelled_reason END,
             eta_mins = CASE WHEN $2 = 'Cancelled' THEN 0 ELSE $4 END,
             updated_at = NOW()
         WHERE id = $1`,
        [current.id, nextStatus, stepMap[data.status] ?? 2, prepMins, data.status, cancelReason]
      );

      let releasedDriverIds: string[] = [];
      let settlementAction: string | null = null;
      if (data.status === 'Cancelled') {
        const settlement = await settleCancelledOrFailedPayment(client, {
          bookingId: current.id,
          totalAmountLkr: current.total_paid_lkr,
          cancellationFeeLkr: 0,
          paymentMethod: current.payment_method,
          reasonNote: cancelReason,
        });
        settlementAction = settlement.action;
        const expRes = await client.query<{ driver_id: string }>(
          `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW()
           WHERE booking_id = $1 AND status = 'offered'
           RETURNING driver_id`,
          [current.id]
        );
        releasedDriverIds = Array.from(
          new Set([
            ...expRes.rows.map((r) => r.driver_id),
            ...(current.driver_id ? [current.driver_id] : []),
          ])
        );
        await recalculateManyDriversAvailability(releasedDriverIds, client);
      }

      return { row: { ...current, status: nextStatus }, changed: true, releasedDriverIds, settlementAction };
    });

    for (const dId of result.releasedDriverIds ?? []) {
      await syncDriverPoolSnapshot(dId).catch(() => { });
    }

    const row = result.row;
    const io = getSocketIo();

    // Progressive, single-rider sequential dispatch centered on RESTAURANT coordinates
    let dispatchResult: {
      dispatched: boolean;
      driverId: string | null;
      matchedRadiusKm: number;
      noDriverReason: string | null;
    } | null = null;
    if (
      result.changed &&
      (data.status === 'Preparing' || data.status === 'Ready for Pickup') &&
      !row.driver_id
    ) {
      dispatchResult = await dispatchNextDriverForBooking(row.id);
    }

    const apiBooking = (await getBookingByIdForApi(row.id))!;
    io?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
    io?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
    io?.to(`restaurant:${row.restaurant_id}`).emit('merchant:order:updated', apiBooking);

    if (result.changed) {
      if (data.status === 'Preparing') {
        void notifyUser({
          userId: row.customer_id,
          bookingId: row.id,
          roleTarget: 'customer',
          eventType: 'food_preparing',
          title: 'Restaurant Accepted Order',
          body: `Your food order ${row.id} is being prepared (~${apiBooking.estimatedPrepMins} mins).`,
        });
      } else if (data.status === 'Ready for Pickup') {
        void notifyUser({
          userId: row.customer_id,
          bookingId: row.id,
          roleTarget: 'customer',
          eventType: 'food_ready',
          title: 'Food Ready for Pickup',
          body: `Order ${row.id} is packed and ready for rider pickup.`,
        });
      } else if (data.status === 'Cancelled') {
        void notifyUser({
          userId: row.customer_id,
          bookingId: row.id,
          roleTarget: 'customer',
          eventType: 'food_rejected_merchant',
          title: 'Order Rejected / Cancelled',
          body:
            result.settlementAction === 'voided'
              ? `Order ${row.id} was cancelled by the restaurant. Your payment hold was released.`
              : `Order ${row.id} was cancelled by the restaurant.`,
        });
      }
    }

    res.json({ order: apiBooking, dispatch: dispatchResult });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to update order status'),
    });
  }
});

merchantRouter.get('/earnings', async (req: AuthenticatedRequest, res) => {
  try {
    const restRes = await query<{
      id: string;
      name: string;
      rating: number;
      commission_pct: number;
    }>(
      `SELECT id, name, rating, COALESCE(commission_pct, 15.00) AS commission_pct
       FROM restaurants
       WHERE owner_user_id = $1
       LIMIT 1`,
      [req.user!.sub]
    );
    const restaurant = restRes.rows[0];
    if (!restaurant) {
      res.status(404).json({ error: 'Restaurant profile not found. Complete restaurant registration first.' });
      return;
    }

    const colomboNow = new Date(
      new Date().toLocaleString('en-US', { timeZone: 'Asia/Colombo' })
    );
    const todayKey = new Intl.DateTimeFormat('en-CA', {
      timeZone: 'Asia/Colombo',
    }).format(new Date());
    const dayOfWeekMon0 = (colomboNow.getDay() + 6) % 7;
    const weekStartLocal = new Date(
      colomboNow.getFullYear(),
      colomboNow.getMonth(),
      colomboNow.getDate() - dayOfWeekMon0
    );
    const weekEndLocal = new Date(
      weekStartLocal.getFullYear(),
      weekStartLocal.getMonth(),
      weekStartLocal.getDate() + 6
    );
    const fmtShort = new Intl.DateTimeFormat('en-US', {
      month: 'short',
      day: 'numeric',
    });
    const weekLabel = `${fmtShort.format(weekStartLocal)} - ${fmtShort.format(weekEndLocal)}`;
    const dayLabels = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    const weekDateKeys = Array.from({ length: 7 }, (_, i) => {
      const d = new Date(
        weekStartLocal.getFullYear(),
        weekStartLocal.getMonth(),
        weekStartLocal.getDate() + i
      );
      const y = d.getFullYear();
      const m = String(d.getMonth() + 1).padStart(2, '0');
      const day = String(d.getDate()).padStart(2, '0');
      return `${y}-${m}-${day}`;
    });

    const commissionPct = Number(restaurant.commission_pct ?? 15);
    const [completedRes, allTimeRes] = await Promise.all([
      query<{
        id: string;
        title: string;
        payment_method: string;
        subtotal_lkr: number;
        total_paid_lkr: number;
        platform_commission_lkr: number;
        service_fee_lkr: number;
        completed_at: Date | null;
        updated_at: Date;
        colombo_date: string;
      }>(
        `SELECT id, title, payment_method, subtotal_lkr, total_paid_lkr,
                platform_commission_lkr, service_fee_lkr,
                completed_at, updated_at,
                TO_CHAR(COALESCE(completed_at, updated_at) AT TIME ZONE 'Asia/Colombo', 'YYYY-MM-DD') AS colombo_date
         FROM bookings
         WHERE restaurant_id = $1
           AND service_type = 'Food Delivery'
           AND status IN ('Completed', 'Delivered')
         ORDER BY COALESCE(completed_at, updated_at) DESC
         LIMIT 60`,
        [restaurant.id]
      ),
      query<{ total_orders: string }>(
        `SELECT COUNT(*)::text AS total_orders
         FROM bookings
         WHERE restaurant_id = $1
           AND service_type = 'Food Delivery'
           AND status IN ('Completed', 'Delivered')`,
        [restaurant.id]
      ),
    ]);

    const dailyMap = new Map<string, number>();
    for (const k of weekDateKeys) dailyMap.set(k, 0);

    let weeklyTotalLKR = 0;
    let weeklyGrossSalesLKR = 0;
    let weeklyCommissionLKR = 0;
    let weeklyOrdersCount = 0;
    let todayEarningsLKR = 0;
    let todayOrdersCount = 0;

    const orderBreakdown = completedRes.rows.map((b) => {
      const grossFoodLKR = Math.max(0, Number(b.subtotal_lkr ?? 0));
      const storedMerchantFee = Math.max(
        0,
        Number(b.platform_commission_lkr ?? 0) - Number(b.service_fee_lkr ?? 0)
      );
      const commissionLKR =
        storedMerchantFee > 0
          ? storedMerchantFee
          : Math.round((grossFoodLKR * commissionPct) / 100);
      const netLKR = Math.max(0, grossFoodLKR - commissionLKR);

      if (dailyMap.has(b.colombo_date)) {
        dailyMap.set(b.colombo_date, (dailyMap.get(b.colombo_date) ?? 0) + netLKR);
        weeklyTotalLKR += netLKR;
        weeklyGrossSalesLKR += grossFoodLKR;
        weeklyCommissionLKR += commissionLKR;
        weeklyOrdersCount += 1;
      }
      if (b.colombo_date === todayKey) {
        todayEarningsLKR += netLKR;
        todayOrdersCount += 1;
      }

      return {
        id: b.id,
        title: b.title,
        paymentMethod: b.payment_method,
        grossFoodLKR,
        commissionLKR,
        netEarningsLKR: netLKR,
        totalPaidLKR: Number(b.total_paid_lkr ?? 0),
        completedAt: new Date(b.completed_at ?? b.updated_at).toISOString(),
      };
    });

    res.json({
      restaurantId: restaurant.id,
      restaurantName: restaurant.name,
      commissionPct,
      weeklyEarnings: {
        weekLabel,
        totalLKR: weeklyTotalLKR,
        grossSalesLKR: weeklyGrossSalesLKR,
        commissionLKR: weeklyCommissionLKR,
        ordersCount: weeklyOrdersCount,
        todayOrdersCount,
        todayEarningsLKR,
        totalOrdersAllTime: Number(allTimeRes.rows[0]?.total_orders ?? 0),
        rating: Number(restaurant.rating ?? 5),
        dailyBars: weekDateKeys.map((dateKey, idx) => ({
          label: dayLabels[idx],
          dateKey,
          amountLKR: dailyMap.get(dateKey) ?? 0,
        })),
      },
      orderBreakdown,
    });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to load restaurant earnings'),
    });
  }
});
