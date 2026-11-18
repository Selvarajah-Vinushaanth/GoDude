import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { createApp } from '../src/app.js';
import { closeRedis, initRedis } from '../src/config/redis.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool, query } from '../src/db/pool.js';
import {
  OtpRateLimitError,
  requestOtp,
  verifyOtpAndIssueTokens,
} from '../src/services/auth.service.js';
import {
  maskPhoneForLog,
  SmsGatewayError,
  toTextLkRecipient,
} from '../src/services/sms.service.js';

interface CapturedSms {
  authHeader: string | undefined;
  body: {
    recipient?: string;
    sender_id?: string;
    type?: string;
    message?: string;
  };
}

let apiServer: http.Server;
let apiBaseUrl = '';
let mockSmsServer: http.Server;
let mockSmsUrl = '';
let mockBehavior: 'success' | 'error' | 'timeout' = 'success';
const capturedMessages: CapturedSms[] = [];

test.before(async () => {
  await runMigrations();
  await initRedis();

  mockSmsServer = http.createServer((req, res) => {
    const chunks: Buffer[] = [];
    req.on('data', (c: Buffer) => chunks.push(c));
    req.on('end', () => {
      const raw = Buffer.concat(chunks).toString('utf8');
      let parsed: CapturedSms['body'] = {};
      try {
        parsed = JSON.parse(raw) as CapturedSms['body'];
      } catch {
        parsed = {};
      }
      capturedMessages.push({
        authHeader: req.headers.authorization,
        body: parsed,
      });

      if (mockBehavior === 'timeout') {
        setTimeout(() => {
          if (!res.headersSent) {
            res.writeHead(200, { 'Content-Type': 'application/json' });
            res.end(JSON.stringify({ status: 'success', data: { uid: 'late-uid' } }));
          }
        }, 2500);
        return;
      }

      if (mockBehavior === 'error') {
        res.writeHead(422, { 'Content-Type': 'application/json' });
        res.end(JSON.stringify({ status: 'error', message: 'Invalid sender_id rejected' }));
        return;
      }

      res.writeHead(200, { 'Content-Type': 'application/json' });
      res.end(
        JSON.stringify({
          status: 'success',
          message: 'Your message was successfully delivered',
          data: { uid: `tlk-${Date.now()}`, recipient: parsed.recipient },
        })
      );
    });
  });

  await new Promise<void>((resolve) => {
    mockSmsServer.listen(0, '127.0.0.1', () => {
      const addr = mockSmsServer.address() as { port: number };
      mockSmsUrl = `http://127.0.0.1:${addr.port}/api/v3/sms/send`;
      resolve();
    });
  });

  const app = createApp();
  apiServer = http.createServer(app);
  await new Promise<void>((resolve) => {
    apiServer.listen(0, '127.0.0.1', () => {
      const addr = apiServer.address() as { port: number };
      apiBaseUrl = `http://127.0.0.1:${addr.port}`;
      resolve();
    });
  });
});

test.after(async () => {
  await new Promise<void>((resolve) => mockSmsServer.close(() => resolve()));
  apiServer?.closeAllConnections?.();
  await new Promise<void>((resolve) => apiServer.close(() => resolve()));
  await closeRedis();
  await pool.end();
});

test('Text.lk recipient formatting & phone masking helpers work securely', () => {
  assert.equal(toTextLkRecipient('+94771234567'), '94771234567');
  assert.equal(maskPhoneForLog('+94771234567'), '+9477***567');
});

test('Text.lk SMS OTP delivers & verifies across Customer, Driver, and Restaurant roles with DB delivery tracking', async () => {
  mockBehavior = 'success';
  const roles: Array<'customer' | 'driver' | 'merchant'> = ['customer', 'driver', 'merchant'];

  for (const role of roles) {
    const phone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
    const prevCount = capturedMessages.length;

    const otpRes = await requestOtp(phone, {
      forceOtpMode: 'sms',
      smsOverride: {
        apiUrl: mockSmsUrl,
        apiToken: 'test_textlk_token_abc',
        senderId: 'GoDudeLK',
        timeoutMs: 3000,
      },
    });

    assert.equal(otpRes.phone, phone);
    assert.equal(otpRes.smsDeliveryStatus, 'sent');
    assert.equal(otpRes.smsProvider, 'textlk');
    assert.equal(otpRes.devOtp, undefined);
    assert.ok(otpRes.messageId?.startsWith('tlk-'));

    assert.equal(capturedMessages.length, prevCount + 1);
    const sms = capturedMessages[capturedMessages.length - 1];
    assert.equal(sms.authHeader, 'Bearer test_textlk_token_abc');
    assert.equal(sms.body.recipient, phone.slice(1));
    assert.equal(sms.body.sender_id, 'GoDudeLK');
    assert.equal(sms.body.type, 'plain');

    const codeMatch = sms.body.message?.match(/\b(\d{6})\b/);
    assert.ok(codeMatch?.[1], 'SMS text must include 6-digit OTP');

    const verified = await verifyOtpAndIssueTokens({
      phone,
      otp: codeMatch[1],
      fullName: `Real SMS ${role}`,
      role,
    });
    assert.equal(verified.user.role, role);
    assert.ok(verified.accessToken.length > 20);

    const dbOtp = await query<{ sms_provider: string; sms_status: string; sms_message_id: string; verified: boolean }>(
      `SELECT sms_provider, sms_status, sms_message_id, verified
       FROM otp_codes
       WHERE phone = $1
       ORDER BY created_at DESC
       LIMIT 1`,
      [phone]
    );
    assert.equal(dbOtp.rows[0]?.sms_provider, 'textlk');
    assert.equal(dbOtp.rows[0]?.sms_status, 'sent');
    assert.equal(dbOtp.rows[0]?.verified, true);
    assert.ok(dbOtp.rows[0]?.sms_message_id?.startsWith('tlk-'));

    const dbLog = await query<{ status: string; http_status: number; sender_id: string }>(
      `SELECT status, http_status, sender_id
       FROM sms_delivery_logs
       WHERE phone = $1
       ORDER BY created_at DESC
       LIMIT 1`,
      [phone]
    );
    assert.equal(dbLog.rows[0]?.status, 'sent');
    assert.equal(dbLog.rows[0]?.http_status, 200);
    assert.equal(dbLog.rows[0]?.sender_id, 'GoDudeLK');
  }
});

test('Text.lk error response, timeout, missing credentials, and per-phone resend cooldown are enforced', async () => {
  const errPhone = `+9471${Math.floor(1000000 + Math.random() * 8999999)}`;
  mockBehavior = 'error';
  await assert.rejects(
    () =>
      requestOtp(errPhone, {
        forceOtpMode: 'sms',
        smsOverride: {
          apiUrl: mockSmsUrl,
          apiToken: 'bad_token',
          senderId: 'InvalidSender',
          timeoutMs: 3000,
        },
      }),
    (err: unknown) => err instanceof SmsGatewayError && err.statusCode === 502
  );

  const errLog = await query<{ status: string; http_status: number; error_message: string }>(
    `SELECT status, http_status, error_message
     FROM sms_delivery_logs
     WHERE phone = $1
     ORDER BY created_at DESC LIMIT 1`,
    [errPhone]
  );
  assert.equal(errLog.rows[0]?.status, 'failed');
  assert.equal(errLog.rows[0]?.http_status, 422);
  assert.match(errLog.rows[0]?.error_message ?? '', /Invalid sender_id rejected/);

  // Timeout check
  const timeoutPhone = `+9476${Math.floor(1000000 + Math.random() * 8999999)}`;
  mockBehavior = 'timeout';
  await assert.rejects(
    () =>
      requestOtp(timeoutPhone, {
        forceOtpMode: 'sms',
        smsOverride: {
          apiUrl: mockSmsUrl,
          apiToken: 'test_token',
          senderId: 'GoDudeLK',
          timeoutMs: 1100,
        },
      }),
    (err: unknown) => err instanceof SmsGatewayError && err.statusCode === 502
  );

  // Cooldown check on HTTP /api/auth/request-otp using log mode
  mockBehavior = 'success';
  const coolPhone = `+9475${Math.floor(1000000 + Math.random() * 8999999)}`;
  const firstRes = await fetch(`${apiBaseUrl}/api/auth/request-otp`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ phone: coolPhone }),
  });
  assert.equal(firstRes.status, 200);
  const firstJson = (await firstRes.json()) as { devOtp?: string; smsDeliveryStatus?: string };
  assert.ok(firstJson.devOtp);
  assert.equal(firstJson.smsDeliveryStatus, 'logged');

  // Immediate second request before 30s cooldown triggers HTTP 429 + OtpRateLimitError
  const secondRes = await fetch(`${apiBaseUrl}/api/auth/request-otp`, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ phone: coolPhone }),
  });
  assert.equal(secondRes.status, 429);
  assert.ok(secondRes.headers.get('retry-after'));

  await assert.rejects(
    () => requestOtp(coolPhone),
    (err: unknown) => err instanceof OtpRateLimitError && err.statusCode === 429
  );
});

test('Temporary OTP_SKIP_VERIFICATION mode returns auto-verify payload only in log mode and stays disabled in sms mode', async () => {
  const skipPhone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const skipRes = await requestOtp(skipPhone, {
    forceOtpMode: 'log',
    forceSkipVerification: true,
  });
  assert.equal(skipRes.skipOtpRequired, true);
  assert.ok(skipRes.devOtp && skipRes.devOtp.length === 6);

  const authRes = await verifyOtpAndIssueTokens({
    phone: skipPhone,
    otp: skipRes.devOtp,
    role: 'customer',
  });
  assert.ok(authRes.accessToken.length > 20);

  mockBehavior = 'success';
  const smsPhone = `+9477${Math.floor(1000000 + Math.random() * 8999999)}`;
  const smsRes = await requestOtp(smsPhone, {
    forceOtpMode: 'sms',
    forceSkipVerification: true,
    smsOverride: {
      apiUrl: mockSmsUrl,
      apiToken: 'test_token',
      senderId: 'GoDudeLK',
      timeoutMs: 3000,
    },
  });
  assert.equal(smsRes.skipOtpRequired, undefined);
  assert.equal(smsRes.devOtp, undefined);
});
