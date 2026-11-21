import crypto from 'node:crypto';
import jwt, { SignOptions } from 'jsonwebtoken';
import { env } from '../config/env.js';
import { query, withTransaction } from '../db/pool.js';
import {
  recordLoggedOtpDelivery,
  sendOtpSms,
  TextLkRuntimeConfig,
} from './sms.service.js';

export class OtpRateLimitError extends Error {
  readonly statusCode: number;
  readonly retryAfterSeconds?: number;
  constructor(message: string, statusCode = 429, retryAfterSeconds?: number) {
    super(message);
    this.name = 'OtpRateLimitError';
    this.statusCode = statusCode;
    this.retryAfterSeconds = retryAfterSeconds;
  }
}

export interface AuthTokenPayload {
  sub: string;
  accountId: string;
  phone: string;
  role: string;
  adminBridge?: boolean;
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

export async function requestOtp(
  phoneInput: string,
  options?: {
    forceOtpMode?: 'log' | 'sms';
    forceSkipVerification?: boolean;
    smsOverride?: Partial<TextLkRuntimeConfig>;
  }
): Promise<{
  phone: string;
  expiresInSeconds: number;
  smsDeliveryStatus: 'sent' | 'logged';
  smsProvider: string;
  messageId?: string | null;
  resendAfterSeconds: number;
  skipOtpRequired?: boolean;
  devOtp?: string;
}> {
  const phone = normalizeSriLankaPhone(phoneInput);

  // Preserve anti-abuse security: enforce per-phone resend cooldown and hourly cap
  const rateRes = await query<{
    hourly_count: string;
    latest_age_seconds: number | null;
    latest_verified: boolean | null;
    latest_expired: boolean | null;
  }>(
    `SELECT
       COUNT(*) FILTER (WHERE created_at >= NOW() - INTERVAL '1 hour')::text AS hourly_count,
       EXTRACT(EPOCH FROM (NOW() - MAX(created_at))) AS latest_age_seconds,
       (ARRAY_AGG(verified ORDER BY created_at DESC))[1] AS latest_verified,
       (ARRAY_AGG((expires_at < NOW()) ORDER BY created_at DESC))[1] AS latest_expired
     FROM otp_codes
     WHERE phone = $1`,
    [phone]
  );

  const stats = rateRes.rows[0];
  if (Number(stats?.hourly_count ?? 0) >= env.otpMaxPerHour) {
    throw new OtpRateLimitError(
      'Maximum hourly OTP limit reached for this mobile number. Please try again later.',
      429
    );
  }
  if (
    env.otpResendCooldownSeconds > 0 &&
    stats?.latest_age_seconds !== null &&
    stats?.latest_age_seconds !== undefined &&
    stats.latest_verified === false &&
    stats.latest_expired === false &&
    stats.latest_age_seconds < env.otpResendCooldownSeconds
  ) {
    const waitSec = Math.max(
      1,
      Math.ceil(env.otpResendCooldownSeconds - Number(stats.latest_age_seconds))
    );
    throw new OtpRateLimitError(
      `Please wait ${waitSec}s before requesting another OTP code.`,
      429,
      waitSec
    );
  }

  const otp = String(crypto.randomInt(100000, 999999));
  const otpHash = sha256(`${phone}:${otp}`);
  const expiresInSeconds = 300;

  const insertRes = await query<{ id: string }>(
    `INSERT INTO otp_codes (phone, otp_hash, expires_at)
     VALUES ($1, $2, NOW() + INTERVAL '5 minutes')
     RETURNING id`,
    [phone, otpHash]
  );
  const otpCodeId = insertRes.rows[0].id;

  const activeOtpMode = options?.forceOtpMode ?? env.otpMode;
  if (activeOtpMode === 'sms') {
    const smsResult = await sendOtpSms(
      { otpCodeId, phone, otp },
      options?.smsOverride
    );
    return {
      phone,
      expiresInSeconds,
      smsDeliveryStatus: smsResult.status,
      smsProvider: smsResult.provider,
      messageId: smsResult.messageId,
      resendAfterSeconds: env.otpResendCooldownSeconds,
    };
  }

  const skipOtpRequired = Boolean(options?.forceSkipVerification ?? env.otpSkipVerification);
  await recordLoggedOtpDelivery({ otpCodeId, phone });
  console.log(`[OTP] Verification code for ${phone}: ${otp}`);
  return {
    phone,
    expiresInSeconds,
    smsDeliveryStatus: 'logged',
    smsProvider: 'log',
    resendAfterSeconds: env.otpResendCooldownSeconds,
    ...(skipOtpRequired ? { skipOtpRequired: true, devOtp: otp } : {}),
    ...(!skipOtpRequired && env.nodeEnv !== 'production' ? { devOtp: otp } : {}),
  };
}

function resolveExistingUserRole(
  currentRole: string,
  requestedRole?: 'customer' | 'driver' | 'merchant'
): string {
  if (!requestedRole || requestedRole === 'customer') {
    return currentRole;
  }
  if (currentRole === 'customer') {
    return requestedRole;
  }
  if (currentRole === 'admin' || currentRole === requestedRole) {
    return currentRole;
  }
  if (currentRole === 'partner') {
    throw new Error(
      'Driver and Restaurant portals are strictly separated. Sign in using a dedicated Driver Partner or Restaurant Partner account.'
    );
  }
  const registeredLabel =
    currentRole === 'driver' ? 'Driver Partner' : 'Restaurant Partner';
  throw new Error(
    `This account is registered as a ${registeredLabel}. Sign in under ${registeredLabel} or use a separate phone/Google account.`
  );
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
    let isNewUser = false;
    if (!user) {
      isNewUser = true;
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
    } else {
      const nextRole = resolveExistingUserRole(user.role, params.role);
      if (nextRole !== user.role) {
        await client.query('UPDATE users SET role = $2, updated_at = NOW() WHERE id = $1', [
          user.id,
          nextRole,
        ]);
        user = { ...user, role: nextRole };
      }
    }

    const session = await issueUserSession(client, user);
    return {
      ...session,
      isNewUser: isNewUser || user.full_name.startsWith('GoDude User '),
    };
  });
}

async function issueUserSession(
  client: { query: typeof query },
  user: {
    id: string;
    account_id: string;
    phone: string | null;
    full_name: string;
    email: string;
    role: string;
  }
) {
  const accessToken = signAccessToken({
    sub: user.id,
    accountId: user.account_id,
    phone: user.phone ?? '',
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
      phone: user.phone ?? '',
      fullName: user.full_name,
      email: user.email,
      role: user.role,
    },
  };
}

export async function verifyGoogleAndIssueTokens(params: {
  idToken: string;
  role?: 'customer' | 'driver' | 'merchant';
}) {
  const tokenResp = await fetch(
    `https://oauth2.googleapis.com/tokeninfo?id_token=${encodeURIComponent(params.idToken)}`
  );
  if (!tokenResp.ok) {
    throw new Error('Google ID token verification failed.');
  }

  const claims = (await tokenResp.json()) as {
    sub?: string;
    email?: string;
    email_verified?: string;
    name?: string;
    picture?: string;
    aud?: string;
  };

  const googleId = claims.sub;
  const googleEmail = claims.email;
  if (!googleId || !googleEmail || claims.email_verified !== 'true') {
    throw new Error('Google account email is missing or not verified.');
  }
  if (env.googleClientId && claims.aud !== env.googleClientId) {
    throw new Error('Google ID token audience mismatch.');
  }

  return withTransaction(async (client) => {
    const existing = await client.query<{
      id: string;
      account_id: string;
      phone: string | null;
      full_name: string;
      email: string;
      role: string;
    }>(
      `SELECT id, account_id, phone, full_name, email, role
       FROM users
       WHERE google_id = $1 OR (LOWER(email) = LOWER($2) AND email != '')
       LIMIT 1`,
      [googleId, googleEmail]
    );

    const role =
      params.role === 'driver' || params.role === 'merchant'
        ? params.role
        : 'customer';

    let user = existing.rows[0];
    let isNewUser = false;

    if (!user) {
      isNewUser = true;
      const accountSuffix = crypto.randomInt(100000, 999999);
      const accountId = `GD-LK-${accountSuffix}`;
      const inserted = await client.query<{
        id: string;
        account_id: string;
        phone: string | null;
        full_name: string;
        email: string;
        role: string;
      }>(
        `INSERT INTO users (account_id, phone, full_name, email, google_id, avatar_url, role)
         VALUES ($1, NULL, $2, $3, $4, $5, $6)
         RETURNING id, account_id, phone, full_name, email, role`,
        [
          accountId,
          claims.name?.trim() || googleEmail.split('@')[0],
          googleEmail,
          googleId,
          claims.picture ?? '',
          role,
        ]
      );
      user = inserted.rows[0];
    } else {
      const nextRole = resolveExistingUserRole(user.role, params.role);
      await client.query(
        `UPDATE users
         SET google_id = COALESCE(google_id, $2),
             avatar_url = CASE WHEN avatar_url = '' THEN $3 ELSE avatar_url END,
             role = $4,
             updated_at = NOW()
         WHERE id = $1`,
        [user.id, googleId, claims.picture ?? '', nextRole]
      );
      user = { ...user, role: nextRole };
    }

    const session = await issueUserSession(client, user);
    return { ...session, isNewUser };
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
    if (!row || row.expired) {
      throw new Error('Refresh token invalid or expired');
    }

    if (row.revoked) {
      // Grace window for concurrent parallel requests refreshing with the same token simultaneously
      const recentRes = await client.query<{ id: string }>(
        `SELECT id FROM refresh_tokens
         WHERE user_id = $1 AND revoked = FALSE AND created_at > NOW() - INTERVAL '15 seconds'
         ORDER BY created_at DESC LIMIT 1`,
        [row.user_id]
      );
      if (!recentRes.rows[0]) {
        throw new Error('Refresh token invalid or expired');
      }
    } else {
      await client.query('UPDATE refresh_tokens SET revoked = TRUE WHERE id = $1', [row.id]);
    }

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
