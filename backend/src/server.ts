import http from 'node:http';
import { env } from './config/env.js';
import { closeRedis, initRedis } from './config/redis.js';
import { runMigrations } from './db/migrate.js';
import { pool } from './db/pool.js';
import { runCatalogSeed } from './db/seed.js';
import { createApp } from './app.js';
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

  server.listen(env.port, '0.0.0.0', () => {
    console.log(`[GO dUDe API] Listening on http://0.0.0.0:${env.port} (${env.nodeEnv})`);
  });

  const shutdown = async () => {
    console.log('[GO dUDe API] Shutting down gracefully...');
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
