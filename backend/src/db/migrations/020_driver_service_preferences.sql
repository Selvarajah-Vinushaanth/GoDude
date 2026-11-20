-- Migration 020: Driver service preferences & daily online duration tracking

ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS accepts_rides BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS accepts_parcels BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS accepts_deliveries BOOLEAN NOT NULL DEFAULT TRUE,
  ADD COLUMN IF NOT EXISTS online_seconds_today INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS online_session_started_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS online_stats_date TEXT;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname = 'chk_drivers_min_one_service'
  ) THEN
    ALTER TABLE drivers
      ADD CONSTRAINT chk_drivers_min_one_service
      CHECK (accepts_rides OR accepts_parcels OR accepts_deliveries);
  END IF;
END $$;
