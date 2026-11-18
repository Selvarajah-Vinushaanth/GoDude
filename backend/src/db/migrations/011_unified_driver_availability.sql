-- Migration 011: Unified Driver & Rider Availability State Machine across Ride, Food Delivery, and Parcel Delivery

ALTER TABLE drivers DROP CONSTRAINT IF EXISTS drivers_driver_state_check;

ALTER TABLE drivers
  ADD CONSTRAINT drivers_driver_state_check CHECK (
    driver_state IN (
      'OFFLINE',
      'AVAILABLE',
      'RESERVED',
      'ASSIGNED',
      'ON_RIDE',
      'ON_FOOD_DELIVERY',
      'ON_PARCEL_DELIVERY',
      'ON_TRIP',
      'UNAVAILABLE'
    )
  );

ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS active_booking_id TEXT REFERENCES bookings(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS active_service_type TEXT,
  ADD COLUMN IF NOT EXISTS last_state_changed_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE INDEX IF NOT EXISTS idx_drivers_active_booking
  ON drivers(active_booking_id)
  WHERE active_booking_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_drivers_unified_state_lookup
  ON drivers(driver_state, is_online, is_available, vehicle_approved);

-- Backfill existing drivers to match true underlying booking/offer state cleanly
UPDATE drivers d
SET active_booking_id = ab.id,
    active_service_type = COALESCE(ab.service_type, ao.service_type),
    driver_state = CASE
      WHEN ab.id IS NOT NULL THEN
        CASE
          WHEN ab.status = 'On the Way' AND ab.service_type = 'Food Delivery' THEN 'ON_FOOD_DELIVERY'
          WHEN ab.status = 'On the Way' AND ab.service_type = 'Parcel Delivery' THEN 'ON_PARCEL_DELIVERY'
          WHEN ab.status = 'On the Way' THEN 'ON_RIDE'
          ELSE 'ASSIGNED'
        END
      WHEN ao.booking_id IS NOT NULL THEN 'RESERVED'
      WHEN d.is_online = FALSE THEN 'OFFLINE'
      WHEN d.driver_state = 'UNAVAILABLE' THEN 'UNAVAILABLE'
      ELSE 'AVAILABLE'
    END,
    is_available = CASE
      WHEN ab.id IS NOT NULL OR ao.booking_id IS NOT NULL OR d.is_online = FALSE OR d.driver_state = 'UNAVAILABLE' THEN FALSE
      ELSE TRUE
    END
FROM (
  SELECT d2.id,
         (
           SELECT b.id FROM bookings b
           WHERE b.driver_id = d2.id
             AND b.status IN ('Rider Assigned', 'Arrived', 'On the Way')
           ORDER BY b.updated_at DESC
           LIMIT 1
         ) AS ab_id
  FROM drivers d2
) lookup
LEFT JOIN bookings ab ON ab.id = lookup.ab_id
LEFT JOIN LATERAL (
  SELECT rd.booking_id, b2.service_type
  FROM ride_dispatches rd
  JOIN bookings b2 ON b2.id = rd.booking_id
  WHERE rd.driver_id = lookup.id
    AND rd.status = 'offered'
    AND rd.reserved_until IS NOT NULL
    AND (rd.expires_at IS NULL OR rd.expires_at > NOW())
    AND b2.driver_id IS NULL
  ORDER BY rd.offered_at DESC
  LIMIT 1
) ao ON TRUE
WHERE d.id = lookup.id;
