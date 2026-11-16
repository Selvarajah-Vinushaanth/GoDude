import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { pool } from './pool.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);

export async function runCatalogSeed(): Promise<void> {
  const seedFile = path.join(__dirname, 'migrations', '002_seed_catalog.sql');
  const sql = await fs.readFile(seedFile, 'utf8');
  await pool.query(sql);
  console.log('[Seed] Reference Sri Lanka catalog verified.');
}

if (process.argv[1] === __filename) {
  runCatalogSeed()
    .then(async () => {
      await pool.end();
      process.exit(0);
    })
    .catch(async (err) => {
      console.error('[Seed] Failed:', err);
      await pool.end();
      process.exit(1);
    });
}
