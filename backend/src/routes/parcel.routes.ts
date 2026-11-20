import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { z } from 'zod';
import { query } from '../db/pool.js';
import { AuthenticatedRequest, requireAuth, requireRole } from '../middleware/auth.js';
import {
  completeParcelDelivery,
  completeParcelReturn,
  confirmParcelPickup,
  createParcelBooking,
  estimateParcelDelivery,
  ExtendedVehicleTierRow,
  getParcelConfig,
  getParcelSecurityCodes,
  getParcelStatusHistory,
  markParcelArrivedAtDestination,
  markParcelDeliveryFailed,
} from '../services/parcel.service.js';

export const parcelRouter = Router();

const otpAttemptLimiter = rateLimit({
  windowMs: 60_000,
  max: 20,
  standardHeaders: true,
  legacyHeaders: false,
});

// Public / authenticated Parcel Configuration & Vehicle Capacity Catalog
parcelRouter.get('/config', async (_req, res) => {
  try {
    const [cfg, vRes] = await Promise.all([
      getParcelConfig(),
      query<ExtendedVehicleTierRow>(
        'SELECT * FROM vehicle_types ORDER BY base_fare_lkr ASC'
      ),
    ]);
    res.json({
      allowedCategories: cfg.allowed_categories,
      maxWeightKg: Number(cfg.max_global_weight_kg),
      maxParcelCount: cfg.max_global_parcel_count,
      maxLengthCm: cfg.max_global_length_cm,
      maxWidthCm: cfg.max_global_width_cm,
      maxHeightCm: cfg.max_global_height_cm,
      baseWeightIncludedKg: Number(cfg.base_weight_included_kg),
      weightSurchargePerKgLKR: cfg.weight_surcharge_per_kg_lkr,
      fragileSurchargeLKR: cfg.fragile_surcharge_lkr,
      extraParcelFeeLKR: cfg.extra_parcel_fee_lkr,
      requirePickupOtp: cfg.require_pickup_otp,
      requireDeliveryOtp: cfg.require_delivery_otp,
      cancelFeeAfterAssignLKR: cfg.cancel_fee_after_assign_lkr,
      savingsPct: Number(cfg.savings_pct ?? 10),
      vehicles: vRes.rows.map((v) => ({
        id: v.id,
        name: v.name,
        supportsParcel: Boolean(v.supports_parcel),
        maxWeightKg: Number(v.max_parcel_weight_kg),
        maxLengthCm: v.max_length_cm,
        maxWidthCm: v.max_width_cm,
        maxHeightCm: v.max_height_cm,
        maxParcelCount: v.max_parcel_count,
        baseFareLKR: v.base_fare_lkr,
        perKmRateLKR: v.per_km_rate_lkr,
        parcelHandlingFeeLKR: v.parcel_handling_fee_lkr,
      })),
    });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to fetch parcel configuration',
    });
  }
});

const parcelEstimateSchema = z.object({
  pickupLat: z.number().min(-90).max(90),
  pickupLng: z.number().min(-180).max(180),
  destLat: z.number().min(-90).max(90),
  destLng: z.number().min(-180).max(180),
  vehicleType: z.string().min(1).max(32).optional(),
  parcelCategory: z.string().min(2).max(80),
  parcelDescription: z.string().min(2).max(400).optional().default('Parcel item'),
  parcelCount: z.number().int().min(1).max(25).optional().default(1),
  weightKg: z.number().positive().max(500),
  lengthCm: z.number().int().positive().max(400).nullable().optional(),
  widthCm: z.number().int().positive().max(400).nullable().optional(),
  heightCm: z.number().int().positive().max(400).nullable().optional(),
  isFragile: z.boolean().optional().default(false),
  handlingPrecautions: z.string().max(250).optional(),
  pickupInstructions: z.string().max(250).optional(),
  promoCode: z.string().max(40).optional(),
});

parcelRouter.post('/estimate', requireAuth, async (req, res) => {
  try {
    const data = parcelEstimateSchema.parse(req.body);
    const quote = await estimateParcelDelivery(data);
    res.json(quote);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to estimate parcel delivery',
    });
  }
});

const createParcelSchema = z.object({
  vehicleType: z.string().min(1).max(32),
  senderName: z.string().trim().min(2).max(80),
  senderPhone: z.string().trim().min(9).max(18),
  pickupAddress: z.string().trim().min(3).max(250),
  pickupLat: z.number().min(-90).max(90),
  pickupLng: z.number().min(-180).max(180),
  pickupInstructions: z.string().max(250).optional(),
  recipientName: z.string().trim().min(2).max(80),
  recipientPhone: z.string().trim().min(9).max(18),
  destinationAddress: z.string().trim().min(3).max(250),
  destLat: z.number().min(-90).max(90),
  destLng: z.number().min(-180).max(180),
  deliveryInstructions: z.string().max(250).optional(),
  parcelCategory: z.string().trim().min(2).max(80),
  parcelDescription: z.string().trim().min(2).max(400),
  parcelCount: z.number().int().min(1).max(25).optional().default(1),
  weightKg: z.number().positive().max(500),
  lengthCm: z.number().int().positive().max(400).nullable().optional(),
  widthCm: z.number().int().positive().max(400).nullable().optional(),
  heightCm: z.number().int().positive().max(400).nullable().optional(),
  isFragile: z.boolean().optional().default(false),
  handlingPrecautions: z.string().max(250).optional(),
  paymentMethod: z.string().min(2).max(60),
  promoCode: z.string().max(40).optional(),
  idempotencyKey: z.string().min(8).max(120).optional(),
  deferPaymentConfirmation: z.boolean().optional().default(false),
});

parcelRouter.post('/', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const data = createParcelSchema.parse(req.body);
    const headerIdem = req.header('idempotency-key')?.trim();
    const idempotencyKey = data.idempotencyKey ?? (headerIdem || undefined);

    const result = await createParcelBooking({
      customerId: req.user!.sub,
      ...data,
      idempotencyKey,
    });
    res.status(result.deduplicated ? 200 : 201).json(result);
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to create parcel booking',
    });
  }
});

parcelRouter.get('/:id/security-codes', requireAuth, async (req: AuthenticatedRequest, res) => {
  try {
    const codes = await getParcelSecurityCodes(String(req.params.id), req.user!.sub);
    res.json(codes);
  } catch (err) {
    res.status(403).json({
      error: err instanceof Error ? err.message : 'Access denied',
    });
  }
});

parcelRouter.get('/:id/history', requireAuth, async (req: AuthenticatedRequest, res) => {
  const bookingId = String(req.params.id);
  const accessRes = await query<{ ok: number }>(
    `SELECT 1 AS ok
     FROM bookings b
     LEFT JOIN drivers d ON d.id = b.driver_id
     WHERE b.id = $1
       AND b.service_type = 'Parcel Delivery'
       AND (b.customer_id = $2 OR d.user_id = $2 OR $3 IN ('admin', 'partner'))
     LIMIT 1`,
    [bookingId, req.user!.sub, req.user!.role]
  );
  if (!accessRes.rows[0]) {
    res.status(403).json({ error: 'Not authorized to view parcel history.' });
    return;
  }
  const history = await getParcelStatusHistory(bookingId);
  res.json({ history });
});

const pickupConfirmSchema = z.object({
  pickupOtp: z.string().min(4).max(8).optional(),
  parcelCondition: z.string().max(200).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
});

parcelRouter.post(
  '/:id/pickup-confirm',
  requireAuth,
  requireRole('driver', 'partner', 'admin'),
  otpAttemptLimiter,
  async (req: AuthenticatedRequest, res) => {
    try {
      const data = pickupConfirmSchema.parse(req.body ?? {});
      const booking = await confirmParcelPickup({
        bookingId: String(req.params.id),
        driverUserId: req.user!.sub,
        ...data,
      });
      res.json({ booking });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to confirm parcel pickup',
      });
    }
  }
);

parcelRouter.post(
  '/:id/arrived-destination',
  requireAuth,
  requireRole('driver', 'partner', 'admin'),
  async (req: AuthenticatedRequest, res) => {
    try {
      const booking = await markParcelArrivedAtDestination({
        bookingId: String(req.params.id),
        driverUserId: req.user!.sub,
      });
      res.json({ booking });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to mark destination arrival',
      });
    }
  }
);

const deliverConfirmSchema = z.object({
  deliveryOtp: z.string().min(4).max(8).optional(),
  recipientVerifiedName: z.string().max(100).optional(),
  paymentMethod: z.string().max(60).optional(),
  lat: z.number().min(-90).max(90).optional(),
  lng: z.number().min(-180).max(180).optional(),
});

parcelRouter.post(
  '/:id/deliver-confirm',
  requireAuth,
  requireRole('driver', 'partner', 'admin'),
  otpAttemptLimiter,
  async (req: AuthenticatedRequest, res) => {
    try {
      const data = deliverConfirmSchema.parse(req.body ?? {});
      const booking = await completeParcelDelivery({
        bookingId: String(req.params.id),
        driverUserId: req.user!.sub,
        ...data,
      });
      res.json({ booking });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to complete parcel delivery',
      });
    }
  }
);

const deliveryFailedSchema = z.object({
  reason: z.string().trim().min(3).max(250),
  initiateReturn: z.boolean().optional().default(false),
});

parcelRouter.post(
  '/:id/delivery-failed',
  requireAuth,
  requireRole('driver', 'partner', 'admin'),
  async (req: AuthenticatedRequest, res) => {
    try {
      const data = deliveryFailedSchema.parse(req.body ?? {});
      const booking = await markParcelDeliveryFailed({
        bookingId: String(req.params.id),
        driverUserId: req.user!.sub,
        reason: data.reason,
        initiateReturn: data.initiateReturn,
      });
      res.json({ booking });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to record delivery failure',
      });
    }
  }
);

parcelRouter.post(
  '/:id/return-complete',
  requireAuth,
  requireRole('driver', 'partner', 'admin'),
  async (req: AuthenticatedRequest, res) => {
    try {
      const notes = (req.body as { notes?: string })?.notes;
      const booking = await completeParcelReturn({
        bookingId: String(req.params.id),
        driverUserId: req.user!.sub,
        notes,
      });
      res.json({ booking });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to complete parcel return',
      });
    }
  }
);

parcelRouter.post(
  '/reorder-preview/:bookingId',
  requireAuth,
  async (req: AuthenticatedRequest, res) => {
    try {
      const bookingId = String(req.params.bookingId).trim();
      const { getBookingByIdForApi } = await import('../services/bookings.service.js');
      const booking = await getBookingByIdForApi(bookingId);
      if (!booking || booking.customerId !== req.user!.sub) {
        res.status(404).json({ error: 'Previous parcel booking not found.' });
        return;
      }
      if (booking.serviceType !== 'Parcel Delivery' || !booking.parcelDetails) {
        res.status(400).json({ error: 'Selected booking is not a parcel delivery.' });
        return;
      }
      if (
        booking.pickupLat === null ||
        booking.pickupLng === null ||
        booking.destLat === null ||
        booking.destLng === null
      ) {
        res.status(400).json({ error: 'Original parcel coordinates are unavailable for reorder.' });
        return;
      }

      const pd = booking.parcelDetails;
      const body = (req.body ?? {}) as {
        vehicleType?: string;
        paymentMethod?: string;
        promoCode?: string;
      };
      const resolvedVehicleType = body.vehicleType?.trim() || booking.vehicleType || 'tuk';
      const warnings: string[] = [];
      let estimate = null;
      try {
        estimate = await estimateParcelDelivery({
          pickupLat: booking.pickupLat,
          pickupLng: booking.pickupLng,
          destLat: booking.destLat,
          destLng: booking.destLng,
          vehicleType: resolvedVehicleType,
          parcelCategory: pd.parcelCategory,
          parcelDescription: pd.parcelDescription,
          parcelCount: pd.parcelCount,
          weightKg: pd.weightKg,
          lengthCm: pd.lengthCm,
          widthCm: pd.widthCm,
          heightCm: pd.heightCm,
          isFragile: pd.isFragile,
          handlingPrecautions: pd.handlingPrecautions,
          pickupInstructions: pd.pickupInstructions,
          promoCode: body.promoCode,
        });
      } catch (err) {
        warnings.push(err instanceof Error ? err.message : 'Unable to validate parcel route right now.');
      }

      res.json({
        ok: true,
        bookingId: booking.id,
        canPlaceOrder: Boolean(estimate?.selectedEstimate),
        warnings,
        parcelTemplate: {
          vehicleType: resolvedVehicleType,
          senderName: pd.senderName,
          senderPhone: pd.senderPhone,
          pickupAddress: booking.pickupAddress,
          pickupLat: booking.pickupLat,
          pickupLng: booking.pickupLng,
          pickupInstructions: pd.pickupInstructions,
          recipientName: pd.recipientName,
          recipientPhone: pd.recipientPhone,
          destinationAddress: booking.destinationAddress,
          destLat: booking.destLat,
          destLng: booking.destLng,
          deliveryInstructions: pd.deliveryInstructions,
          parcelCategory: pd.parcelCategory,
          parcelDescription: pd.parcelDescription,
          parcelCount: pd.parcelCount,
          weightKg: pd.weightKg,
          lengthCm: pd.lengthCm,
          widthCm: pd.widthCm,
          heightCm: pd.heightCm,
          isFragile: pd.isFragile,
          handlingPrecautions: pd.handlingPrecautions,
          paymentMethod: body.paymentMethod?.trim() || booking.paymentMethod,
        },
        estimate,
      });
    } catch (err) {
      res.status(400).json({
        error: err instanceof Error ? err.message : 'Failed to prepare parcel reorder preview',
      });
    }
  }
);
