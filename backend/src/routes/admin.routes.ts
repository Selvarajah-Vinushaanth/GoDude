import { Router } from 'express';
import { z } from 'zod';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { cancelBooking, getSocketIo } from '../services/dispatch.service.js';

export const adminRouter = Router();
adminRouter.use(requireAuth, requireRole('admin', 'partner'));

adminRouter.get('/overview', async (_req: AuthenticatedRequest, res) => {
  try {
    const [
      usersAgg,
      driversAgg,
      restaurantsAgg,
      bookingsAgg,
      revenueAgg,
      savingsAgg,
      recentUsers,
      driversList,
      restaurantsList,
      recentBookings,
      offersList,
      vehiclesList,
    ] = await Promise.all([
      query<{ role: string; count: string }>(
        `SELECT role, COUNT(*)::text AS count FROM users GROUP BY role`
      ),
      query<{
        total: string;
        online: string;
        available: string;
        reserved: string;
        on_trip: string;
      }>(
        `SELECT
           COUNT(*)::text AS total,
           COUNT(*) FILTER (WHERE is_online = TRUE)::text AS online,
           COUNT(*) FILTER (WHERE is_online = TRUE AND is_available = TRUE AND driver_state = 'AVAILABLE')::text AS available,
           COUNT(*) FILTER (WHERE driver_state = 'RESERVED')::text AS reserved,
           COUNT(*) FILTER (WHERE driver_state = 'ON_TRIP')::text AS on_trip
         FROM drivers`
      ),
      query<{ total: string; open_count: string }>(
        `SELECT
           COUNT(*)::text AS total,
           COUNT(*) FILTER (WHERE is_open = TRUE)::text AS open_count
         FROM restaurants`
      ),
      query<{ service_type: string; status: string; count: string }>(
        `SELECT service_type, status, COUNT(*)::text AS count
         FROM bookings
         GROUP BY service_type, status`
      ),
      query<{ verified_lkr: string; refunded_lkr: string; cancelled_count: string }>(
        `SELECT
           COALESCE(SUM(total_paid_lkr) FILTER (WHERE status IN ('Completed', 'Delivered')), 0)::text AS verified_lkr,
           COALESCE(SUM(total_paid_lkr) FILTER (WHERE status = 'Cancelled'), 0)::text AS refunded_lkr,
           COUNT(*) FILTER (WHERE status = 'Cancelled')::text AS cancelled_count
         FROM bookings`
      ),
      query<{ total_credited_lkr: string; total_withdrawn_lkr: string; total_donated_lkr: string }>(
        `SELECT
           COALESCE(SUM(amount_lkr) FILTER (WHERE type IN ('credit_ride', 'credit_order')), 0)::text AS total_credited_lkr,
           COALESCE(SUM(amount_lkr) FILTER (WHERE type = 'bank_withdrawal'), 0)::text AS total_withdrawn_lkr,
           COALESCE(SUM(amount_lkr) FILTER (WHERE type = 'charity_donation'), 0)::text AS total_donated_lkr
         FROM savings_transactions`
      ),
      query(
        `SELECT id, account_id, full_name, phone, email, role, rating, created_at
         FROM users
         ORDER BY created_at DESC
         LIMIT 30`
      ),
      query(
        `SELECT d.id, d.user_id, u.full_name, u.phone, d.vehicle_type, d.vehicle_name,
                d.plate_number, d.is_online, d.is_available, d.driver_state,
                d.vehicle_approved, d.operating_city, d.rating, d.total_trips,
                d.current_lat, d.current_lng, d.last_location_at
         FROM drivers d
         JOIN users u ON u.id = d.user_id
         ORDER BY d.updated_at DESC
         LIMIT 30`
      ),
      query(
        `SELECT id, name, city, address, rating, review_count, delivery_time_mins,
                delivery_fee_lkr, is_open, owner_user_id
         FROM restaurants
         ORDER BY created_at DESC
         LIMIT 30`
      ),
      query(
        `SELECT id, customer_id, driver_id, restaurant_id, service_type, booking_mode,
                title, status, payment_method, payment_status, pickup_address,
                destination_address, total_paid_lkr, savings_earned_lkr,
                search_radius_km, no_driver_reason,
                cancelled_reason, created_at
         FROM bookings
         ORDER BY created_at DESC
         LIMIT 40`
      ),
      query(
        `SELECT id, title, business_name, category, city, discount_label,
                promo_code, min_spend_lkr, max_discount_lkr, valid_until, is_sponsored
         FROM promotional_offers
         ORDER BY created_at DESC`
      ),
      query(
        `SELECT id, name, base_fare_lkr, per_km_rate_lkr, per_min_wait_lkr,
                parcel_handling_fee_lkr, eta_mins, surge_multiplier
         FROM vehicle_types
         ORDER BY base_fare_lkr ASC`
      ),
    ]);

    const roleCounts: Record<string, number> = {};
    for (const r of usersAgg.rows) {
      roleCounts[r.role] = Number(r.count);
    }

    res.json({
      metrics: {
        usersByRole: roleCounts,
        drivers: {
          total: Number(driversAgg.rows[0]?.total ?? 0),
          online: Number(driversAgg.rows[0]?.online ?? 0),
          available: Number(driversAgg.rows[0]?.available ?? 0),
        },
        restaurants: {
          total: Number(restaurantsAgg.rows[0]?.total ?? 0),
          open: Number(restaurantsAgg.rows[0]?.open_count ?? 0),
        },
        bookingsBreakdown: bookingsAgg.rows.map((b) => ({
          serviceType: b.service_type,
          status: b.status,
          count: Number(b.count),
        })),
        revenue: {
          completedRevenueLKR: Number(revenueAgg.rows[0]?.verified_lkr ?? 0),
          refundedVolumeLKR: Number(revenueAgg.rows[0]?.refunded_lkr ?? 0),
          cancelledCount: Number(revenueAgg.rows[0]?.cancelled_count ?? 0),
        },
        savings: {
          totalCreditedLKR: Number(savingsAgg.rows[0]?.total_credited_lkr ?? 0),
          totalWithdrawnLKR: Number(savingsAgg.rows[0]?.total_withdrawn_lkr ?? 0),
          totalDonatedLKR: Number(savingsAgg.rows[0]?.total_donated_lkr ?? 0),
        },
      },
      users: recentUsers.rows,
      drivers: driversList.rows,
      restaurants: restaurantsList.rows,
      bookings: recentBookings.rows,
      offers: offersList.rows,
      vehicles: vehiclesList.rows,
    });
  } catch (err) {
    res.status(500).json({
      error: err instanceof Error ? err.message : 'Failed to load admin overview',
    });
  }
});

const updateVehiclePricingSchema = z.object({
  baseFareLKR: z.number().int().min(50).max(5000).optional(),
  perKmRateLKR: z.number().int().min(20).max(2000).optional(),
  perMinWaitLKR: z.number().int().min(0).max(500).optional(),
  parcelHandlingFeeLKR: z.number().int().min(0).max(3000).optional(),
  surgeMultiplier: z.number().min(1).max(3).optional(),
});

adminRouter.patch('/vehicles/:id', async (req: AuthenticatedRequest, res) => {
  try {
    const data = updateVehiclePricingSchema.parse(req.body);
    const upd = await query(
      `UPDATE vehicle_types
       SET base_fare_lkr = COALESCE($2, base_fare_lkr),
           per_km_rate_lkr = COALESCE($3, per_km_rate_lkr),
           per_min_wait_lkr = COALESCE($4, per_min_wait_lkr),
           parcel_handling_fee_lkr = COALESCE($5, parcel_handling_fee_lkr),
           surge_multiplier = COALESCE($6, surge_multiplier)
       WHERE id = $1
       RETURNING *`,
      [
        String(req.params.id),
        data.baseFareLKR ?? null,
        data.perKmRateLKR ?? null,
        data.perMinWaitLKR ?? null,
        data.parcelHandlingFeeLKR ?? null,
        data.surgeMultiplier ?? null,
      ]
    );
    if (!upd.rows[0]) {
      res.status(404).json({ error: 'Vehicle tier not found.' });
      return;
    }
    getSocketIo()?.emit('catalog:updated', { reason: 'vehicle_pricing_updated' });
    res.json({ vehicle: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update vehicle pricing',
    });
  }
});

adminRouter.patch('/restaurants/:id/toggle', async (req: AuthenticatedRequest, res) => {
  const isOpen = Boolean((req.body as { isOpen?: boolean })?.isOpen);
  const upd = await query(
    `UPDATE restaurants SET is_open = $2 WHERE id = $1 RETURNING id, name, is_open`,
    [String(req.params.id), isOpen]
  );
  if (!upd.rows[0]) {
    res.status(404).json({ error: 'Restaurant not found.' });
    return;
  }
  getSocketIo()?.emit('catalog:updated', {
    reason: 'admin_restaurant_toggled',
    restaurantId: upd.rows[0].id,
    isOpen: Boolean(upd.rows[0].is_open),
  });
  res.json({ restaurant: upd.rows[0] });
});

adminRouter.patch('/drivers/:id/toggle', async (req: AuthenticatedRequest, res) => {
  const body = req.body as { isOnline?: boolean; isAvailable?: boolean };
  const upd = await query(
    `UPDATE drivers
     SET is_online = COALESCE($2, is_online),
         is_available = COALESCE($3, is_available),
         updated_at = NOW()
     WHERE id = $1
     RETURNING id, vehicle_name, plate_number, is_online, is_available`,
    [String(req.params.id), body.isOnline ?? null, body.isAvailable ?? null]
  );
  if (!upd.rows[0]) {
    res.status(404).json({ error: 'Driver not found.' });
    return;
  }
  res.json({ driver: upd.rows[0] });
});

adminRouter.post('/bookings/:id/cancel', async (req: AuthenticatedRequest, res) => {
  try {
    const bRes = await query<{ customer_id: string }>(
      'SELECT customer_id FROM bookings WHERE id = $1 LIMIT 1',
      [String(req.params.id)]
    );
    const b = bRes.rows[0];
    if (!b) {
      res.status(404).json({ error: 'Booking not found.' });
      return;
    }
    const reason = (req.body as { reason?: string })?.reason || 'Cancelled by Admin Operations';
    const cancelled = await cancelBooking({
      bookingId: String(req.params.id),
      userId: b.customer_id,
      reason,
    });
    const full = await getBookingByIdForApi(cancelled.id);
    res.json({ booking: full });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to cancel booking',
    });
  }
});

adminRouter.delete('/offers/:id', async (req: AuthenticatedRequest, res) => {
  const del = await query('DELETE FROM promotional_offers WHERE id = $1 RETURNING id', [
    String(req.params.id),
  ]);
  if (!del.rows[0]) {
    res.status(404).json({ error: 'Offer not found.' });
    return;
  }
  getSocketIo()?.emit('catalog:updated', { reason: 'offer_deleted', offerId: del.rows[0].id });
  res.json({ ok: true, deletedId: del.rows[0].id });
});
