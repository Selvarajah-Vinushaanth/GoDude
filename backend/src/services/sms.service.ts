import { env } from '../config/env.js';
import { query } from '../db/pool.js';

export class SmsGatewayError extends Error {
  readonly statusCode: number;
  constructor(message: string, statusCode = 502) {
    super(message);
    this.name = 'SmsGatewayError';
    this.statusCode = statusCode;
  }
}

export interface SmsDeliveryResult {
  provider: 'textlk' | 'custom' | 'log';
  status: 'sent' | 'logged';
  recipient: string;
  messageId: string | null;
  httpStatus: number | null;
  durationMs: number;
}

export function maskPhoneForLog(phone: string): string {
  if (phone.length <= 6) return '***';
  return `${phone.slice(0, 5)}***${phone.slice(-3)}`;
}

/** Text.lk API v3 expects international format without the leading '+' (e.g. '94771234567'). */
export function toTextLkRecipient(e164Phone: string): string {
  return e164Phone.replace(/^\+/, '');
}

async function recordSmsDeliveryStatus(params: {
  otpCodeId: string;
  phone: string;
  provider: string;
  recipient: string;
  senderId: string;
  status: 'sent' | 'failed' | 'logged';
  messageId: string | null;
  httpStatus: number | null;
  errorMessage: string | null;
  durationMs: number;
}): Promise<void> {
  await Promise.all([
    query(
      `UPDATE otp_codes
       SET sms_provider = $2,
           sms_status = $3,
           sms_message_id = $4,
           sms_error = $5,
           sms_sent_at = CASE WHEN $3 = 'sent' THEN NOW() ELSE sms_sent_at END
       WHERE id = $1`,
      [params.otpCodeId, params.provider, params.status, params.messageId, params.errorMessage]
    ),
    query(
      `INSERT INTO sms_delivery_logs
         (otp_code_id, phone, provider, recipient, sender_id, status, provider_message_id, http_status, error_message, duration_ms)
       VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)`,
      [
        params.otpCodeId,
        params.phone,
        params.provider,
        params.recipient,
        params.senderId,
        params.status,
        params.messageId,
        params.httpStatus,
        params.errorMessage,
        params.durationMs,
      ]
    ),
  ]).catch((err) => {
    console.error(
      '[SMS] Failed to persist SMS delivery tracking:',
      err instanceof Error ? err.message : err
    );
  });
}

export interface TextLkRuntimeConfig {
  apiUrl: string;
  apiToken: string;
  senderId: string;
  timeoutMs: number;
}

function resolveRuntimeConfig(override?: Partial<TextLkRuntimeConfig>): TextLkRuntimeConfig {
  return {
    apiUrl: (override?.apiUrl ?? env.textLkApiUrl).trim(),
    apiToken: (override?.apiToken ?? env.textLkApiToken).trim(),
    senderId: (override?.senderId ?? env.textLkSenderId).trim(),
    timeoutMs: Math.max(1000, override?.timeoutMs ?? env.textLkTimeoutMs),
  };
}

export async function recordLoggedOtpDelivery(params: {
  otpCodeId: string;
  phone: string;
}): Promise<void> {
  await recordSmsDeliveryStatus({
    otpCodeId: params.otpCodeId,
    phone: params.phone,
    provider: 'log',
    recipient: toTextLkRecipient(params.phone),
    senderId: '',
    status: 'logged',
    messageId: null,
    httpStatus: null,
    errorMessage: null,
    durationMs: 0,
  });
}

export async function sendOtpSms(
  params: {
    otpCodeId: string;
    phone: string;
    otp: string;
  },
  configOverride?: Partial<TextLkRuntimeConfig>
): Promise<SmsDeliveryResult> {
  const cfg = resolveRuntimeConfig(configOverride);
  const recipient = toTextLkRecipient(params.phone);
  const maskedPhone = maskPhoneForLog(params.phone);
  const isTextLkUrl =
    cfg.apiUrl.toLowerCase().includes('text.lk') || !env.smsProviderUrl || Boolean(configOverride?.apiUrl);
  const provider: 'textlk' | 'custom' = isTextLkUrl ? 'textlk' : 'custom';

  if (!cfg.apiUrl || !cfg.apiToken) {
    const errMsg = 'Text.lk SMS credentials are not configured (TEXTLK_API_TOKEN missing).';
    console.error(`[SMS] ${errMsg} target=${maskedPhone}`);
    await recordSmsDeliveryStatus({
      otpCodeId: params.otpCodeId,
      phone: params.phone,
      provider,
      recipient,
      senderId: cfg.senderId,
      status: 'failed',
      messageId: null,
      httpStatus: null,
      errorMessage: errMsg,
      durationMs: 0,
    });
    throw new SmsGatewayError('SMS verification service is currently unavailable.', 502);
  }

  if (provider === 'textlk' && !cfg.senderId) {
    const errMsg = 'Text.lk sender ID is not configured (TEXTLK_SENDER_ID missing).';
    console.error(`[SMS] ${errMsg} target=${maskedPhone}`);
    await recordSmsDeliveryStatus({
      otpCodeId: params.otpCodeId,
      phone: params.phone,
      provider,
      recipient,
      senderId: '',
      status: 'failed',
      messageId: null,
      httpStatus: null,
      errorMessage: errMsg,
      durationMs: 0,
    });
    throw new SmsGatewayError('SMS verification service is currently unavailable.', 502);
  }

  const smsText = `Your GO dUDe verification code is ${params.otp}. Valid for 5 minutes. Do not share this code with anyone.`;
  const payload =
    provider === 'textlk'
      ? {
          recipient,
          sender_id: cfg.senderId,
          type: 'plain',
          message: smsText,
        }
      : {
          to: params.phone,
          message: smsText,
        };

  const startedAt = Date.now();
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), cfg.timeoutMs);

  let httpStatus: number | null = null;
  try {
    const resp = await fetch(cfg.apiUrl, {
      method: 'POST',
      headers: {
        Authorization: `Bearer ${cfg.apiToken}`,
        'Content-Type': 'application/json',
        Accept: 'application/json',
      },
      body: JSON.stringify(payload),
      signal: controller.signal,
    });

    httpStatus = resp.status;
    const rawBody = await resp.text();
    const durationMs = Date.now() - startedAt;

    let parsed: Record<string, unknown> | null = null;
    try {
      parsed = rawBody ? (JSON.parse(rawBody) as Record<string, unknown>) : null;
    } catch {
      parsed = null;
    }

    const bodyStatus = parsed?.status;
    const bodyIndicatesError =
      bodyStatus === 'error' ||
      bodyStatus === false ||
      (provider === 'textlk' && bodyStatus !== undefined && bodyStatus !== 'success' && bodyStatus !== true);

    if (!resp.ok || bodyIndicatesError) {
      const gatewayMsg =
        (typeof parsed?.message === 'string' && parsed.message) ||
        (typeof parsed?.error === 'string' && parsed.error) ||
        rawBody.slice(0, 240) ||
        `HTTP ${resp.status}`;

      console.error(
        `[SMS][${provider}] Delivery failed target=${maskedPhone} http=${resp.status} durationMs=${durationMs} error=${gatewayMsg}`
      );
      await recordSmsDeliveryStatus({
        otpCodeId: params.otpCodeId,
        phone: params.phone,
        provider,
        recipient,
        senderId: cfg.senderId,
        status: 'failed',
        messageId: null,
        httpStatus,
        errorMessage: gatewayMsg,
        durationMs,
      });
      throw new SmsGatewayError(
        'Unable to deliver verification SMS right now. Please verify your mobile number or try again shortly.',
        502
      );
    }

    const dataObj =
      parsed && typeof parsed.data === 'object' && parsed.data !== null
        ? (parsed.data as Record<string, unknown>)
        : null;
    const messageId =
      (typeof dataObj?.uid === 'string' && dataObj.uid) ||
      (typeof parsed?.uid === 'string' && parsed.uid) ||
      (typeof dataObj?.id === 'string' && dataObj.id) ||
      null;

    console.info(
      `[SMS][${provider}] OTP SMS dispatched target=${maskedPhone} http=${resp.status} uid=${messageId ?? 'n/a'} durationMs=${durationMs}`
    );

    await recordSmsDeliveryStatus({
      otpCodeId: params.otpCodeId,
      phone: params.phone,
      provider,
      recipient,
      senderId: cfg.senderId,
      status: 'sent',
      messageId,
      httpStatus,
      errorMessage: null,
      durationMs,
    });

    return {
      provider,
      status: 'sent',
      recipient,
      messageId,
      httpStatus,
      durationMs,
    };
  } catch (err) {
    if (err instanceof SmsGatewayError) {
      throw err;
    }
    const durationMs = Date.now() - startedAt;
    const isTimeout = err instanceof Error && err.name === 'AbortError';
    const errMsg = isTimeout
      ? `Text.lk SMS request timed out after ${cfg.timeoutMs}ms`
      : err instanceof Error
        ? err.message
        : 'SMS network error';

    console.error(
      `[SMS][${provider}] Transport failure target=${maskedPhone} durationMs=${durationMs} error=${errMsg}`
    );

    await recordSmsDeliveryStatus({
      otpCodeId: params.otpCodeId,
      phone: params.phone,
      provider,
      recipient,
      senderId: cfg.senderId,
      status: 'failed',
      messageId: null,
      httpStatus,
      errorMessage: errMsg,
      durationMs,
    });

    throw new SmsGatewayError(
      'Unable to connect to SMS gateway right now. Please try again shortly.',
      502
    );
  } finally {
    clearTimeout(timer);
  }
}
