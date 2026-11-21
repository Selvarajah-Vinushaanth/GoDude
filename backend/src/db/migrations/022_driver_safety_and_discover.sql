-- 022_driver_safety_and_discover.sql
-- Adds persisted driver safety toolkit preferences, points/tips counters,
-- and saved driver opportunities for the Discover tab.

ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS safety_audio_recording_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS emergency_contact_phone TEXT NOT NULL DEFAULT '',
  ADD COLUMN IF NOT EXISTS tips_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS points INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS driver_saved_opportunities (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  driver_id UUID NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
  opportunity_key TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (driver_id, opportunity_key)
);

CREATE INDEX IF NOT EXISTS idx_driver_saved_opps_driver
  ON driver_saved_opportunities (driver_id);
