import dotenv from 'dotenv';

dotenv.config();

function parseRadiiKm(raw: string | undefined): number[] {
  const parsed = (raw ?? '2,5,10,20')
    .split(',')
    .map((s) => Number(s.trim()))
    .filter((n) => Number.isFinite(n) && n > 0)
    .sort((a, b) => a - b);
  return parsed.length > 0 ? parsed : [2, 5, 10, 20];
}

const dispatchRadiiKm = parseRadiiKm(process.env.DISPATCH_RADII_KM);

export const env = {
  nodeEnv: process.env.NODE_ENV ?? 'development',
  port: Number(process.env.PORT ?? 4000),
  databaseUrl:
    process.env.DATABASE_URL ??
    'postgres://godude:godude_dev_password@127.0.0.1:5432/godude',
  redisUrl: process.env.REDIS_URL ?? 'redis://127.0.0.1:6379',
  jwtAccessSecret:
    process.env.JWT_ACCESS_SECRET ??
    'dev_godude_access_secret_replace_in_production_32chars',
  jwtRefreshSecret:
    process.env.JWT_REFRESH_SECRET ??
    'dev_godude_refresh_secret_replace_in_production_32chars',
  accessTokenTtl: process.env.ACCESS_TOKEN_TTL ?? '24h',
  refreshTokenTtlDays: Number(process.env.REFRESH_TOKEN_TTL_DAYS ?? 30),
  otpMode: (process.env.OTP_MODE ?? 'log') as 'log' | 'sms',
  smsProviderUrl: process.env.SMS_PROVIDER_URL ?? '',
  smsProviderApiKey: process.env.SMS_PROVIDER_API_KEY ?? '',
  osrmBaseUrl: (process.env.OSRM_BASE_URL ?? 'https://router.project-osrm.org').replace(/\/$/, ''),
  corsOrigins: process.env.CORS_ORIGINS ?? '*',
  payhereMerchantId: process.env.PAYHERE_MERCHANT_ID ?? '',
  payhereMerchantSecret: process.env.PAYHERE_MERCHANT_SECRET ?? '',
  googleClientId: process.env.GOOGLE_CLIENT_ID ?? '',
  runMigrationsOnStart: (process.env.RUN_MIGRATIONS_ON_START ?? 'true') === 'true',
  runSeedOnStart: (process.env.RUN_SEED_ON_START ?? 'true') === 'true',
  dispatchRadiiKm,
  dispatchMaxRadiusKm: Number(
    process.env.DISPATCH_MAX_RADIUS_KM ?? dispatchRadiiKm[dispatchRadiiKm.length - 1]
  ),
  driverOfferTimeoutSeconds: Number(process.env.DRIVER_OFFER_TIMEOUT_SECONDS ?? 20),
  driverLocationMaxAgeSeconds: Number(process.env.DRIVER_LOCATION_MAX_AGE_SECONDS ?? 180),
  dispatchSweepIntervalMs: Number(process.env.DISPATCH_SWEEP_INTERVAL_MS ?? 4000),
  restaurantAcceptTimeoutSeconds: Number(process.env.RESTAURANT_ACCEPT_TIMEOUT_SECONDS ?? 300),
  foodMaxDeliveryRadiusKm: Number(process.env.FOOD_MAX_DELIVERY_RADIUS_KM ?? 20),
};
