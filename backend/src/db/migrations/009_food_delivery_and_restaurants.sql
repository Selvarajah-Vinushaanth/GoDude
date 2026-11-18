-- Food Delivery & Restaurant Management System Production Schema Upgrades
-- Safe to run on top of 001..008 migrations.

-- 1. Extend restaurants table with approval, explicit status, coverage radius, hours, min order & PostGIS geom
ALTER TABLE restaurants
  ADD COLUMN IF NOT EXISTS geom GEOGRAPHY(Point, 4326),
  ADD COLUMN IF NOT EXISTS store_status TEXT NOT NULL DEFAULT 'OPEN',
  ADD COLUMN IF NOT EXISTS approval_status TEXT NOT NULL DEFAULT 'approved',
  ADD COLUMN IF NOT EXISTS delivery_radius_km NUMERIC(5, 2) NOT NULL DEFAULT 10.0,
  ADD COLUMN IF NOT EXISTS min_order_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS prep_time_mins INTEGER NOT NULL DEFAULT 25,
  ADD COLUMN IF NOT EXISTS contact_phone TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS logo_url TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS cover_url TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS operating_hours JSONB NOT NULL DEFAULT '{"open":"06:00","close":"23:30","timezone":"Asia/Colombo","days":[0,1,2,3,4,5,6]}'::jsonb,
  ADD COLUMN IF NOT EXISTS commission_pct NUMERIC(5, 2) NOT NULL DEFAULT 15.0,
  ADD COLUMN IF NOT EXISTS rejection_reason TEXT,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

DO $$
BEGIN
  ALTER TABLE restaurants DROP CONSTRAINT IF EXISTS restaurants_store_status_check;
  ALTER TABLE restaurants ADD CONSTRAINT restaurants_store_status_check
    CHECK (store_status IN ('OPEN', 'CLOSED', 'TEMPORARILY_UNAVAILABLE'));
  ALTER TABLE restaurants DROP CONSTRAINT IF EXISTS restaurants_approval_status_check;
  ALTER TABLE restaurants ADD CONSTRAINT restaurants_approval_status_check
    CHECK (approval_status IN ('pending', 'approved', 'rejected', 'suspended'));
END $$;

UPDATE restaurants
SET geom = ST_SetSRID(ST_MakePoint(lng, lat), 4326)::geography,
    store_status = CASE WHEN is_open THEN 'OPEN' ELSE 'CLOSED' END,
    prep_time_mins = COALESCE(NULLIF(prep_time_mins, 0), delivery_time_mins, 25)
WHERE geom IS NULL;

CREATE INDEX IF NOT EXISTS idx_restaurants_geom ON restaurants USING GIST (geom);
CREATE INDEX IF NOT EXISTS idx_restaurants_approval_open ON restaurants (approval_status, is_open, store_status);

-- 2. Extend food_items & food_addons for promo prices, images, soft delete, and customization selection rules
ALTER TABLE food_items
  ADD COLUMN IF NOT EXISTS promo_price_lkr INTEGER,
  ADD COLUMN IF NOT EXISTS image_url TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS is_deleted BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS min_addons INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS max_addons INTEGER NOT NULL DEFAULT 10,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

ALTER TABLE food_addons
  ADD COLUMN IF NOT EXISTS group_name TEXT NOT NULL DEFAULT 'Extras',
  ADD COLUMN IF NOT EXISTS is_required BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS is_available BOOLEAN NOT NULL DEFAULT TRUE;

CREATE INDEX IF NOT EXISTS idx_food_items_rest_active
  ON food_items (restaurant_id, is_available, is_deleted);

-- 3. Extend bookings CHECK constraint to allow 'Ready for Pickup' and add food lifecycle fields
DO $$
BEGIN
  ALTER TABLE bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
  ALTER TABLE bookings ADD CONSTRAINT bookings_status_check
    CHECK (status IN (
      'Searching', 'Confirmed', 'Preparing', 'Ready for Pickup',
      'Rider Assigned', 'Arrived', 'On the Way', 'Delivered', 'Completed', 'Cancelled'
    ));
END $$;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS estimated_prep_mins INTEGER DEFAULT 20,
  ADD COLUMN IF NOT EXISTS restaurant_accepted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS ready_for_pickup_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS picked_up_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS service_fee_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS restaurant_rating INTEGER CHECK (restaurant_rating BETWEEN 1 AND 5),
  ADD COLUMN IF NOT EXISTS restaurant_review TEXT;

-- 4. Delivery configuration & Sri Lanka delivery zones
CREATE TABLE IF NOT EXISTS delivery_config (
  id TEXT PRIMARY KEY,
  base_fee_lkr INTEGER NOT NULL DEFAULT 100,
  base_km NUMERIC(5, 2) NOT NULL DEFAULT 2.0,
  per_km_fee_lkr INTEGER NOT NULL DEFAULT 35,
  min_fee_lkr INTEGER NOT NULL DEFAULT 100,
  max_fee_lkr INTEGER NOT NULL DEFAULT 600,
  service_fee_lkr INTEGER NOT NULL DEFAULT 0,
  free_delivery_min_order_lkr INTEGER,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO delivery_config (id, base_fee_lkr, base_km, per_km_fee_lkr, min_fee_lkr, max_fee_lkr, service_fee_lkr)
VALUES ('default', 100, 2.0, 35, 100, 600, 0)
ON CONFLICT (id) DO NOTHING;

CREATE TABLE IF NOT EXISTS delivery_zones (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  city TEXT NOT NULL,
  center_lat DOUBLE PRECISION NOT NULL,
  center_lng DOUBLE PRECISION NOT NULL,
  radius_km NUMERIC(6, 2) NOT NULL DEFAULT 15.0,
  base_fee_lkr INTEGER,
  per_km_fee_lkr INTEGER,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  geom GEOGRAPHY(Point, 4326) GENERATED ALWAYS AS (ST_SetSRID(ST_MakePoint(center_lng, center_lat), 4326)::geography) STORED,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_delivery_zones_geom ON delivery_zones USING GIST (geom);

INSERT INTO delivery_zones (id, name, city, center_lat, center_lng, radius_km, base_fee_lkr, per_km_fee_lkr, is_active) VALUES
  ('zone-colombo', 'Colombo Metro', 'Colombo', 6.9271, 79.8612, 18.0, 100, 35, TRUE),
  ('zone-jaffna', 'Jaffna Peninsula', 'Jaffna', 9.6615, 80.0255, 16.0, 100, 35, TRUE),
  ('zone-kandy', 'Kandy Central', 'Kandy', 7.2906, 80.6337, 15.0, 110, 40, TRUE),
  ('zone-galle', 'Galle Fort & Unawatuna', 'Galle', 6.0535, 80.2210, 15.0, 110, 35, TRUE),
  ('zone-negombo', 'Negombo Coastal', 'Negombo', 7.2008, 79.8737, 15.0, 110, 35, TRUE)
ON CONFLICT (id) DO NOTHING;

-- 5. Payment webhook idempotency & refund tracking
ALTER TABLE payment_transactions
  ADD COLUMN IF NOT EXISTS webhook_event_id TEXT,
  ADD COLUMN IF NOT EXISTS refund_amount_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS refunded_at TIMESTAMPTZ;

CREATE UNIQUE INDEX IF NOT EXISTS uniq_payment_transactions_webhook_event
  ON payment_transactions (webhook_event_id)
  WHERE webhook_event_id IS NOT NULL;

-- 6. Persistent real-time notifications log for customers, restaurants, and riders
CREATE TABLE IF NOT EXISTS notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  booking_id TEXT,
  role_target TEXT NOT NULL DEFAULT 'customer',
  event_type TEXT NOT NULL,
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  data JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_read BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_notifications_user_created
  ON notifications (user_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uniq_notifications_booking_event_user
  ON notifications (user_id, booking_id, event_type)
  WHERE booking_id IS NOT NULL;
