// Resumable uploads: large videos are sent in 4 MB chunks. A dropped connection only loses the chunk in flight;
// the app asks which chunks the server has and continues. Chunks are kept in the database until complete,
// so a server restart (free hosting sleeps) does not lose them either.
import { Router } from 'express';
import express from 'express';
import fs from 'node:fs/promises';
import path from 'node:path';
import crypto from 'node:crypto';
import { query, tx } from '../db.js';
import { config } from '../config.js';
import { ah, bad, forbidden, notFound, conflict, str } from '../util.js';
import { getSubRow } from '../custody.js';
import { tmpDir } from '../storage.js';
import { acceptFile, checkMediaAllowed, checkSize } from '../media.js';

const r = Router();
const CHUNK = 4 * 1024 * 1024;
const nChunks = (u) => Math.ceil(Number(u.size_bytes) / u.chunk_bytes);
const status = async (u) => ({
  uploadId: u.id, chunkBytes: u.chunk_bytes, totalChunks: nChunks(u),
  received: (await query('SELECT idx FROM upload_parts WHERE upload_id=$1 ORDER BY idx', [u.id])).rows.map((x) => x.idx),
  completed: !!u.completed_at, mediaId: u.media_id,
});
async function own(req) {
  const u = (await query('SELECT * FROM upload_sessions WHERE id=$1', [req.params.uid])).rows[0];
  if (!u) throw notFound('Upload not found');
  if (u.user_id !== req.user.id) throw forbidden();
  return u;
}

/** Start (or resume) an upload. Same sample + same file fingerprint → the existing upload is returned. */
r.post('/subs/:id/uploads', ah(async (req, res) => {
  const b = req.body || {};
  const kind = String(b.kind || '');
  const size = Number(b.sizeBytes);
  const sha = String(b.sha256 || '').toLowerCase();
  if (!/^[0-9a-f]{64}$/.test(sha)) throw bad('sha256 of the file is required');
  if (!Number.isFinite(size)) throw bad('sizeBytes is required');
  checkSize(kind, size, b.mime);
  const existing = (await query(`SELECT * FROM upload_sessions WHERE sub_id=$1 AND user_id=$2 AND sha256=$3 AND kind=$4 ORDER BY created_at DESC LIMIT 1`,
    [req.params.id, req.user.id, sha, kind])).rows[0];
  if (existing && (existing.completed_at || Number(existing.size_bytes) === size)) return res.json(await status(existing));
  const u = await tx(async (c) => {
    const s = await getSubRow('s.id', req.params.id, req.user, c);
    await checkMediaAllowed(c, s, req.user, kind, b);
    const fields = {
      sha256: sha, capturedAt: b.capturedAt, durationMs: b.durationMs, source: b.source, reprintId: b.reprintId,
      meta: b.meta && typeof b.meta === 'object' ? b.meta : {}, fileName: str(b.fileName, { max: 120 }),
    };
    return (await c.query(`INSERT INTO upload_sessions (sub_id, user_id, kind, size_bytes, chunk_bytes, sha256, mime, fields)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8) RETURNING *`, [s.id, req.user.id, kind, size, CHUNK, sha, String(b.mime || '').slice(0, 80) || null, fields])).rows[0];
  });
  res.status(201).json(await status(u));
}));

r.get('/uploads/:uid', ah(async (req, res) => res.json(await status(await own(req)))));

r.put('/uploads/:uid/chunks/:idx', express.raw({ type: () => true, limit: CHUNK + 1024 }), ah(async (req, res) => {
  const u = await own(req);
  if (u.completed_at) return res.json({ ok: true, completed: true });
  const idx = Number(req.params.idx);
  const total = nChunks(u);
  if (!Number.isInteger(idx) || idx < 0 || idx >= total) throw bad('Chunk index out of range');
  const want = idx === total - 1 ? Number(u.size_bytes) - idx * u.chunk_bytes : u.chunk_bytes;
  if (!Buffer.isBuffer(req.body) || req.body.length !== want) throw bad(`Chunk ${idx} must be ${want} bytes`);
  await query('INSERT INTO upload_parts (upload_id, idx, data) VALUES ($1,$2,$3) ON CONFLICT (upload_id, idx) DO UPDATE SET data = EXCLUDED.data', [u.id, idx, req.body]);
  res.json({ ok: true });
}));

/** Joins the chunks, checks the fingerprint, and stores the file as evidence. */
r.post('/uploads/:uid/complete', ah(async (req, res) => {
  const u = await own(req);
  if (u.completed_at) return res.json({ id: u.media_id, completed: true });
  const total = nChunks(u);
  const have = (await query('SELECT count(*)::int n FROM upload_parts WHERE upload_id=$1', [u.id])).rows[0].n;
  if (have !== total) throw conflict(`${total - have} chunk(s) still missing`, 'incomplete_upload');
  await fs.mkdir(tmpDir(), { recursive: true });
  const ext = path.extname(u.fields.fileName || '').slice(0, 8) || (u.kind === 'photo' ? '.jpg' : '.mp4');
  const tmp = path.join(tmpDir(), `${crypto.randomUUID()}${ext}`);
  const fh = await fs.open(tmp, 'w');
  try {
    for (let i = 0; i < total; i++) {
      const p = (await query('SELECT data FROM upload_parts WHERE upload_id=$1 AND idx=$2', [u.id, i])).rows[0];
      await fh.write(p.data);
    }
  } finally {
    await fh.close();
  }
  const out = await acceptFile({ user: req.user, subId: u.sub_id, kind: u.kind, tmpPath: tmp, mime: u.mime, originalName: u.fields.fileName, fields: u.fields });
  await query('UPDATE upload_sessions SET completed_at=now(), media_id=$2 WHERE id=$1', [u.id, out.id]);
  await query('DELETE FROM upload_parts WHERE upload_id=$1', [u.id]);
  res.status(201).json(out);
}));

/** Removes abandoned uploads (called at start-up). */
export async function cleanupUploads() {
  await query(`DELETE FROM upload_sessions WHERE completed_at IS NULL AND created_at < now() - interval '3 days'`);
  await query(`DELETE FROM upload_parts p USING upload_sessions u WHERE p.upload_id = u.id AND u.completed_at IS NOT NULL`);
}

export default r;
