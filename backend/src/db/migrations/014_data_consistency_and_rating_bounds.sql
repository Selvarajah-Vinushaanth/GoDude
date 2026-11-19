-- 014: Authoritative data consistency & rating bounds
-- Safe, idempotent migration:
-- 1. Recomputes any out-of-range driver/restaurant ratings from actual bookings ratings and enforces 0..5 bounds.
-- 2. Backfills platform_commission_lkr & rider_earnings_lkr on completed/delivered rides/food bookings that had 0.
-- 3. Normalizes abandoned partner-onboarding user accounts that have customer bookings and no driver/restaurant profile back to 'customer'.

-- 1a. Fix out-of-range driver ratings using actual rated bookings (falling back to 4.90 if none rated)
UPDATE drivers d
SET rating = COALESCE(
      (
        SELECT ROUND(LEAST(5.00, GREATEST(1.00, AVG(b.customer_rating)::numeric)), 2)
        FROM bookings b
        WHERE b.driver_id = d.id AND b.customer_rating IS NOT NULL
      ),
      LEAST(5.00, GREATEST(0.00, d.rating))
    ),
    updated_at = NOW()
WHERE d.rating < 0 OR d.rating > 5.00;

-- 1b. Fix out-of-range restaurant and user ratings defensively
UPDATE restaurants r
SET rating = COALESCE(
      (
        SELECT ROUND(LEAST(5.00, GREATEST(1.00, AVG(b.restaurant_rating)::numeric)), 2)
        FROM bookings b
        WHERE b.restaurant_id = r.id AND b.restaurant_rating IS NOT NULL
      ),
      LEAST(5.00, GREATEST(0.00, r.rating))
    ),
    updated_at = NOW()
WHERE r.rating < 0 OR r.rating > 5.00;

UPDATE users
SET rating = LEAST(5.00, GREATEST(0.00, rating)),
    updated_at = NOW()
WHERE rating < 0 OR rating > 5.00;

-- 1c. Enforce 0.00..5.00 bounds at the database schema level
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'drivers_rating_bounds_check'
  ) THEN
    ALTER TABLE drivers
      ADD CONSTRAINT drivers_rating_bounds_check CHECK (rating >= 0 AND rating <= 5.00);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'restaurants_rating_bounds_check'
  ) THEN
    ALTER TABLE restaurants
      ADD CONSTRAINT restaurants_rating_bounds_check CHECK (rating >= 0 AND rating <= 5.00);
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'users_rating_bounds_check'
  ) THEN
    ALTER TABLE users
      ADD CONSTRAINT users_rating_bounds_check CHECK (rating >= 0 AND rating <= 5.00);
  END IF;
END $$;

-- 2. Backfill platform_commission_lkr & rider_earnings_lkr for historical completed rides with 0 values
WITH cfg AS (
  SELECT COALESCE(
    (SELECT LEAST(40, GREATEST(0, platform_commission_pct)) FROM parcel_config WHERE id = 'default' LIMIT 1),
    15.00
  ) AS pct
)
UPDATE bookings b
SET platform_commission_lkr = ROUND((b.total_paid_lkr * cfg.pct) / 100.0)::int,
    rider_earnings_lkr = GREATEST(0, b.total_paid_lkr - ROUND((b.total_paid_lkr * cfg.pct) / 100.0)::int),
    updated_at = NOW()
FROM cfg
WHERE b.service_type IN ('Ride Booking', 'Flexible Ride')
  AND b.status IN ('Completed', 'Delivered')
  AND b.total_paid_lkr > 0
  AND b.rider_earnings_lkr = 0
  AND b.platform_commission_lkr = 0;

-- Backfill food delivery commission/rider earnings if any completed food orders have 0 values
UPDATE bookings b
SET platform_commission_lkr = ROUND((b.subtotal_lkr * COALESCE(r.commission_pct, 15.00)) / 100.0)::int + COALESCE(b.service_fee_lkr, 0),
    rider_earnings_lkr = GREATEST(0, COALESCE(b.delivery_or_service_fee_lkr, 0)),
    updated_at = NOW()
FROM restaurants r
WHERE b.restaurant_id = r.id
  AND b.service_type = 'Food Delivery'
  AND b.status IN ('Completed', 'Delivered')
  AND b.total_paid_lkr > 0
  AND b.rider_earnings_lkr = 0
  AND b.platform_commission_lkr = 0;

-- 3. Safely normalize abandoned driver-onboarding customer accounts (no driver row & no restaurant row, has customer activity)
UPDATE users u
SET role = 'customer',
    updated_at = NOW()
WHERE u.role IN ('driver', 'merchant')
  AND NOT EXISTS (SELECT 1 FROM drivers d WHERE d.user_id = u.id)
  AND NOT EXISTS (SELECT 1 FROM restaurants r WHERE r.owner_user_id = u.id)
  AND (
    EXISTS (SELECT 1 FROM bookings b WHERE b.customer_id = u.id)
    OR EXISTS (SELECT 1 FROM payment_transactions pt WHERE pt.user_id = u.id)
  );
