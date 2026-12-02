// Evidence store with two drivers:
//   STORAGE_DRIVER=local     files on disk (own server / Docker volume)        – default
//   STORAGE_DRIVER=supabase  Supabase Storage (free plan: 50 MB per object), large files are
//                            split into parts and joined again when read, so videos stay one file.
//   STORAGE_DRIVER=postgres  file contents kept in the database (table media_blobs) – for hosts
//                            without a persistent disk, e.g. Render's free web service.
import fs from 'node:fs/promises';
import { createReadStream } from 'node:fs';
import { Readable } from 'node:stream';
import path from 'node:path';
import crypto from 'node:crypto';
import { config } from './config.js';
import { pool } from './db.js';

const driver = process.env.STORAGE_DRIVER || 'local';
const root = path.resolve(config.storageDir);
const SB_URL = (process.env.SUPABASE_URL || '').replace(/\/+$/, '');
const SB_KEY = process.env.SUPABASE_SERVICE_KEY || '';
const BUCKET = process.env.SUPABASE_BUCKET || 'evidence';
const PART = Math.floor(Number(process.env.STORAGE_PART_MB || 45) * 1024 * 1024);

export const tmpDir = () => path.join(root, 'tmp');

// ---------- local ----------
const full = (key) => {
  const p = path.resolve(root, key);
  if (!p.startsWith(root + path.sep)) throw new Error('Bad storage key');
  return p;
};

// ---------- supabase ----------
// key format: sb:<objectPath>|<parts>|<partSize>|<totalSize>
const parseSb = (key) => {
  const [p, parts, partSize, size] = key.slice(3).split('|');
  return { p, parts: Number(parts), partSize: Number(partSize), size: Number(size) };
};
const partName = (p, i, parts) => (parts === 1 ? p : `${p}.part${String(i).padStart(4, '0')}`);
const sbHeaders = (extra = {}) => ({ Authorization: `Bearer ${SB_KEY}`, apikey: SB_KEY, ...extra });

async function sbFetch(url, opts, what) {
  let last;
  for (let attempt = 0; attempt < 3; attempt++) {
    try {
      const res = await fetch(url, opts);
      if (res.ok || res.status === 206) return res;
      last = new Error(`${what}: Supabase ${res.status} ${await res.text().catch(() => '')}`.slice(0, 300));
      if (res.status < 500) break;
    } catch (e) { last = e; }
    await new Promise((r) => setTimeout(r, 800 * (attempt + 1)));
  }
  throw last;
}

export async function ensureStorage() {
  await fs.mkdir(tmpDir(), { recursive: true });
  if (driver !== 'supabase') return;
  if (!SB_URL || !SB_KEY) throw new Error('STORAGE_DRIVER=supabase needs SUPABASE_URL and SUPABASE_SERVICE_KEY');
  const res = await fetch(`${SB_URL}/storage/v1/bucket/${BUCKET}`, { headers: sbHeaders() });
  if (res.ok) return;
  await sbFetch(`${SB_URL}/storage/v1/bucket`, {
    method: 'POST', headers: sbHeaders({ 'Content-Type': 'application/json' }),
    body: JSON.stringify({ id: BUCKET, name: BUCKET, public: false }),
  }, 'create bucket');
  console.log(`Created private Supabase bucket "${BUCKET}"`);
}

/** Move an uploaded temp file into permanent, write-once storage. Returns the storage key. */
const PG_PART = 4 * 1024 * 1024;

export async function store(tmpPath, subId, ext) {
  const name = `${subId}/${crypto.randomUUID()}${ext}`;
  if (driver === 'postgres') {
    const { size } = await fs.stat(tmpPath);
    const parts = Math.max(1, Math.ceil(size / PG_PART));
    const key = `pg:${name}|${parts}|${PG_PART}|${size}`;
    const fh = await fs.open(tmpPath, 'r');
    try {
      for (let i = 0; i < parts; i++) {
        const len = Math.min(PG_PART, size - i * PG_PART);
        const buf = Buffer.alloc(len);
        await fh.read(buf, 0, len, i * PG_PART);
        await pool.query('INSERT INTO media_blobs (storage_key, part, data) VALUES ($1,$2,$3)', [key, i, buf]);
      }
    } finally {
      await fh.close();
    }
    await fs.unlink(tmpPath).catch(() => {});
    return key;
  }
  if (driver !== 'supabase') {
    const dest = full(name);
    await fs.mkdir(path.dirname(dest), { recursive: true });
    await fs.rename(tmpPath, dest);
    await fs.chmod(dest, 0o444).catch(() => {});
    return name;
  }
  const { size } = await fs.stat(tmpPath);
  const parts = Math.max(1, Math.ceil(size / PART));
  const fh = await fs.open(tmpPath, 'r');
  try {
    for (let i = 0; i < parts; i++) {
      const len = Math.min(PART, size - i * PART);
      const buf = Buffer.alloc(len);
      await fh.read(buf, 0, len, i * PART);
      await sbFetch(`${SB_URL}/storage/v1/object/${BUCKET}/${partName(name, i, parts)}`, {
        method: 'POST', headers: sbHeaders({ 'Content-Type': 'application/octet-stream', 'x-upsert': 'false' }), body: buf,
      }, 'upload');
    }
  } finally {
    await fh.close();
  }
  await fs.unlink(tmpPath).catch(() => {});
  return `sb:${name}|${parts}|${PART}|${size}`;
}

export async function stat(key) {
  if (key.startsWith('sb:') || key.startsWith('pg:')) return { size: parseSb(key).size };
  return fs.stat(full(key));
}

/** Readable stream of the stored bytes [start, end] (inclusive), like fs.createReadStream. */
export function readStream(key, { start = 0, end } = {}) {
  if (key.startsWith('pg:')) {
    const k = parseSb(key);
    const last = end ?? k.size - 1;
    return Readable.from((async function* () {
      for (let i = Math.floor(start / k.partSize); i <= Math.floor(last / k.partSize) && i < k.parts; i++) {
        const base = i * k.partSize;
        const from = Math.max(start, base) - base, to = Math.min(last, base + k.partSize - 1) - base;
        const { rows } = await pool.query('SELECT substring(data FROM $3 FOR $4) AS d FROM media_blobs WHERE storage_key=$1 AND part=$2',
          [key, i, from + 1, to - from + 1]);
        if (!rows[0]) throw new Error('Stored file part missing');
        yield rows[0].d;
      }
    })());
  }
  if (!key.startsWith('sb:')) return createReadStream(full(key), { start, end });
  const k = parseSb(key);
  const last = end ?? k.size - 1;
  async function* gen() {
    for (let i = Math.floor(start / k.partSize); i <= Math.floor(last / k.partSize) && i < k.parts; i++) {
      const base = i * k.partSize;
      const from = Math.max(start, base) - base;
      const to = Math.min(last, base + k.partSize - 1) - base;
      const res = await sbFetch(`${SB_URL}/storage/v1/object/authenticated/${BUCKET}/${partName(k.p, i, k.parts)}`,
        { headers: sbHeaders({ Range: `bytes=${from}-${to}` }) }, 'download');
      let body = Readable.fromWeb(res.body);
      if (res.status !== 206) { // server ignored Range: slice ourselves
        const all = Buffer.concat(await body.toArray());
        yield all.subarray(from, to + 1);
        continue;
      }
      for await (const chunk of body) yield chunk;
    }
  }
  return Readable.from(gen());
}

/** SHA-256 of what is stored now (used by the lab integrity check). */
export function hashStored(key) {
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    const s = readStream(key);
    s.on('error', reject).on('data', (d) => h.update(d)).on('end', () => resolve(h.digest('hex')));
  });
}

/** Local driver only – used by tests to simulate tampering. */
export const filePath = (key) => full(key);
