import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { getSocketIo } from '../services/dispatch.service.js';
import { findNearbyDrivers } from '../services/geo.service.js';

export const merchantRouter = Router();
merchantRouter.use(requireAuth, requireRole('merchant', 'partner', 'admin'));

function formatMerchantError(err: unknown, fallback: string): string {
  if (err instanceof z.ZodError) {
    return err.issues
      .map((i) => `${i.path.join('.') || 'field'}: ${i.message}`)
      .join('; ');
  }
  return err instanceof Error ? err.message : fallback;
}

function mapRestaurantRow(r: Record<string, unknown>) {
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
    deliveryTimeMins: Number(r.delivery_time_mins),
    deliveryFeeLKR: Number(r.delivery_fee_lkr),
    distanceKm: Number(r.distance_km),
    isOpen: Boolean(r.is_open),
    featuredPromo: r.featured_promo,
    cuisineTags: r.cuisine_tags ?? [],
    bannerColor: r.banner_color,
    illustrationType: r.illustration_type,
  };
}

merchantRouter.get('/restaurant', async (req: AuthenticatedRequest, res) => {
  const owned = await query(
    'SELECT * FROM restaurants WHERE owner_user_id = $1 LIMIT 1',
    [req.user!.sub]
  );

  if (owned.rows[0]) {
    res.json({ restaurant: mapRestaurantRow(owned.rows[0]) });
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

const registerRestaurantSchema = z.object({
  claimRestaurantId: z.string().optional(),
  name: z.string().trim().min(2, 'Restaurant name must be at least 2 characters').max(120).optional(),
  tagline: z.string().trim().max(200).optional().default(''),
  city: z.string().trim().max(80).optional().default('Colombo'),
  address: z.string().trim().min(2, 'Enter restaurant address').max(250).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
  deliveryTimeMins: z.number().int().min(10).max(90).optional(),
  deliveryFeeLKR: z.number().int().min(0).max(1500).optional(),
  cuisineTags: z.array(z.string()).optional(),
});

merchantRouter.post('/restaurant', async (req: AuthenticatedRequest, res) => {
  try {
    const data = registerRestaurantSchema.parse(req.body);

    const restaurant = await withTransaction(async (client) => {
      await client.query(
        `UPDATE users SET role = 'merchant', updated_at = NOW() WHERE id = $1 AND role = 'customer'`,
        [req.user!.sub]
      );

      if (data.claimRestaurantId) {
        const claimed = await client.query(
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

      if (!data.name || !data.address) {
        throw new Error('Restaurant name and address are required.');
      }
      const resolvedCity = data.city?.trim() || 'Colombo';

      let restLat = data.lat ?? 6.9147;
      let restLng = data.lng ?? 79.8501;
      if (data.lat === undefined || data.lng === undefined) {
        const cityCoords = await client.query<{ lat: number; lng: number }>(
          'SELECT lat, lng FROM locations_catalog WHERE LOWER(city) = LOWER($1) OR LOWER(name) LIKE LOWER($2) LIMIT 1',
          [resolvedCity, `%${resolvedCity}%`]
        );
        if (cityCoords.rows[0]) {
          restLat = Number(cityCoords.rows[0].lat);
          restLng = Number(cityCoords.rows[0].lng);
        }
      }

      const id = `rest-${crypto.randomUUID().slice(0, 8)}`;
      const inserted = await client.query(
        `INSERT INTO restaurants (
          id, name, tagline, city, address, lat, lng, delivery_time_mins, delivery_fee_lkr,
          cuisine_tags, owner_user_id
        ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10::jsonb, $11)
        RETURNING *`,
        [
          id,
          data.name.trim(),
          data.tagline?.trim() || 'Authentic Sri Lankan Kitchen on GO dUDe Eats',
          resolvedCity,
          data.address.trim(),
          restLat,
          restLng,
          data.deliveryTimeMins ?? 25,
          data.deliveryFeeLKR ?? 150,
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
    res.status(201).json({ restaurant: mapRestaurantRow(restaurant) });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to register restaurant'),
    });
  }
});

const updateRestaurantSchema = z.object({
  isOpen: z.boolean().optional(),
  deliveryTimeMins: z.number().int().min(10).max(120).optional(),
  deliveryFeeLKR: z.number().int().min(0).max(2000).optional(),
  featuredPromo: z.string().max(120).nullable().optional(),
  tagline: z.string().max(200).optional(),
});

merchantRouter.patch('/restaurant', async (req: AuthenticatedRequest, res) => {
  try {
    const data = updateRestaurantSchema.parse(req.body);
    const updated = await query(
      `UPDATE restaurants
       SET is_open = COALESCE($2, is_open),
           delivery_time_mins = COALESCE($3, delivery_time_mins),
           delivery_fee_lkr = COALESCE($4, delivery_fee_lkr),
           featured_promo = COALESCE($5, featured_promo),
           tagline = COALESCE($6, tagline)
       WHERE owner_user_id = $1
       RETURNING *`,
      [
        req.user!.sub,
        data.isOpen ?? null,
        data.deliveryTimeMins ?? null,
        data.deliveryFeeLKR ?? null,
        data.featuredPromo === undefined ? null : data.featuredPromo,
        data.tagline ?? null,
      ]
    );
    if (!updated.rows[0]) {
      res.status(404).json({ error: 'No restaurant registered for this partner account.' });
      return;
    }
    const mapped = mapRestaurantRow(updated.rows[0]);
    getSocketIo()?.emit('catalog:updated', {
      reason: 'restaurant_updated',
      restaurantId: mapped.id,
      isOpen: mapped.isOpen,
    });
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

  const items = await query(
    'SELECT * FROM food_items WHERE restaurant_id = $1 ORDER BY is_popular DESC, name ASC',
    [rest.id]
  );

  res.json({
    items: items.rows.map((f) => ({
      id: f.id,
      restaurantId: f.restaurant_id,
      name: f.name,
      category: f.category,
      description: f.description,
      priceLKR: Number(f.price_lkr),
      largePriceDeltaLKR: Number(f.large_price_delta_lkr),
      isPopular: Boolean(f.is_popular),
      isSpicy: Boolean(f.is_spicy),
      prepTimeMins: Number(f.prep_time_mins),
      calories: Number(f.calories),
      illustrationType: f.illustration_type,
      isAvailable: Boolean(f.is_available),
    })),
  });
});

const createMenuItemSchema = z.object({
  name: z.string().trim().min(2, 'Dish name must be at least 2 characters').max(120),
  category: z.string().trim().max(60).optional().default('Main Dishes'),
  description: z.string().trim().max(300).optional().default('Freshly prepared Sri Lankan dish'),
  priceLKR: z.number().int().min(50).max(50000),
  largePriceDeltaLKR: z.number().int().min(0).max(20000).optional().default(350),
  isPopular: z.boolean().optional().default(false),
  isSpicy: z.boolean().optional().default(false),
  prepTimeMins: z.number().int().min(3).max(90).optional().default(15),
  calories: z.number().int().min(50).max(4000).optional().default(750),
  illustrationType: z.string().optional().default('kottu'),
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
        id, restaurant_id, name, category, description, price_lkr,
        large_price_delta_lkr, is_popular, is_spicy, prep_time_mins, calories, illustration_type
      ) VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
      RETURNING *`,
      [
        id,
        rest.id,
        data.name.trim(),
        data.category.trim() || 'Main Dishes',
        data.description.trim() || 'Freshly prepared Sri Lankan dish',
        data.priceLKR,
        data.largePriceDeltaLKR,
        data.isPopular,
        data.isSpicy,
        data.prepTimeMins,
        data.calories,
        data.illustrationType,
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
        largePriceDeltaLKR: Number(f.large_price_delta_lkr),
        isPopular: Boolean(f.is_popular),
        isSpicy: Boolean(f.is_spicy),
        prepTimeMins: Number(f.prep_time_mins),
        calories: Number(f.calories),
        illustrationType: f.illustration_type,
        isAvailable: Boolean(f.is_available),
      },
    });
  } catch (err) {
    res.status(400).json({
      error: formatMerchantError(err, 'Failed to create menu item'),
    });
  }
});

merchantRouter.patch('/menu/:itemId/availability', async (req: AuthenticatedRequest, res) => {
  const isAvailable = Boolean((req.body as { isAvailable?: boolean })?.isAvailable);
  const upd = await query(
    `UPDATE food_items fi
     SET is_available = $3
     FROM restaurants r
     WHERE fi.id = $1 AND fi.restaurant_id = r.id AND r.owner_user_id = $2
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

  const rows = await query<{ id: string }>(
    `SELECT id FROM bookings
     WHERE restaurant_id = $1 AND service_type = 'Food Delivery'
     ORDER BY created_at DESC
     LIMIT 60`,
    [rest.id]
  );

  const orders = (
    await Promise.all(rows.rows.map((r) => getBookingByIdForApi(r.id)))
  ).filter(Boolean);

  res.json({ orders });
});

const orderStatusSchema = z.object({
  status: z.enum([
    'Confirmed',
    'Preparing',
    'Ready for Pickup',
    'Rider Assigned',
    'On the Way',
    'Delivered',
    'Cancelled',
  ]),
});

merchantRouter.post('/orders/:bookingId/status', async (req: AuthenticatedRequest, res) => {
  try {
    const data = orderStatusSchema.parse(req.body);
    const stepMap: Record<string, number> = {
      Confirmed: 1,
      Preparing: 2,
      'Ready for Pickup': 2,
      'Rider Assigned': 3,
      'On the Way': 4,
      Delivered: 5,
      Cancelled: 1,
    };

    const updatedRow = await query<{
      id: string;
      customer_id: string;
      driver_id: string | null;
      pickup_lat: number | null;
      pickup_lng: number | null;
      pickup_address: string;
      destination_address: string;
      total_paid_lkr: number;
    }>(
      `UPDATE bookings b
       SET status = $3,
           progress_step = $4,
           payment_status = CASE WHEN $3 = 'Cancelled' THEN 'Refunded' ELSE b.payment_status END,
           cancelled_reason = CASE WHEN $3 = 'Cancelled' THEN 'Cancelled by restaurant' ELSE b.cancelled_reason END,
           eta_mins = CASE WHEN $3 = 'Delivered' OR $3 = 'Cancelled' THEN 0 ELSE GREATEST(b.eta_mins - 4, 4) END,
           completed_at = CASE WHEN $3 = 'Delivered' THEN NOW() ELSE b.completed_at END,
           updated_at = NOW()
       FROM restaurants r
       WHERE b.id = $1 AND b.restaurant_id = r.id AND r.owner_user_id = $2
       RETURNING b.id, b.customer_id, b.driver_id, b.pickup_lat, b.pickup_lng, b.pickup_address, b.destination_address, b.total_paid_lkr`,
      [String(req.params.bookingId), req.user!.sub, data.status, stepMap[data.status]]
    );

    const row = updatedRow.rows[0];
    if (!row) {
      res.status(404).json({ error: 'Order not found for your restaurant.' });
      return;
    }

    if (data.status === 'Cancelled') {
      await query(`UPDATE payment_transactions SET status = 'refunded' WHERE booking_id = $1`, [row.id]);
      await query(
        `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW() WHERE booking_id = $1 AND status = 'offered'`,
        [row.id]
      );
      await query(
        `DELETE FROM savings_transactions WHERE reference_id = $1 AND type = 'credit_order'`,
        [row.id]
      );
      if (row.driver_id) {
        await query('UPDATE drivers SET is_available = TRUE, updated_at = NOW() WHERE id = $1', [
          row.driver_id,
        ]);
      }
    }

    const io = getSocketIo();
    // When restaurant accepts/prepares or marks Ready/Rider Assigned, dispatch to nearby available drivers
    if (
      (data.status === 'Preparing' ||
        data.status === 'Ready for Pickup' ||
        data.status === 'Rider Assigned') &&
      !row.driver_id &&
      row.pickup_lat &&
      row.pickup_lng
    ) {
      let nearby = await findNearbyDrivers({
        lat: Number(row.pickup_lat),
        lng: Number(row.pickup_lng),
        radiusKm: 8,
        limit: 10,
      });
      if (nearby.length === 0) {
        nearby = await findNearbyDrivers({
          lat: Number(row.pickup_lat),
          lng: Number(row.pickup_lng),
          radiusKm: 20,
          limit: 10,
        });
      }
      for (const d of nearby) {
        await query(
          `INSERT INTO ride_dispatches (booking_id, driver_id, distance_to_pickup_km, status)
           VALUES ($1, $2, $3, 'offered')
           ON CONFLICT (booking_id, driver_id) DO NOTHING`,
          [row.id, d.driverId, d.distanceKm]
        );
        io?.to(`driver:${d.driverId}`).emit('driver:ride:offer', {
          bookingId: row.id,
          serviceType: 'Food Delivery',
          pickupAddress: row.pickup_address,
          destinationAddress: row.destination_address,
          estimatedFareLKR: row.total_paid_lkr,
          distanceToPickupKm: d.distanceKm,
          etaMins: d.etaMins,
        });
      }
    }

    const apiBooking = (await getBookingByIdForApi(row.id))!;
    io?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
    io?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
    res.json({ order: apiBooking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update order status',
    });
  }
});
