import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { env } from '../config/env.js';
import { findMediaAsset } from '../services/media.service.js';
import { isStorageConfigured, openMediaObject } from '../services/storage.service.js';

export const mediaRouter = Router();

// Images are fetched in bursts (a menu has dozens), so allow more than the generic API limit.
const mediaLimiter = rateLimit({
  windowMs: 60_000,
  max: 1200,
  standardHeaders: true,
  legacyHeaders: false,
});

const SAFE_PATH = /^[A-Za-z0-9][A-Za-z0-9._/-]*$/;

/**
 * GET /api/media/<object path>
 * Public (menu photos are not sensitive) but only for objects registered in
 * media_assets: the private bucket is never exposed and arbitrary paths 404.
 */
mediaRouter.get('/media/*', mediaLimiter, async (req, res) => {
  const objectPath = decodeURIComponent(String((req.params as Record<string, string>)[0] ?? ''));
  if (!objectPath || objectPath.length > 300 || !SAFE_PATH.test(objectPath) || objectPath.includes('..')) {
    res.status(404).json({ error: 'Not found' });
    return;
  }

  try {
    const asset = await findMediaAsset(objectPath);
    if (!asset || (asset.is_sample && !env.allowSampleContent)) {
      res.status(404).json({ error: 'Not found' });
      return;
    }
    if (!isStorageConfigured()) {
      res.status(503).json({ error: 'Media storage is not configured' });
      return;
    }

    const etag = asset.sha256 ? `"${asset.sha256}"` : undefined;
    res.setHeader('Cache-Control', 'public, max-age=86400, stale-while-revalidate=604800');
    // helmet defaults to same-origin; the Flutter web app is served from another origin.
    res.setHeader('Cross-Origin-Resource-Policy', 'cross-origin');
    res.setHeader('X-Content-Type-Options', 'nosniff');
    if (etag) {
      res.setHeader('ETag', etag);
      if (req.headers['if-none-match'] === etag) {
        res.status(304).end();
        return;
      }
    }
    res.setHeader('Content-Type', asset.content_type);

    const stream = openMediaObject(objectPath);
    stream.once('error', (err: Error & { code?: number }) => {
      if (res.headersSent) {
        res.destroy();
        return;
      }
      // Never let an error response be cached as if it were the image.
      res.removeHeader('ETag');
      res.setHeader('Cache-Control', 'no-store');
      if (err.code === 404) {
        res.status(404).json({ error: 'Not found' });
      } else {
        console.error('[media] failed to read object:', err.message);
        res.status(503).json({ error: 'Media temporarily unavailable' });
      }
    });
    res.on('close', () => stream.destroy());
    stream.pipe(res);
  } catch (err) {
    console.error('[media] failed to serve object:', err instanceof Error ? err.message : err);
    if (!res.headersSent) {
      res.removeHeader('ETag');
      res.setHeader('Cache-Control', 'no-store');
      res.status(503).json({ error: 'Media temporarily unavailable' });
    }
  }
});
