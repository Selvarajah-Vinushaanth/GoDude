-- GO dUDe Sri Lanka Super App - Production PostgreSQL + PostGIS Schema
CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS postgis;

-- Track schema updates automatically
CREATE TABLE IF NOT EXISTS schema_migrations (
  version TEXT PRIMARY KEY,
  applied_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================
-- 1. USERS & AUTHENTICATION
-- ============================================================
CREATE TABLE IF NOT EXISTS users (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  account_id TEXT UNIQUE NOT NULL,
  phone TEXT UNIQUE NOT NULL,
  full_name TEXT NOT NULL,
  email TEXT NOT NULL DEFAULT '',
  role TEXT NOT NULL DEFAULT 'customer' CHECK (role IN ('customer', 'driver', 'merchant', 'admin')),
  rating NUMERIC(3, 2) NOT NULL DEFAULT 5.00,
  total_ratings INTEGER NOT NULL DEFAULT 0,
  selected_location_id TEXT NOT NULL DEFAULT 'loc-kollupitiya',
  last_withdrawal_month TEXT,
  notifications_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  location_consent_enabled BOOLEAN NOT NULL DEFAULT TRUE,
  member_since TEXT NOT NULL DEFAULT TO_CHAR(NOW(), 'Month YYYY'),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS otp_codes (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  phone TEXT NOT NULL,
  otp_hash TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  verified BOOLEAN NOT NULL DEFAULT FALSE,
  expires_at TIMESTAMPTZ NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_otp_phone_created ON otp_codes (phone, created_at DESC);

CREATE TABLE IF NOT EXISTS refresh_tokens (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  token_hash TEXT NOT NULL,
  expires_at TIMESTAMPTZ NOT NULL,
  revoked BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_refresh_tokens_user ON refresh_tokens (user_id, revoked);

-- ============================================================
-- 2. USER PROFILE RESOURCES (ADDRESSES & BANK ACCOUNTS)
-- ============================================================
CREATE TABLE IF NOT EXISTS saved_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  label TEXT NOT NULL CHECK (label IN ('Home', 'Work', 'Other')),
  address_line TEXT NOT NULL,
  city TEXT NOT NULL,
  landmark TEXT NOT NULL DEFAULT '',
  lat DOUBLE PRECISION,
  lng DOUBLE PRECISION,
  geom GEOGRAPHY(Point, 4326),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_saved_addresses_user ON saved_addresses (user_id);

CREATE TABLE IF NOT EXISTS bank_accounts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  bank_name TEXT NOT NULL,
  branch_name TEXT NOT NULL,
  account_holder TEXT NOT NULL,
  account_number_masked TEXT NOT NULL,
  is_verified BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_bank_accounts_user ON bank_accounts (user_id);

-- ============================================================
-- 3. SRI LANKA LOCATIONS & VEHICLE PRICING TIERS
-- ============================================================
CREATE TABLE IF NOT EXISTS locations_catalog (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  area TEXT NOT NULL,
  city TEXT NOT NULL,
  address TEXT NOT NULL,
  lat DOUBLE PRECISION NOT NULL,
  lng DOUBLE PRECISION NOT NULL,
  geom GEOGRAPHY(Point, 4326) GENERATED ALWAYS AS (ST_SetSRID(ST_MakePoint(lng, lat), 4326)::geography) STORED
);
CREATE INDEX IF NOT EXISTS idx_locations_geom ON locations_catalog USING GIST (geom);

CREATE TABLE IF NOT EXISTS vehicle_types (
  id TEXT PRIMARY KEY CHECK (id IN ('bike', 'tuktuk', 'car')),
  name TEXT NOT NULL,
  sinhala_tamil_sub TEXT NOT NULL,
  description TEXT NOT NULL,
  capacity TEXT NOT NULL,
  base_fare_lkr INTEGER NOT NULL,
  per_km_rate_lkr INTEGER NOT NULL,
  per_min_wait_lkr INTEGER NOT NULL,
  parcel_handling_fee_lkr INTEGER NOT NULL DEFAULT 80,
  eta_mins INTEGER NOT NULL DEFAULT 4,
  surge_multiplier NUMERIC(4, 2) NOT NULL DEFAULT 1.00
);

-- ============================================================
-- 4. DRIVERS & REAL-TIME GEOSPATIAL TRACKING
-- ============================================================
CREATE TABLE IF NOT EXISTS drivers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID UNIQUE NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  vehicle_type TEXT NOT NULL REFERENCES vehicle_types(id),
  vehicle_name TEXT NOT NULL,
  plate_number TEXT UNIQUE NOT NULL,
  license_number TEXT NOT NULL DEFAULT '',
  is_verified BOOLEAN NOT NULL DEFAULT TRUE,
  is_online BOOLEAN NOT NULL DEFAULT FALSE,
  is_available BOOLEAN NOT NULL DEFAULT TRUE,
  current_lat DOUBLE PRECISION,
  current_lng DOUBLE PRECISION,
  current_heading DOUBLE PRECISION NOT NULL DEFAULT 0,
  current_speed_kmh DOUBLE PRECISION NOT NULL DEFAULT 0,
  current_geom GEOGRAPHY(Point, 4326),
  last_location_at TIMESTAMPTZ,
  rating NUMERIC(3, 2) NOT NULL DEFAULT 4.90,
  total_trips INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_drivers_online_type ON drivers (vehicle_type, is_online, is_available);
CREATE INDEX IF NOT EXISTS idx_drivers_geom ON drivers USING GIST (current_geom);

-- ============================================================
-- 5. RESTAURANTS & GODUDE EATS MENU CATALOG
-- ============================================================
CREATE TABLE IF NOT EXISTS restaurants (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  tagline TEXT NOT NULL,
  city TEXT NOT NULL,
  address TEXT NOT NULL,
  lat DOUBLE PRECISION NOT NULL DEFAULT 6.9147,
  lng DOUBLE PRECISION NOT NULL DEFAULT 79.8501,
  rating NUMERIC(3, 2) NOT NULL DEFAULT 4.50,
  review_count INTEGER NOT NULL DEFAULT 0,
  delivery_time_mins INTEGER NOT NULL DEFAULT 25,
  delivery_fee_lkr INTEGER NOT NULL DEFAULT 150,
  distance_km NUMERIC(6, 2) NOT NULL DEFAULT 2.0,
  is_open BOOLEAN NOT NULL DEFAULT TRUE,
  featured_promo TEXT,
  cuisine_tags JSONB NOT NULL DEFAULT '[]'::jsonb,
  banner_color TEXT NOT NULL DEFAULT '#15803d',
  illustration_type TEXT NOT NULL DEFAULT 'kottu',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS food_items (
  id TEXT PRIMARY KEY,
  restaurant_id TEXT NOT NULL REFERENCES restaurants(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  category TEXT NOT NULL,
  description TEXT NOT NULL,
  price_lkr INTEGER NOT NULL,
  large_price_delta_lkr INTEGER NOT NULL DEFAULT 0,
  is_popular BOOLEAN NOT NULL DEFAULT FALSE,
  is_spicy BOOLEAN NOT NULL DEFAULT FALSE,
  prep_time_mins INTEGER NOT NULL DEFAULT 15,
  calories INTEGER NOT NULL DEFAULT 700,
  illustration_type TEXT NOT NULL DEFAULT 'kottu',
  is_available BOOLEAN NOT NULL DEFAULT TRUE
);
CREATE INDEX IF NOT EXISTS idx_food_items_restaurant ON food_items (restaurant_id);

CREATE TABLE IF NOT EXISTS food_addons (
  id TEXT PRIMARY KEY,
  food_item_id TEXT NOT NULL REFERENCES food_items(id) ON DELETE CASCADE,
  label TEXT NOT NULL,
  price_lkr INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_food_addons_item ON food_addons (food_item_id);

-- ============================================================
-- 6. BOOKINGS (RIDES, PARCELS, FLEXIBLE RIDES, FOOD ORDERS)
-- ============================================================
CREATE TABLE IF NOT EXISTS bookings (
  id TEXT PRIMARY KEY,
  customer_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  driver_id UUID REFERENCES drivers(id) ON DELETE SET NULL,
  restaurant_id TEXT REFERENCES restaurants(id) ON DELETE SET NULL,
  service_type TEXT NOT NULL CHECK (service_type IN ('Ride Booking', 'Parcel Delivery', 'Flexible Ride', 'Food Delivery')),
  booking_mode TEXT NOT NULL DEFAULT 'p2p' CHECK (booking_mode IN ('p2p', 'flexible', 'food')),
  title TEXT NOT NULL,
  subtitle TEXT NOT NULL,
  status TEXT NOT NULL CHECK (status IN (
    'Searching', 'Confirmed', 'Preparing', 'Rider Assigned', 'Arrived', 'On the Way', 'Delivered', 'Completed', 'Cancelled'
  )),
  progress_step INTEGER NOT NULL DEFAULT 1 CHECK (progress_step BETWEEN 1 AND 5),
  payment_method TEXT NOT NULL,
  payment_status TEXT NOT NULL DEFAULT 'Paid (Verified)',
  pickup_address TEXT NOT NULL,
  pickup_lat DOUBLE PRECISION,
  pickup_lng DOUBLE PRECISION,
  destination_address TEXT NOT NULL,
  dest_lat DOUBLE PRECISION,
  dest_lng DOUBLE PRECISION,
  vehicle_type TEXT REFERENCES vehicle_types(id),
  parcel_note TEXT,
  route_polyline JSONB NOT NULL DEFAULT '[]'::jsonb,
  subtotal_lkr INTEGER NOT NULL DEFAULT 0,
  delivery_or_service_fee_lkr INTEGER NOT NULL DEFAULT 0,
  discount_lkr INTEGER NOT NULL DEFAULT 0,
  total_paid_lkr INTEGER NOT NULL DEFAULT 0,
  savings_earned_lkr INTEGER NOT NULL DEFAULT 0,
  eta_mins INTEGER NOT NULL DEFAULT 0,
  estimated_distance_km NUMERIC(8, 2) NOT NULL DEFAULT 0,
  actual_distance_km NUMERIC(8, 3) NOT NULL DEFAULT 0,
  elapsed_seconds INTEGER NOT NULL DEFAULT 0,
  items_summary JSONB NOT NULL DEFAULT '[]'::jsonb,
  customer_rating INTEGER CHECK (customer_rating BETWEEN 1 AND 5),
  customer_review TEXT,
  cancelled_reason TEXT,
  started_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_bookings_customer_created ON bookings (customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_bookings_driver_status ON bookings (driver_id, status);
CREATE INDEX IF NOT EXISTS idx_bookings_status ON bookings (status);

CREATE TABLE IF NOT EXISTS booking_food_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id TEXT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  food_item_id TEXT NOT NULL REFERENCES food_items(id),
  food_name TEXT NOT NULL,
  quantity INTEGER NOT NULL CHECK (quantity > 0),
  portion TEXT NOT NULL CHECK (portion IN ('Regular', 'Large')),
  spice_level TEXT NOT NULL,
  selected_addons JSONB NOT NULL DEFAULT '[]'::jsonb,
  special_instructions TEXT NOT NULL DEFAULT '',
  unit_total_lkr INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_booking_food_items_booking ON booking_food_items (booking_id);

-- ============================================================
-- 7. RIDE DISPATCH QUEUE & REAL GPS BREADCRUMB TRACKING
-- ============================================================
CREATE TABLE IF NOT EXISTS ride_dispatches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id TEXT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  driver_id UUID NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
  distance_to_pickup_km NUMERIC(8, 2) NOT NULL,
  status TEXT NOT NULL DEFAULT 'offered' CHECK (status IN ('offered', 'accepted', 'rejected', 'expired')),
  offered_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  responded_at TIMESTAMPTZ,
  UNIQUE (booking_id, driver_id)
);
CREATE INDEX IF NOT EXISTS idx_ride_dispatches_driver ON ride_dispatches (driver_id, status);

CREATE TABLE IF NOT EXISTS ride_gps_breadcrumbs (
  id BIGSERIAL PRIMARY KEY,
  booking_id TEXT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  driver_id UUID NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
  lat DOUBLE PRECISION NOT NULL,
  lng DOUBLE PRECISION NOT NULL,
  speed_kmh DOUBLE PRECISION NOT NULL DEFAULT 0,
  heading DOUBLE PRECISION NOT NULL DEFAULT 0,
  accuracy_m DOUBLE PRECISION NOT NULL DEFAULT 10,
  incremental_km DOUBLE PRECISION NOT NULL DEFAULT 0,
  cumulative_distance_km DOUBLE PRECISION NOT NULL DEFAULT 0,
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_gps_breadcrumbs_booking ON ride_gps_breadcrumbs (booking_id, id ASC);

-- ============================================================
-- 8. 10% SAVINGS LEDGER & VERIFIED CHARITIES
-- ============================================================
CREATE TABLE IF NOT EXISTS charity_organizations (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  category TEXT NOT NULL,
  registration_no TEXT NOT NULL,
  summary TEXT NOT NULL,
  impact_metric TEXT NOT NULL,
  total_raised_on_platform_lkr BIGINT NOT NULL DEFAULT 0,
  verified_badge BOOLEAN NOT NULL DEFAULT TRUE
);

CREATE TABLE IF NOT EXISTS savings_transactions (
  id TEXT PRIMARY KEY,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  type TEXT NOT NULL CHECK (type IN ('credit_order', 'credit_ride', 'withdrawal_bank', 'donation_charity')),
  title TEXT NOT NULL,
  reference_id TEXT NOT NULL,
  tx_date TEXT NOT NULL DEFAULT TO_CHAR(NOW() AT TIME ZONE 'Asia/Colombo', 'YYYY-MM-DD'),
  eligible_base_amount_lkr INTEGER,
  amount_lkr INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'Completed' CHECK (status IN ('Completed', 'Processing', 'Pending')),
  recipient_details TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (reference_id, type, user_id)
);
CREATE INDEX IF NOT EXISTS idx_savings_user_created ON savings_transactions (user_id, created_at DESC);

-- ============================================================
-- 9. PROMOTIONAL OFFERS, MERCHANT PLANS & PAYMENT TRANSACTIONS
-- ============================================================
CREATE TABLE IF NOT EXISTS promotional_offers (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  business_name TEXT NOT NULL,
  category TEXT NOT NULL,
  city TEXT NOT NULL,
  discount_label TEXT NOT NULL,
  promo_code TEXT UNIQUE NOT NULL,
  description TEXT NOT NULL,
  min_spend_lkr INTEGER NOT NULL DEFAULT 0,
  max_discount_lkr INTEGER NOT NULL DEFAULT 0,
  valid_until TEXT NOT NULL,
  is_sponsored BOOLEAN NOT NULL DEFAULT FALSE,
  accent_color TEXT NOT NULL DEFAULT '#0284c7',
  created_by_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE IF NOT EXISTS business_membership_plans (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  monthly_price_lkr INTEGER NOT NULL,
  ad_slots_per_month INTEGER NOT NULL,
  reach_estimate TEXT NOT NULL,
  features JSONB NOT NULL DEFAULT '[]'::jsonb,
  recommended BOOLEAN NOT NULL DEFAULT FALSE
);

CREATE TABLE IF NOT EXISTS payment_transactions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  booking_id TEXT NOT NULL REFERENCES bookings(id) ON DELETE CASCADE,
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
  method TEXT NOT NULL,
  amount_lkr INTEGER NOT NULL,
  currency TEXT NOT NULL DEFAULT 'LKR',
  gateway_ref TEXT,
  idempotency_key TEXT UNIQUE,
  status TEXT NOT NULL DEFAULT 'verified' CHECK (status IN ('pending', 'verified', 'failed', 'refunded')),
  raw_payload JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_payments_booking ON payment_transactions (booking_id);
