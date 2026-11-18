-- Migration 012: Require Admin Approval Before Drivers Can Work

ALTER TABLE drivers
  ALTER COLUMN is_verified SET DEFAULT FALSE,
  ALTER COLUMN vehicle_approved SET DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_drivers_approval_pending
  ON drivers (is_verified, vehicle_approved, updated_at DESC)
  WHERE is_verified = FALSE OR vehicle_approved = FALSE;
