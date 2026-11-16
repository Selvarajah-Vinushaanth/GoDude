import { Redis } from 'ioredis';
import { env } from '../config/env.js';

let redisClient: Redis | null = null;
let redisReady = false;

export function getRedis(): Redis | null {
  return redisReady ? redisClient : null;
}

export async function initRedis(): Promise<Redis | null> {
  if (redisClient) return redisClient;

  const client = new Redis(env.redisUrl, {
    maxRetriesPerRequest: 2,
    enableReadyCheck: true,
    lazyConnect: true,
    retryStrategy(times) {
      if (times > 5) return null;
      return Math.min(times * 250, 2000);
    },
  });

  client.on('ready', () => {
    redisReady = true;
    console.log('[Redis] Connected and ready');
  });

  client.on('error', (err) => {
    redisReady = false;
    console.warn('[Redis] Warning:', err.message);
  });

  try {
    await client.connect();
    redisClient = client;
    redisReady = true;
    return client;
  } catch (err) {
    console.warn(
      '[Redis] Unavailable, continuing with PostgreSQL PostGIS fallback:',
      err instanceof Error ? err.message : err
    );
    return null;
  }
}

export async function closeRedis(): Promise<void> {
  if (redisClient) {
    await redisClient.quit().catch(() => undefined);
    redisClient = null;
    redisReady = false;
  }
}
