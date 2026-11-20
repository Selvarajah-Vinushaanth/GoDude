-- Migration 019: Driver-controlled Return Trip waiting timer + Rider wallet & Cash 10% savings deduction ledger

-- 1. Bookings: actual wait timer tracking on Return Trips
ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS wait_started_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS wait_ended_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS wait_seconds INTEGER NOT NULL DEFAULT 0;

-- 2. Drivers: in-app wallet balance and pending savings debt tracking
ALTER TABLE drivers
  ADD COLUMN IF NOT EXISTS wallet_balance_lkr INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS pending_savings_debt_lkr INTEGER NOT NULL DEFAULT 0;

-- 3. Immutable double-entry ledger for rider wallet earnings & cash 10% savings deductions
CREATE TABLE IF NOT EXISTS driver_wallet_transactions (
  id TEXT PRIMARY KEY,
  driver_id UUID NOT NULL REFERENCES drivers(id) ON DELETE CASCADE,
  booking_id TEXT REFERENCES bookings(id) ON DELETE SET NULL,
  tx_type TEXT NOT NULL CHECK (tx_type IN (
    'earning_credit',
    'cash_savings_deduction',
    'debt_recovery_deduction',
    'wallet_topup',
    'payout_withdrawal',
    'adjustment_reversal'
  )),
  amount_lkr INTEGER NOT NULL,
  requested_amount_lkr INTEGER NOT NULL DEFAULT 0,
  shortfall_lkr INTEGER NOT NULL DEFAULT 0,
  balance_before_lkr INTEGER NOT NULL DEFAULT 0,
  balance_after_lkr INTEGER NOT NULL DEFAULT 0,
  payment_method TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL DEFAULT 'Completed' CHECK (status IN ('Completed', 'Pending Recovery', 'Partial', 'Reversed')),
  note TEXT NOT NULL DEFAULT '',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Guarantees at most ONE active deduction or earning credit per booking
CREATE UNIQUE INDEX IF NOT EXISTS uq_driver_wallet_booking_tx_type
  ON driver_wallet_transactions (booking_id, tx_type)
  WHERE booking_id IS NOT NULL AND status != 'Reversed';

CREATE INDEX IF NOT EXISTS idx_driver_wallet_driver_created
  ON driver_wallet_transactions (driver_id, created_at DESC);
