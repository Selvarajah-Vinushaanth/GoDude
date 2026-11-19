-- ============================================================================
-- Migration 016:
--   1. Allow approved restaurants to open 24/7 when toggled OPEN by merchant/admin
--      (replace restrictive 06:00-23:00 default operating_hours with 00:00-23:59)
--   2. Revert extra 10% food service fee & calculate 10% Food Delivery Savings
--      ONLY from Delivery Fee (Savings = Delivery Fee × 10%)
-- ============================================================================

ALTER TABLE restaurants
  ALTER COLUMN operating_hours SET DEFAULT '{"open":"00:00","close":"23:59","timezone":"Asia/Colombo","days":[0,1,2,3,4,5,6]}'::jsonb;

UPDATE restaurants
SET operating_hours = '{"open":"00:00","close":"23:59","timezone":"Asia/Colombo","days":[0,1,2,3,4,5,6]}'::jsonb
WHERE operating_hours IS NULL
   OR (operating_hours->>'open' = '06:00' AND operating_hours->>'close' IN ('23:00', '23:30'));

UPDATE delivery_config
SET service_fee_lkr = 0
WHERE id = 'default';

-- Reconcile existing Food Delivery bookings: no extra 10% service fee, 10% savings = 10% of delivery fee
UPDATE bookings
SET service_fee_lkr = 0,
    total_paid_lkr = GREATEST(0, COALESCE(subtotal_lkr, 0) - COALESCE(discount_lkr, 0)) + COALESCE(delivery_or_service_fee_lkr, 0),
    savings_earned_lkr = ROUND(GREATEST(0, COALESCE(delivery_or_service_fee_lkr, 0)) * 0.10)::int
WHERE service_type = 'Food Delivery';

UPDATE savings_transactions st
SET eligible_base_amount_lkr = COALESCE(b.delivery_or_service_fee_lkr, 0),
    amount_lkr = ROUND(GREATEST(0, COALESCE(b.delivery_or_service_fee_lkr, 0)) * 0.10)::int
FROM bookings b
WHERE st.reference_id = b.id
  AND st.type = 'credit_order'
  AND b.service_type = 'Food Delivery';
