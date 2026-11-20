ALTER TABLE delivery_config
  ADD COLUMN IF NOT EXISTS savings_pct NUMERIC(5,2) NOT NULL DEFAULT 10.00;

ALTER TABLE parcel_config
  ADD COLUMN IF NOT EXISTS savings_pct NUMERIC(5,2) NOT NULL DEFAULT 10.00;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS return_mode TEXT DEFAULT 'wait_and_return';

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS current_leg TEXT DEFAULT 'outbound';

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS wait_minutes INTEGER NOT NULL DEFAULT 0;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS wait_fee_lkr INTEGER NOT NULL DEFAULT 0;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS outbound_completed_at TIMESTAMPTZ;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS return_started_at TIMESTAMPTZ;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS return_completed_at TIMESTAMPTZ;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS return_driver_id UUID REFERENCES drivers(id) ON DELETE SET NULL;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS return_dispatched_at TIMESTAMPTZ;

UPDATE bookings
SET current_leg = CASE
      WHEN status IN ('Completed', 'Delivered') THEN 'completed'
      ELSE 'outbound'
    END
WHERE current_leg IS NULL;

CREATE INDEX IF NOT EXISTS idx_bookings_scheduled_return_dispatch
  ON bookings (trip_type, current_leg, return_scheduled_at)
  WHERE trip_type = 'return' AND status = 'Return Scheduled';
