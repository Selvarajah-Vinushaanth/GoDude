-- Migration 013: SMS Delivery Tracking for OTP Codes (Text.lk & Fallback Logs)

ALTER TABLE otp_codes
  ADD COLUMN IF NOT EXISTS sms_provider TEXT NOT NULL DEFAULT 'log',
  ADD COLUMN IF NOT EXISTS sms_status TEXT NOT NULL DEFAULT 'logged',
  ADD COLUMN IF NOT EXISTS sms_message_id TEXT,
  ADD COLUMN IF NOT EXISTS sms_error TEXT,
  ADD COLUMN IF NOT EXISTS sms_sent_at TIMESTAMPTZ;

CREATE TABLE IF NOT EXISTS sms_delivery_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  otp_code_id UUID REFERENCES otp_codes(id) ON DELETE SET NULL,
  phone TEXT NOT NULL,
  provider TEXT NOT NULL,
  recipient TEXT NOT NULL,
  sender_id TEXT NOT NULL DEFAULT '',
  status TEXT NOT NULL CHECK (status IN ('pending', 'sent', 'failed', 'logged')),
  provider_message_id TEXT,
  http_status INTEGER,
  error_message TEXT,
  duration_ms INTEGER,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_sms_delivery_logs_phone_created
  ON sms_delivery_logs (phone, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_sms_delivery_logs_otp_id
  ON sms_delivery_logs (otp_code_id);
