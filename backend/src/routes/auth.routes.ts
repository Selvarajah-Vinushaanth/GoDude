import { Router } from 'express';
import { z } from 'zod';
import {
  OtpRateLimitError,
  requestOtp,
  rotateRefreshToken,
  verifyGoogleAndIssueTokens,
  verifyOtpAndIssueTokens,
} from '../services/auth.service.js';
import { SmsGatewayError } from '../services/sms.service.js';
import { query } from '../db/pool.js';

export const authRouter = Router();

const requestOtpSchema = z.object({
  phone: z.string().min(9).max(16),
});

const verifyOtpSchema = z.object({
  phone: z.string().min(9).max(16),
  otp: z.string().length(6),
  fullName: z.string().min(2).max(80).optional(),
  email: z.string().email().optional().or(z.literal('')),
  role: z.enum(['customer', 'driver', 'merchant']).optional(),
});

const refreshSchema = z.object({
  refreshToken: z.string().min(20),
});

const googleAuthSchema = z.object({
  idToken: z.string().min(20),
  role: z.enum(['customer', 'driver', 'merchant']).optional(),
});

authRouter.post('/request-otp', async (req, res) => {
  try {
    const parsed = requestOtpSchema.parse(req.body);
    const result = await requestOtp(parsed.phone);
    res.json({ ok: true, ...result });
  } catch (err) {
    if (err instanceof OtpRateLimitError) {
      if (err.retryAfterSeconds) {
        res.setHeader('Retry-After', String(err.retryAfterSeconds));
      }
      res.status(err.statusCode).json({
        error: err.message,
        retryAfterSeconds: err.retryAfterSeconds,
      });
      return;
    }
    if (err instanceof SmsGatewayError) {
      res.status(err.statusCode).json({ error: err.message });
      return;
    }
    res.status(400).json({
      error: err instanceof Error ? err.message : 'Failed to request OTP',
    });
  }
});

authRouter.post('/verify-otp', async (req, res) => {
  try {
    const parsed = verifyOtpSchema.parse(req.body);
    const result = await verifyOtpAndIssueTokens(parsed);
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(400).json({
      error: err instanceof Error ? err.message : 'OTP verification failed',
    });
  }
});

authRouter.post('/google', async (req, res) => {
  try {
    const parsed = googleAuthSchema.parse(req.body);
    const result = await verifyGoogleAndIssueTokens(parsed);
    res.json({ ok: true, ...result });
  } catch (err) {
    res.status(401).json({
      error: err instanceof Error ? err.message : 'Google authentication failed',
    });
  }
});

authRouter.post('/refresh', async (req, res) => {
  try {
    const parsed = refreshSchema.parse(req.body);
    const tokens = await rotateRefreshToken(parsed.refreshToken);
    res.json({ ok: true, ...tokens });
  } catch (err) {
    res.status(401).json({
      error: err instanceof Error ? err.message : 'Invalid refresh token',
    });
  }
});

authRouter.post('/logout', async (req, res) => {
  const token = (req.body as { refreshToken?: string })?.refreshToken;
  if (token) {
    const crypto = await import('node:crypto');
    const hash = crypto.createHash('sha256').update(token).digest('hex');
    await query('UPDATE refresh_tokens SET revoked = TRUE WHERE token_hash = $1', [hash]);
  }
  res.json({ ok: true });
});
