-- Migration 018: Return trip status check constraint fix + industry-standard payment lifecycle audit schema

-- 1. Extend bookings.status check constraint to include return-trip & all operational states
DO $$
BEGIN
  ALTER TABLE bookings DROP CONSTRAINT IF EXISTS bookings_status_check;
  ALTER TABLE bookings ADD CONSTRAINT bookings_status_check
    CHECK (status IN (
      'Searching', 'Confirmed', 'Preparing', 'Ready for Pickup',
      'Rider Assigned', 'Arrived', 'On the Way',
      'Waiting for Return', 'Return Scheduled',
      'Delivery Failed', 'Return Initiated', 'Returned to Sender',
      'Delivered', 'Completed', 'Cancelled'
    ));
END $$;

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS payment_authorized_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS payment_captured_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS payment_voided_at TIMESTAMPTZ;

-- 2. Extend payment_transactions.status check constraint to support authorize / capture / void / refund
DO $$
DECLARE
  c RECORD;
BEGIN
  FOR c IN
    SELECT conname
    FROM pg_constraint
    WHERE conrelid = 'payment_transactions'::regclass
      AND contype = 'c'
      AND pg_get_constraintdef(oid) LIKE '%status%'
  LOOP
    EXECUTE format('ALTER TABLE payment_transactions DROP CONSTRAINT IF EXISTS %I', c.conname);
  END LOOP;

  ALTER TABLE payment_transactions ADD CONSTRAINT payment_transactions_status_check
    CHECK (status IN ('authorized', 'pending', 'verified', 'captured', 'voided', 'failed', 'refunded'));
END $$;

ALTER TABLE payment_transactions
  ADD COLUMN IF NOT EXISTS authorized_amount_lkr INTEGER,
  ADD COLUMN IF NOT EXISTS captured_amount_lkr INTEGER,
  ADD COLUMN IF NOT EXISTS authorized_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS captured_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS voided_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS lifecycle_note TEXT;

-- Backfill lifecycle timestamps on historical rows without altering their financial states
UPDATE payment_transactions
SET captured_amount_lkr = COALESCE(captured_amount_lkr, amount_lkr),
    captured_at = COALESCE(captured_at, created_at)
WHERE status = 'verified' AND captured_at IS NULL;
