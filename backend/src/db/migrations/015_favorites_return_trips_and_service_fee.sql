-- ============================================================================
-- Migration 015:
--   1. Customer Favourite Restaurants (`favorite_restaurants` table with unique (user_id, restaurant_id))
--   2. Ride Booking Return Trip support (`trip_type` and return journey columns on `bookings`)
-- ============================================================================

CREATE TABLE IF NOT EXISTS favorite_restaurants (
  user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
  restaurant_id TEXT NOT NULL REFERENCES restaurants(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (user_id, restaurant_id)
);

CREATE INDEX IF NOT EXISTS idx_favorite_restaurants_user
  ON favorite_restaurants(user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_favorite_restaurants_restaurant
  ON favorite_restaurants(restaurant_id);

-- Return Trip columns on bookings
ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS trip_type TEXT NOT NULL DEFAULT 'one_way'
    CHECK (trip_type IN ('one_way', 'return')),
  ADD COLUMN IF NOT EXISTS return_pickup_address TEXT,
  ADD COLUMN IF NOT EXISTS return_pickup_lat DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS return_pickup_lng DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS return_destination_address TEXT,
  ADD COLUMN IF NOT EXISTS return_dest_lat DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS return_dest_lng DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS return_scheduled_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS outbound_distance_km NUMERIC(8,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS return_distance_km NUMERIC(8,2) NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS outbound_fare_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS return_fare_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS return_route_polyline JSONB NOT NULL DEFAULT '[]'::jsonb;

-- Backfill outbound_distance_km and outbound_fare_lkr for existing ride bookings
UPDATE bookings
SET outbound_distance_km = COALESCE(estimated_distance_km, 0),
    outbound_fare_lkr = COALESCE(total_paid_lkr, 0)
WHERE service_type IN ('Ride Booking', 'Flexible Ride')
  AND outbound_distance_km = 0
  AND outbound_fare_lkr = 0;
