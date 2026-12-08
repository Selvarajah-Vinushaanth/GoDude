import cors from 'cors';
import express from 'express';
import rateLimit from 'express-rate-limit';
import helmet from 'helmet';
import morgan from 'morgan';
import { env } from './config/env.js';
import { getRedis } from './config/redis.js';
import { query } from './db/pool.js';
import { authRouter } from './routes/auth.routes.js';
import { adminRouter } from './routes/admin.routes.js';
import { bootstrapRouter } from './routes/bootstrap.routes.js';
import { driverRouter } from './routes/driver.routes.js';
import { foodsRouter } from './routes/foods.routes.js';
import { mediaRouter } from './routes/media.routes.js';
import { merchantRouter } from './routes/merchant.routes.js';
import { offersRouter } from './routes/offers.routes.js';
import { parcelRouter } from './routes/parcel.routes.js';
import { paymentsRouter } from './routes/payments.routes.js';
import { profileRouter } from './routes/profile.routes.js';
import { ridesRouter } from './routes/rides.routes.js';
import { savingsRouter } from './routes/savings.routes.js';
import { trackingRouter } from './routes/tracking.routes.js';

export function createApp() {
  const app = express();

  app.set('trust proxy', 1); // Required behind Cloudflare + Nginx
  app.use(helmet());
  app.use(
    cors({
      origin: env.corsOrigins === '*' ? '*' : env.corsOrigins.split(','),
      credentials: true,
    })
  );
  app.use(express.json({ limit: '1mb' }));
  app.use(express.urlencoded({ extended: true }));

  if (env.nodeEnv !== 'test') {
    app.use(morgan('combined'));
  }

  const authLimiter = rateLimit({
    windowMs: 60_000,
    max: 15,
    standardHeaders: true,
    legacyHeaders: false,
  });

  const apiLimiter = rateLimit({
    windowMs: 60_000,
    max: 300,
    standardHeaders: true,
    legacyHeaders: false,
  });

  app.get('/health', async (_req, res) => {
    try {
      await query('SELECT 1');
      const redis = getRedis();
      const redisStatus = redis ? await redis.ping().catch(() => 'DOWN') : 'FALLBACK';
      res.json({
        status: 'ok',
        service: 'godude-api',
        postgres: 'connected',
        redis: redisStatus,
        timestamp: new Date().toISOString(),
      });
    } catch (err) {
      res.status(503).json({
        status: 'degraded',
        error: err instanceof Error ? err.message : 'Database unreachable',
      });
    }
  });

  app.get('/api/health', async (_req, res) => {
    res.redirect(307, '/health');
  });

  app.use('/api/auth', authLimiter, authRouter);
  app.use('/api', mediaRouter); // has its own limiter; must precede the generic apiLimiter
  app.use('/api', apiLimiter);
  app.use('/api/driver', driverRouter);
  app.use('/api/merchant', merchantRouter);
  app.use('/api/foods', foodsRouter);
  app.use('/api/parcels', parcelRouter);
  app.use('/api/savings', savingsRouter);
  app.use('/api/offers', offersRouter);
  app.use('/api/payments', paymentsRouter);
  app.use('/api/admin', adminRouter);
  app.use('/api', bootstrapRouter);
  app.use('/api', profileRouter);
  app.use('/api', ridesRouter);
  app.use(trackingRouter);

  app.use((_req, res) => {
    res.status(404).json({ error: 'Endpoint not found' });
  });

  return app;
}
