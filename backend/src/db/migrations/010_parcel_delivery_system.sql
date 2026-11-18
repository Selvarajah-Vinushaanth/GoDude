-- Production Parcel Delivery System Schema Upgrades (Safe on top of 001..009)

-- 1. Extend bookings CHECK constraint and financial breakdown columns
DO $$
BEGIN
  ALTER TABLE bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
  ALTER TABLE bookings ADD CONSTRAINT bookings_status_check
    CHECK (status IN (
      'Searching', 'Confirmed', 'Preparing', 'Ready for Pickup',
      'Rider Assigned', 'Arrived', 'On the Way',
      'Delivery Failed', 'Return Initiated', 'Returned to Sender',
      'Delivered', 'Completed', 'Cancelled'
    ));
END $$;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS rider_earnings_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS platform_commission_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS cancellation_fee_lkr INTEGER NOT NULL DEFAULT 0;

-- 2. Extend vehicle_types with configurable parcel capacity & compatibility rules
ALTER TABLE vehicle_types
  ADD COLUMN IF NOT EXISTS max_parcel_weight_kg NUMERIC(6, 2) NOT NULL DEFAULT 25.0,
  ADD COLUMN IF NOT EXISTS max_length_cm INTEGER NOT NULL DEFAULT 60,
  ADD COLUMN IF NOT EXISTS max_width_cm INTEGER NOT NULL DEFAULT 50,
  ADD COLUMN IF NOT EXISTS max_height_cm INTEGER NOT NULL DEFAULT 40,
  ADD COLUMN IF NOT EXISTS max_parcel_count INTEGER NOT NULL DEFAULT 3,
  ADD COLUMN IF NOT EXISTS supports_parcel BOOLEAN NOT NULL DEFAULT TRUE;

UPDATE vehicle_types SET
  max_parcel_weight_kg = CASE id
    WHEN 'bike' THEN 8.0
    WHEN 'tuktuk' THEN 45.0
    WHEN 'car' THEN 100.0
    ELSE 25.0
  END,
  max_length_cm = CASE id
    WHEN 'bike' THEN 35
    WHEN 'tuktuk' THEN 85
    WHEN 'car' THEN 120
    ELSE 60
  END,
  max_width_cm = CASE id
    WHEN 'bike' THEN 30
    WHEN 'tuktuk' THEN 70
    WHEN 'car' THEN 90
    ELSE 50
  END,
  max_height_cm = CASE id
    WHEN 'bike' THEN 25
    WHEN 'tuktuk' THEN 70
    WHEN 'car' THEN 80
    ELSE 40
  END,
  max_parcel_count = CASE id
    WHEN 'bike' THEN 2
    WHEN 'tuktuk' THEN 5
    WHEN 'car' THEN 10
    ELSE 3
  END,
  supports_parcel = TRUE;

-- 3. Admin-configurable Parcel Eligibility, Pricing & OTP rules
CREATE TABLE IF NOT EXISTS parcel_config (
  id TEXT PRIMARY KEY,
  allowed_categories JSONB NOT NULL DEFAULT '["Documents","Small Packages","Electronics","Clothing","Food Packages","Household Items","Other Eligible Packages"]'::jsonb,
  prohibited_keywords JSONB NOT NULL DEFAULT '["explosive","firearm","weapon","ammunition","narcotic","contraband","flammable","radioactive","hazardous chemical","firework","illicit drug"]'::jsonb,
  max_global_weight_kg NUMERIC(6, 2) NOT NULL DEFAULT 100.0,
  max_global_parcel_count INTEGER NOT NULL DEFAULT 10,
  max_global_length_cm INTEGER NOT NULL DEFAULT 120,
  max_global_width_cm INTEGER NOT NULL DEFAULT 90,
  max_global_height_cm INTEGER NOT NULL DEFAULT 80,
  base_weight_included_kg NUMERIC(5, 2) NOT NULL DEFAULT 2.0,
  weight_surcharge_per_kg_lkr INTEGER NOT NULL DEFAULT 45,
  fragile_surcharge_lkr INTEGER NOT NULL DEFAULT 90,
  extra_parcel_fee_lkr INTEGER NOT NULL DEFAULT 60,
  min_delivery_fee_lkr INTEGER NOT NULL DEFAULT 120,
  max_delivery_fee_lkr INTEGER NOT NULL DEFAULT 25000,
  platform_commission_pct NUMERIC(5, 2) NOT NULL DEFAULT 15.0,
  cancel_fee_after_assign_lkr INTEGER NOT NULL DEFAULT 100,
  peak_multiplier NUMERIC(4, 2) NOT NULL DEFAULT 1.00,
  require_pickup_otp BOOLEAN NOT NULL DEFAULT TRUE,
  require_delivery_otp BOOLEAN NOT NULL DEFAULT TRUE,
  otp_ttl_minutes INTEGER NOT NULL DEFAULT 240,
  max_otp_attempts INTEGER NOT NULL DEFAULT 5,
  enforce_service_zones BOOLEAN NOT NULL DEFAULT FALSE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO parcel_config (id)
VALUES ('default')
ON CONFLICT (id) DO NOTHING;

-- 4. Structured Parcel Deliveries table
CREATE TABLE IF NOT EXISTS parcel_deliveries (
  booking_id TEXT PRIMARY KEY REFERENCES bookings(id) ON DELETE CASCADE,
  sender_name TEXT NOT NULL,
  sender_phone TEXT NOT NULL,
  pickup_instructions TEXT NOT NULL DEFAULT '',
  recipient_name TEXT NOT NULL,
  recipient_phone TEXT NOT NULL,
  delivery_instructions TEXT NOT NULL DEFAULT '',
  parcel_category TEXT NOT NULL,
  parcel_description TEXT NOT NULL,
  parcel_count INTEGER NOT NULL DEFAULT 1 CHECK (parcel_count >= 1 AND parcel_count <= 25),
  weight_kg NUMERIC(6, 2) NOT NULL CHECK (weight_kg > 0 AND weight_kg <= 500),
  length_cm INTEGER CHECK (length_cm IS NULL OR (length_cm > 0 AND length_cm <= 400)),
  width_cm INTEGER CHECK (width_cm IS NULL OR (width_cm > 0 AND width_cm <= 400)),
  height_cm INTEGER CHECK (height_cm IS NULL OR (height_cm > 0 AND height_cm <= 400)),
  is_fragile BOOLEAN NOT NULL DEFAULT FALSE,
  handling_precautions TEXT NOT NULL DEFAULT '',
  lifecycle_stage TEXT NOT NULL DEFAULT 'SEARCHING_FOR_RIDER',
  pickup_otp_hash TEXT NOT NULL,
  pickup_otp_enc TEXT NOT NULL DEFAULT '',
  pickup_otp_expires_at TIMESTAMPTZ NOT NULL,
  pickup_otp_attempts INTEGER NOT NULL DEFAULT 0,
  pickup_verified_at TIMESTAMPTZ,
  pickup_verified_lat DOUBLE PRECISION,
  pickup_verified_lng DOUBLE PRECISION,
  parcel_condition TEXT NOT NULL DEFAULT '',
  pickup_photo_url TEXT NOT NULL DEFAULT '',
  delivery_otp_hash TEXT NOT NULL,
  delivery_otp_enc TEXT NOT NULL DEFAULT '',
  delivery_otp_expires_at TIMESTAMPTZ NOT NULL,
  delivery_otp_attempts INTEGER NOT NULL DEFAULT 0,
  arrived_at_dest_at TIMESTAMPTZ,
  delivery_verified_at TIMESTAMPTZ,
  delivery_verified_lat DOUBLE PRECISION,
  delivery_verified_lng DOUBLE PRECISION,
  recipient_verified_name TEXT NOT NULL DEFAULT '',
  delivery_photo_url TEXT NOT NULL DEFAULT '',
  delivery_signature TEXT NOT NULL DEFAULT '',
  failure_reason TEXT,
  failed_at TIMESTAMPTZ,
  return_reason TEXT,
  return_initiated_at TIMESTAMPTZ,
  returned_at TIMESTAMPTZ,
  pricing_snapshot JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_parcel_deliveries_stage ON parcel_deliveries (lifecycle_stage);
CREATE INDEX IF NOT EXISTS idx_parcel_deliveries_category ON parcel_deliveries (parcel_category);

-- 5. Complete Parcel Status Transition History
CREATE TABLE IF NOT EXISTS parcel_status_history (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id TEXT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  from_stage TEXT,
  to_stage TEXT NOT NULL,
  actor_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
  actor_role TEXT NOT NULL DEFAULT 'system',
  notes TEXT NOT NULL DEFAULT '',
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_parcel_status_history_booking
  ON parcel_status_history (booking_id, created_at ASC);

-- 6. Admin Operations Audit Log
CREATE TABLE IF NOT EXISTS admin_audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  admin_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  target_type TEXT NOT NULL,
  target_id TEXT NOT NULL,
  reason TEXT NOT NULL DEFAULT '',
  details JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_admin_audit_target ON admin_audit_logs (target_type, target_id, created_at DESC);
