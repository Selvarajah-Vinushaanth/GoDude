-- Migration 025: Live Trip Share Tracking Links, Offer Governance (Approval/Radius/Caps), and Admin Finance RBAC

ALTER TABLE bookings
  ADD COLUMN IF NOT EXISTS share_token VARCHAR(64) UNIQUE,
  ADD COLUMN IF NOT EXISTS share_expires_at TIMESTAMPTZ;

CREATE INDEX IF NOT EXISTS idx_bookings_share_token
  ON bookings(share_token)
  WHERE share_token IS NOT NULL;

ALTER TABLE promotional_offers
  ADD COLUMN IF NOT EXISTS approval_status VARCHAR(24) NOT NULL DEFAULT 'approved',
  ADD COLUMN IF NOT EXISTS max_redemptions INTEGER,
  ADD COLUMN IF NOT EXISTS redemption_count INTEGER NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS radius_km DOUBLE PRECISION NOT NULL DEFAULT 15.0,
  ADD COLUMN IF NOT EXISTS lat DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS lng DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS approved_by UUID,
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS rejection_reason TEXT;

-- Backfill coordinates for existing restaurant offers when linked via restaurant name/title
UPDATE promotional_offers po
SET lat = COALESCE(po.lat, r.lat),
    lng = COALESCE(po.lng, r.lng)
FROM restaurants r
WHERE po.lat IS NULL
  AND (
    LOWER(po.business_name) = LOWER(r.name)
    OR LOWER(po.title) LIKE '%' || LOWER(r.name) || '%'
  );

-- Admin Panel Role-Based Access Scope ('super_admin' | 'finance_admin')
ALTER TABLE users
  ADD COLUMN IF NOT EXISTS admin_scope VARCHAR(32) NOT NULL DEFAULT 'super_admin';
