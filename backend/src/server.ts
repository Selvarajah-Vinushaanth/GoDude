import dns from 'node:dns';
import http from 'node:http';
import net from 'node:net';
import { env } from './config/env.js';

// Ensure IPv4-first outbound connections inside Docker bridge networks (Google Maps APIs, Google OAuth)
dns.setDefaultResultOrder('ipv4first');
net.setDefaultAutoSelectFamily(false);
import { closeRedis, initRedis } from './config/redis.js';
import { runMigrations } from './db/migrate.js';
import { pool } from './db/pool.js';
import { runCatalogSeed } from './db/seed.js';
import { createApp } from './app.js';
import {
  startDispatchSweepWorker,
  stopDispatchSweepWorker,
} from './services/dispatch.service.js';
import { createSocketServer } from './websocket/socket.js';

async function main() {
  if (env.runMigrationsOnStart) {
    await runMigrations();
  }
  if (env.runSeedOnStart) {
    await runCatalogSeed();
  }

  await initRedis();

  const app = createApp();
  const server = http.createServer(app);
  await createSocketServer(server);
  startDispatchSweepWorker();

  server.listen(env.port, '0.0.0.0', () => {
    console.log(`[GO dUDe API] Listening on http://0.0.0.0:${env.port} (${env.nodeEnv})`);
  });

  const shutdown = async () => {
    console.log('[GO dUDe API] Shutting down gracefully...');
    stopDispatchSweepWorker();
    server.close();
    await closeRedis();
    await pool.end();
    process.exit(0);
  };

  process.on('SIGINT', shutdown);
  process.on('SIGTERM', shutdown);
}

main().catch((err) => {
  console.error('[GO dUDe API] Fatal startup error:', err);
  process.exit(1);
});
