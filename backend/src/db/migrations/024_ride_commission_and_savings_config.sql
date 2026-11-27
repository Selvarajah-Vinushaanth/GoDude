-- Dedicated platform commission & customer savings configuration for Rides (Ride Booking & Flexible Ride)
CREATE TABLE IF NOT EXISTS ride_config (
  id TEXT PRIMARY KEY,
  platform_commission_pct NUMERIC(5, 2) NOT NULL DEFAULT 15.00,
  savings_pct NUMERIC(5, 2) NOT NULL DEFAULT 10.00,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO ride_config (id, platform_commission_pct, savings_pct)
VALUES (
  'default',
  COALESCE((SELECT platform_commission_pct FROM parcel_config WHERE id = 'default' LIMIT 1), 15.00),
  COALESCE((SELECT savings_pct FROM delivery_config WHERE id = 'default' LIMIT 1), 10.00)
)
ON CONFLICT (id) DO NOTHING;
