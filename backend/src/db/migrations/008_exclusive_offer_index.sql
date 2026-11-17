-- Food Delivery broadcasts insert rows into ride_dispatches with reserved_until IS NULL.
-- Only exclusive Passenger/Parcel ride reservations (reserved_until IS NOT NULL) lock a driver to one active offer.
DROP INDEX IF EXISTS uniq_ride_dispatches_one_active_offer_per_driver;

CREATE UNIQUE INDEX IF NOT EXISTS uniq_ride_dispatches_one_active_offer_per_driver
  ON ride_dispatches (driver_id)
  WHERE status = 'offered' AND reserved_until IS NOT NULL;
