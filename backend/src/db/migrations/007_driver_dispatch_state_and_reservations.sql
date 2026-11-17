-- GO dUDe Driver Matching, Reservation & Concurrency Migration

-- 1. Explicit driver state model, vehicle approval, reverse-geocoded operating city, and GPS accuracy
ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS driver_state TEXT NOT NULL DEFAULT 'OFFLINE'
    CHECK (driver_state IN ('OFFLINE', 'AVAILABLE', 'RESERVED', 'ON_TRIP', 'UNAVAILABLE')),
  ADD COLUMN IF NOT EXISTS vehicle_approved BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS operating_city TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS last_location_accuracy_m DOUBLE PRECISION;

-- Backfill driver_state consistently from legacy boolean flags
UPDATE drivers
SET driver_state = CASE
  WHEN is_online = FALSE THEN 'OFFLINE'
  WHEN is_available = FALSE THEN 'ON_TRIP'
  ELSE 'AVAILABLE'
END;

CREATE INDEX IF NOT EXISTS idx_drivers_dispatch_eligible
  ON drivers (driver_state, vehicle_type, last_location_at DESC)
  WHERE is_online = TRUE AND is_available = TRUE AND vehicle_approved = TRUE;

-- 2. Bookings: customer idempotency key, search radius telemetry, and one-active-booking-per-driver DB lock
ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT,
  ADD COLUMN IF NOT EXISTS search_radius_km INTEGER NOT NULL DEFAULT 2,
  ADD COLUMN IF NOT EXISTS no_driver_reason TEXT;

CREATE UNIQUE INDEX IF NOT EXISTS uniq_bookings_customer_idempotency
  ON bookings (customer_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS uniq_bookings_one_active_per_driver
  ON bookings (driver_id)
  WHERE driver_id IS NOT NULL AND status IN ('Rider Assigned', 'Arrived', 'On the Way');

-- 3. Ride dispatches: atomic driver reservation window + one-active-offer-per-driver DB constraint
ALTER TABLE ride_dispatches
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS reserved_until TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_ride_dispatches_booking_status
  ON ride_dispatches (booking_id, status);

CREATE INDEX IF NOT EXISTS idx_ride_dispatches_active_expires
  ON ride_dispatches (expires_at)
  WHERE status = 'offered';

-- Clean up any historical multiple concurrent offers for the same driver before adding unique partial index
WITH ranked AS (
  SELECT id,
         ROW_NUMBER() OVER (PARTITION BY driver_id ORDER BY offered_at DESC) AS rn
  FROM ride_dispatches
  WHERE status = 'offered'
)
UPDATE ride_dispatches
SET status = 'expired', responded_at = NOW()
WHERE id IN (SELECT id FROM ranked WHERE rn > 1);

CREATE UNIQUE INDEX IF NOT EXISTS uniq_ride_dispatches_one_active_offer_per_driver
  ON ride_dispatches (driver_id)
  WHERE status = 'offered';
