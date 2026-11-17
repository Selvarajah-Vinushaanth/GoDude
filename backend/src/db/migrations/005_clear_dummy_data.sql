-- One-time cleanup of demo restaurants, food items, demo promos, and test users/bookings
-- so real partners, drivers, restaurants, and customers start with a clean database.
-- Keeps platform reference tables: locations_catalog, vehicle_types,
-- charity_organizations, and business_membership_plans.

TRUNCATE TABLE
  ride_gps_breadcrumbs,
  ride_dispatches,
  booking_food_items,
  payment_transactions,
  savings_transactions,
  bookings,
  food_addons,
  food_items,
  restaurants,
  promotional_offers,
  drivers,
  saved_addresses,
  bank_accounts,
  refresh_tokens,
  otp_codes,
  users
CASCADE;
