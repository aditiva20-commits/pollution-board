// Local-disk evidence store. Swap for S3/Azure Blob by keeping the same three functions.
import fs from 'node:fs/promises';
import { createReadStream } from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';

const root = path.resolve(config.storageDir);
const full = (key) => {
  const p = path.resolve(root, key);
  if (!p.startsWith(root + path.sep)) throw new Error('Bad storage key');
  return p;
};

export async function ensureStorage() {
  await fs.mkdir(path.join(root, 'tmp'), { recursive: true });
}
export const tmpDir = () => path.join(root, 'tmp');

/** Move an uploaded temp file into permanent, write-once storage. */
export async function store(tmpPath, subId, ext) {
  const key = `${subId}/${crypto.randomUUID()}${ext}`;
  const dest = full(key);
  await fs.mkdir(path.dirname(dest), { recursive: true });
  await fs.rename(tmpPath, dest);
  await fs.chmod(dest, 0o444).catch(() => {});
  return key;
}

export const filePath = (key) => full(key);
export const readStream = (key, opts) => createReadStream(full(key), opts);
export const stat = (key) => fs.stat(full(key));
