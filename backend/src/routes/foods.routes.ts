import crypto from 'node:crypto';
import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { generateBookingRef, getSocketIo } from '../services/dispatch.service.js';
import { computeRoute } from '../services/geo.service.js';
import {
  calculatePromoDiscount,
  calculateSavingsAllocation,
  isPromoOfferExpired,
  PromoOfferRow,
} from '../services/pricing.service.js';

export const foodsRouter = Router();

foodsRouter.get('/restaurants', async (req, res) => {
  const city = (req.query.city as string | undefined)?.trim();
  const rows = await query(
    city && city !== 'All'
      ? 'SELECT * FROM restaurants WHERE is_open = TRUE AND city = $1 ORDER BY rating DESC, review_count DESC'
      : 'SELECT * FROM restaurants WHERE is_open = TRUE ORDER BY rating DESC, review_count DESC',
    city && city !== 'All' ? [city] : []
  );
  res.json({ restaurants: rows.rows });
});

foodsRouter.get('/items', async (req, res) => {
  const restaurantId = (req.query.restaurantId as string | undefined)?.trim();
  const items = await query(
    restaurantId
      ? `SELECT fi.* FROM food_items fi
         INNER JOIN restaurants r ON r.id = fi.restaurant_id
         WHERE fi.restaurant_id = $1 AND fi.is_available = TRUE AND r.is_open = TRUE`
      : `SELECT fi.* FROM food_items fi
         INNER JOIN restaurants r ON r.id = fi.restaurant_id
         WHERE fi.is_available = TRUE AND r.is_open = TRUE`,
    restaurantId ? [restaurantId] : []
  );
  res.json({ foodItems: items.rows });
});

const orderSchema = z.object({
  restaurantId: z.string().min(2),
  deliveryAddress: z.string().min(4).max(250),
  deliveryLat: z.number().min(-90).max(90).optional(),
  deliveryLng: z.number().min(-180).max(180).optional(),
  paymentMethod: z.string().min(2).max(60),
  promoCode: z.string().max(40).optional(),
  items: z
    .array(
      z.object({
        foodItemId: z.string().min(2),
        quantity: z.number().int().min(1).max(30),
        portion: z.enum(['Regular', 'Large']),
        spiceLevel: z.string().min(2).max(40),
        addonIds: z.array(z.string()).default([]),
        specialInstructions: z.string().max(250).optional().default(''),
      })
    )
    .min(1),
});

foodsRouter.post('/orders', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = orderSchema.parse(req.body);

    const bookingId = await withTransaction(async (client) => {
      const restRes = await client.query<{
        id: string;
        name: string;
        address: string;
        lat: number;
        lng: number;
        delivery_fee_lkr: number;
        delivery_time_mins: number;
        distance_km: string;
        is_open: boolean;
      }>('SELECT * FROM restaurants WHERE id = $1', [data.restaurantId]);

      const restaurant = restRes.rows[0];
      if (!restaurant) {
        throw new Error('Selected restaurant not found.');
      }
      if (!restaurant.is_open) {
        throw new Error(`${restaurant.name} is currently closed for new orders.`);
      }

      let subtotalLKR = 0;
      const itemsSummary: string[] = [];
      const lineRecords: Array<{
        foodItemId: string;
        foodName: string;
        quantity: number;
        portion: 'Regular' | 'Large';
        spiceLevel: string;
        addons: Array<{ id: string; label: string; priceLKR: number }>;
        specialInstructions: string;
        unitTotalLKR: number;
      }> = [];

      for (const item of data.items) {
        const fRes = await client.query<{
          id: string;
          name: string;
          price_lkr: number;
          large_price_delta_lkr: number;
        }>(
          'SELECT id, name, price_lkr, large_price_delta_lkr FROM food_items WHERE id = $1 AND restaurant_id = $2',
          [item.foodItemId, restaurant.id]
        );
        const food = fRes.rows[0];
        if (!food) {
          throw new Error(`Food item ${item.foodItemId} does not belong to ${restaurant.name}.`);
        }

        const addons: Array<{ id: string; label: string; priceLKR: number }> = [];
        if (item.addonIds.length > 0) {
          const aRes = await client.query<{
            id: string;
            label: string;
            price_lkr: number;
          }>(
            'SELECT id, label, price_lkr FROM food_addons WHERE food_item_id = $1 AND id = ANY($2)',
            [food.id, item.addonIds]
          );
          for (const a of aRes.rows) {
            addons.push({
              id: a.id,
              label: a.label,
              priceLKR: Number(a.price_lkr),
            });
          }
        }

        const unitTotalLKR =
          Number(food.price_lkr) +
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
          specialInstructions: item.specialInstructions,
          unitTotalLKR,
        });
      }

      let promoOffer: PromoOfferRow | null = null;
      if (data.promoCode?.trim()) {
        const pRes = await client.query<PromoOfferRow>(
          `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until
           FROM promotional_offers
           WHERE UPPER(promo_code) = UPPER($1)`,
          [data.promoCode.trim()]
        );
        promoOffer = pRes.rows[0] ?? null;
        if (!promoOffer) {
          throw new Error(`Promo code "${data.promoCode.trim()}" is invalid.`);
        }
        if (isPromoOfferExpired(promoOffer.valid_until)) {
          throw new Error(`Promo code "${promoOffer.promo_code}" has expired.`);
        }
        if (subtotalLKR < promoOffer.min_spend_lkr) {
          throw new Error(
            `Promo code "${promoOffer.promo_code}" requires a minimum spend of LKR ${promoOffer.min_spend_lkr}.`
          );
        }
      }

      const discountLKR = calculatePromoDiscount(subtotalLKR, promoOffer);
      const netFoodLKR = Math.max(0, subtotalLKR - discountLKR);
      const deliveryFeeLKR = Number(restaurant.delivery_fee_lkr);
      const finalPayableLKR = netFoodLKR + deliveryFeeLKR;
      const savings = calculateSavingsAllocation(netFoodLKR);

      let routeDistanceKm = Number(restaurant.distance_km);
      let routePolyline: Array<{ lat: number; lng: number }> = [];
      if (data.deliveryLat !== undefined && data.deliveryLng !== undefined) {
        const computed = await computeRoute(
          Number(restaurant.lat),
          Number(restaurant.lng),
          data.deliveryLat,
          data.deliveryLng
        );
        routeDistanceKm = computed.distanceKm;
        routePolyline = computed.polyline;
      }

      const newId = generateBookingRef('ORD');

      await client.query(
        `INSERT INTO bookings (
          id, customer_id, restaurant_id, service_type, booking_mode, title, subtitle,
          status, progress_step, payment_method, payment_status,
          pickup_address, pickup_lat, pickup_lng, destination_address, dest_lat, dest_lng,
          route_polyline, subtotal_lkr, delivery_or_service_fee_lkr, discount_lkr, total_paid_lkr,
          savings_earned_lkr, eta_mins, estimated_distance_km, items_summary
        ) VALUES (
          $1, $2, $3, 'Food Delivery', 'food', $4, $5,
          'Confirmed', 1, $6, 'Paid (Verified)',
          $7, $8, $9, $10, $11, $12,
          $13::jsonb, $14, $15, $16, $17,
          $18, $19, $20, $21::jsonb
        )`,
        [
          newId,
          req.user!.sub,
          restaurant.id,
          restaurant.name,
          itemsSummary.slice(0, 2).join(', '),
          data.paymentMethod,
          restaurant.address,
          restaurant.lat,
          restaurant.lng,
          data.deliveryAddress,
          data.deliveryLat ?? null,
          data.deliveryLng ?? null,
          JSON.stringify(routePolyline),
          subtotalLKR,
          deliveryFeeLKR,
          discountLKR,
          finalPayableLKR,
          savings.savingsCreditLKR,
          restaurant.delivery_time_mins,
          routeDistanceKm,
          JSON.stringify(itemsSummary),
        ]
      );

      for (const line of lineRecords) {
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

      await client.query(
        `INSERT INTO payment_transactions (booking_id, user_id, method, amount_lkr, status, idempotency_key)
         VALUES ($1, $2, $3, $4, 'verified', $5)`,
        [newId, req.user!.sub, data.paymentMethod, finalPayableLKR, `pay-${newId}`]
      );

      if (savings.savingsCreditLKR > 0) {
        const savId = `SAV-${crypto.randomInt(100000, 999999)}`;
        await client.query(
          `INSERT INTO savings_transactions (
            id, user_id, type, title, reference_id, eligible_base_amount_lkr, amount_lkr, status
          ) VALUES ($1, $2, 'credit_order', $3, $4, $5, $6, 'Completed')`,
          [
            savId,
            req.user!.sub,
            `10% Savings · ${restaurant.name}`,
            newId,
            savings.eligibleAmountLKR,
            savings.savingsCreditLKR,
          ]
        );
      }

      return newId;
    });

    const booking = (await getBookingByIdForApi(bookingId))!;
    const io = getSocketIo();
    io?.to(`user:${req.user!.sub}`).emit('booking:status:updated', booking);
    io?.to(`restaurant:${data.restaurantId}`).emit('merchant:order:new', booking);
    res.status(201).json({ booking });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to place food order',
    });
  }
});
