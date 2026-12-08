import { Storage } from '@google-cloud/storage';
import type { Readable } from 'node:stream';
import { env } from '../config/env.js';

// Credentials come from Application Default Credentials (VM / Cloud Run service
// account, or `gcloud auth application-default login` locally). No key material
// is ever stored in the repo, the database or sent to clients.
let client: Storage | null = null;

export function isStorageConfigured(): boolean {
  return env.gcsBucket.length > 0;
}

/**
 * Creates a read stream for an object in the private media bucket. The request
 * starts lazily once the stream is consumed; errors (including a missing
 * object, reported with err.code === 404) are emitted on the stream.
 */
export function openMediaObject(objectPath: string): Readable {
  if (!isStorageConfigured()) throw new Error('GCS_BUCKET is not configured');
  client ??= new Storage();
  return client.bucket(env.gcsBucket).file(objectPath).createReadStream({ validation: false });
}
