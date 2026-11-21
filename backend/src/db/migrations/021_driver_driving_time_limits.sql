-- 021_driver_driving_time_limits.sql
-- Enforces 12-hour maximum active driving time and mandatory 6-hour continuous offline rest.
-- Time spent offline or stopped between trips is NOT counted toward the 12-hour driving limit.

ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS driving_seconds_used INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS last_offline_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS offline_cooldown_until TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS driving_limit_reached_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_drivers_offline_cooldown
  ON drivers (offline_cooldown_until)
  WHERE offline_cooldown_until IS NOT NULL;
