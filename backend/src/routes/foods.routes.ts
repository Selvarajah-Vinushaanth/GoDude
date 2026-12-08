import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { generateBookingRef, getSocketIo } from '../services/dispatch.service.js';
import {
  discoverRestaurants,
  listFoodCategories,
  mapRestaurantForApi,
  RestaurantRow,
  validateAndPriceFoodOrder,
} from '../services/food.service.js';
import { resolveImageUrl, sampleFilter } from '../services/media.service.js';
import { notifyRestaurantOwner, notifyUser } from '../services/notification.service.js';
import {
  recordBookingAuthorization,
  resolveInitialPaymentState,
} from '../services/payment_lifecycle.service.js';

export const foodsRouter = Router();

foodsRouter.get('/categories', async (_req, res) => {
  res.json({ categories: await listFoodCategories() });
});

foodsRouter.get('/restaurants', async (req, res) => {
  try {
    const city = (req.query.city as string | undefined)?.trim();
    const latRaw = req.query.lat !== undefined ? Number(req.query.lat) : undefined;
    const lngRaw = req.query.lng !== undefined ? Number(req.query.lng) : undefined;
    const sortBy = (req.query.sortBy as string | undefined) as
      | 'rating'
      | 'distance'
      | 'eta'
      | undefined;
    const includeUnavailable = req.query.includeClosed !== 'false';

    const restaurants = await discoverRestaurants({
      lat: latRaw !== undefined && !Number.isNaN(latRaw) ? latRaw : undefined,
      lng: lngRaw !== undefined && !Number.isNaN(lngRaw) ? lngRaw : undefined,
      city,
      sortBy,
      includeUnavailable,
    });
    res.json({ restaurants });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to discover restaurants',
    });
  }
});

foodsRouter.get('/restaurants/:id/reviews', async (req, res) => {
  const restaurantId = String(req.params.id);
  const [restRes, revRes] = await Promise.all([
    query<{
      id: string;
      name: string;
      rating: string;
      review_count: number;
      delivery_time_mins: number;
    }>(
      `SELECT id, name, rating, review_count, delivery_time_mins
       FROM restaurants WHERE id = $1 LIMIT 1`,
      [restaurantId]
    ),
    query<{
      booking_id: string;
      customer_name: string;
      rating: number;
      review: string | null;
      created_at: Date;
    }>(
      `SELECT b.id AS booking_id, u.full_name AS customer_name,
              COALESCE(b.restaurant_rating, b.customer_rating) AS rating,
              COALESCE(b.restaurant_review, b.customer_review) AS review,
              b.updated_at AS created_at
       FROM bookings b
       JOIN users u ON u.id = b.customer_id
       WHERE b.restaurant_id = $1
         AND b.service_type = 'Food Delivery'
         AND COALESCE(b.restaurant_rating, b.customer_rating) IS NOT NULL
       ORDER BY b.updated_at DESC
       LIMIT 30`,
      [restaurantId]
    ),
  ]);

  if (!restRes.rows[0]) {
    res.status(404).json({ error: 'Restaurant not found' });
    return;
  }

  res.json({
    restaurantId,
    name: restRes.rows[0].name,
    averageRating: Number(restRes.rows[0].rating),
    reviewCount: Number(restRes.rows[0].review_count),
    reviews: revRes.rows.map((r) => ({
      bookingId: r.booking_id,
      customerName: r.customer_name,
      rating: Number(r.rating),
      review: r.review ?? '',
      createdAt: new Date(r.created_at).toISOString(),
    })),
  });
});

foodsRouter.get('/items', async (req, res) => {
  const restaurantId = (req.query.restaurantId as string | undefined)?.trim();
  const [itemsRes, addonsRes] = await Promise.all([
    query(
      restaurantId
        ? `SELECT fi.* FROM food_items fi
           INNER JOIN restaurants r ON r.id = fi.restaurant_id
           WHERE fi.restaurant_id = $1
             AND fi.is_available = TRUE
             AND fi.is_deleted = FALSE
             AND r.approval_status = 'approved'
             AND ${sampleFilter('fi')} AND ${sampleFilter('r')}
           ORDER BY fi.is_popular DESC, fi.name ASC`
        : `SELECT fi.* FROM food_items fi
           INNER JOIN restaurants r ON r.id = fi.restaurant_id
           WHERE fi.is_available = TRUE
             AND fi.is_deleted = FALSE
             AND r.approval_status = 'approved'
             AND ${sampleFilter('fi')} AND ${sampleFilter('r')}
           ORDER BY fi.is_popular DESC, fi.name ASC`,
      restaurantId ? [restaurantId] : []
    ),
    query('SELECT * FROM food_addons WHERE is_available = TRUE'),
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
    foodItems: itemsRes.rows.map((f) => ({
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
  });
});

const orderItemSchema = z.object({
  foodItemId: z.string().min(2),
  quantity: z.number().int().min(1).max(30),
  portion: z.enum(['Regular', 'Large']),
  spiceLevel: z.string().min(2).max(40).optional().default('Medium Spicy'),
  addonIds: z.array(z.string()).default([]),
  specialInstructions: z.string().max(250).optional().default(''),
});

const estimateFoodSchema = z.object({
  restaurantId: z.string().min(2),
  fulfillmentType: z.enum(['delivery', 'self_pickup']).optional().default('delivery'),
  deliveryLat: z.number().min(-90).max(90).optional(),
  deliveryLng: z.number().min(-180).max(180).optional(),
  promoCode: z.string().max(40).optional(),
  items: z.array(orderItemSchema).min(1),
});

foodsRouter.post('/estimate', requireAuth, async (req, res) => {
  try {
    const data = estimateFoodSchema.parse(req.body);
    const quote = await validateAndPriceFoodOrder({
      restaurantId: data.restaurantId,
      fulfillmentType: data.fulfillmentType,
      deliveryLat: data.deliveryLat,
      deliveryLng: data.deliveryLng,
      promoCode: data.promoCode,
      items: data.items,
    });

    res.json({
      restaurantId: quote.restaurant.id,
      restaurantName: quote.restaurant.name,
      subtotalLKR: quote.subtotalLKR,
      discountLKR: quote.discountLKR,
      deliveryFeeLKR: quote.deliveryFeeLKR,
      serviceFeeLKR: quote.serviceFeeLKR,
      finalPayableLKR: quote.finalPayableLKR,
      savingsCreditLKR: quote.savingsCreditLKR,
      savingsPct: quote.savingsPct,
      distanceKm: quote.routeDistanceKm,
      deliveryEtaMins: quote.deliveryEtaMins,
      routePolyline: quote.routePolyline,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to calculate order estimate',
    });
  }
});

const orderSchema = z.object({
  restaurantId: z.string().min(2),
  fulfillmentType: z.enum(['delivery', 'self_pickup']).optional().default('delivery'),
  deliveryAddress: z.string().min(4).max(250),
  deliveryLat: z.number().min(-90).max(90).optional(),
  deliveryLng: z.number().min(-180).max(180).optional(),
  deliveryOption: z.string().max(60).optional(),
  driverInstructions: z.string().max(240).optional(),
  alternativeContact: z.string().max(40).optional(),
  treatForFriendName: z.string().max(80).optional(),
  treatForFriendPhone: z.string().max(40).optional(),
  paymentMethod: z.string().min(2).max(60),
  promoCode: z.string().max(40).optional(),
  idempotencyKey: z.string().min(8).max(120).optional(),
  deferPaymentConfirmation: z.boolean().optional().default(false),
  items: z.array(orderItemSchema).min(1),
});

foodsRouter.post('/orders', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = orderSchema.parse(req.body);
    const headerIdem = req.header('idempotency-key')?.trim();
    const idempotencyKey = data.idempotencyKey?.trim() || (headerIdem || null);

    if (idempotencyKey) {
      const existingRes = await query<{ id: string }>(
        `SELECT id FROM bookings
         WHERE customer_id = $1 AND idempotency_key = $2
         LIMIT 1`,
        [req.user!.sub, idempotencyKey]
      );
      if (existingRes.rows[0]) {
        const existingBooking = (await getBookingByIdForApi(existingRes.rows[0].id))!;
        res.status(200).json({ booking: existingBooking, deduplicated: true });
        return;
      }
    }

    const created = await withTransaction(async (client) => {
      const quote = await validateAndPriceFoodOrder({
        client,
        restaurantId: data.restaurantId,
        fulfillmentType: data.fulfillmentType,
        deliveryLat: data.deliveryLat,
        deliveryLng: data.deliveryLng,
        promoCode: data.promoCode,
        items: data.items,
      });

      const orderNoteParts: string[] = [];
      if (data.fulfillmentType === 'self_pickup') orderNoteParts.push('Self Pickup');
      if (data.deliveryOption?.trim()) orderNoteParts.push(`Drop-off: ${data.deliveryOption.trim()}`);
      if (data.alternativeContact?.trim()) orderNoteParts.push(`Alt contact: ${data.alternativeContact.trim()}`);
      if (data.treatForFriendName?.trim()) {
        const fp = data.treatForFriendPhone?.trim();
        orderNoteParts.push(
          fp ? `Treat for: ${data.treatForFriendName.trim()} (${fp})` : `Treat for: ${data.treatForFriendName.trim()}`
        );
      }
      if (data.driverInstructions?.trim()) orderNoteParts.push(`Note: ${data.driverInstructions.trim()}`);
      const composedOrderNote = orderNoteParts.length > 0 ? orderNoteParts.join(' | ').slice(0, 300) : null;

      const initialPayment = resolveInitialPaymentState({
        paymentMethod: data.paymentMethod,
        bookingMode: 'food',
        deferPaymentConfirmation: data.deferPaymentConfirmation,
        isDelivery: true,
      });
      const initialPaymentStatus = initialPayment.bookingPaymentStatus;

      const newId = generateBookingRef('ORD');
      const restaurant = quote.restaurant;
      const restCommissionPct = Math.max(
        0,
        Math.min(50, Number((restaurant as { commission_pct?: string | number }).commission_pct ?? 15))
      );
      const platformCommissionLKR =
        Math.round((quote.subtotalLKR * restCommissionPct) / 100) + quote.serviceFeeLKR;
      const riderEarningsLKR = Math.max(0, quote.deliveryFeeLKR);

      try {
        await client.query(
          `INSERT INTO bookings (
            id, customer_id, restaurant_id, service_type, booking_mode, title, subtitle,
            status, progress_step, payment_method, payment_status,
            pickup_address, pickup_lat, pickup_lng, destination_address, dest_lat, dest_lng,
            route_polyline, subtotal_lkr, delivery_or_service_fee_lkr, service_fee_lkr,
            discount_lkr, total_paid_lkr, savings_earned_lkr,
            rider_earnings_lkr, platform_commission_lkr,
            eta_mins, estimated_prep_mins, estimated_distance_km, items_summary, parcel_note, idempotency_key
          ) VALUES (
            $1, $2, $3, 'Food Delivery', 'food', $4, $5,
            'Confirmed', 1, $6, $7,
            $8, $9, $10, $11, $12, $13,
            $14::jsonb, $15, $16, $17,
            $18, $19, $20,
            $21, $22,
            $23, $24, $25, $26::jsonb, $27, $28
          )`,
          [
            newId,
            req.user!.sub,
            restaurant.id,
            restaurant.name,
            quote.itemsSummary.slice(0, 2).join(', '),
            data.paymentMethod,
            initialPaymentStatus,
            restaurant.address,
            restaurant.lat,
            restaurant.lng,
            data.fulfillmentType === 'self_pickup' ? `Self Pickup — ${restaurant.address}` : data.deliveryAddress,
            data.deliveryLat ?? null,
            data.deliveryLng ?? null,
            JSON.stringify(quote.routePolyline),
            quote.subtotalLKR,
            quote.deliveryFeeLKR,
            quote.serviceFeeLKR,
            quote.discountLKR,
            quote.finalPayableLKR,
            quote.savingsCreditLKR,
            riderEarningsLKR,
            platformCommissionLKR,
            quote.deliveryEtaMins,
            Number(restaurant.prep_time_mins ?? restaurant.delivery_time_mins ?? 20),
            quote.routeDistanceKm,
            JSON.stringify(quote.itemsSummary),
            composedOrderNote,
            idempotencyKey,
          ]
        );
      } catch (insertErr: unknown) {
        if (
          idempotencyKey &&
          typeof insertErr === 'object' &&
          insertErr !== null &&
          (insertErr as { code?: string }).code === '23505'
        ) {
          const dupRes = await client.query<{ id: string }>(
            `SELECT id FROM bookings WHERE customer_id = $1 AND idempotency_key = $2 LIMIT 1`,
            [req.user!.sub, idempotencyKey]
          );
          if (dupRes.rows[0]) {
            return { id: dupRes.rows[0].id, deduplicated: true, restaurantName: restaurant.name };
          }
        }
        throw insertErr;
      }

      if (data.promoCode?.trim() && quote.discountLKR > 0) {
        const claimed = await client.query<{ id: string }>(
          `UPDATE promotional_offers
           SET redemption_count = COALESCE(redemption_count, 0) + 1
           WHERE UPPER(promo_code) = UPPER($1)
             AND COALESCE(approval_status, 'approved') = 'approved'
             AND (max_redemptions IS NULL OR COALESCE(redemption_count, 0) < max_redemptions)
           RETURNING id`,
          [data.promoCode.trim()]
        );
        if (!claimed.rows[0]) {
          throw new Error('This promotional offer has reached its maximum customer limit.');
        }
      }

      for (const line of quote.lineRecords) {
        await client.query(
          `INSERT INTO booking_food_items (
            booking_id, food_item_id, food_name, quantity, portion, spice_level,
            selected_addons, special_instructions, unit_total_lkr
          ) VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb, $8, $9)`,
          [
            newId,
            line.foodItemId,
            line.foodName,
            line.quantity,
            line.portion,
            line.spiceLevel,
            JSON.stringify(line.addons),
            line.specialInstructions,
            line.unitTotalLKR,
          ]
        );
      }

      await recordBookingAuthorization(client, {
        bookingId: newId,
        userId: req.user!.sub,
        paymentMethod: data.paymentMethod,
        amountLkr: quote.finalPayableLKR,
        bookingMode: 'food',
        deferPaymentConfirmation: data.deferPaymentConfirmation,
        isDelivery: true,
      });

      return { id: newId, deduplicated: false, restaurantName: restaurant.name };
    });

    const booking = (await getBookingByIdForApi(created.id))!;
    if (!created.deduplicated) {
      const io = getSocketIo();
      io?.to(`user:${req.user!.sub}`).emit('booking:status:updated', booking);
      io?.to(`restaurant:${data.restaurantId}`).emit('merchant:order:new', booking);
      void notifyUser({
        userId: req.user!.sub,
        bookingId: booking.id,
        roleTarget: 'customer',
        eventType: 'order_placed',
        title: 'Order Placed',
        body: `Your order ${booking.id} was sent to ${created.restaurantName}.`,
      });
      void notifyRestaurantOwner({
        restaurantId: data.restaurantId,
        bookingId: booking.id,
        eventType: 'merchant_new_order',
        title: 'New Food Order Received',
        body: `Order ${booking.id} · ${booking.subtitle} (LKR ${booking.totalPaidLKR})`,
      });
    }
    res.status(created.deduplicated ? 200 : 201).json({
      booking,
      deduplicated: created.deduplicated,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to place food order',
    });
  }
});

// ============================================================================
// Favourite Restaurants (DB-persisted per customer, unique per user+restaurant)
// ============================================================================

async function getFavoriteRestaurantIdsForUser(userId: string): Promise<string[]> {
  const res = await query<{ restaurant_id: string }>(
    `SELECT f.restaurant_id
     FROM favorite_restaurants f
     INNER JOIN restaurants r ON r.id = f.restaurant_id
     WHERE f.user_id = $1 AND r.approval_status = 'approved'
     ORDER BY f.created_at DESC`,
    [userId]
  );
  return res.rows.map((r) => r.restaurant_id);
}

foodsRouter.get('/favorites', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const rowsRes = await query<RestaurantRow>(
      `SELECT r.*
       FROM favorite_restaurants f
       INNER JOIN restaurants r ON r.id = f.restaurant_id
       WHERE f.user_id = $1 AND r.approval_status = 'approved' AND ${sampleFilter('r')}
       ORDER BY f.created_at DESC`,
      [req.user!.sub]
    );
    const restaurants = rowsRes.rows.map((r) => mapRestaurantForApi(r));
    res.json({
      favoriteRestaurantIds: restaurants.map((r) => r.id),
      restaurants,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to load favorite restaurants',
    });
  }
});

foodsRouter.post(
  '/favorites/:restaurantId',
  requireAuth,
  async (req: AuthenticatedRequest, res) => {
    try {
      const restaurantId = String(req.params.restaurantId).trim();
      const rRes = await query<{ id: string }>(
        `SELECT id FROM restaurants WHERE id = $1 AND approval_status = 'approved' AND ${sampleFilter('restaurants')} LIMIT 1`,
        [restaurantId]
      );
      if (!rRes.rows[0]) {
        res.status(404).json({ error: 'Restaurant not found' });
        return;
      }

      await query(
        `INSERT INTO favorite_restaurants (user_id, restaurant_id)
         VALUES ($1, $2)
         ON CONFLICT (user_id, restaurant_id) DO NOTHING`,
        [req.user!.sub, restaurantId]
      );

      const favoriteRestaurantIds = await getFavoriteRestaurantIdsForUser(req.user!.sub);
      res.status(200).json({
        ok: true,
        restaurantId,
        isFavorite: true,
        favoriteRestaurantIds,
      });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to add favorite restaurant',
      });
    }
  }
);

foodsRouter.delete(
  '/favorites/:restaurantId',
  requireAuth,
  async (req: AuthenticatedRequest, res) => {
    try {
      const restaurantId = String(req.params.restaurantId).trim();
      await query(
        `DELETE FROM favorite_restaurants WHERE user_id = $1 AND restaurant_id = $2`,
        [req.user!.sub, restaurantId]
      );

      const favoriteRestaurantIds = await getFavoriteRestaurantIdsForUser(req.user!.sub);
      res.status(200).json({
        ok: true,
        restaurantId,
        isFavorite: false,
        favoriteRestaurantIds,
      });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to remove favorite restaurant',
      });
    }
  }
);

const reorderPreviewSchema = z.object({
  deliveryLat: z.number().min(-90).max(90).optional(),
  deliveryLng: z.number().min(-180).max(180).optional(),
  deliveryAddress: z.string().max(250).optional(),
});

foodsRouter.post(
  '/reorder-preview/:bookingId',
  requireAuth,
  async (req: AuthenticatedRequest, res) => {
    try {
      const bookingId = String(req.params.bookingId).trim();
      const body = reorderPreviewSchema.parse(req.body ?? {});

      const booking = await getBookingByIdForApi(bookingId);
      if (!booking || booking.customerId !== req.user!.sub) {
        res.status(404).json({ error: 'Previous food order not found.' });
        return;
      }
      if (booking.serviceType !== 'Food Delivery' || !booking.restaurantId) {
        res.status(400).json({ error: 'This booking is not a reorderable food order.' });
        return;
      }

      const restRes = await query<RestaurantRow>(
        'SELECT * FROM restaurants WHERE id = $1 LIMIT 1',
        [booking.restaurantId]
      );
      const restRow = restRes.rows[0];
      if (!restRow) {
        res.status(404).json({ error: 'Restaurant for this order is no longer registered.' });
        return;
      }
      const mappedRestaurant = mapRestaurantForApi(restRow);

      const warnings: string[] = [];
      if (mappedRestaurant.approvalStatus !== 'approved') {
        warnings.push(`${mappedRestaurant.name} is currently suspended/unapproved.`);
      } else if (!mappedRestaurant.isOpen) {
        warnings.push(`${mappedRestaurant.name} is currently closed and cannot accept new orders right now.`);
      }

      const validItems: Array<{
        foodItemId: string;
        foodName: string;
        quantity: number;
        portion: 'Regular' | 'Large';
        spiceLevel: string;
        addonIds: string[];
        addons: Array<{ id: string; label: string; priceLKR: number }>;
        specialInstructions: string;
        currentUnitPriceLKR: number;
      }> = [];
      const unavailableItems: Array<{ foodItemId: string; foodName: string; reason: string }> = [];

      for (const line of booking.foodLineItems) {
        const fRes = await query<{
          id: string;
          name: string;
          price_lkr: number;
          promo_price_lkr: number | null;
          large_price_delta_lkr: number;
          is_available: boolean;
          is_deleted: boolean;
        }>(
          `SELECT id, name, price_lkr, promo_price_lkr, large_price_delta_lkr, is_available, is_deleted
           FROM food_items WHERE id = $1 AND restaurant_id = $2 LIMIT 1`,
          [line.foodItemId, booking.restaurantId]
        );
        const f = fRes.rows[0];
        if (!f || f.is_deleted || !f.is_available) {
          unavailableItems.push({
            foodItemId: line.foodItemId,
            foodName: line.foodName,
            reason: !f || f.is_deleted ? 'Removed from menu' : 'Currently unavailable',
          });
          continue;
        }

        const requestedAddonIds = line.selectedAddons.map((a) => a.id);
        const validAddons: Array<{ id: string; label: string; priceLKR: number }> = [];
        if (requestedAddonIds.length > 0) {
          const aRes = await query<{ id: string; label: string; price_lkr: number; is_available: boolean }>(
            `SELECT id, label, price_lkr, is_available FROM food_addons WHERE food_item_id = $1 AND id = ANY($2)`,
            [f.id, requestedAddonIds]
          );
          for (const a of aRes.rows) {
            if (a.is_available) {
              validAddons.push({ id: a.id, label: a.label, priceLKR: Number(a.price_lkr) });
            }
          }
          if (validAddons.length < requestedAddonIds.length) {
            warnings.push(`Some add-ons on "${f.name}" are no longer available and were omitted.`);
          }
        }

        const baseUnitPrice =
          f.promo_price_lkr !== null && f.promo_price_lkr > 0 && f.promo_price_lkr < Number(f.price_lkr)
            ? Number(f.promo_price_lkr)
            : Number(f.price_lkr);
        const portion = line.portion === 'Large' ? 'Large' : 'Regular';
        const currentUnitTotal =
          baseUnitPrice +
          (portion === 'Large' ? Number(f.large_price_delta_lkr) : 0) +
          validAddons.reduce((s, a) => s + a.priceLKR, 0);

        validItems.push({
          foodItemId: f.id,
          foodName: f.name,
          quantity: line.quantity,
          portion,
          spiceLevel: line.spiceLevel || 'Medium Spicy',
          addonIds: validAddons.map((a) => a.id),
          addons: validAddons,
          specialInstructions: line.specialInstructions || '',
          currentUnitPriceLKR: currentUnitTotal,
        });
      }

      if (unavailableItems.length > 0) {
        warnings.push(
          `${unavailableItems.map((u) => u.foodName).join(', ')} unavailable.`
        );
      }

      let estimate: {
        subtotalLKR: number;
        deliveryFeeLKR: number;
        serviceFeeLKR: number;
        discountLKR: number;
        finalPayableLKR: number;
        savingsCreditLKR: number;
        savingsPct: number;
        distanceKm: number;
        deliveryEtaMins: number;
      } | null = null;

      const resolvedLat = body.deliveryLat ?? booking.destLat ?? undefined;
      const resolvedLng = body.deliveryLng ?? booking.destLng ?? undefined;

      if (mappedRestaurant.isOpen && validItems.length > 0) {
        try {
          const quote = await validateAndPriceFoodOrder({
            restaurantId: mappedRestaurant.id,
            deliveryLat: resolvedLat,
            deliveryLng: resolvedLng,
            items: validItems.map((v) => ({
              foodItemId: v.foodItemId,
              quantity: v.quantity,
              portion: v.portion,
              spiceLevel: v.spiceLevel,
              addonIds: v.addonIds,
              specialInstructions: v.specialInstructions,
            })),
          });
          estimate = {
            subtotalLKR: quote.subtotalLKR,
            deliveryFeeLKR: quote.deliveryFeeLKR,
            serviceFeeLKR: quote.serviceFeeLKR,
            discountLKR: quote.discountLKR,
            finalPayableLKR: quote.finalPayableLKR,
            savingsCreditLKR: quote.savingsCreditLKR,
            savingsPct: quote.savingsPct,
            distanceKm: quote.routeDistanceKm,
            deliveryEtaMins: quote.deliveryEtaMins,
          };
        } catch (err) {
          warnings.push(err instanceof Error ? err.message : 'Unable to estimate live delivery');
        }
      }

      res.json({
        ok: true,
        bookingId: booking.id,
        canPlaceOrder: mappedRestaurant.isOpen && validItems.length > 0 && estimate !== null,
        restaurant: mappedRestaurant,
        deliveryAddress: body.deliveryAddress?.trim() || booking.destinationAddress,
        deliveryLat: resolvedLat ?? null,
        deliveryLng: resolvedLng ?? null,
        paymentMethod: booking.paymentMethod,
        items: validItems,
        unavailableItems,
        warnings,
        estimate,
      });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to prepare food reorder preview',
      });
    }
  }
);
