import crypto from 'node:crypto';
import jwt, { SignOptions } from 'jsonwebtoken';
import { env } from '../config/env.js';
import { query, withTransaction } from '../db/pool.js';

export interface AuthTokenPayload {
  sub: string;
  accountId: string;
  phone: string;
  role: string;
}

export function normalizeSriLankaPhone(raw: string): string {
  const cleaned = raw.replace(/[\s\-()]/g, '');
  if (/^\+94\d{9}$/.test(cleaned)) return cleaned;
  if (/^94\d{9}$/.test(cleaned)) return `+${cleaned}`;
  if (/^0\d{9}$/.test(cleaned)) return `+94${cleaned.slice(1)}`;
  throw new Error('Invalid Sri Lankan phone number. Expected +947XXXXXXXX or 07XXXXXXXX.');
}

function sha256(value: string): string {
  return crypto.createHash('sha256').update(value).digest('hex');
}

export function signAccessToken(payload: AuthTokenPayload): string {
  return jwt.sign(payload, env.jwtAccessSecret, {
    expiresIn: env.accessTokenTtl as SignOptions['expiresIn'],
  });
}

export function verifyAccessToken(token: string): AuthTokenPayload {
  return jwt.verify(token, env.jwtAccessSecret) as AuthTokenPayload;
}

export async function requestOtp(phoneInput: string): Promise<{
  phone: string;
  expiresInSeconds: number;
  devOtp?: string;
}> {
  const phone = normalizeSriLankaPhone(phoneInput);
  const otp = String(crypto.randomInt(100000, 999999));
  const otpHash = sha256(`${phone}:${otp}`);
  const expiresInSeconds = 300;

  await query(
    `INSERT INTO otp_codes (phone, otp_hash, expires_at)
     VALUES ($1, $2, NOW() + INTERVAL '5 minutes')`,
    [phone, otpHash]
  );

  if (env.otpMode === 'sms' && env.smsProviderUrl && env.smsProviderApiKey) {
    const resp = await fetch(env.smsProviderUrl, {
      method: 'POST',
      headers: {
        'Content-Type': 'application/json',
        Authorization: `Bearer ${env.smsProviderApiKey}`,
      },
      body: JSON.stringify({
        to: phone,
        message: `Your GO dUDe verification code is ${otp}. Valid for 5 minutes.`,
      }),
    });
    if (!resp.ok) {
      console.error('[Auth] SMS gateway error:', resp.status, await resp.text());
    }
    return { phone, expiresInSeconds };
  }

  console.log(`[OTP] Verification code for ${phone}: ${otp}`);
  return {
    phone,
    expiresInSeconds,
    devOtp: env.nodeEnv !== 'production' ? otp : undefined,
  };
}

export async function verifyOtpAndIssueTokens(params: {
  phone: string;
  otp: string;
  fullName?: string;
  email?: string;
  role?: 'customer' | 'driver' | 'merchant';
}) {
  const phone = normalizeSriLankaPhone(params.phone);
  const candidateHash = sha256(`${phone}:${params.otp.trim()}`);

  return withTransaction(async (client) => {
    const otpRowRes = await client.query<{
      id: string;
      otp_hash: string;
      attempts: number;
      verified: boolean;
      expired: boolean;
    }>(
      `SELECT id, otp_hash, attempts, verified, (expires_at < NOW()) AS expired
       FROM otp_codes
       WHERE phone = $1
       ORDER BY created_at DESC
       LIMIT 1`,
      [phone]
    );

    const otpRow = otpRowRes.rows[0];
    if (!otpRow || otpRow.verified || otpRow.expired) {
      throw new Error('OTP expired or not requested. Please request a new code.');
    }
    if (otpRow.attempts >= 5) {
      throw new Error('Too many invalid attempts. Please request a new OTP.');
    }

    if (otpRow.otp_hash !== candidateHash) {
      await client.query('UPDATE otp_codes SET attempts = attempts + 1 WHERE id = $1', [
        otpRow.id,
      ]);
      throw new Error('Incorrect verification code.');
    }

    await client.query('UPDATE otp_codes SET verified = TRUE WHERE id = $1', [otpRow.id]);

    const existingUser = await client.query<{
      id: string;
      account_id: string;
      phone: string;
      full_name: string;
      email: string;
      role: string;
    }>('SELECT id, account_id, phone, full_name, email, role FROM users WHERE phone = $1', [
      phone,
    ]);

    let user = existingUser.rows[0];
    if (!user) {
      const accountSuffix = crypto.randomInt(100000, 999999);
      const accountId = `GD-LK-${accountSuffix}`;
      const defaultName = params.fullName?.trim() || `GoDude User ${phone.slice(-4)}`;
      const role =
        params.role === 'driver' || params.role === 'merchant'
          ? params.role
          : 'customer';

      const inserted = await client.query<{
        id: string;
        account_id: string;
        phone: string;
        full_name: string;
        email: string;
        role: string;
      }>(
        `INSERT INTO users (account_id, phone, full_name, email, role)
         VALUES ($1, $2, $3, $4, $5)
         RETURNING id, account_id, phone, full_name, email, role`,
        [accountId, phone, defaultName, params.email?.trim() || '', role]
      );
      user = inserted.rows[0];
    }

    const accessToken = signAccessToken({
      sub: user.id,
      accountId: user.account_id,
      phone: user.phone,
      role: user.role,
    });

    const rawRefresh = crypto.randomBytes(48).toString('hex');
    await client.query(
      `INSERT INTO refresh_tokens (user_id, token_hash, expires_at)
       VALUES ($1, $2, NOW() + ($3 || ' days')::INTERVAL)`,
      [user.id, sha256(rawRefresh), String(env.refreshTokenTtlDays)]
    );

    return {
      accessToken,
      refreshToken: rawRefresh,
      user: {
        id: user.id,
        accountId: user.account_id,
        phone: user.phone,
        fullName: user.full_name,
        email: user.email,
        role: user.role,
      },
    };
  });
}

export async function rotateRefreshToken(rawRefreshToken: string) {
  const tokenHash = sha256(rawRefreshToken);

  return withTransaction(async (client) => {
    const res = await client.query<{
      id: string;
      user_id: string;
      revoked: boolean;
      expired: boolean;
      account_id: string;
      phone: string;
      role: string;
    }>(
      `SELECT rt.id, rt.user_id, rt.revoked, (rt.expires_at < NOW()) AS expired,
              u.account_id, u.phone, u.role
       FROM refresh_tokens rt
       JOIN users u ON u.id = rt.user_id
       WHERE rt.token_hash = $1`,
      [tokenHash]
    );

    const row = res.rows[0];
    if (!row || row.revoked || row.expired) {
      throw new Error('Refresh token invalid or expired');
    }

    await client.query('UPDATE refresh_tokens SET revoked = TRUE WHERE id = $1', [row.id]);

    const newRefresh = crypto.randomBytes(48).toString('hex');
    await client.query(
      `INSERT INTO refresh_tokens (user_id, token_hash, expires_at)
       VALUES ($1, $2, NOW() + ($3 || ' days')::INTERVAL)`,
      [row.user_id, sha256(newRefresh), String(env.refreshTokenTtlDays)]
    );

    const accessToken = signAccessToken({
      sub: row.user_id,
      accountId: row.account_id,
      phone: row.phone,
      role: row.role,
    });

    return { accessToken, refreshToken: newRefresh };
  });
}
