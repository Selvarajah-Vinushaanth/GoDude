-- Safely relax legacy parcel_deliveries columns while keeping historical records intact.
ALTER TABLE parcel_deliveries
  ALTER COLUMN parcel_category SET DEFAULT '',
  ALTER COLUMN parcel_category DROP NOT NULL,
  ALTER COLUMN parcel_description SET DEFAULT '',
  ALTER COLUMN parcel_description DROP NOT NULL,
  ALTER COLUMN is_fragile SET DEFAULT false,
  ALTER COLUMN pickup_instructions SET DEFAULT '',
  ALTER COLUMN delivery_instructions SET DEFAULT '';
