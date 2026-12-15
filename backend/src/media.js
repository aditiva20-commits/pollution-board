// Accepting evidence files: permission rules, size limits, fingerprint check, video standard check, storage.
import fs from 'node:fs/promises';
import path from 'node:path';
import { tx } from './db.js';
import { config } from './config.js';
import { bad, forbidden, conflict, HttpError, sha256File } from './util.js';
import { appendEvent, getSubRow } from './custody.js';
import { store } from './storage.js';
import { probeVideo, videoIssues } from './mp4.js';
import { isPhotoMode, checkStagePhoto, retireStage, assertLabCanPhoto, STAGE_LABEL } from './photo.js';

export const KINDS = ['photo', 'video', 'reprint_video', 'lab_video', 'lab_photo', 'point_photo', 'signature'];
export const PHOTO_MAX_BYTES = Math.round(Number(process.env.PHOTO_MAX_MB || 3) * 1024 * 1024);
export const VIDEO_KINDS = new Set(['video', 'reprint_video', 'lab_video']);
const LABEL = { photo: 'Photo', video: 'Sealing video', reprint_video: 'Reprint video', lab_video: 'Lab receiving video', lab_photo: 'Lab receiving photo', point_photo: 'Collection point photo', signature: 'Signature' };

/** Throws unless `user` may add a file of `kind` to sample `s` right now. Returns { reprintId }. */
export async function checkMediaAllowed(c, s, user, kind, fields = {}) {
  if (!KINDS.includes(kind)) throw bad(`kind must be one of ${KINDS.join(', ')}`);
  const photoMode = isPhotoMode(s);
  if (photoMode && ['video', 'reprint_video', 'lab_video'].includes(kind)) throw conflict('This collection uses the photo-only process – videos are not part of it', 'photo_mode');
  if (!photoMode && kind === 'lab_photo') throw conflict('This collection uses the video process – record the lab receiving video', 'video_mode');
  if (kind === 'signature') {
    if (!['officer', 'supervisor'].includes(user.role)) throw forbidden();
    if (s.status !== 'in_progress') throw conflict(s.status === 'sealed' ? 'This sample is already sealed' : 'Start the test first', 'bad_state');
    if (s.officer_id !== user.id) throw forbidden('This test is being performed by another officer');
    if (!['witness', 'collector'].includes(String(fields.signer || ''))) throw bad('signer must be witness or collector', 'signer');
    return { reprintId: null, signer: String(fields.signer) };
  }
  if (kind === 'point_photo') {
    if (!['officer', 'supervisor'].includes(user.role)) throw forbidden();
    if (s.status !== 'in_progress') throw conflict(s.status === 'sealed' ? 'This sample is already sealed' : 'Start the test first', 'bad_state');
    if (s.officer_id !== user.id) throw forbidden('This test is being performed by another officer');
    const p = (await c.query('SELECT id FROM collection_points WHERE id::text=$1 AND sub_id=$2', [String(fields.pointId || ''), s.id])).rows[0];
    if (!p) throw bad('Unknown collection point', 'point');
    return { reprintId: null, pointId: p.id };
  }
  if (kind === 'lab_photo') {
    assertLabCanPhoto(user, s);
    if ((await c.query('SELECT 1 FROM lab_receipts WHERE sub_id=$1', [s.id])).rowCount) throw conflict('Receipt already recorded', 'bad_state');
    return { reprintId: null };
  }
  if (photoMode && kind === 'photo' && fields.reprintId) {
    const reprintId = String(fields.reprintId);
    const rp = (await c.query('SELECT * FROM reprint_requests WHERE id::text=$1 AND sub_id=$2', [reprintId, s.id])).rows[0];
    if (!rp || rp.status !== 'approved') throw conflict('Reprint is not approved', 'bad_state');
    if (rp.requested_by !== user.id && s.officer_id !== user.id) throw forbidden();
    const printed = (await c.query(`SELECT 1 FROM label_prints WHERE reprint_id=$1 AND status='sent'`, [rp.id])).rowCount;
    if (!printed) throw conflict('Print the approved label first, then photograph it on the seal', 'bad_state');
    return { reprintId };
  }
  if (kind === 'lab_video') {
    if (!['lab', 'admin'].includes(user.role)) throw forbidden('Only lab staff record the receiving video');
    if (s.status !== 'sealed') throw conflict('The sample is not sealed yet', 'bad_state');
    if ((await c.query('SELECT 1 FROM lab_receipts WHERE sub_id=$1', [s.id])).rowCount) throw conflict('Receipt already recorded', 'bad_state');
    const n = (await c.query(`SELECT count(*)::int n FROM media WHERE sub_id=$1 AND kind='lab_video' AND deleted_at IS NULL`, [s.id])).rows[0].n;
    if (n >= 20) throw conflict('Too many lab video segments', 'too_many');
    return { reprintId: null };
  }
  if (kind === 'reprint_video') {
    const reprintId = String(fields.reprintId || '');
    const rp = (await c.query('SELECT * FROM reprint_requests WHERE id::text=$1 AND sub_id=$2', [reprintId, s.id])).rows[0];
    if (!rp || rp.status !== 'approved') throw conflict('Reprint is not approved', 'bad_state');
    if (rp.requested_by !== user.id && s.officer_id !== user.id) throw forbidden();
    return { reprintId };
  }
  if (s.status !== 'in_progress') throw conflict(s.status === 'sealed' ? 'This sample is already sealed' : 'Start the test first', 'bad_state');
  if (s.officer_id !== user.id) throw forbidden(`This test is being performed by ${s.officer_name}`);
  if (s.gps_lat == null) throw conflict('Capture GPS first', 'bad_state');
  if (kind === 'photo') {
    const n = (await c.query(`SELECT count(*)::int n FROM media WHERE sub_id=$1 AND kind='photo' AND deleted_at IS NULL`, [s.id])).rows[0].n;
    if (n >= config.maxPhotos) throw conflict(`Maximum ${config.maxPhotos} photos`, 'too_many');
  } else {
    const n = (await c.query(`SELECT count(*)::int n FROM media WHERE sub_id=$1 AND kind='video' AND deleted_at IS NULL`, [s.id])).rows[0].n;
    if (n >= 20) throw conflict('Too many video segments', 'too_many');
  }
  return { reprintId: null };
}

export function checkSize(kind, size, mime) {
  if (kind === 'signature') {
    if (size > 1024 * 1024) throw new HttpError(413, 'Signature image too large', 'too_large');
    return;
  }
  if (kind === 'photo' || kind === 'lab_photo' || kind === 'point_photo') {
    if (mime && !mime.startsWith('image/')) throw bad('Photo must be an image');
    if (size > PHOTO_MAX_BYTES) throw new HttpError(413, `Photo is ${(size / 1048576).toFixed(1)} MB; the limit is ${(PHOTO_MAX_BYTES / 1048576).toFixed(0)} MB`, 'photo_too_large');
  } else {
    if (mime && !mime.startsWith('video/') && mime !== 'application/octet-stream') throw bad('Video must be a video file');
    if (size > config.maxUploadMb * 1048576) throw new HttpError(413, `Video is larger than ${config.maxUploadMb} MB`, 'too_large');
  }
  if (size <= 0) throw bad('Empty file');
}

/**
 * Stores one uploaded file as evidence. The server re-hashes the bytes and rejects the file if the
 * SHA-256 differs from the one computed on the device. Videos are checked against the recording standard.
 */
export async function acceptFile({ user, subId, kind, tmpPath, mime, originalName, fields }) {
  try {
    const { size } = await fs.stat(tmpPath);
    checkSize(kind, size, mime);
    const hash = await sha256File(tmpPath);
    const claimed = String(fields.sha256 || '').toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(claimed)) throw bad('sha256 of the file is required');
    if (claimed !== hash) throw conflict('File fingerprint does not match the one computed on the device – upload was altered or corrupted', 'hash_mismatch');
    let probe = null, issues = [];
    if (VIDEO_KINDS.has(kind)) { probe = await probeVideo(tmpPath).catch(() => null); issues = videoIssues(probe); }

    return await tx(async (c) => {
      await c.query('SELECT 1 FROM sub_transactions WHERE id=$1 FOR UPDATE', [subId]);
      const s = await getSubRow('s.id', subId, user, c);
      let meta = {};
      try { meta = typeof fields.meta === 'string' ? JSON.parse(fields.meta) : (fields.meta || {}); } catch { meta = {}; }
      if (!meta || typeof meta !== 'object' || Array.isArray(meta)) meta = {};
      // the app sends the collection point in meta (so queued offline uploads keep it)
      const { reprintId, pointId, signer } = await checkMediaAllowed(c, s, user, kind,
        { ...fields, pointId: fields.pointId ?? meta.pointId, signer: fields.signer ?? meta.signer });
      if (signer) {
        meta = { ...meta, signer };
        // signing again replaces the earlier signature of the same person
        await c.query(`UPDATE media SET deleted_at=now() WHERE sub_id=$1 AND kind='signature' AND deleted_at IS NULL AND meta->>'signer'=$2`, [s.id, signer]);
      }
      let retired = 0;
      if (isPhotoMode(s) && (kind === 'photo' || kind === 'lab_photo')) {
        meta = await checkStagePhoto(c, s, kind, { ...meta, reprintId: reprintId || undefined });
        delete meta.reprintId;
        retired = await retireStage(c, s.id, kind, meta.stage, reprintId);
      }
      const ext = path.extname(originalName || '').slice(0, 8).toLowerCase() || (kind === 'signature' ? '.png' : ['photo', 'lab_photo', 'point_photo'].includes(kind) ? '.jpg' : '.mp4');
      const key = await store(tmpPath, s.id, ext);
      if (probe || issues.length) meta = { ...meta, video: probe, videoIssues: issues };
      const capturedAt = fields.capturedAt ? new Date(fields.capturedAt) : null;
      const m = (await c.query(`INSERT INTO media (sub_id, reprint_id, kind, sha256, size_bytes, mime, storage_key, captured_at, duration_ms, source, meta, uploaded_by)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING id`,
      [s.id, reprintId, kind, hash, size, mime || 'application/octet-stream', key, capturedAt && !isNaN(capturedAt) ? capturedAt : null,
        fields.durationMs ? Math.round(Number(fields.durationMs)) : null, String(fields.source || 'in_app_camera').slice(0, 40), meta, user.id])).rows[0];
      if (kind === 'photo') await c.query('UPDATE sub_transactions SET step=GREATEST(step,3) WHERE id=$1', [s.id]);
      if (pointId) {
        // one photo per collection point: a new one replaces the old
        const old = (await c.query('SELECT photo_media_id FROM collection_points WHERE id=$1', [pointId])).rows[0]?.photo_media_id;
        if (old) await c.query('UPDATE media SET deleted_at=now() WHERE id=$1', [old]);
        await c.query('UPDATE collection_points SET photo_media_id=$2 WHERE id=$1', [pointId, m.id]);
      }
      const stageText = meta.stage && STAGE_LABEL[meta.stage] ? ` – ${STAGE_LABEL[meta.stage]}${retired ? ' (re-taken)' : ''}${meta.distanceM != null ? `, ${meta.distanceM} m from point` : ''}` : '';
      const spec = probe ? ` · ${probe.codec} ${probe.width}×${probe.height} ${probe.fps ?? '?'} fps ${probe.videoKbps ?? '?'} kbit/s` : '';
      await appendEvent(c, s.id, user.id, `${kind}_uploaded`,
        `${LABEL[kind]}${stageText} stored (sha256 ${hash.slice(0, 16)}…, ${(size / 1048576).toFixed(2)} MB${spec})${issues.length ? ' – ' + issues.join('; ') : ''}`,
        { data: { mediaId: m.id, sha256: hash, probe, issues } });
      return { id: m.id, sha256: hash, video: probe, videoIssues: issues };
    });
  } finally {
    await fs.unlink(tmpPath).catch(() => {});
  }
}
