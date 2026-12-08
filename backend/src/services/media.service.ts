import { query } from '../db/pool.js';
import { env } from '../config/env.js';

export const MEDIA_ROUTE_PREFIX = '/api/media/';

/**
 * Resolves the image URL the API returns to clients.
 * - A registered GCS object path becomes a relative `/api/media/<path>` URL
 *   (served by the backend; the bucket itself stays private).
 * - Otherwise only a legacy value that already points at the backend media route is
 *   passed through. Any external URL (http/https/data/...) is never returned: every
 *   image the apps show must come from our own bucket.
 */
export function resolveImageUrl(
  objectPath: string | null | undefined,
  legacyUrl?: string | null
): string {
  if (objectPath) {
    return MEDIA_ROUTE_PREFIX + objectPath.split('/').map(encodeURIComponent).join('/');
  }
  return legacyUrl && legacyUrl.startsWith(MEDIA_ROUTE_PREFIX) ? legacyUrl : '';
}

/** SQL predicate that hides demo rows unless ALLOW_SAMPLE_CONTENT=true. */
export function sampleFilter(alias: string): string {
  return env.allowSampleContent ? 'TRUE' : `${alias}.is_sample = FALSE`;
}

export interface MediaAsset {
  object_path: string;
  content_type: string;
  sha256: string | null;
  is_sample: boolean;
}

const TTL_MS = 60_000;
const cache = new Map<string, { at: number; asset: MediaAsset | null }>();

/** Whitelist lookup (short in-memory cache; registry changes show up within a minute). */
export async function findMediaAsset(objectPath: string): Promise<MediaAsset | null> {
  const hit = cache.get(objectPath);
  if (hit && Date.now() - hit.at < TTL_MS) return hit.asset;
  const res = await query<MediaAsset>(
    'SELECT object_path, content_type, sha256, is_sample FROM media_assets WHERE object_path = $1',
    [objectPath]
  );
  const asset = res.rows[0] ?? null;
  if (cache.size > 2000) cache.clear();
  cache.set(objectPath, { at: Date.now(), asset });
  return asset;
}
