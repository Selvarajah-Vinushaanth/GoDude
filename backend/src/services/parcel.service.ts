import crypto from 'node:crypto';
import { PoolClient } from 'pg';
import { env } from '../config/env.js';
import { normalizeVehicleCategory } from '../config/vehicles.js';
import { query, withTransaction } from '../db/pool.js';
import { normalizeSriLankaPhone } from './auth.service.js';
import { BookingApiRecord, getBookingByIdForApi } from './bookings.service.js';
import {
  dispatchNextDriverForBooking,
  generateBookingRef,
  getSocketIo,
  releaseDriversToPool,
} from './dispatch.service.js';
import { assertValidGpsCoordinates, computeRoute } from './geo.service.js';
import { recordCompletedTripDrivingSeconds } from './driving_time.service.js';
import { notifyUser } from './notification.service.js';
import {
  captureBookingPayment,
  recordBookingAuthorization,
  resolveInitialPaymentState,
  settleCancelledOrFailedPayment,
} from './payment_lifecycle.service.js';
import {
  calculatePromoDiscount,
  calculateSavingsAllocation,
  isPromoOfferExpired,
  PromoOfferRow,
  VehicleTierRow,
} from './pricing.service.js';

export interface ParcelConfigRow {
  id: string;
  allowed_categories: string[];
  prohibited_keywords: string[];
  max_global_weight_kg: string | number;
  max_global_parcel_count: number;
  max_global_length_cm: number;
  max_global_width_cm: number;
  max_global_height_cm: number;
  base_weight_included_kg: string | number;
  weight_surcharge_per_kg_lkr: number;
  fragile_surcharge_lkr: number;
  extra_parcel_fee_lkr: number;
  min_delivery_fee_lkr: number;
  max_delivery_fee_lkr: number;
  platform_commission_pct: string | number;
  cancel_fee_after_assign_lkr: number;
  peak_multiplier: string | number;
  require_pickup_otp: boolean;
  require_delivery_otp: boolean;
  otp_ttl_minutes: number;
  max_otp_attempts: number;
  enforce_service_zones: boolean;
  savings_pct?: string | number;
}

export interface ExtendedVehicleTierRow extends VehicleTierRow {
  max_parcel_weight_kg: string | number;
  max_length_cm: number;
  max_width_cm: number;
  max_height_cm: number;
  max_parcel_count: number;
  supports_parcel: boolean;
}

export interface ParcelEstimateInput {
  pickupLat: number;
  pickupLng: number;
  destLat: number;
  destLng: number;
  vehicleType?: string;
  parcelCategory: string;
  parcelDescription: string;
  parcelCount: number;
  weightKg: number;
  lengthCm?: number | null;
  widthCm?: number | null;
  heightCm?: number | null;
  isFragile?: boolean;
  handlingPrecautions?: string;
  pickupInstructions?: string;
  promoCode?: string;
}

export interface ParcelVehicleEstimate {
  vehicleType: string;
  name: string;
  compatible: boolean;
  incompatibilityReason: string | null;
  maxWeightKg: number;
  maxParcelCount: number;
  etaMins: number;
  baseFareLKR: number;
  distanceChargeLKR: number;
  parcelHandlingFeeLKR: number;
  weightSurchargeLKR: number;
  fragileSurchargeLKR: number;
  extraParcelFeeLKR: number;
  subtotalLKR: number;
  discountLKR: number;
  totalFareLKR: number;
  platformCommissionLKR: number;
  riderEarningsLKR: number;
  savingsCreditLKR: number;
}

export function validateParcelContactPhone(raw: string, label: string): string {
  const normalized = normalizeSriLankaPhone(raw.trim());
  if (!/^\+94(7\d{8}|[1-9]\d{8})$/.test(normalized)) {
    throw new Error(
      `Invalid ${label} Sri Lankan phone number "${raw}". Enter a valid 10-digit Sri Lankan number (e.g. 0771234567).`
    );
  }
  return normalized;
}

function getOtpCipherKey(): Buffer {
  return crypto.createHash('sha256').update(env.jwtAccessSecret).digest();
}

function encryptOtp(otp: string): string {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', getOtpCipherKey(), iv);
  const enc = Buffer.concat([cipher.update(otp, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${iv.toString('hex')}:${tag.toString('hex')}:${enc.toString('hex')}`;
}

function decryptOtp(payload: string): string {
  const parts = payload.split(':');
  if (parts.length !== 3) return '';
  const [ivHex, tagHex, encHex] = parts;
  const decipher = crypto.createDecipheriv(
    'aes-256-gcm',
    getOtpCipherKey(),
    Buffer.from(ivHex, 'hex')
  );
  decipher.setAuthTag(Buffer.from(tagHex, 'hex'));
  const dec = Buffer.concat([
    decipher.update(Buffer.from(encHex, 'hex')),
    decipher.final(),
  ]);
  return dec.toString('utf8');
}

export function generateParcelOtp(): string {
  return String(crypto.randomInt(100000, 999999));
}

export function hashParcelOtp(bookingId: string, kind: 'pickup' | 'delivery', otp: string): string {
  return crypto
    .createHmac('sha256', env.jwtAccessSecret)
    .update(`${bookingId}:${kind}:${otp.trim()}`)
    .digest('hex');
}

export async function getParcelConfig(client?: PoolClient): Promise<ParcelConfigRow> {
  const runner = client
    ? (sql: string, params: unknown[]) => client.query<ParcelConfigRow>(sql, params)
    : (sql: string, params: unknown[]) => query<ParcelConfigRow>(sql, params);
  const res = await runner(`SELECT * FROM parcel_config WHERE id = 'default' LIMIT 1`, []);
  if (!res.rows[0]) {
    throw new Error('Parcel delivery configuration is missing.');
  }
  return res.rows[0];
}

export async function recordParcelHistory(params: {
  client?: PoolClient;
  bookingId: string;
  fromStage: string | null;
  toStage: string;
  actorUserId?: string | null;
  actorRole: string;
  notes?: string;
  metadata?: Record<string, unknown>;
}): Promise<void> {
  const sql = `
    INSERT INTO parcel_status_history (
      booking_id, from_stage, to_stage, actor_user_id, actor_role, notes, metadata
    ) VALUES ($1, $2, $3, $4, $5, $6, $7::jsonb)
  `;
  const values = [
    params.bookingId,
    params.fromStage,
    params.toStage,
    params.actorUserId ?? null,
    params.actorRole,
    params.notes ?? '',
    JSON.stringify(params.metadata ?? {}),
  ];
  if (params.client) {
    await params.client.query(sql, values);
  } else {
    await query(sql, values);
  }
}

export async function getParcelStatusHistory(bookingId: string) {
  const res = await query<{
    id: string;
    booking_id: string;
    from_stage: string | null;
    to_stage: string;
    actor_user_id: string | null;
    actor_role: string;
    notes: string;
    metadata: Record<string, unknown>;
    created_at: Date;
  }>(
    `SELECT id, booking_id, from_stage, to_stage, actor_user_id, actor_role, notes, metadata, created_at
     FROM parcel_status_history
     WHERE booking_id = $1
     ORDER BY created_at ASC`,
    [bookingId]
  );
  return res.rows.map((r) => ({
    id: r.id,
    bookingId: r.booking_id,
    fromStage: r.from_stage,
    toStage: r.to_stage,
    actorUserId: r.actor_user_id,
    actorRole: r.actor_role,
    notes: r.notes,
    metadata: r.metadata ?? {},
    createdAt: new Date(r.created_at).toISOString(),
  }));
}

async function assertZoneServiceability(
  lat: number,
  lng: number,
  label: string,
  client?: PoolClient
): Promise<void> {
  const runner = client
    ? (sql: string, params: unknown[]) => client.query<{ id: string }>(sql, params)
    : (sql: string, params: unknown[]) => query<{ id: string }>(sql, params);
  const zoneRes = await runner(
    `SELECT id FROM delivery_zones
     WHERE is_active = TRUE
       AND ST_DWithin(
         geom,
         ST_SetSRID(ST_MakePoint($1, $2), 4326)::geography,
         radius_km * 1000.0
       )
     LIMIT 1`,
    [lng, lat]
  );
  if (!zoneRes.rows[0]) {
    throw new Error(`${label} location is outside active parcel delivery zones.`);
  }
}

export function checkVehicleParcelCompatibility(
  vehicle: ExtendedVehicleTierRow,
  input: {
    parcelCount: number;
    weightKg: number;
    lengthCm?: number | null;
    widthCm?: number | null;
    heightCm?: number | null;
  }
): { compatible: boolean; reason: string | null } {
  if (!vehicle.supports_parcel) {
    return { compatible: false, reason: `${vehicle.name} does not support parcel delivery.` };
  }
  const maxW = Number(vehicle.max_parcel_weight_kg);
  if (input.weightKg > maxW) {
    return {
      compatible: false,
      reason: `Parcel weight (${input.weightKg} kg) exceeds ${vehicle.name} maximum capacity (${maxW} kg).`,
    };
  }
  if (input.parcelCount > vehicle.max_parcel_count) {
    return {
      compatible: false,
      reason: `Parcel count (${input.parcelCount}) exceeds ${vehicle.name} limit (${vehicle.max_parcel_count}).`,
    };
  }
  if (input.lengthCm && input.lengthCm > vehicle.max_length_cm) {
    return {
      compatible: false,
      reason: `Parcel length (${input.lengthCm} cm) exceeds ${vehicle.name} limit (${vehicle.max_length_cm} cm).`,
    };
  }
  if (input.widthCm && input.widthCm > vehicle.max_width_cm) {
    return {
      compatible: false,
      reason: `Parcel width (${input.widthCm} cm) exceeds ${vehicle.name} limit (${vehicle.max_width_cm} cm).`,
    };
  }
  if (input.heightCm && input.heightCm > vehicle.max_height_cm) {
    return {
      compatible: false,
      reason: `Parcel height (${input.heightCm} cm) exceeds ${vehicle.name} limit (${vehicle.max_height_cm} cm).`,
    };
  }
  return { compatible: true, reason: null };
}

export async function validateParcelGlobalEligibility(
  input: ParcelEstimateInput,
  cfg: ParcelConfigRow,
  client?: PoolClient
): Promise<void> {
  assertValidGpsCoordinates(input.pickupLat, input.pickupLng, 'pickup');
  assertValidGpsCoordinates(input.destLat, input.destLng, 'destination');

  if (!Number.isFinite(input.weightKg) || input.weightKg <= 0) {
    throw new Error('Parcel weight must be greater than 0 kg.');
  }
  if (!Number.isInteger(input.parcelCount) || input.parcelCount < 1) {
    throw new Error('Number of parcels must be at least 1.');
  }

  const maxW = Number(cfg.max_global_weight_kg);
  if (input.weightKg > maxW) {
    throw new Error(`Parcel weight (${input.weightKg} kg) exceeds maximum allowed limit (${maxW} kg).`);
  }
  if (input.parcelCount > cfg.max_global_parcel_count) {
    throw new Error(`Maximum ${cfg.max_global_parcel_count} parcels allowed per booking.`);
  }
  if (input.lengthCm && (input.lengthCm <= 0 || input.lengthCm > cfg.max_global_length_cm)) {
    throw new Error(`Parcel length must be between 1 and ${cfg.max_global_length_cm} cm.`);
  }
  if (input.widthCm && (input.widthCm <= 0 || input.widthCm > cfg.max_global_width_cm)) {
    throw new Error(`Parcel width must be between 1 and ${cfg.max_global_width_cm} cm.`);
  }
  if (input.heightCm && (input.heightCm <= 0 || input.heightCm > cfg.max_global_height_cm)) {
    throw new Error(`Parcel height must be between 1 and ${cfg.max_global_height_cm} cm.`);
  }

  const allowed = (cfg.allowed_categories ?? []).map((c) => c.toLowerCase());
  if (!allowed.includes(input.parcelCategory.trim().toLowerCase())) {
    throw new Error(
      `Unsupported parcel category "${input.parcelCategory}". Allowed: ${(cfg.allowed_categories ?? []).join(', ')}.`
    );
  }

  const scanText = [
    input.parcelCategory,
    input.parcelDescription,
    input.handlingPrecautions ?? '',
    input.pickupInstructions ?? '',
  ]
    .join(' ')
    .toLowerCase();

  for (const kw of cfg.prohibited_keywords ?? []) {
    const cleanKw = kw.trim().toLowerCase();
    if (cleanKw && scanText.includes(cleanKw)) {
      throw new Error(
        `Prohibited parcel item detected ("${kw}"). Restricted or hazardous items cannot be shipped on GO dUDe.`
      );
    }
  }

  if (cfg.enforce_service_zones) {
    await assertZoneServiceability(input.pickupLat, input.pickupLng, 'Pickup', client);
    await assertZoneServiceability(input.destLat, input.destLng, 'Destination', client);
  }
}

export function calculateVehicleParcelPricing(params: {
  vehicle: ExtendedVehicleTierRow;
  cfg: ParcelConfigRow;
  distanceKm: number;
  weightKg: number;
  parcelCount: number;
  isFragile: boolean;
  promoOffer?: PromoOfferRow | null;
}) {
  const { vehicle, cfg } = params;
  const surge = Number(vehicle.surge_multiplier ?? 1) * Number(cfg.peak_multiplier ?? 1);
  const baseFareLKR = Math.round(vehicle.base_fare_lkr * surge);
  const billableKm = Math.max(0, params.distanceKm - 1.0);
  const distanceChargeLKR = Math.round(billableKm * vehicle.per_km_rate_lkr * surge);
  const parcelHandlingFeeLKR = vehicle.parcel_handling_fee_lkr;

  const extraWeightKg = Math.max(0, params.weightKg - Number(cfg.base_weight_included_kg));
  const weightSurchargeLKR = Math.round(extraWeightKg * cfg.weight_surcharge_per_kg_lkr);
  const fragileSurchargeLKR = params.isFragile ? cfg.fragile_surcharge_lkr : 0;
  const extraParcelFeeLKR =
    params.parcelCount > 1 ? (params.parcelCount - 1) * cfg.extra_parcel_fee_lkr : 0;

  const rawSubtotalLKR =
    baseFareLKR +
    distanceChargeLKR +
    parcelHandlingFeeLKR +
    weightSurchargeLKR +
    fragileSurchargeLKR +
    extraParcelFeeLKR;

  const subtotalLKR = Math.min(
    cfg.max_delivery_fee_lkr,
    Math.max(cfg.min_delivery_fee_lkr, rawSubtotalLKR)
  );
  const discountLKR = calculatePromoDiscount(subtotalLKR, params.promoOffer);
  const totalFareLKR = Math.max(0, subtotalLKR - discountLKR);

  const commissionPct = Math.max(0, Math.min(40, Number(cfg.platform_commission_pct)));
  const platformCommissionLKR = Math.round((totalFareLKR * commissionPct) / 100);
  const riderEarningsLKR = Math.max(0, totalFareLKR - platformCommissionLKR);
  const savingsPct = Math.max(0, Math.min(100, Number(cfg.savings_pct ?? 10)));
  const savings = calculateSavingsAllocation(totalFareLKR, savingsPct);

  return {
    baseFareLKR,
    distanceChargeLKR,
    parcelHandlingFeeLKR,
    weightSurchargeLKR,
    fragileSurchargeLKR,
    extraParcelFeeLKR,
    subtotalLKR,
    discountLKR,
    totalFareLKR,
    platformCommissionLKR,
    riderEarningsLKR,
    savingsCreditLKR: savings.savingsCreditLKR,
  };
}

async function resolvePromoOffer(
  promoCode?: string,
  client?: PoolClient
): Promise<PromoOfferRow | null> {
  if (!promoCode?.trim()) return null;
  const sql = `SELECT id, promo_code, discount_label, min_spend_lkr, max_discount_lkr, valid_until
               FROM promotional_offers WHERE UPPER(promo_code) = UPPER($1)`;
  const res = client
    ? await client.query<PromoOfferRow>(sql, [promoCode.trim()])
    : await query<PromoOfferRow>(sql, [promoCode.trim()]);
  const promo = res.rows[0] ?? null;
  if (!promo) {
    throw new Error(`Promo code "${promoCode.trim()}" is invalid.`);
  }
  if (isPromoOfferExpired(promo.valid_until)) {
    throw new Error(`Promo code "${promo.promo_code}" has expired.`);
  }
  return promo;
}

export async function estimateParcelDelivery(input: ParcelEstimateInput): Promise<{
  distanceKm: number;
  estimatedMinutes: number;
  routeSource: 'google' | 'haversine';
  polyline: Array<{ lat: number; lng: number }>;
  estimates: ParcelVehicleEstimate[];
  selectedEstimate: ParcelVehicleEstimate | null;
}> {
  const cfg = await getParcelConfig();
  await validateParcelGlobalEligibility(input, cfg);

  const [route, vehiclesRes, promoOffer] = await Promise.all([
    computeRoute(input.pickupLat, input.pickupLng, input.destLat, input.destLng),
    query<ExtendedVehicleTierRow>('SELECT * FROM vehicle_types ORDER BY base_fare_lkr ASC', []),
    resolvePromoOffer(input.promoCode),
  ]);

  const estimates: ParcelVehicleEstimate[] = vehiclesRes.rows.map((v) => {
    const compat = checkVehicleParcelCompatibility(v, {
      parcelCount: input.parcelCount,
      weightKg: input.weightKg,
      lengthCm: input.lengthCm,
      widthCm: input.widthCm,
      heightCm: input.heightCm,
    });
    const pricing = calculateVehicleParcelPricing({
      vehicle: v,
      cfg,
      distanceKm: route.distanceKm,
      weightKg: input.weightKg,
      parcelCount: input.parcelCount,
      isFragile: Boolean(input.isFragile),
      promoOffer,
    });
    return {
      vehicleType: v.id,
      name: v.name,
      compatible: compat.compatible,
      incompatibilityReason: compat.reason,
      maxWeightKg: Number(v.max_parcel_weight_kg),
      maxParcelCount: v.max_parcel_count,
      etaMins: route.estimatedMinutes + v.eta_mins,
      ...pricing,
    };
  });

  let selectedEstimate: ParcelVehicleEstimate | null = null;
  if (input.vehicleType) {
    const canonical = normalizeVehicleCategory(input.vehicleType);
    const match = estimates.find((e) => e.vehicleType === canonical) ?? null;
    if (!match) {
      throw new Error(`Unsupported vehicle category: ${canonical}`);
    }
    if (!match.compatible) {
      throw new Error(match.incompatibilityReason || 'Parcel exceeds selected vehicle capacity.');
    }
    selectedEstimate = match;
  }

  return {
    distanceKm: route.distanceKm,
    estimatedMinutes: route.estimatedMinutes,
    routeSource: route.source,
    polyline: route.polyline,
    estimates,
    selectedEstimate,
  };
}

export async function createParcelBooking(params: {
  customerId: string;
  vehicleType: string;
  senderName: string;
  senderPhone: string;
  pickupAddress: string;
  pickupLat: number;
  pickupLng: number;
  pickupInstructions?: string;
  recipientName: string;
  recipientPhone: string;
  destinationAddress: string;
  destLat: number;
  destLng: number;
  deliveryInstructions?: string;
  parcelCategory: string;
  parcelDescription: string;
  parcelCount: number;
  weightKg: number;
  lengthCm?: number | null;
  widthCm?: number | null;
  heightCm?: number | null;
  isFragile?: boolean;
  handlingPrecautions?: string;
  paymentMethod: string;
  promoCode?: string;
  idempotencyKey?: string;
  deferPaymentConfirmation?: boolean;
}): Promise<{
  booking: BookingApiRecord;
  pickupOtp: string;
  deliveryOtp: string;
  dispatchedDriversCount: number;
  matchedRadiusKm: number;
  noDriverReason: string | null;
  deduplicated: boolean;
}> {
  const canonicalVehicleType = normalizeVehicleCategory(params.vehicleType);
  const senderPhone = validateParcelContactPhone(params.senderPhone, 'sender pickup');
  const recipientPhone = validateParcelContactPhone(params.recipientPhone, 'recipient');

  const cleanIdem = params.idempotencyKey?.trim() || null;
  if (cleanIdem) {
    const existingRes = await query<{
      id: string;
      search_radius_km: number | null;
      no_driver_reason: string | null;
      pickup_otp_enc: string;
      delivery_otp_enc: string;
    }>(
      `SELECT b.id, b.search_radius_km, b.no_driver_reason, pd.pickup_otp_enc, pd.delivery_otp_enc
       FROM bookings b
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.customer_id = $1 AND b.idempotency_key = $2
       LIMIT 1`,
      [params.customerId, cleanIdem]
    );
    if (existingRes.rows[0]) {
      const booking = (await getBookingByIdForApi(existingRes.rows[0].id))!;
      return {
        booking,
        pickupOtp: decryptOtp(existingRes.rows[0].pickup_otp_enc),
        deliveryOtp: decryptOtp(existingRes.rows[0].delivery_otp_enc),
        dispatchedDriversCount: booking.driverId ? 1 : 0,
        matchedRadiusKm: Number(existingRes.rows[0].search_radius_km ?? env.dispatchRadiiKm[0]),
        noDriverReason: existingRes.rows[0].no_driver_reason ?? null,
        deduplicated: true,
      };
    }
  }

  const bookingId = generateBookingRef('PAR');
  const pickupOtp = generateParcelOtp();
  const deliveryOtp = generateParcelOtp();

  await withTransaction(async (client) => {
    const cfg = await getParcelConfig(client);
    await validateParcelGlobalEligibility(
      {
        pickupLat: params.pickupLat,
        pickupLng: params.pickupLng,
        destLat: params.destLat,
        destLng: params.destLng,
        vehicleType: canonicalVehicleType,
        parcelCategory: params.parcelCategory,
        parcelDescription: params.parcelDescription,
        parcelCount: params.parcelCount,
        weightKg: params.weightKg,
        lengthCm: params.lengthCm,
        widthCm: params.widthCm,
        heightCm: params.heightCm,
        isFragile: params.isFragile,
        handlingPrecautions: params.handlingPrecautions,
        pickupInstructions: params.pickupInstructions,
        promoCode: params.promoCode,
      },
      cfg,
      client
    );

    const vRes = await client.query<ExtendedVehicleTierRow>(
      'SELECT * FROM vehicle_types WHERE id = $1',
      [canonicalVehicleType]
    );
    const vehicle = vRes.rows[0];
    if (!vehicle) {
      throw new Error(`Unsupported vehicle category: ${canonicalVehicleType}`);
    }
    const compat = checkVehicleParcelCompatibility(vehicle, {
      parcelCount: params.parcelCount,
      weightKg: params.weightKg,
      lengthCm: params.lengthCm,
      widthCm: params.widthCm,
      heightCm: params.heightCm,
    });
    if (!compat.compatible) {
      throw new Error(compat.reason || 'Parcel exceeds selected vehicle capacity.');
    }

    const promoOffer = await resolvePromoOffer(params.promoCode, client);
    const route = await computeRoute(
      params.pickupLat,
      params.pickupLng,
      params.destLat,
      params.destLng
    );
    const pricing = calculateVehicleParcelPricing({
      vehicle,
      cfg,
      distanceKm: route.distanceKm,
      weightKg: params.weightKg,
      parcelCount: params.parcelCount,
      isFragile: Boolean(params.isFragile),
      promoOffer,
    });

    const initialPay = resolveInitialPaymentState({
      paymentMethod: params.paymentMethod,
      bookingMode: 'p2p',
      deferPaymentConfirmation: params.deferPaymentConfirmation,
      isDelivery: true,
    });
    const payStatus = initialPay.bookingPaymentStatus;

    const title = `Courier · ${vehicle.name}`;
    const subtitle = `${params.pickupAddress.split(',')[0]} → ${params.destinationAddress.split(',')[0]}`;
    const parcelSummary = [
      `Category: ${params.parcelCategory} (${params.parcelCount}x, ${params.weightKg} kg)`,
      `Recipient: ${params.recipientName.trim()} (${recipientPhone})`,
      params.isFragile ? 'Handling: FRAGILE' : 'Handling: Standard',
      `Route: ${route.distanceKm} km (~${route.estimatedMinutes} mins)`,
    ];
    const initialRadiusKm = env.dispatchRadiiKm[0] ?? 2;
    const pickupHash = hashParcelOtp(bookingId, 'pickup', pickupOtp);
    const deliveryHash = hashParcelOtp(bookingId, 'delivery', deliveryOtp);
    const otpTtlMins = Math.max(30, cfg.otp_ttl_minutes);

    await client.query(
      `INSERT INTO bookings (
        id, customer_id, service_type, booking_mode, title, subtitle, status, progress_step,
        payment_method, payment_status, pickup_address, pickup_lat, pickup_lng,
        destination_address, dest_lat, dest_lng, vehicle_type, parcel_note, route_polyline,
        subtotal_lkr, delivery_or_service_fee_lkr, service_fee_lkr, discount_lkr, total_paid_lkr,
        savings_earned_lkr, rider_earnings_lkr, platform_commission_lkr,
        eta_mins, estimated_distance_km, items_summary, idempotency_key, search_radius_km
      ) VALUES (
        $1, $2, 'Parcel Delivery', 'p2p', $3, $4, 'Searching', 1,
        $5, $6, $7, $8, $9,
        $10, $11, $12, $13, $14, $15::jsonb,
        $16, $17, $18, $19, $20,
        $21, $22, $23,
        $24, $25, $26::jsonb, $27, $28
      )`,
      [
        bookingId,
        params.customerId,
        title,
        subtitle,
        params.paymentMethod,
        payStatus,
        params.pickupAddress.trim(),
        params.pickupLat,
        params.pickupLng,
        params.destinationAddress.trim(),
        params.destLat,
        params.destLng,
        canonicalVehicleType,
        params.parcelDescription.trim(),
        JSON.stringify(route.polyline),
        pricing.baseFareLKR + pricing.distanceChargeLKR,
        pricing.parcelHandlingFeeLKR +
        pricing.weightSurchargeLKR +
        pricing.fragileSurchargeLKR +
        pricing.extraParcelFeeLKR,
        pricing.weightSurchargeLKR + pricing.fragileSurchargeLKR + pricing.extraParcelFeeLKR,
        pricing.discountLKR,
        pricing.totalFareLKR,
        pricing.savingsCreditLKR,
        pricing.riderEarningsLKR,
        pricing.platformCommissionLKR,
        route.estimatedMinutes,
        route.distanceKm,
        JSON.stringify(parcelSummary),
        cleanIdem,
        initialRadiusKm,
      ]
    );

    await client.query(
      `INSERT INTO parcel_deliveries (
        booking_id, sender_name, sender_phone, pickup_instructions,
        recipient_name, recipient_phone, delivery_instructions,
        parcel_category, parcel_description, parcel_count, weight_kg,
        length_cm, width_cm, height_cm, is_fragile, handling_precautions,
        lifecycle_stage, pickup_otp_hash, pickup_otp_enc, pickup_otp_expires_at,
        delivery_otp_hash, delivery_otp_enc, delivery_otp_expires_at,
        pricing_snapshot
      ) VALUES (
        $1, $2, $3, $4,
        $5, $6, $7,
        $8, $9, $10, $11,
        $12, $13, $14, $15, $16,
        'SEARCHING_FOR_RIDER',
        $17, $18, NOW() + ($19 || ' minutes')::interval,
        $20, $21, NOW() + ($19 || ' minutes')::interval,
        $22::jsonb
      )`,
      [
        bookingId,
        params.senderName.trim(),
        senderPhone,
        (params.pickupInstructions ?? '').trim(),
        params.recipientName.trim(),
        recipientPhone,
        (params.deliveryInstructions ?? '').trim(),
        params.parcelCategory.trim(),
        params.parcelDescription.trim(),
        params.parcelCount,
        params.weightKg,
        params.lengthCm ?? null,
        params.widthCm ?? null,
        params.heightCm ?? null,
        Boolean(params.isFragile),
        (params.handlingPrecautions ?? '').trim(),
        pickupHash,
        encryptOtp(pickupOtp),
        String(otpTtlMins),
        deliveryHash,
        encryptOtp(deliveryOtp),
        JSON.stringify(pricing),
      ]
    );

    await recordBookingAuthorization(client, {
      bookingId,
      userId: params.customerId,
      paymentMethod: params.paymentMethod,
      amountLkr: pricing.totalFareLKR,
      bookingMode: 'p2p',
      deferPaymentConfirmation: params.deferPaymentConfirmation,
      isDelivery: true,
    });

    await recordParcelHistory({
      client,
      bookingId,
      fromStage: 'BOOKING_CREATED',
      toStage: 'SEARCHING_FOR_RIDER',
      actorUserId: params.customerId,
      actorRole: 'customer',
      notes: 'Parcel delivery booking created and dispatched to nearby compatible riders.',
    });
  });

  const dispatchResult = params.deferPaymentConfirmation
    ? { dispatched: false, matchedRadiusKm: env.dispatchRadiiKm[0] ?? 2, noDriverReason: 'Awaiting payment confirmation' }
    : await dispatchNextDriverForBooking(bookingId);

  const booking = (await getBookingByIdForApi(bookingId))!;
  getSocketIo()?.to(`user:${params.customerId}`).emit('booking:status:updated', booking);
  void notifyUser({
    userId: params.customerId,
    bookingId,
    roleTarget: 'customer',
    eventType: 'parcel_created',
    title: 'Parcel Booking Confirmed',
    body: `Courier ${bookingId} created. Share Pickup OTP ${pickupOtp} with the rider upon arrival.`,
    data: { bookingId },
  });

  return {
    booking,
    pickupOtp,
    deliveryOtp,
    dispatchedDriversCount: dispatchResult.dispatched ? 1 : 0,
    matchedRadiusKm: dispatchResult.matchedRadiusKm,
    noDriverReason: dispatchResult.noDriverReason,
    deduplicated: false,
  };
}

export async function getParcelSecurityCodes(
  bookingId: string,
  userId: string
): Promise<{
  bookingId: string;
  pickupOtp: string;
  deliveryOtp: string;
  pickupVerifiedAt: string | null;
  deliveryVerifiedAt: string | null;
}> {
  const res = await query<{
    customer_id: string;
    pickup_otp_enc: string;
    delivery_otp_enc: string;
    pickup_verified_at: Date | null;
    delivery_verified_at: Date | null;
  }>(
    `SELECT b.customer_id, pd.pickup_otp_enc, pd.delivery_otp_enc, pd.pickup_verified_at, pd.delivery_verified_at
     FROM bookings b
     JOIN parcel_deliveries pd ON pd.booking_id = b.id
     WHERE b.id = $1`,
    [bookingId]
  );
  const row = res.rows[0];
  if (!row || row.customer_id !== userId) {
    throw new Error('Parcel security codes not accessible.');
  }
  return {
    bookingId,
    pickupOtp: decryptOtp(row.pickup_otp_enc),
    deliveryOtp: decryptOtp(row.delivery_otp_enc),
    pickupVerifiedAt: row.pickup_verified_at ? new Date(row.pickup_verified_at).toISOString() : null,
    deliveryVerifiedAt: row.delivery_verified_at
      ? new Date(row.delivery_verified_at).toISOString()
      : null,
  };
}

async function confirmParcelPickupInner(params: {
  bookingId: string;
  driverUserId: string;
  pickupOtp?: string;
  parcelCondition?: string;
  lat?: number;
  lng?: number;
}): Promise<
  | { ok: true; row: { id: string; customer_id: string; driver_id: string } }
  | { ok: false; otpError: string }
> {
  return withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      status: string;
      dest_lat: number | null;
      dest_lng: number | null;
      lifecycle_stage: string;
      pickup_otp_hash: string;
      pickup_otp_expires_at: Date;
      pickup_otp_attempts: number;
      pickup_verified_at: Date | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.status, b.dest_lat, b.dest_lng,
              pd.lifecycle_stage, pd.pickup_otp_hash, pd.pickup_otp_expires_at,
              pd.pickup_otp_attempts, pd.pickup_verified_at
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.id = $1 AND d.user_id = $2 AND b.service_type = 'Parcel Delivery'
       FOR UPDATE OF b, pd`,
      [params.bookingId, params.driverUserId]
    );
    const row = res.rows[0];
    if (!row) {
      throw new Error('Parcel delivery not found for this rider.');
    }
    if (row.status !== 'Arrived') {
      throw new Error(
        `Rider must mark arrival at pickup before collecting parcel (current status: "${row.status}").`
      );
    }

    const cfg = await getParcelConfig(client);
    if (cfg.require_pickup_otp && !row.pickup_verified_at) {
      if (row.pickup_otp_attempts >= cfg.max_otp_attempts) {
        throw new Error('Maximum pickup OTP verification attempts exceeded.');
      }
      if (new Date(row.pickup_otp_expires_at).getTime() < Date.now()) {
        throw new Error('Pickup OTP has expired.');
      }
      const otp = (params.pickupOtp ?? '').trim();
      const submittedHash = hashParcelOtp(row.id, 'pickup', otp);
      const valid =
        otp.length > 0 &&
        crypto.timingSafeEqual(Buffer.from(submittedHash), Buffer.from(row.pickup_otp_hash));
      if (!valid) {
        await client.query(
          `UPDATE parcel_deliveries
           SET pickup_otp_attempts = pickup_otp_attempts + 1, updated_at = NOW()
           WHERE booking_id = $1`,
          [row.id]
        );
        return {
          ok: false as const,
          otpError: 'Invalid pickup OTP. Request the 6-digit code from the sender.',
        };
      }
    }

    let nextEta = 10;
    if (
      params.lat !== undefined &&
      params.lng !== undefined &&
      row.dest_lat !== null &&
      row.dest_lng !== null
    ) {
      assertValidGpsCoordinates(params.lat, params.lng, 'pickup verification GPS');
      const r = await computeRoute(params.lat, params.lng, Number(row.dest_lat), Number(row.dest_lng));
      nextEta = r.estimatedMinutes;
    }

    await client.query(
      `UPDATE parcel_deliveries
       SET pickup_verified_at = COALESCE(pickup_verified_at, NOW()),
           pickup_verified_lat = COALESCE($2, pickup_verified_lat),
           pickup_verified_lng = COALESCE($3, pickup_verified_lng),
           parcel_condition = CASE WHEN $4 != '' THEN $4 ELSE parcel_condition END,
           lifecycle_stage = 'IN_TRANSIT',
           updated_at = NOW()
       WHERE booking_id = $1`,
      [row.id, params.lat ?? null, params.lng ?? null, (params.parcelCondition ?? '').trim()]
    );

    await client.query(
      `UPDATE bookings
       SET status = 'On the Way',
           progress_step = 4,
           started_at = NOW(),
           picked_up_at = NOW(),
           eta_mins = $2,
           updated_at = NOW()
       WHERE id = $1`,
      [row.id, nextEta]
    );

    await releaseDriversToPool([row.driver_id], client);

    await recordParcelHistory({
      client,
      bookingId: row.id,
      fromStage: row.lifecycle_stage,
      toStage: 'PARCEL_PICKED_UP',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: `Parcel collected${params.parcelCondition ? ` (condition: ${params.parcelCondition})` : ''}.`,
    });

    return { ok: true as const, row };
  });
}

export async function confirmParcelPickup(params: {
  bookingId: string;
  driverUserId: string;
  pickupOtp?: string;
  parcelCondition?: string;
  lat?: number;
  lng?: number;
}): Promise<BookingApiRecord> {
  const result = await confirmParcelPickupInner(params);
  if (!result.ok) {
    throw new Error(result.otpError);
  }
  const updated = result.row;
  await releaseDriversToPool([updated.driver_id]).catch(() => { });

  const apiBooking = (await getBookingByIdForApi(updated.id))!;
  const io = getSocketIo();
  io?.to(`booking:${updated.id}`).emit('booking:status:updated', apiBooking);
  io?.to(`user:${updated.customer_id}`).emit('booking:status:updated', apiBooking);
  io?.to(`driver:${updated.driver_id}`).emit('booking:status:updated', apiBooking);

  void notifyUser({
    userId: updated.customer_id,
    bookingId: updated.id,
    roleTarget: 'customer',
    eventType: 'parcel_picked_up',
    title: 'Parcel Collected',
    body: `Your parcel ${updated.id} has been collected and is now in transit.`,
    data: { bookingId: updated.id },
  });

  return apiBooking;
}

export async function markParcelArrivedAtDestination(params: {
  bookingId: string;
  driverUserId: string;
}): Promise<BookingApiRecord> {
  const row = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      status: string;
      lifecycle_stage: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.status, pd.lifecycle_stage
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.id = $1 AND d.user_id = $2 AND b.service_type = 'Parcel Delivery'
       FOR UPDATE OF pd`,
      [params.bookingId, params.driverUserId]
    );
    const r = res.rows[0];
    if (!r) throw new Error('Parcel delivery not found for this rider.');
    if (r.status !== 'On the Way') {
      throw new Error(`Parcel must be In Transit ("On the Way") to mark destination arrival.`);
    }

    await client.query(
      `UPDATE parcel_deliveries
       SET arrived_at_dest_at = COALESCE(arrived_at_dest_at, NOW()),
           lifecycle_stage = 'ARRIVED_AT_DESTINATION',
           updated_at = NOW()
       WHERE booking_id = $1`,
      [r.id]
    );

    await client.query(`UPDATE bookings SET eta_mins = 1, updated_at = NOW() WHERE id = $1`, [r.id]);

    await recordParcelHistory({
      client,
      bookingId: r.id,
      fromStage: r.lifecycle_stage,
      toStage: 'ARRIVED_AT_DESTINATION',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: 'Rider arrived at recipient destination. Ready for OTP verification.',
    });
    return r;
  });

  const apiBooking = (await getBookingByIdForApi(row.id))!;
  const io = getSocketIo();
  io?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
  io?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
  void notifyUser({
    userId: row.customer_id,
    bookingId: row.id,
    roleTarget: 'customer',
    eventType: 'parcel_arrived_destination',
    title: 'Rider Arrived at Destination',
    body: `Rider has arrived at the delivery destination for ${row.id}. Share the Delivery OTP to complete handover.`,
    data: { bookingId: row.id },
  });
  return apiBooking;
}

async function completeParcelDeliveryInner(params: {
  bookingId: string;
  driverUserId: string;
  deliveryOtp?: string;
  recipientVerifiedName?: string;
  paymentMethod?: string;
  lat?: number;
  lng?: number;
}) {
  return withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      status: string;
      payment_method: string;
      subtotal_lkr: number;
      total_paid_lkr: number;
      savings_earned_lkr: number;
      rider_earnings_lkr: number;
      platform_commission_lkr: number;
      started_at: Date | null;
      lifecycle_stage: string;
      delivery_otp_hash: string;
      delivery_otp_expires_at: Date;
      delivery_otp_attempts: number;
      delivery_verified_at: Date | null;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.status, b.payment_method,
              b.subtotal_lkr, b.total_paid_lkr, b.savings_earned_lkr,
              b.rider_earnings_lkr, b.platform_commission_lkr, b.started_at,
              pd.lifecycle_stage, pd.delivery_otp_hash, pd.delivery_otp_expires_at,
              pd.delivery_otp_attempts, pd.delivery_verified_at
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.id = $1 AND d.user_id = $2 AND b.service_type = 'Parcel Delivery'
       FOR UPDATE OF b, pd`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) {
      throw new Error('Parcel booking not found for this rider.');
    }
    if (b.status === 'Delivered' || b.delivery_verified_at) {
      throw new Error('Parcel delivery has already been completed.');
    }
    if (b.status !== 'On the Way') {
      throw new Error(`Cannot complete parcel in status "${b.status}". Parcel must be collected first.`);
    }

    const cfg = await getParcelConfig(client);
    if (cfg.require_delivery_otp) {
      if (b.delivery_otp_attempts >= cfg.max_otp_attempts) {
        throw new Error('Maximum delivery OTP attempts exceeded. Report delivery failure or escalate to support.');
      }
      if (new Date(b.delivery_otp_expires_at).getTime() < Date.now()) {
        throw new Error('Delivery OTP has expired.');
      }
      const otp = (params.deliveryOtp ?? '').trim();
      const submittedHash = hashParcelOtp(b.id, 'delivery', otp);
      const valid =
        otp.length > 0 &&
        crypto.timingSafeEqual(Buffer.from(submittedHash), Buffer.from(b.delivery_otp_hash));
      if (!valid) {
        await client.query(
          `UPDATE parcel_deliveries
           SET delivery_otp_attempts = delivery_otp_attempts + 1, updated_at = NOW()
           WHERE booking_id = $1`,
          [b.id]
        );
        return {
          ok: false as const,
          otpError: 'Invalid delivery OTP. Verify the 6-digit recipient code.',
        };
      }
    }

    const elapsedSeconds = b.started_at
      ? Math.max(0, Math.round((Date.now() - new Date(b.started_at).getTime()) / 1000))
      : 0;
    const payMethod = params.paymentMethod || b.payment_method;
    const commissionPct = Math.max(0, Math.min(40, Number(cfg.platform_commission_pct)));
    const commissionLkr =
      b.platform_commission_lkr > 0
        ? b.platform_commission_lkr
        : Math.round((b.total_paid_lkr * commissionPct) / 100);
    const riderEarnings =
      b.rider_earnings_lkr > 0 ? b.rider_earnings_lkr : Math.max(0, b.total_paid_lkr - commissionLkr);

    await client.query(
      `UPDATE parcel_deliveries
       SET delivery_verified_at = NOW(),
           delivery_verified_lat = COALESCE($2, delivery_verified_lat),
           delivery_verified_lng = COALESCE($3, delivery_verified_lng),
           recipient_verified_name = CASE WHEN $4 != '' THEN $4 ELSE recipient_verified_name END,
           lifecycle_stage = 'DELIVERED',
           updated_at = NOW()
       WHERE booking_id = $1`,
      [b.id, params.lat ?? null, params.lng ?? null, (params.recipientVerifiedName ?? '').trim()]
    );

    await client.query(
      `UPDATE bookings
       SET status = 'Delivered',
           progress_step = 5,
           eta_mins = 0,
           elapsed_seconds = $2,
           rider_earnings_lkr = $3,
           platform_commission_lkr = $4,
           completed_at = NOW(),
           updated_at = NOW()
       WHERE id = $1`,
      [b.id, elapsedSeconds, riderEarnings, commissionLkr]
    );

    await client.query(
      `UPDATE drivers SET total_trips = total_trips + 1, updated_at = NOW() WHERE id = $1`,
      [b.driver_id]
    );
    const drivingLimit = await recordCompletedTripDrivingSeconds(
      client,
      b.driver_id,
      elapsedSeconds
    );
    await releaseDriversToPool([b.driver_id], client);

    const savingsPct = Math.max(0, Math.min(100, Number(cfg.savings_pct ?? 10)));
    await captureBookingPayment(client, {
      bookingId: b.id,
      userId: b.customer_id,
      driverId: b.driver_id,
      paymentMethod: payMethod,
      totalAmountLkr: b.total_paid_lkr,
      riderEarningsLkr: riderEarnings,
      serviceType: 'Parcel Delivery',
      bookingTitle: 'Parcel Delivery',
      savingsEligibleAmountLkr: b.total_paid_lkr,
      savingsEarnedLkr: b.savings_earned_lkr,
      savingsPct,
    });

    await recordParcelHistory({
      client,
      bookingId: b.id,
      fromStage: b.lifecycle_stage,
      toStage: 'DELIVERED',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: `Delivered successfully (OTP verified). Rider earnings: LKR ${riderEarnings}.`,
    });

    return {
      ok: true as const,
      completed: b,
      drivingLimitReached: drivingLimit.limitReached,
      offlineCooldownUntil: drivingLimit.offlineCooldownUntil,
    };
  });
}

export async function completeParcelDelivery(params: {
  bookingId: string;
  driverUserId: string;
  deliveryOtp?: string;
  recipientVerifiedName?: string;
  paymentMethod?: string;
  lat?: number;
  lng?: number;
}): Promise<BookingApiRecord> {
  const result = await completeParcelDeliveryInner(params);
  if (!result.ok) {
    throw new Error(result.otpError);
  }
  const completed = result.completed;

  await releaseDriversToPool([completed.driver_id]).catch(() => { });
  if (result.drivingLimitReached) {
    getSocketIo()
      ?.to(`driver:${completed.driver_id}`)
      .emit('driver:driving_limit_reached', {
        driverId: completed.driver_id,
        cooldownUntil: result.offlineCooldownUntil?.toISOString() ?? null,
      });
    void notifyUser({
      userId: params.driverUserId,
      bookingId: completed.id,
      roleTarget: 'driver',
      eventType: 'driving_limit_reached',
      title: '12-Hour Driving Limit Reached',
      body: 'For your safety, you have been placed offline for a mandatory 6-hour rest period.',
    });
  }

  const apiBooking = (await getBookingByIdForApi(completed.id))!;
  const io = getSocketIo();
  io?.to(`booking:${completed.id}`).emit('booking:status:updated', apiBooking);
  io?.to(`user:${completed.customer_id}`).emit('booking:status:updated', apiBooking);
  io?.to(`user:${params.driverUserId}`).emit('booking:status:updated', apiBooking);
  io?.to(`driver:${completed.driver_id}`).emit('booking:status:updated', apiBooking);

  void notifyUser({
    userId: completed.customer_id,
    bookingId: completed.id,
    roleTarget: 'customer',
    eventType: 'parcel_delivered',
    title: 'Parcel Delivered',
    body: `Your parcel ${completed.id} has been delivered cleanly with recipient OTP verification.`,
    data: { bookingId: completed.id },
  });

  return apiBooking;
}

export async function markParcelDeliveryFailed(params: {
  bookingId: string;
  driverUserId: string;
  reason: string;
  initiateReturn?: boolean;
}): Promise<BookingApiRecord> {
  const row = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      status: string;
      lifecycle_stage: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.status, pd.lifecycle_stage
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.id = $1 AND d.user_id = $2 AND b.service_type = 'Parcel Delivery'
       FOR UPDATE OF b, pd`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) throw new Error('Parcel delivery not found for this rider.');
    if (b.status === 'Delivered' || b.status === 'Completed' || b.status === 'Cancelled') {
      throw new Error(`Cannot report delivery failure in terminal status "${b.status}".`);
    }

    const nextStatus = params.initiateReturn ? 'Return Initiated' : 'Delivery Failed';
    const nextStage = params.initiateReturn ? 'RETURN_INITIATED' : 'DELIVERY_FAILED';

    await client.query(
      `UPDATE parcel_deliveries
       SET failure_reason = $2,
           failed_at = NOW(),
           return_reason = CASE WHEN $3 THEN $2 ELSE return_reason END,
           return_initiated_at = CASE WHEN $3 THEN NOW() ELSE return_initiated_at END,
           lifecycle_stage = $4,
           updated_at = NOW()
       WHERE booking_id = $1`,
      [b.id, params.reason.trim(), Boolean(params.initiateReturn), nextStage]
    );

    await client.query(
      `UPDATE bookings
       SET status = $2, eta_mins = 0, updated_at = NOW()
       WHERE id = $1`,
      [b.id, nextStatus]
    );

    if (!params.initiateReturn) {
      await releaseDriversToPool([b.driver_id], client);
    }

    await recordParcelHistory({
      client,
      bookingId: b.id,
      fromStage: b.lifecycle_stage,
      toStage: nextStage,
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: params.reason.trim(),
    });
    return { ...b, nextStatus };
  });

  if (!params.initiateReturn) {
    await releaseDriversToPool([row.driver_id]).catch(() => { });
  }

  const apiBooking = (await getBookingByIdForApi(row.id))!;
  const io = getSocketIo();
  io?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
  io?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
  void notifyUser({
    userId: row.customer_id,
    bookingId: row.id,
    roleTarget: 'customer',
    eventType: 'parcel_delivery_failed',
    title: row.nextStatus,
    body: `Delivery issue reported for ${row.id}: ${params.reason.trim()}.`,
    data: { bookingId: row.id },
  });
  return apiBooking;
}

export async function completeParcelReturn(params: {
  bookingId: string;
  driverUserId: string;
  notes?: string;
}): Promise<BookingApiRecord> {
  const row = await withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      customer_id: string;
      driver_id: string;
      status: string;
      total_paid_lkr: number;
      payment_method: string;
      lifecycle_stage: string;
    }>(
      `SELECT b.id, b.customer_id, b.driver_id, b.status, b.total_paid_lkr, b.payment_method, pd.lifecycle_stage
       FROM bookings b
       JOIN drivers d ON d.id = b.driver_id
       JOIN parcel_deliveries pd ON pd.booking_id = b.id
       WHERE b.id = $1 AND d.user_id = $2 AND b.service_type = 'Parcel Delivery'
       FOR UPDATE OF b, pd`,
      [params.bookingId, params.driverUserId]
    );
    const b = res.rows[0];
    if (!b) throw new Error('Parcel delivery not found for this rider.');
    if (b.status !== 'Delivery Failed' && b.status !== 'Return Initiated') {
      throw new Error(`Parcel must be in "Delivery Failed" or "Return Initiated" to complete return.`);
    }

    await client.query(
      `UPDATE parcel_deliveries
       SET returned_at = NOW(),
           lifecycle_stage = 'RETURNED_TO_SENDER',
           updated_at = NOW()
       WHERE booking_id = $1`,
      [b.id]
    );
    await client.query(
      `UPDATE bookings SET status = 'Returned to Sender', eta_mins = 0, updated_at = NOW() WHERE id = $1`,
      [b.id]
    );
    await settleCancelledOrFailedPayment(client, {
      bookingId: b.id,
      totalAmountLkr: b.total_paid_lkr,
      cancellationFeeLkr: 0,
      paymentMethod: b.payment_method,
      reasonNote: params.notes ?? 'Parcel returned to sender after failed delivery; authorization released.',
    });
    await releaseDriversToPool([b.driver_id], client);

    await recordParcelHistory({
      client,
      bookingId: b.id,
      fromStage: b.lifecycle_stage,
      toStage: 'RETURNED_TO_SENDER',
      actorUserId: params.driverUserId,
      actorRole: 'driver',
      notes: params.notes ?? 'Parcel safely returned to sender.',
    });
    return b;
  });

  await releaseDriversToPool([row.driver_id]).catch(() => { });
  const apiBooking = (await getBookingByIdForApi(row.id))!;
  getSocketIo()?.to(`booking:${row.id}`).emit('booking:status:updated', apiBooking);
  getSocketIo()?.to(`user:${row.customer_id}`).emit('booking:status:updated', apiBooking);
  return apiBooking;
}
