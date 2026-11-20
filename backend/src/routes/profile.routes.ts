import { Router } from 'express';
import { z } from 'zod';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth } from '../middleware/auth.js';
import { normalizeSriLankaPhone } from '../services/auth.service.js';

export const profileRouter = Router();
profileRouter.use('/me', requireAuth);

async function buildFullProfile(userId: string) {
  const [userRes, addrRes, bankRes, driverRes, statsRes, favRes] = await Promise.all([
    query<{
      id: string;
      account_id: string;
      phone: string;
      full_name: string;
      email: string;
      role: string;
      rating: string;
      selected_location_id: string;
      last_withdrawal_month: string | null;
      notifications_enabled: boolean;
      location_consent_enabled: boolean;
      member_since: string;
      created_at: Date;
    }>('SELECT * FROM users WHERE id = $1', [userId]),
    query<{
      id: string;
      label: string;
      address_line: string;
      city: string;
      landmark: string;
      lat: number | null;
      lng: number | null;
    }>('SELECT * FROM saved_addresses WHERE user_id = $1 ORDER BY created_at DESC', [
      userId,
    ]),
    query<{
      id: string;
      bank_name: string;
      branch_name: string;
      account_holder: string;
      account_number_masked: string;
      is_verified: boolean;
    }>('SELECT * FROM bank_accounts WHERE user_id = $1 ORDER BY created_at DESC', [
      userId,
    ]),
    query<{
      id: string;
      vehicle_type: string;
      vehicle_name: string;
      plate_number: string;
      license_number?: string | null;
      is_online: boolean;
      is_available: boolean;
      driver_state: string;
      active_booking_id: string | null;
      active_service_type: string | null;
      is_verified: boolean;
      vehicle_approved: boolean;
      operating_city: string | null;
      wallet_balance_lkr?: number;
      pending_savings_debt_lkr?: number;
      accepts_rides?: boolean;
      accepts_parcels?: boolean;
      accepts_deliveries?: boolean;
      rating: string;
      total_trips: number;
    }>('SELECT * FROM drivers WHERE user_id = $1', [userId]),
    query<{
      food_orders: string;
      rides_and_courier: string;
    }>(
      `SELECT
         COUNT(*) FILTER (WHERE service_type = 'Food Delivery' AND status != 'Cancelled') AS food_orders,
         COUNT(*) FILTER (WHERE service_type IN ('Ride Booking', 'Parcel Delivery', 'Flexible Ride') AND status != 'Cancelled') AS rides_and_courier
       FROM bookings
       WHERE customer_id = $1`,
      [userId]
    ),
    query<{ restaurant_id: string }>(
      `SELECT f.restaurant_id
       FROM favorite_restaurants f
       INNER JOIN restaurants r ON r.id = f.restaurant_id
       WHERE f.user_id = $1 AND r.approval_status = 'approved'
       ORDER BY f.created_at DESC`,
      [userId]
    ).catch(() => ({ rows: [] as Array<{ restaurant_id: string }> })),
  ]);

  const u = userRes.rows[0];
  if (!u) return null;

  const created = new Date(u.created_at);
  const now = new Date();
  const monthsActive = Math.max(
    1,
    (now.getFullYear() - created.getFullYear()) * 12 +
      (now.getMonth() - created.getMonth()) +
      1
  );

  const d = driverRes.rows[0];

  return {
    id: u.id,
    accountId: u.account_id,
    fullName: u.full_name,
    phone: u.phone ?? '',
    email: u.email,
    role: u.role,
    memberSince: u.member_since.trim(),
    monthsActive,
    rating: Number(u.rating),
    selectedLocationId: u.selected_location_id,
    lastWithdrawalMonth: u.last_withdrawal_month,
    notificationsEnabled: u.notifications_enabled,
    locationConsentEnabled: u.location_consent_enabled,
    stats: {
      foodOrders: Number(statsRes.rows[0]?.food_orders ?? 0),
      ridesAndCourier: Number(statsRes.rows[0]?.rides_and_courier ?? 0),
    },
    driverProfile: d
      ? {
          id: d.id,
          vehicleType: d.vehicle_type,
          vehicleName: d.vehicle_name,
          plateNumber: d.plate_number,
          licenseNumber: d.license_number ?? '',
          isOnline: d.is_online,
          isAvailable: d.is_available,
          driverState: d.driver_state,
          activeBookingId: d.active_booking_id,
          activeServiceType: d.active_service_type,
          isVerified: Boolean(d.is_verified),
          vehicleApproved: Boolean(d.vehicle_approved),
          operatingCity: d.operating_city,
          walletBalanceLKR: Number(d.wallet_balance_lkr ?? 0),
          pendingSavingsDebtLKR: Number(d.pending_savings_debt_lkr ?? 0),
          netWalletBalanceLKR:
            Number(d.wallet_balance_lkr ?? 0) - Number(d.pending_savings_debt_lkr ?? 0),
          acceptsRides: d.accepts_rides ?? true,
          acceptsParcels: d.accepts_parcels ?? true,
          acceptsDeliveries: d.accepts_deliveries ?? true,
          rating: Number(d.rating),
          totalTrips: Number(d.total_trips),
        }
      : null,
    favoriteRestaurantIds: favRes.rows.map((r) => r.restaurant_id),
    savedAddresses: addrRes.rows.map((a) => ({
      id: a.id,
      label: a.label,
      addressLine: a.address_line,
      city: a.city,
      landmark: a.landmark,
      lat: a.lat !== null ? Number(a.lat) : null,
      lng: a.lng !== null ? Number(a.lng) : null,
    })),
    bankAccounts: bankRes.rows.map((b) => ({
      id: b.id,
      bankName: b.bank_name,
      branchName: b.branch_name,
      accountHolder: b.account_holder,
      accountNumberMasked: b.account_number_masked,
      isVerified: b.is_verified,
    })),
  };
}

profileRouter.get('/me', async (req: AuthenticatedRequest, res) => {
  const profile = await buildFullProfile(req.user!.sub);
  if (!profile) {
    res.status(404).json({ error: 'User not found' });
    return;
  }
  res.json(profile);
});

const updateProfileSchema = z.object({
  fullName: z.string().min(2).max(100).optional(),
  email: z.string().email().optional().or(z.literal('')),
  phone: z.string().min(9).max(16).optional(),
  selectedLocationId: z.string().min(2).max(80).optional(),
  notificationsEnabled: z.boolean().optional(),
  locationConsentEnabled: z.boolean().optional(),
});

profileRouter.patch('/me', async (req: AuthenticatedRequest, res) => {
  try {
    const data = updateProfileSchema.parse(req.body);
    const normalizedPhone = data.phone ? normalizeSriLankaPhone(data.phone) : null;
    await query(
      `UPDATE users
       SET full_name = COALESCE($2, full_name),
           email = COALESCE($3, email),
           phone = COALESCE($4, phone),
           selected_location_id = COALESCE($5, selected_location_id),
           notifications_enabled = COALESCE($6, notifications_enabled),
           location_consent_enabled = COALESCE($7, location_consent_enabled),
           updated_at = NOW()
       WHERE id = $1`,
      [
        req.user!.sub,
        data.fullName ?? null,
        data.email ?? null,
        normalizedPhone,
        data.selectedLocationId ?? null,
        data.notificationsEnabled ?? null,
        data.locationConsentEnabled ?? null,
      ]
    );
    const profile = await buildFullProfile(req.user!.sub);
    res.json(profile);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to update profile',
    });
  }
});

const addressSchema = z.object({
  label: z.enum(['Home', 'Work', 'Other']),
  addressLine: z.string().min(3).max(200),
  city: z.string().min(2).max(80),
  landmark: z.string().max(160).optional().default(''),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
});

profileRouter.post('/me/addresses', async (req: AuthenticatedRequest, res) => {
  try {
    const data = addressSchema.parse(req.body);
    const inserted = await query<{
      id: string;
      label: string;
      address_line: string;
      city: string;
      landmark: string;
      lat: number | null;
      lng: number | null;
    }>(
      `INSERT INTO saved_addresses (user_id, label, address_line, city, landmark, lat, lng, geom)
       VALUES (
         $1, $2, $3, $4, $5, $6, $7,
         CASE WHEN $6::double precision IS NOT NULL AND $7::double precision IS NOT NULL
              THEN ST_SetSRID(ST_MakePoint($7, $6), 4326)::geography
              ELSE NULL END
       )
       RETURNING id, label, address_line, city, landmark, lat, lng`,
      [
        req.user!.sub,
        data.label,
        data.addressLine,
        data.city,
        data.landmark,
        data.lat ?? null,
        data.lng ?? null,
      ]
    );

    const a = inserted.rows[0];
    res.status(201).json({
      id: a.id,
      label: a.label,
      addressLine: a.address_line,
      city: a.city,
      landmark: a.landmark,
      lat: a.lat !== null ? Number(a.lat) : null,
      lng: a.lng !== null ? Number(a.lng) : null,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to save address',
    });
  }
});

profileRouter.delete('/me/addresses/:id', async (req: AuthenticatedRequest, res) => {
  await query('DELETE FROM saved_addresses WHERE id = $1 AND user_id = $2', [
    req.params.id,
    req.user!.sub,
  ]);
  res.json({ ok: true });
});

const bankAccountSchema = z.object({
  bankName: z.string().min(3).max(120),
  branchName: z.string().min(2).max(120),
  accountHolder: z.string().min(2).max(120),
  accountNumber: z.string().min(6).max(24),
});

profileRouter.post('/me/bank-accounts', async (req: AuthenticatedRequest, res) => {
  try {
    const data = bankAccountSchema.parse(req.body);
    const digits = data.accountNumber.replace(/\s+/g, '');
    const masked =
      digits.length >= 8
        ? `${digits.slice(0, 4)} •••• ${digits.slice(-4)}`
        : `•••• ${digits.slice(-4)}`;

    const inserted = await query<{
      id: string;
      bank_name: string;
      branch_name: string;
      account_holder: string;
      account_number_masked: string;
      is_verified: boolean;
    }>(
      `INSERT INTO bank_accounts (user_id, bank_name, branch_name, account_holder, account_number_masked, is_verified)
       VALUES ($1, $2, $3, $4, $5, TRUE)
       RETURNING id, bank_name, branch_name, account_holder, account_number_masked, is_verified`,
      [req.user!.sub, data.bankName, data.branchName, data.accountHolder, masked]
    );

    const b = inserted.rows[0];
    res.status(201).json({
      id: b.id,
      bankName: b.bank_name,
      branchName: b.branch_name,
      accountHolder: b.account_holder,
      accountNumberMasked: b.account_number_masked,
      isVerified: b.is_verified,
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to add bank account',
    });
  }
});

profileRouter.post('/me/enable-dual-partner', async (req: AuthenticatedRequest, res) => {
  const currentRes = await query<{ role: string }>(
    'SELECT role FROM users WHERE id = $1 LIMIT 1',
    [req.user!.sub]
  );
  const currentRole = currentRes.rows[0]?.role;
  if (!currentRole) {
    res.status(404).json({ error: 'Profile not found.' });
    return;
  }
  if (!['driver', 'merchant', 'partner', 'admin'].includes(currentRole)) {
    res.status(403).json({
      error: 'Sign in through GO dUDe Partner as a Driver or Restaurant Partner first.',
    });
    return;
  }

  if (currentRole === 'driver' || currentRole === 'merchant') {
    await query(
      `UPDATE users SET role = 'partner', updated_at = NOW() WHERE id = $1`,
      [req.user!.sub]
    );
  }

  const profile = await buildFullProfile(req.user!.sub);
  res.json({ ok: true, profile });
});

profileRouter.get('/me/notifications', async (req: AuthenticatedRequest, res) => {
  const rows = await query<{
    id: string;
    booking_id: string | null;
    role_target: string;
    event_type: string;
    title: string;
    body: string;
    data: Record<string, unknown>;
    is_read: boolean;
    created_at: Date;
  }>(
    `SELECT id, booking_id, role_target, event_type, title, body, data, is_read, created_at
     FROM notifications
     WHERE user_id = $1
     ORDER BY created_at DESC
     LIMIT 50`,
    [req.user!.sub]
  );
  res.json({
    notifications: rows.rows.map((n) => ({
      id: n.id,
      bookingId: n.booking_id,
      roleTarget: n.role_target,
      eventType: n.event_type,
      title: n.title,
      body: n.body,
      data: n.data ?? {},
      isRead: Boolean(n.is_read),
      createdAt: new Date(n.created_at).toISOString(),
    })),
  });
});

profileRouter.post('/me/notifications/read', async (req: AuthenticatedRequest, res) => {
  const ids = (req.body as { ids?: string[] })?.ids;
  if (Array.isArray(ids) && ids.length > 0) {
    await query(
      `UPDATE notifications SET is_read = TRUE WHERE user_id = $1 AND id = ANY($2::uuid[])`,
      [req.user!.sub, ids]
    );
  } else {
    await query(
      `UPDATE notifications SET is_read = TRUE WHERE user_id = $1 AND is_read = FALSE`,
      [req.user!.sub]
    );
  }
  res.json({ ok: true });
});
