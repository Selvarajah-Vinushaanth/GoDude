import assert from 'node:assert/strict';
import http from 'node:http';
import test from 'node:test';
import { createApp } from '../src/app.js';
import { env } from '../src/config/env.js';
import { runMigrations } from '../src/db/migrate.js';
import { pool } from '../src/db/pool.js';
import { resolveImageUrl } from '../src/services/media.service.js';

// Database-driven content + media delivery. Needs only the database: the GCS
// download itself is covered by manual verification (requires cloud credentials).

let server: http.Server;
let baseUrl: string;
const TAG = `mc${Date.now()}`;
const assetPath = `test/${TAG}/asset.jpg`;
const sampleAssetPath = `test/${TAG}/sample-asset.jpg`;
const restId = `${TAG}-rest`;
const sampleRestId = `${TAG}-sample-rest`;
const itemId = `${TAG}-item`;
const legacyItemId = `${TAG}-legacy`;
const sampleItemId = `${TAG}-sample-item`;
const catId = `${TAG}-cat`;
const sampleCatId = `${TAG}-sample-cat`;

async function get(path: string, headers: Record<string, string> = {}) {
  const res = await fetch(`${baseUrl}${path}`, { headers });
  const text = await res.text();
  let json: any = null;
  try {
    json = JSON.parse(text);
  } catch {
    /* not json */
  }
  return { status: res.status, headers: res.headers, json };
}

async function insertRestaurant(id: string, isSample: boolean) {
  await pool.query(
    `INSERT INTO restaurants (id, name, tagline, city, address, lat, lng, geom, rating, review_count,
       delivery_time_mins, delivery_fee_lkr, distance_km, is_open, store_status, approval_status,
       cuisine_tags, banner_color, illustration_type, is_sample)
     VALUES ($1, $2, 't', 'Colombo', 'addr', 6.9, 79.85,
       ST_SetSRID(ST_MakePoint(79.85, 6.9), 4326)::geography, 4.5, 1,
       20, 100, 1.0, TRUE, 'OPEN', 'approved', '[]'::jsonb, '#008C95', 'kottu', $3)`,
    [id, `Test ${id}`, isSample]
  );
}

async function insertItem(id: string, restaurant: string, opts: { path?: string; url?: string; sample?: boolean; name?: string }) {
  await pool.query(
    `INSERT INTO food_items (id, restaurant_id, name, category, description, price_lkr, image_url, image_object_path, is_sample)
     VALUES ($1, $2, $3, 'Burgers', 'd', 1000, $4, $5, $6)`,
    [id, restaurant, opts.name ?? `Item ${id}`, opts.url ?? '', opts.path ?? null, opts.sample ?? false]
  );
}

test.before(async () => {
  await runMigrations();
  server = http.createServer(createApp());
  await new Promise<void>((r) => server.listen(0, r));
  baseUrl = `http://127.0.0.1:${(server.address() as { port: number }).port}`;

  await pool.query(
    `INSERT INTO media_assets (object_path, content_type, sha256, is_sample) VALUES
       ($1, 'image/jpeg', 'abc123', FALSE), ($2, 'image/jpeg', 'def456', TRUE)`,
    [assetPath, sampleAssetPath]
  );
  await insertRestaurant(restId, false);
  await insertRestaurant(sampleRestId, true);
  await insertItem(itemId, restId, { path: assetPath });
  await insertItem(legacyItemId, restId, { url: 'https://example.com/legacy.jpg' });
  await insertItem(sampleItemId, restId, { path: sampleAssetPath, sample: true });
  await pool.query(
    `INSERT INTO food_categories (id, name, search_query, sort_order, is_sample) VALUES
       ($1, 'Zz Test Category', 'zz', 9990, FALSE), ($2, 'Zz Sample Category', 'zzs', 9991, TRUE)`,
    [catId, sampleCatId]
  );
});

test.after(async () => {
  await pool.query('DELETE FROM food_items WHERE id LIKE $1', [`${TAG}%`]);
  await pool.query('DELETE FROM restaurants WHERE id LIKE $1', [`${TAG}%`]);
  await pool.query('DELETE FROM food_categories WHERE id LIKE $1', [`${TAG}%`]);
  await pool.query('DELETE FROM media_assets WHERE object_path LIKE $1', [`test/${TAG}/%`]);
  server?.closeAllConnections?.();
  server?.close();
  await pool.end();
});

test('resolveImageUrl prefers the registered object path over the legacy URL', () => {
  assert.equal(resolveImageUrl('a/b c/d.jpg', 'https://x/y.jpg'), '/api/media/a/b%20c/d.jpg');
  assert.equal(resolveImageUrl(null, 'https://x/y.jpg'), '');
  assert.equal(resolveImageUrl(null, '/api/media/a/b.jpg'), '/api/media/a/b.jpg');
  assert.equal(resolveImageUrl(undefined, undefined), '');
});

test('food item images come from the database and never expose a bucket URL', async () => {
  const res = await get('/api/foods/items');
  assert.equal(res.status, 200);
  const byId = new Map<string, any>(res.json.foodItems.map((f: any) => [f.id, f]));
  assert.equal(byId.get(itemId).imageUrl, `/api/media/${assetPath}`);
  assert.equal(byId.get(legacyItemId).imageUrl, '');
  assert.ok(!JSON.stringify(res.json).includes('storage.googleapis.com'));
});

test('editing a database row is reflected by the API with no code change', async () => {
  const before = await get('/api/bootstrap');
  assert.equal(before.json.foodItems.find((f: any) => f.id === itemId).priceLKR, 1000);
  await pool.query(`UPDATE food_items SET price_lkr = 1234, name = 'Renamed In DB' WHERE id = $1`, [itemId]);
  const after = await get('/api/bootstrap');
  const item = after.json.foodItems.find((f: any) => f.id === itemId);
  assert.equal(item.priceLKR, 1234);
  assert.equal(item.name, 'Renamed In DB');
});

test('categories are served from the database (bootstrap + /api/foods/categories)', async () => {
  const direct = await get('/api/foods/categories');
  assert.equal(direct.status, 200);
  const names = direct.json.categories.map((c: any) => c.name);
  assert.ok(names.includes('Kottu') && names.includes('Zz Test Category'));
  const boot = await get('/api/bootstrap');
  assert.ok(boot.json.foodCategories.some((c: any) => c.id === catId));

  await pool.query(`UPDATE food_categories SET is_active = FALSE WHERE id = $1`, [catId]);
  const hidden = await get('/api/foods/categories');
  assert.ok(!hidden.json.categories.some((c: any) => c.id === catId));
});

test('sample rows are hidden unless ALLOW_SAMPLE_CONTENT is enabled', async () => {
  const original = env.allowSampleContent;
  try {
    env.allowSampleContent = false;
    const off = await get('/api/bootstrap');
    assert.ok(!off.json.restaurants.some((r: any) => r.id === sampleRestId));
    assert.ok(!off.json.foodItems.some((f: any) => f.id === sampleItemId));
    assert.ok(!off.json.foodCategories.some((c: any) => c.id === sampleCatId));
    assert.ok(off.json.restaurants.some((r: any) => r.id === restId), 'real rows stay visible');
    const items = await get('/api/foods/items');
    assert.ok(!items.json.foodItems.some((f: any) => f.id === sampleItemId));
    const disc = await get('/api/foods/restaurants');
    assert.ok(!disc.json.restaurants.some((r: any) => r.id === sampleRestId));

    env.allowSampleContent = true;
    const on = await get('/api/bootstrap');
    assert.ok(on.json.restaurants.some((r: any) => r.id === sampleRestId));
    assert.ok(on.json.foodItems.some((f: any) => f.id === sampleItemId));
  } finally {
    env.allowSampleContent = original;
  }
});

test('media route only serves registered, safe object paths', async () => {
  for (const p of ['nope/missing.jpg', '..%2F..%2Fetc%2Fpasswd', '%2e%2e/secret', 'a/%00b.jpg', '']) {
    const res = await get(`/api/media/${p}`);
    assert.equal(res.status, 404, `expected 404 for "${p}"`);
  }
});

test('media route hides sample assets when sample content is disabled', async () => {
  const original = env.allowSampleContent;
  try {
    env.allowSampleContent = false;
    assert.equal((await get(`/api/media/${sampleAssetPath}`)).status, 404);
  } finally {
    env.allowSampleContent = original;
  }
});

test('media route answers 503 (not cacheable) when storage is not configured', async () => {
  const original = env.gcsBucket;
  try {
    env.gcsBucket = '';
    const res = await get(`/api/media/${assetPath}`);
    assert.equal(res.status, 503);
  } finally {
    env.gcsBucket = original;
  }
});

test('media route supports conditional requests via ETag', async () => {
  const res = await get(`/api/media/${assetPath}`, { 'If-None-Match': '"abc123"' });
  assert.equal(res.status, 304);
  assert.match(res.headers.get('cache-control') ?? '', /max-age=\d+/);
  assert.equal(res.headers.get('cross-origin-resource-policy'), 'cross-origin');
});

test('app image slots are served from the database via bootstrap', async () => {
  const slot = `home.test-${TAG}`;
  await pool.query(`INSERT INTO app_images (slot, image_object_path) VALUES ($1, $2)`, [slot, assetPath]);
  try {
    const boot = await get('/api/bootstrap');
    assert.equal(boot.json.appImages[slot], `/api/media/${assetPath}`);
    await pool.query(`UPDATE app_images SET is_active = FALSE WHERE slot = $1`, [slot]);
    const off = await get('/api/bootstrap');
    assert.equal(off.json.appImages[slot], undefined);
  } finally {
    await pool.query(`DELETE FROM app_images WHERE slot = $1`, [slot]);
  }
});

test('sample-flagged media never fills an app image slot when samples are disabled', async () => {
  const slot = `home.test-s-${TAG}`;
  await pool.query(`INSERT INTO app_images (slot, image_object_path) VALUES ($1, $2)`, [slot, sampleAssetPath]);
  const original = env.allowSampleContent;
  try {
    env.allowSampleContent = false;
    assert.equal((await get('/api/bootstrap')).json.appImages[slot], undefined);
    env.allowSampleContent = true;
    assert.ok((await get('/api/bootstrap')).json.appImages[slot]);
  } finally {
    env.allowSampleContent = original;
    await pool.query(`DELETE FROM app_images WHERE slot = $1`, [slot]);
  }
});
