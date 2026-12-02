import { Router } from 'express';
import { z } from 'zod';
import { query, withTransaction } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import { getBookingByIdForApi } from '../services/bookings.service.js';
import { recalculateDriverAvailability } from '../services/availability.service.js';
import { cancelBooking, getSocketIo } from '../services/dispatch.service.js';
import { mapRestaurantForApi, RestaurantRow } from '../services/food.service.js';
import { removeDriverFromGeoIndex } from '../services/geo.service.js';

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
function safeAuditAdminUserId(sub: string | undefined): string | null {
  return sub && UUID_RE.test(sub) ? sub : null;
}

export const adminRouter = Router();
adminRouter.use(requireAuth, requireRole('admin'));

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
        assigned: string;
        on_ride: string;
        on_food_delivery: string;
        on_parcel_delivery: string;
        unavailable: string;
        offline: string;
        stale_gps: string;
        on_trip: string;
      }>(
        `SELECT
           COUNT(*)::text AS total,
           COUNT(*) FILTER (WHERE is_online = TRUE)::text AS online,
           COUNT(*) FILTER (WHERE is_online = TRUE AND is_available = TRUE AND driver_state = 'AVAILABLE')::text AS available,
           COUNT(*) FILTER (WHERE driver_state = 'RESERVED')::text AS reserved,
           COUNT(*) FILTER (WHERE driver_state = 'ASSIGNED')::text AS assigned,
           COUNT(*) FILTER (WHERE driver_state = 'ON_RIDE')::text AS on_ride,
           COUNT(*) FILTER (WHERE driver_state = 'ON_FOOD_DELIVERY')::text AS on_food_delivery,
           COUNT(*) FILTER (WHERE driver_state = 'ON_PARCEL_DELIVERY')::text AS on_parcel_delivery,
           COUNT(*) FILTER (WHERE driver_state = 'UNAVAILABLE')::text AS unavailable,
           COUNT(*) FILTER (WHERE driver_state = 'OFFLINE' OR is_online = FALSE)::text AS offline,
           COUNT(*) FILTER (WHERE is_online = TRUE AND (last_location_at IS NULL OR last_location_at < NOW() - INTERVAL '120 seconds'))::text AS stale_gps,
           COUNT(*) FILTER (WHERE driver_state IN ('ASSIGNED', 'ON_RIDE', 'ON_FOOD_DELIVERY', 'ON_PARCEL_DELIVERY', 'ON_TRIP'))::text AS on_trip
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
      query<{ completed_lkr: string; verified_payments_lkr: string; authorized_hold_lkr: string; refunded_lkr: string; voided_count: string; cancelled_count: string }>(
        `SELECT
           (SELECT COALESCE(SUM(total_paid_lkr) FILTER (WHERE status IN ('Completed', 'Delivered')), 0)::text FROM bookings) AS completed_lkr,
           (SELECT COALESCE(SUM(amount_lkr) FILTER (WHERE status IN ('verified', 'captured')), 0)::text FROM payment_transactions) AS verified_payments_lkr,
           (SELECT COALESCE(SUM(COALESCE(authorized_amount_lkr, amount_lkr)) FILTER (WHERE status = 'authorized'), 0)::text FROM payment_transactions) AS authorized_hold_lkr,
           (SELECT COALESCE(SUM(CASE WHEN refund_amount_lkr > 0 THEN refund_amount_lkr WHEN status = 'refunded' THEN amount_lkr ELSE 0 END), 0)::text FROM payment_transactions) AS refunded_lkr,
           (SELECT COUNT(*) FILTER (WHERE status = 'voided')::text FROM payment_transactions) AS voided_count,
           (SELECT COUNT(*) FILTER (WHERE status = 'Cancelled')::text FROM bookings) AS cancelled_count`
      ),
      query<{ total_credited_lkr: string; total_withdrawn_lkr: string; total_donated_lkr: string }>(
        `SELECT
           COALESCE(SUM(amount_lkr) FILTER (WHERE type IN ('credit_ride', 'credit_order')), 0)::text AS total_credited_lkr,
           COALESCE(ABS(SUM(amount_lkr) FILTER (WHERE type = 'withdrawal_bank')), 0)::text AS total_withdrawn_lkr,
           COALESCE(ABS(SUM(amount_lkr) FILTER (WHERE type = 'donation_charity')), 0)::text AS total_donated_lkr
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
                d.active_booking_id, d.active_service_type,
                d.vehicle_approved, d.operating_city, d.rating, d.total_trips,
                d.current_lat, d.current_lng, d.last_location_at
         FROM drivers d
         JOIN users u ON u.id = d.user_id
         ORDER BY d.updated_at DESC
         LIMIT 30`
      ),
      query(
        `SELECT id, name, city, address, rating, review_count, delivery_time_mins,
                delivery_fee_lkr, is_open, store_status, approval_status,
                delivery_radius_km, min_order_lkr, commission_pct, owner_user_id
         FROM restaurants
         ORDER BY created_at DESC
         LIMIT 50`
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
          reserved: Number(driversAgg.rows[0]?.reserved ?? 0),
          assigned: Number(driversAgg.rows[0]?.assigned ?? 0),
          onRide: Number(driversAgg.rows[0]?.on_ride ?? 0),
          onFoodDelivery: Number(driversAgg.rows[0]?.on_food_delivery ?? 0),
          onParcelDelivery: Number(driversAgg.rows[0]?.on_parcel_delivery ?? 0),
          unavailable: Number(driversAgg.rows[0]?.unavailable ?? 0),
          offline: Number(driversAgg.rows[0]?.offline ?? 0),
          staleGps: Number(driversAgg.rows[0]?.stale_gps ?? 0),
          onTrip: Number(driversAgg.rows[0]?.on_trip ?? 0),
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
          completedRevenueLKR: Number(revenueAgg.rows[0]?.completed_lkr ?? 0),
          verifiedPaymentsLKR: Number(revenueAgg.rows[0]?.verified_payments_lkr ?? 0),
          authorizedHoldLKR: Number(revenueAgg.rows[0]?.authorized_hold_lkr ?? 0),
          refundedVolumeLKR: Number(revenueAgg.rows[0]?.refunded_lkr ?? 0),
          voidedCount: Number(revenueAgg.rows[0]?.voided_count ?? 0),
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
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, details)
       VALUES ($1, 'update_vehicle_pricing', 'vehicle_type', $2, $3::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        String(req.params.id),
        JSON.stringify({ ...data, adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST' }),
      ]
    ).catch(() => {});
    getSocketIo()?.emit('catalog:updated', {
      reason: 'vehicle_pricing_updated',
      vehicleId: String(req.params.id),
      surgeMultiplier: Number(upd.rows[0]?.surge_multiplier ?? 1),
    });
    res.json({ vehicle: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update vehicle pricing',
    });
  }
});

adminRouter.patch('/restaurants/:id/toggle', async (req: AuthenticatedRequest, res) => {
  const isOpen = Boolean((req.body as { isOpen?: boolean })?.isOpen);
  const upd = await query<RestaurantRow>(
    `UPDATE restaurants
     SET is_open = $2,
         store_status = CASE WHEN $2 THEN 'OPEN' ELSE 'CLOSED' END,
         updated_at = NOW()
     WHERE id = $1
     RETURNING *`,
    [String(req.params.id), isOpen]
  );
  if (!upd.rows[0]) {
    res.status(404).json({ error: 'Restaurant not found.' });
    return;
  }
  const mapped = mapRestaurantForApi(upd.rows[0]);
  const availabilityPayload = {
    reason: 'admin_restaurant_toggled',
    restaurantId: mapped.id,
    isOpen: mapped.isOpen,
    storeStatus: mapped.storeStatus,
    effectiveStatus: mapped.effectiveStatus,
    approvalStatus: mapped.approvalStatus,
    rejectionReason: mapped.rejectionReason,
    restaurant: mapped,
  };
  const io = getSocketIo();
  io?.emit('catalog:updated', availabilityPayload);
  io?.emit('restaurant:availability:updated', availabilityPayload);
  io?.to(`restaurant:${mapped.id}`).emit('restaurant:approval:updated', availabilityPayload);
  if (upd.rows[0].owner_user_id) {
    io?.to(`user:${upd.rows[0].owner_user_id}`).emit('restaurant:approval:updated', availabilityPayload);
  }
  res.json({ restaurant: mapped });
});

const approvalSchema = z.object({
  approvalStatus: z.enum(['approved', 'rejected', 'suspended', 'pending']),
  rejectionReason: z.string().max(240).optional(),
  commissionPct: z.number().min(0).max(50).optional(),
});

adminRouter.patch('/restaurants/:id/approval', async (req: AuthenticatedRequest, res) => {
  try {
    const data = approvalSchema.parse(req.body);
    const upd = await query<RestaurantRow>(
      `UPDATE restaurants
       SET approval_status = $2,
           rejection_reason = CASE
             WHEN $3::text IS NOT NULL THEN $3
             WHEN $2 = 'approved' THEN NULL
             ELSE rejection_reason
           END,
           commission_pct = COALESCE($4, commission_pct),
           is_open = CASE WHEN $2 IN ('rejected', 'suspended') THEN FALSE ELSE is_open END,
           store_status = CASE WHEN $2 IN ('rejected', 'suspended') THEN 'CLOSED' ELSE store_status END,
           updated_at = NOW()
       WHERE id = $1
       RETURNING *`,
      [
        String(req.params.id),
        data.approvalStatus,
        data.rejectionReason ?? null,
        data.commissionPct ?? null,
      ]
    );
    if (!upd.rows[0]) {
      res.status(404).json({ error: 'Restaurant not found.' });
      return;
    }
    const raw = upd.rows[0];
    const mapped = mapRestaurantForApi(raw);
    const availabilityPayload = {
      reason: 'admin_restaurant_approval',
      restaurantId: mapped.id,
      approvalStatus: mapped.approvalStatus,
      rejectionReason: mapped.rejectionReason,
      isOpen: mapped.isOpen,
      storeStatus: mapped.storeStatus,
      effectiveStatus: mapped.effectiveStatus,
      restaurant: mapped,
      updatedAt: new Date().toISOString(),
    };
    const io = getSocketIo();
    io?.emit('catalog:updated', availabilityPayload);
    io?.emit('restaurant:availability:updated', availabilityPayload);
    io?.to(`restaurant:${mapped.id}`).emit('restaurant:approval:updated', availabilityPayload);
    io?.to('admin:operations').emit('admin:restaurant:updated', availabilityPayload);
    if (raw.owner_user_id) {
      io?.to(`user:${raw.owner_user_id}`).emit('restaurant:approval:updated', availabilityPayload);
      const isApproved = mapped.approvalStatus === 'approved';
      io?.to(`user:${raw.owner_user_id}`).emit('notification:new', {
        id: `rest-approval-${mapped.id}-${Date.now()}`,
        roleTarget: 'merchant',
        eventType: isApproved
          ? 'restaurant_application_approved'
          : `restaurant_${mapped.approvalStatus}`,
        title: isApproved
          ? `Restaurant Approved: ${mapped.name}`
          : `Restaurant ${mapped.approvalStatus.toUpperCase()}: ${mapped.name}`,
        body: isApproved
          ? data.rejectionReason || `"${mapped.name}" is approved and ready on GoDude Eats.`
          : data.rejectionReason || `Restaurant status updated to ${mapped.approvalStatus}.`,
        data: { restaurantId: mapped.id, approvalStatus: mapped.approvalStatus },
        isRead: false,
        createdAt: new Date().toISOString(),
      });
    }
    res.json({ restaurant: mapped });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update restaurant approval',
    });
  }
});

const driverApprovalSchema = z.object({
  approvalStatus: z.enum(['approved', 'rejected', 'pending']),
  reason: z.string().max(400).optional(),
});

adminRouter.patch('/drivers/:id/approval', async (req: AuthenticatedRequest, res) => {
  try {
    const data = driverApprovalSchema.parse(req.body);
    const driverId = String(req.params.id);
    const isApproved = data.approvalStatus === 'approved';

    const upd = await query<{
      id: string;
      user_id: string;
      vehicle_type: string;
      is_verified: boolean;
      vehicle_approved: boolean;
      is_online: boolean;
      is_available: boolean;
      driver_state: string;
    }>(
      `UPDATE drivers
       SET is_verified = $2,
           vehicle_approved = $2,
           is_online = CASE WHEN $2 = FALSE THEN FALSE ELSE is_online END,
           is_available = CASE WHEN $2 = FALSE THEN FALSE ELSE is_available END,
           driver_state = CASE
             WHEN $3 = 'rejected' THEN 'UNAVAILABLE'
             WHEN $2 = FALSE THEN 'OFFLINE'
             WHEN driver_state = 'UNAVAILABLE' THEN CASE WHEN is_online THEN 'AVAILABLE' ELSE 'OFFLINE' END
             ELSE driver_state
           END,
           last_state_changed_at = NOW(),
           updated_at = NOW()
       WHERE id = $1
       RETURNING id, user_id, vehicle_type, is_verified, vehicle_approved, is_online, is_available, driver_state`,
      [driverId, isApproved, data.approvalStatus]
    );

    const drv = upd.rows[0];
    if (!drv) {
      res.status(404).json({ error: 'Driver not found.' });
      return;
    }

    if (!isApproved) {
      await removeDriverFromGeoIndex(drv.id, drv.vehicle_type).catch(() => {});
    }

    const socketPayload = {
      driverId: drv.id,
      isVerified: Boolean(drv.is_verified),
      vehicleApproved: Boolean(drv.vehicle_approved),
      isOnline: Boolean(drv.is_online),
      isAvailable: Boolean(drv.is_available),
      driverState: drv.driver_state,
      approvalStatus: data.approvalStatus,
      reason: data.reason ?? null,
      updatedAt: new Date().toISOString(),
    };
    const io = getSocketIo();
    io?.to(`driver:${drv.id}`).emit('driver:approval:updated', socketPayload);
    io?.to(`user:${drv.user_id}`).emit('driver:approval:updated', socketPayload);
    io?.to(`driver:${drv.id}`).emit('driver:availability:updated', socketPayload);
    io?.to(`user:${drv.user_id}`).emit('driver:availability:updated', socketPayload);
    io?.to('admin:operations').emit('admin:driver:updated', socketPayload);
    io?.to(`user:${drv.user_id}`).emit('notification:new', {
      id: `drv-approval-${drv.id}-${Date.now()}`,
      roleTarget: 'driver',
      eventType: isApproved ? 'driver_verification_approved' : 'driver_verification_rejected',
      title: isApproved ? 'Driver Account Approved' : 'Driver Verification Updated',
      body: isApproved
        ? data.reason || 'Your driver verification is approved. You can now go online and accept trips.'
        : data.reason || `Driver verification status updated to ${data.approvalStatus}.`,
      data: { driverId: drv.id, approvalStatus: data.approvalStatus, approved: isApproved },
      isRead: false,
      createdAt: new Date().toISOString(),
    });

    res.json({ driver: socketPayload });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update driver approval',
    });
  }
});

adminRouter.get('/delivery-config', async (_req: AuthenticatedRequest, res) => {
  const cfg = await query(`SELECT * FROM delivery_config WHERE id = 'default' LIMIT 1`);
  const zones = await query(`SELECT id, name, city, center_lat, center_lng, radius_km, base_fee_lkr, per_km_fee_lkr, is_active FROM delivery_zones ORDER BY city, name`);
  res.json({ config: cfg.rows[0] ?? null, zones: zones.rows });
});

const deliveryConfigSchema = z.object({
  baseFeeLKR: z.number().int().min(0).max(1000).optional(),
  baseKm: z.number().min(0.5).max(10).optional(),
  perKmFeeLKR: z.number().int().min(0).max(500).optional(),
  minFeeLKR: z.number().int().min(0).max(1000).optional(),
  maxFeeLKR: z.number().int().min(50).max(5000).optional(),
  serviceFeeLKR: z.number().int().min(0).max(500).optional(),
  freeDeliveryMinOrderLKR: z.number().int().min(0).max(50000).nullable().optional(),
  savingsPct: z.number().min(0).max(50).optional(),
});

adminRouter.patch('/delivery-config', async (req: AuthenticatedRequest, res) => {
  try {
    const data = deliveryConfigSchema.parse(req.body);
    const upd = await query(
      `UPDATE delivery_config
       SET base_fee_lkr = COALESCE($1, base_fee_lkr),
           base_km = COALESCE($2, base_km),
           per_km_fee_lkr = COALESCE($3, per_km_fee_lkr),
           min_fee_lkr = COALESCE($4, min_fee_lkr),
           max_fee_lkr = COALESCE($5, max_fee_lkr),
           service_fee_lkr = COALESCE($6, service_fee_lkr),
           free_delivery_min_order_lkr = CASE WHEN $7::boolean THEN $8 ELSE free_delivery_min_order_lkr END,
           savings_pct = COALESCE($9, savings_pct),
           updated_at = NOW()
       WHERE id = 'default'
       RETURNING *`,
      [
        data.baseFeeLKR ?? null,
        data.baseKm ?? null,
        data.perKmFeeLKR ?? null,
        data.minFeeLKR ?? null,
        data.maxFeeLKR ?? null,
        data.serviceFeeLKR ?? null,
        data.freeDeliveryMinOrderLKR !== undefined,
        data.freeDeliveryMinOrderLKR ?? null,
        data.savingsPct ?? null,
      ]
    );
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, details)
       VALUES ($1, 'update_delivery_config', 'delivery_config', 'default', $2::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        JSON.stringify({ ...data, adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST' }),
      ]
    ).catch(() => {});
    getSocketIo()?.emit('catalog:updated', {
      reason: 'delivery_config_updated',
      savingsPct: Number(upd.rows[0]?.savings_pct ?? 10),
      serviceFeeLKR: Number(upd.rows[0]?.service_fee_lkr ?? 0),
      baseFeeLKR: Number(upd.rows[0]?.base_fee_lkr ?? 100),
      perKmFeeLKR: Number(upd.rows[0]?.per_km_fee_lkr ?? 35),
    });
    res.json({ config: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update delivery configuration',
    });
  }
});

adminRouter.get('/ride-config', async (_req: AuthenticatedRequest, res) => {
  const cfg = await query(`SELECT * FROM ride_config WHERE id = 'default' LIMIT 1`);
  res.json({ config: cfg.rows[0] ?? null });
});

const rideConfigSchema = z.object({
  platformCommissionPct: z.number().min(0).max(45).optional(),
  savingsPct: z.number().min(0).max(50).optional(),
});

adminRouter.patch('/ride-config', async (req: AuthenticatedRequest, res) => {
  try {
    const data = rideConfigSchema.parse(req.body);
    const upd = await query(
      `UPDATE ride_config
       SET platform_commission_pct = COALESCE($1, platform_commission_pct),
           savings_pct = COALESCE($2, savings_pct),
           updated_at = NOW()
       WHERE id = 'default'
       RETURNING *`,
      [data.platformCommissionPct ?? null, data.savingsPct ?? null]
    );
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, details)
       VALUES ($1, 'update_ride_config', 'ride_config', 'default', $2::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        JSON.stringify({ ...data, adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST' }),
      ]
    ).catch(() => {});
    getSocketIo()?.emit('catalog:updated', {
      reason: 'ride_config_updated',
      platformCommissionPct: Number(upd.rows[0]?.platform_commission_pct ?? 15),
      savingsPct: Number(upd.rows[0]?.savings_pct ?? 10),
    });
    res.json({ config: upd.rows[0] ?? null });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update ride configuration',
    });
  }
});

const deliveryZoneSchema = z.object({
  name: z.string().trim().min(2).max(100),
  city: z.string().trim().min(2).max(80),
  centerLat: z.number().min(-90).max(90),
  centerLng: z.number().min(-180).max(180),
  radiusKm: z.number().min(1).max(50),
  baseFeeLKR: z.number().int().min(0).max(1000).optional(),
  perKmFeeLKR: z.number().int().min(0).max(500).optional(),
  isActive: z.boolean().optional().default(true),
});

adminRouter.post('/delivery-zones', async (req: AuthenticatedRequest, res) => {
  try {
    const data = deliveryZoneSchema.parse(req.body);
    const id = `zone-${data.city.toLowerCase().replace(/[^a-z0-9]+/g, '-')}-${Math.floor(100 + Math.random() * 899)}`;
    const ins = await query(
      `INSERT INTO delivery_zones (id, name, city, center_lat, center_lng, radius_km, base_fee_lkr, per_km_fee_lkr, is_active)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9)
       RETURNING id, name, city, center_lat, center_lng, radius_km, base_fee_lkr, per_km_fee_lkr, is_active`,
      [
        id,
        data.name,
        data.city,
        data.centerLat,
        data.centerLng,
        data.radiusKm,
        data.baseFeeLKR ?? null,
        data.perKmFeeLKR ?? null,
        data.isActive,
      ]
    );
    getSocketIo()?.emit('catalog:updated', {
      reason: 'delivery_zone_created',
      zoneId: ins.rows[0]?.id,
    });
    res.status(201).json({ zone: ins.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to create delivery zone',
    });
  }
});

adminRouter.patch('/drivers/:id/toggle', async (req: AuthenticatedRequest, res) => {
  const driverId = String(req.params.id);
  const body = req.body as { isOnline?: boolean; isAvailable?: boolean; driverState?: string };

  const activeRes = await query<{ id: string; service_type: string }>(
    `SELECT id, service_type FROM bookings
     WHERE driver_id = $1 AND status IN ('Rider Assigned', 'Arrived', 'On the Way')
     LIMIT 1`,
    [driverId]
  );
  if (activeRes.rows[0] && (body.isOnline === false || body.isAvailable === true || body.driverState === 'AVAILABLE')) {
    res.status(409).json({
      error: `Driver has an active ${activeRes.rows[0].service_type} assignment (${activeRes.rows[0].id}) and cannot be forced available or offline.`,
    });
    return;
  }

  const desiredUnavailable = body.driverState === 'UNAVAILABLE' || body.isAvailable === false;
  const upd = await query<{ id: string; user_id: string }>(
    `UPDATE drivers
     SET is_online = COALESCE($2, is_online),
         is_available = CASE
           WHEN $3 = TRUE THEN FALSE
           WHEN COALESCE($2, is_online) = FALSE THEN FALSE
           WHEN $4 = 'AVAILABLE' OR $5 = TRUE THEN TRUE
           ELSE is_available
         END,
         driver_state = CASE
           WHEN $3 = TRUE THEN 'UNAVAILABLE'
           WHEN COALESCE($2, is_online) = FALSE THEN 'OFFLINE'
           WHEN $4 = 'AVAILABLE' OR $5 = TRUE THEN 'AVAILABLE'
           ELSE driver_state
         END,
         last_state_changed_at = NOW(),
         updated_at = NOW()
     WHERE id = $1
     RETURNING id, user_id`,
    [driverId, body.isOnline ?? null, desiredUnavailable, body.driverState ?? null, body.isAvailable === true]
  );
  if (!upd.rows[0]) {
    res.status(404).json({ error: 'Driver not found.' });
    return;
  }

  const synced = await recalculateDriverAvailability(driverId, undefined, {
    preserveUnavailable: desiredUnavailable,
  });
  const io = getSocketIo();
  const payload = { ...synced, updatedAt: new Date().toISOString() };
  io?.to(`driver:${driverId}`).emit('driver:availability:updated', payload);
  io?.to(`user:${upd.rows[0].user_id}`).emit('driver:availability:updated', payload);
  res.json({ driver: synced });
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
      adminOverride: true,
    });
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, reason, details)
       VALUES ($1, 'booking_cancel', 'booking', $2, $3, $4::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        String(req.params.id),
        reason,
        JSON.stringify({ adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST', backendSynced: true }),
      ]
    ).catch(() => {});
    const full = await getBookingByIdForApi(cancelled.id);
    res.json({ booking: full });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to cancel booking',
    });
  }
});

// ==================== ADMIN PARCEL OPERATIONS ====================

adminRouter.get('/parcel-config', async (_req: AuthenticatedRequest, res) => {
  const [cfgRes, vehRes] = await Promise.all([
    query(`SELECT * FROM parcel_config WHERE id = 'default' LIMIT 1`),
    query(`SELECT id, name, max_parcel_weight_kg, max_length_cm, max_width_cm, max_height_cm, max_parcel_count, supports_parcel FROM vehicle_types ORDER BY base_fare_lkr ASC`),
  ]);
  res.json({ config: cfgRes.rows[0] ?? null, vehicleRules: vehRes.rows });
});

const adminParcelConfigSchema = z.object({
  allowedCategories: z.array(z.string().min(2)).min(1).optional(),
  prohibitedKeywords: z.array(z.string().min(2)).optional(),
  maxGlobalWeightKg: z.number().positive().max(1000).optional(),
  maxGlobalParcelCount: z.number().int().min(1).max(100).optional(),
  weightSurchargePerKgLKR: z.number().int().min(0).max(2000).optional(),
  fragileSurchargeLKR: z.number().int().min(0).max(5000).optional(),
  extraParcelFeeLKR: z.number().int().min(0).max(2000).optional(),
  minDeliveryFeeLKR: z.number().int().min(50).max(5000).optional(),
  maxDeliveryFeeLKR: z.number().int().min(100).max(100000).optional(),
  platformCommissionPct: z.number().min(0).max(45).optional(),
  cancelFeeAfterAssignLKR: z.number().int().min(0).max(2000).optional(),
  peakMultiplier: z.number().min(0.5).max(5).optional(),
  requirePickupOtp: z.boolean().optional(),
  requireDeliveryOtp: z.boolean().optional(),
  otpTtlMinutes: z.number().int().min(10).max(1440).optional(),
  maxOtpAttempts: z.number().int().min(1).max(20).optional(),
  enforceServiceZones: z.boolean().optional(),
  savingsPct: z.number().min(0).max(50).optional(),
});

adminRouter.patch('/parcel-config', async (req: AuthenticatedRequest, res) => {
  try {
    const d = adminParcelConfigSchema.parse(req.body);
    const upd = await query(
      `UPDATE parcel_config
       SET allowed_categories = COALESCE($1::jsonb, allowed_categories),
           prohibited_keywords = COALESCE($2::jsonb, prohibited_keywords),
           max_global_weight_kg = COALESCE($3, max_global_weight_kg),
           max_global_parcel_count = COALESCE($4, max_global_parcel_count),
           weight_surcharge_per_kg_lkr = COALESCE($5, weight_surcharge_per_kg_lkr),
           fragile_surcharge_lkr = COALESCE($6, fragile_surcharge_lkr),
           extra_parcel_fee_lkr = COALESCE($7, extra_parcel_fee_lkr),
           min_delivery_fee_lkr = COALESCE($8, min_delivery_fee_lkr),
           max_delivery_fee_lkr = COALESCE($9, max_delivery_fee_lkr),
           platform_commission_pct = COALESCE($10, platform_commission_pct),
           cancel_fee_after_assign_lkr = COALESCE($11, cancel_fee_after_assign_lkr),
           peak_multiplier = COALESCE($12, peak_multiplier),
           require_pickup_otp = COALESCE($13, require_pickup_otp),
           require_delivery_otp = COALESCE($14, require_delivery_otp),
           otp_ttl_minutes = COALESCE($15, otp_ttl_minutes),
           max_otp_attempts = COALESCE($16, max_otp_attempts),
           enforce_service_zones = COALESCE($17, enforce_service_zones),
           savings_pct = COALESCE($18, savings_pct),
           updated_at = NOW()
       WHERE id = 'default'
       RETURNING *`,
      [
        d.allowedCategories ? JSON.stringify(d.allowedCategories) : null,
        d.prohibitedKeywords ? JSON.stringify(d.prohibitedKeywords) : null,
        d.maxGlobalWeightKg ?? null,
        d.maxGlobalParcelCount ?? null,
        d.weightSurchargePerKgLKR ?? null,
        d.fragileSurchargeLKR ?? null,
        d.extraParcelFeeLKR ?? null,
        d.minDeliveryFeeLKR ?? null,
        d.maxDeliveryFeeLKR ?? null,
        d.platformCommissionPct ?? null,
        d.cancelFeeAfterAssignLKR ?? null,
        d.peakMultiplier ?? null,
        d.requirePickupOtp ?? null,
        d.requireDeliveryOtp ?? null,
        d.otpTtlMinutes ?? null,
        d.maxOtpAttempts ?? null,
        d.enforceServiceZones ?? null,
        d.savingsPct ?? null,
      ]
    );
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, details)
       VALUES ($1, 'update_parcel_config', 'parcel_config', 'default', $2::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        JSON.stringify({ ...d, adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST' }),
      ]
    ).catch(() => {});
    getSocketIo()?.emit('catalog:updated', {
      reason: 'parcel_config_updated',
      platformCommissionPct: Number(upd.rows[0]?.platform_commission_pct ?? 15),
      parcelSavingsPct: Number(upd.rows[0]?.savings_pct ?? 10),
    });
    res.json({ config: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update parcel config',
    });
  }
});

const vehicleParcelRulesSchema = z.object({
  maxParcelWeightKg: z.number().positive().max(500).optional(),
  maxLengthCm: z.number().int().positive().max(400).optional(),
  maxWidthCm: z.number().int().positive().max(400).optional(),
  maxHeightCm: z.number().int().positive().max(400).optional(),
  maxParcelCount: z.number().int().min(1).max(50).optional(),
  supportsParcel: z.boolean().optional(),
});

adminRouter.patch('/parcel-vehicle-rules/:vehicleId', async (req: AuthenticatedRequest, res) => {
  try {
    const d = vehicleParcelRulesSchema.parse(req.body);
    const upd = await query(
      `UPDATE vehicle_types
       SET max_parcel_weight_kg = COALESCE($2, max_parcel_weight_kg),
           max_length_cm = COALESCE($3, max_length_cm),
           max_width_cm = COALESCE($4, max_width_cm),
           max_height_cm = COALESCE($5, max_height_cm),
           max_parcel_count = COALESCE($6, max_parcel_count),
           supports_parcel = COALESCE($7, supports_parcel)
       WHERE id = $1
       RETURNING id, name, max_parcel_weight_kg, max_length_cm, max_width_cm, max_height_cm, max_parcel_count, supports_parcel`,
      [
        String(req.params.vehicleId),
        d.maxParcelWeightKg ?? null,
        d.maxLengthCm ?? null,
        d.maxWidthCm ?? null,
        d.maxHeightCm ?? null,
        d.maxParcelCount ?? null,
        d.supportsParcel ?? null,
      ]
    );
    if (!upd.rows[0]) {
      res.status(404).json({ error: 'Vehicle tier not found.' });
      return;
    }
    getSocketIo()?.emit('catalog:updated', {
      reason: 'parcel_vehicle_rules_updated',
      vehicleId: String(req.params.vehicleId),
    });
    res.json({ vehicleRule: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update vehicle parcel rules',
    });
  }
});

adminRouter.get('/parcels', async (req: AuthenticatedRequest, res) => {
  const status = (req.query.status as string | undefined)?.trim();
  const params: unknown[] = [];
  let filter = '';
  if (status) {
    params.push(status);
    filter = `AND b.status = $1`;
  }
  const parcelsRes = await query(
    `SELECT b.id, b.status, b.vehicle_type, b.pickup_address, b.destination_address,
            b.total_paid_lkr, b.rider_earnings_lkr, b.platform_commission_lkr, b.created_at,
            pd.sender_name, pd.sender_phone, pd.recipient_name, pd.recipient_phone,
            pd.parcel_count, pd.weight_kg,
            pd.lifecycle_stage, pd.failure_reason, pd.return_reason
     FROM bookings b
     JOIN parcel_deliveries pd ON pd.booking_id = b.id
     WHERE b.service_type = 'Parcel Delivery' ${filter}
     ORDER BY b.created_at DESC
     LIMIT 100`,
    params
  );
  res.json({ parcels: parcelsRes.rows });
});

adminRouter.post('/parcels/:id/reassign', async (req: AuthenticatedRequest, res) => {
  try {
    const bookingId = String(req.params.id);
    const reason = (req.body as { reason?: string })?.reason || 'Admin reassignment';
    const bRes = await query<{ driver_id: string | null; status: string }>(
      `SELECT driver_id, status FROM bookings WHERE id = $1 AND service_type = 'Parcel Delivery' LIMIT 1`,
      [bookingId]
    );
    const b = bRes.rows[0];
    if (!b) {
      res.status(404).json({ error: 'Parcel booking not found.' });
      return;
    }
    if (b.status === 'Delivered' || b.status === 'Cancelled' || b.status === 'Returned to Sender') {
      res.status(400).json({ error: `Cannot reassign parcel in terminal status "${b.status}".` });
      return;
    }
    if (b.driver_id) {
      await query(
        `UPDATE ride_dispatches SET status = 'rejected', responded_at = NOW() WHERE booking_id = $1 AND driver_id = $2`,
        [bookingId, b.driver_id]
      );
    }
    await query(
      `UPDATE ride_dispatches SET status = 'expired', responded_at = NOW() WHERE booking_id = $1 AND status = 'offered'`,
      [bookingId]
    );
    await query(
      `UPDATE bookings SET driver_id = NULL, status = 'Searching', progress_step = 1, updated_at = NOW() WHERE id = $1`,
      [bookingId]
    );
    if (b.driver_id) {
      await recalculateDriverAvailability(b.driver_id);
    }
    await query(
      `UPDATE parcel_deliveries SET lifecycle_stage = 'SEARCHING_FOR_RIDER', updated_at = NOW() WHERE booking_id = $1`,
      [bookingId]
    );
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, reason, details)
       VALUES ($1, 'parcel_reassign', 'booking', $2, $3, $4::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        bookingId,
        reason,
        JSON.stringify({ adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST', backendSynced: true }),
      ]
    ).catch(() => {});
    const { dispatchNextDriverForBooking } = await import('../services/dispatch.service.js');
    const dispatch = await dispatchNextDriverForBooking(bookingId);
    const updated = await getBookingByIdForApi(bookingId);
    res.json({ booking: updated, dispatch });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to reassign parcel',
    });
  }
});

adminRouter.post('/bookings/:id/dispatch-return', async (req: AuthenticatedRequest, res) => {
  try {
    const bookingId = String(req.params.id).trim();
    const { dispatchScheduledReturnTrips } = await import('../services/dispatch.service.js');
    const result = await dispatchScheduledReturnTrips(bookingId, { force: true });
    const booking = await getBookingByIdForApi(bookingId);
    if (!booking) {
      res.status(404).json({ error: 'Booking not found.' });
      return;
    }
    await query(
      `INSERT INTO admin_audit_logs (admin_user_id, action, target_type, target_id, details)
       VALUES ($1, 'dispatch_return_leg', 'booking', $2, $3::jsonb)`,
      [
        safeAuditAdminUserId(req.user?.sub),
        bookingId,
        JSON.stringify({ adminAccountId: req.user?.accountId ?? 'ADM-ALLOWLIST', ...result }),
      ]
    ).catch(() => {});
    res.json({ ok: true, booking, ...result });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to dispatch return leg',
    });
  }
});

adminRouter.get('/audit-logs', async (_req: AuthenticatedRequest, res) => {
  const logs = await query(
    `SELECT id, admin_user_id, action, target_type, target_id, reason, details, created_at
     FROM admin_audit_logs ORDER BY created_at DESC LIMIT 100`
  );
  res.json({ logs: logs.rows });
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

adminRouter.get('/operations/overview', async (_req: AuthenticatedRequest, res) => {
  const [driverRes, serviceRes, unassignedRes, staleDriversRes] = await Promise.all([
    query(
      `SELECT
         COUNT(*)::int AS total,
         COUNT(*) FILTER (WHERE is_online = TRUE)::int AS online,
         COUNT(*) FILTER (WHERE is_online = TRUE AND is_available = TRUE AND driver_state = 'AVAILABLE')::int AS available,
         COUNT(*) FILTER (WHERE driver_state = 'RESERVED')::int AS reserved,
         COUNT(*) FILTER (WHERE driver_state = 'ASSIGNED')::int AS assigned,
         COUNT(*) FILTER (WHERE driver_state = 'ON_RIDE')::int AS "onRide",
         COUNT(*) FILTER (WHERE driver_state = 'ON_FOOD_DELIVERY')::int AS "onFoodDelivery",
         COUNT(*) FILTER (WHERE driver_state = 'ON_PARCEL_DELIVERY')::int AS "onParcelDelivery",
         COUNT(*) FILTER (WHERE driver_state = 'UNAVAILABLE')::int AS unavailable,
         COUNT(*) FILTER (WHERE driver_state = 'OFFLINE' OR is_online = FALSE)::int AS offline,
         COUNT(*) FILTER (WHERE is_online = TRUE AND (last_location_at IS NULL OR last_location_at < NOW() - INTERVAL '120 seconds'))::int AS "staleGps"
       FROM drivers`
    ),
    query<{
      service_type: string;
      searching_count: number;
      active_assigned_count: number;
      completed_count: number;
      failed_or_cancelled_count: number;
    }>(
      `SELECT service_type,
              COUNT(*) FILTER (WHERE status = 'Searching' OR (service_type = 'Food Delivery' AND status IN ('Confirmed', 'Preparing', 'Ready for Pickup') AND driver_id IS NULL))::int AS searching_count,
              COUNT(*) FILTER (WHERE status IN ('Rider Assigned', 'Arrived', 'On the Way'))::int AS active_assigned_count,
              COUNT(*) FILTER (WHERE status IN ('Completed', 'Delivered'))::int AS completed_count,
              COUNT(*) FILTER (WHERE status IN ('Cancelled', 'Delivery Failed', 'Return Initiated', 'Returned to Sender'))::int AS failed_or_cancelled_count
       FROM bookings
       GROUP BY service_type`
    ),
    query(
      `SELECT b.id, b.service_type, b.status, b.vehicle_type, b.no_driver_reason, b.created_at
       FROM bookings b
       WHERE b.driver_id IS NULL
         AND (
           b.status = 'Searching'
           OR (b.service_type = 'Food Delivery' AND b.status IN ('Preparing', 'Ready for Pickup'))
         )
       ORDER BY b.created_at DESC
       LIMIT 50`
    ),
    query(
      `SELECT d.id, u.full_name, d.vehicle_type, d.driver_state, d.last_location_at
       FROM drivers d
       JOIN users u ON u.id = d.user_id
       WHERE d.is_online = TRUE
         AND (d.last_location_at IS NULL OR d.last_location_at < NOW() - INTERVAL '120 seconds')
       ORDER BY d.last_location_at ASC NULLS FIRST
       LIMIT 50`
    ),
  ]);

  res.json({
    drivers: driverRes.rows[0],
    services: serviceRes.rows,
    unassignedBookings: unassignedRes.rows,
    staleGpsDrivers: staleDriversRes.rows,
    generatedAt: new Date().toISOString(),
  });
});

adminRouter.get('/operations/drivers', async (_req: AuthenticatedRequest, res) => {
  const driversRes = await query(
    `SELECT d.id, d.user_id, u.full_name, u.phone, d.vehicle_type, d.vehicle_name, d.plate_number,
            d.vehicle_approved, d.is_online, d.is_available, d.driver_state,
            d.active_booking_id, d.active_service_type, d.operating_city,
            d.current_lat, d.current_lng, d.last_location_at, d.last_state_changed_at,
            (d.last_location_at IS NOT NULL AND d.last_location_at >= NOW() - INTERVAL '120 seconds') AS is_location_fresh,
            b.status AS active_booking_status
     FROM drivers d
     JOIN users u ON u.id = d.user_id
     LEFT JOIN bookings b ON b.id = d.active_booking_id
     ORDER BY d.updated_at DESC
     LIMIT 200`
  );
  res.json({ drivers: driversRes.rows });
});

adminRouter.post('/drivers/:id/recalculate-availability', async (req: AuthenticatedRequest, res) => {
  const driverId = String(req.params.id);
  const synced = await recalculateDriverAvailability(driverId, undefined, { preserveUnavailable: true });
  if (!synced) {
    res.status(404).json({ error: 'Driver not found.' });
    return;
  }
  res.json({ driver: synced });
});

adminRouter.get('/drivers/:id/wallet', async (req: AuthenticatedRequest, res) => {
  const driverId = String(req.params.id);
  const [dRes, txRes] = await Promise.all([
    query<{ id: string; wallet_balance_lkr: number; pending_savings_debt_lkr: number }>(
      `SELECT id, wallet_balance_lkr, pending_savings_debt_lkr FROM drivers WHERE id = $1 LIMIT 1`,
      [driverId]
    ),
    query(
      `SELECT * FROM driver_wallet_transactions WHERE driver_id = $1 ORDER BY created_at DESC LIMIT 100`,
      [driverId]
    ),
  ]);
  if (!dRes.rows[0]) {
    res.status(404).json({ error: 'Driver not found.' });
    return;
  }
  res.json({
    driverId,
    walletBalanceLKR: Number(dRes.rows[0].wallet_balance_lkr ?? 0),
    pendingSavingsDebtLKR: Number(dRes.rows[0].pending_savings_debt_lkr ?? 0),
    transactions: txRes.rows,
  });
});

adminRouter.post('/drivers/:id/wallet-adjustment', async (req: AuthenticatedRequest, res) => {
  try {
    const driverId = String(req.params.id);
    const body = z
      .object({
        amountLKR: z.number().int().refine((v) => v !== 0, 'Amount must be non-zero'),
        note: z.string().trim().max(200).optional(),
      })
      .parse(req.body);
    const { adjustDriverWalletBalance } = await import('../services/payment_lifecycle.service.js');
    const result = await withTransaction((client) =>
      adjustDriverWalletBalance(client, {
        driverId,
        txType: body.amountLKR > 0 ? 'wallet_topup' : 'payout_withdrawal',
        amountLkr: body.amountLKR,
        paymentMethod: 'Admin Settlement',
        note: body.note || 'Admin wallet settlement adjustment',
      })
    );
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to adjust driver wallet',
    });
  }
});

adminRouter.get('/offers', async (_req, res) => {
  const rows = await query(
    `SELECT * FROM promotional_offers
     ORDER BY CASE WHEN COALESCE(approval_status, 'approved') = 'pending' THEN 0 ELSE 1 END ASC,
              created_at DESC`
  );
  res.json({ offers: rows.rows });
});

adminRouter.patch('/offers/:id/approval', async (req: AuthenticatedRequest, res) => {
  try {
    const offerId = String(req.params.id);
    const body = z
      .object({
        approvalStatus: z.enum(['approved', 'rejected', 'pending']),
        maxRedemptions: z.number().int().min(1).max(100000).nullable().optional(),
        radiusKm: z.number().min(1).max(150).optional(),
        rejectionReason: z.string().max(300).optional(),
      })
      .parse(req.body);

    const approvedBy = body.approvalStatus === 'approved' ? safeAuditAdminUserId(req.user?.sub) : null;
    const approvedAt = body.approvalStatus === 'approved' ? new Date() : null;
    const rejReason = body.approvalStatus === 'rejected' ? (body.rejectionReason ?? null) : null;

    const upd = await query(
      `UPDATE promotional_offers
       SET approval_status = $2,
           max_redemptions = CASE WHEN $3::boolean THEN $4::integer ELSE max_redemptions END,
           radius_km = COALESCE($5, radius_km),
           rejection_reason = $6,
           approved_by = COALESCE($7::uuid, approved_by),
           approved_at = COALESCE($8::timestamptz, approved_at)
       WHERE id = $1
       RETURNING *`,
      [
        offerId,
        body.approvalStatus,
        body.maxRedemptions !== undefined,
        body.maxRedemptions ?? null,
        body.radiusKm ?? null,
        rejReason,
        approvedBy,
        approvedAt,
      ]
    );
    if (!upd.rows[0]) {
      res.status(404).json({ error: 'Promotional offer not found.' });
      return;
    }
    getSocketIo()?.emit('catalog:updated', {
      reason: 'offer_approval_updated',
      offerId,
      approvalStatus: body.approvalStatus,
    });
    res.json({ offer: upd.rows[0] });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update offer approval',
    });
  }
});
