// Dev-only helper: apply / remove the demo food content in backend/sample-data.
//   npm run sample:apply     npm run sample:remove
// Refuses to run when NODE_ENV=production.
import { readdir, readFile } from 'node:fs/promises';
import { fileURLToPath } from 'node:url';
import path from 'node:path';
import { pool } from './pool.js';
import { env } from '../config/env.js';

const action = process.argv[2];

async function main(): Promise<void> {
  if (env.nodeEnv === 'production') {
    throw new Error('Refusing to touch sample content with NODE_ENV=production.');
  }
  if (action !== 'apply' && action !== 'remove') {
    throw new Error('Usage: sample-content.ts apply|remove');
  }
  const dir = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '../../sample-data');
  const files =
    action === 'apply'
      ? (await readdir(dir)).filter((f) => /^\d+_.*\.sql$/.test(f)).sort()
      : ['remove_sample_food_content.sql'];
  for (const file of files) {
    await pool.query(await readFile(path.join(dir, file), 'utf8'));
  }
  console.log(`sample content: ${action} done`);
}

main()
  .catch((e) => {
    console.error(e instanceof Error ? e.message : e);
    process.exitCode = 1;
  })
  .finally(() => pool.end());
