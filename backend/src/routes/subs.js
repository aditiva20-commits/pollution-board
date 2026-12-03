import { Router } from 'express';
import multer from 'multer';
import fs from 'node:fs/promises';
import path from 'node:path';
import { query, tx } from '../db.js';
import { config } from '../config.js';
import { ah, bad, forbidden, conflict, notFound, str, num, sha256, sha256File, distanceM } from '../util.js';
import { requireRole } from '../auth.js';
import { appendEvent, getSubRow, subDetail, evidence, sealPayload } from '../custody.js';
import { store, tmpDir } from '../storage.js';

const r = Router();
const upload = multer({ dest: tmpDir(), limits: { fileSize: config.maxUploadMb * 1024 * 1024, files: 1 } });
const field = (req) => req.user.role === 'officer' || req.user.role === 'supervisor';
const SEAL_CHECKS = ['sampleCollected', 'packedAndSealed', 'labelHApplied', 'labelVApplied'];

/** Load sub inside a transaction with a row lock */
async function lockSub(c, id, user) {
  await c.query('SELECT 1 FROM sub_transactions WHERE id=$1 FOR UPDATE', [id]);
  return getSubRow('s.id', id, user, c);
}
function mustOwn(s, user) {
  if (s.status !== 'in_progress') throw conflict(s.status === 'sealed' ? 'This sample is already sealed' : 'Start the test first', 'bad_state');
  if (s.officer_id !== user.id) throw forbidden(`This test is being performed by ${s.officer_name}`);
}

r.get('/subs/:id', ah(async (req, res) => res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)))));

r.post('/subs/:id/claim', ah(async (req, res) => {
  if (!field(req)) throw forbidden();
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user);
    if (s.status !== 'open') throw conflict(s.status === 'sealed' ? 'Already sealed' : `Already being performed by ${s.officer_name}`, 'bad_state');
    await c.query(`UPDATE sub_transactions SET status='in_progress', officer_id=$2, started_at=now(), step=1 WHERE id=$1`, [s.id, req.user.id]);
    await appendEvent(c, s.id, req.user.id, 'claimed', `Test started by ${req.user.name} (${req.user.emp_code})`);
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

r.post('/subs/:id/release', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user);
    if (s.status !== 'in_progress') throw conflict('Nothing to release', 'bad_state');
    if (s.officer_id !== req.user.id && req.user.role !== 'supervisor') throw forbidden();
    const printed = (await c.query(`SELECT 1 FROM label_prints WHERE sub_id=$1 AND status='sent' LIMIT 1`, [s.id])).rowCount;
    if (printed) throw conflict('Labels were already printed; this test cannot be handed over', 'labels_printed');
    await c.query(`UPDATE sub_transactions SET status='open', officer_id=NULL, step=1 WHERE id=$1`, [s.id]);
    await appendEvent(c, s.id, req.user.id, 'released', `Released by ${req.user.name}`);
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

r.put('/subs/:id/details', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user); mustOwn(s, req.user);
    const input = req.body.fields || {};
    const out = {};
    for (const f of s.test_fields) {
      const v = str(input[f.key], { min: f.required === false ? 0 : 1, max: 300, name: f.label });
      if (f.type === 'number' && v !== '') num(v, { name: f.label });
      if (f.type === 'select' && v !== '' && !f.options.includes(v)) throw bad(`${f.label}: choose a listed option`);
      out[f.key] = v;
    }
    const remarks = str(req.body.remarks, { max: 2000, name: 'Remarks' });
    await c.query('UPDATE sub_transactions SET fields=$2, remarks=$3, step=GREATEST(step,2) WHERE id=$1', [s.id, out, remarks]);
    await appendEvent(c, s.id, req.user.id, 'details', 'Sample details saved', { data: out });
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

r.put('/subs/:id/location', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user); mustOwn(s, req.user);
    if (!s.fields || !Object.keys(s.fields).length) throw conflict('Save the sample details first', 'bad_state');
    const lat = num(req.body.lat, { min: -90, max: 90, name: 'Latitude' });
    const lng = num(req.body.lng, { min: -180, max: 180, name: 'Longitude' });
    const acc = num(req.body.accuracy, { min: 0, max: 100000, name: 'Accuracy' });
    if (acc > config.gpsMaxAccuracyM) throw bad(`GPS accuracy ±${Math.round(acc)} m is too weak (need ±${config.gpsMaxAccuracyM} m). Move to open sky and retry.`, 'weak_gps');
    const mocked = !!req.body.mocked;
    const printed = (await c.query(`SELECT 1 FROM label_prints WHERE sub_id=$1 AND status='sent' LIMIT 1`, [s.id])).rowCount;
    if (printed) throw conflict('Location cannot change after labels are printed', 'labels_printed');
    await c.query(`UPDATE sub_transactions SET gps_lat=$2, gps_lng=$3, gps_accuracy=$4, gps_captured_at=$5, gps_mocked=$6, step=GREATEST(step,3) WHERE id=$1`,
      [s.id, lat, lng, acc, req.body.capturedAt ? new Date(req.body.capturedAt) : new Date(), mocked]);
    await appendEvent(c, s.id, req.user.id, 'gps', `GPS ${lat.toFixed(6)}, ${lng.toFixed(6)} ±${Math.round(acc)} m${mocked ? ' (MOCK)' : ''}`, { data: { lat, lng, acc, mocked } });
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

/** Upload photo / video / reprint video. Server re-hashes and must match the hash the device computed. */
r.post('/subs/:id/media', upload.single('file'), ah(async (req, res) => {
  const f = req.file;
  try {
    if (!f) throw bad('No file uploaded');
    const kind = String(req.body.kind || '');
    if (!['photo', 'video', 'reprint_video'].includes(kind)) throw bad('kind must be photo, video or reprint_video');
    const hash = await sha256File(f.path);
    const claimed = String(req.body.sha256 || '').toLowerCase();
    if (!/^[0-9a-f]{64}$/.test(claimed)) throw bad('sha256 of the file is required');
    if (claimed !== hash) throw conflict('File fingerprint does not match the one computed on the device – upload was altered or corrupted', 'hash_mismatch');
    const mime = f.mimetype || 'application/octet-stream';
    if (kind === 'photo' && !mime.startsWith('image/')) throw bad('Photo must be an image');
    if (kind !== 'photo' && !mime.startsWith('video/') && mime !== 'application/octet-stream') throw bad('Video must be a video file');

    const result = await tx(async (c) => {
      const s = await lockSub(c, req.params.id, req.user);
      let reprintId = null;
      if (kind === 'reprint_video') {
        reprintId = String(req.body.reprintId || '');
        const rp = (await c.query('SELECT * FROM reprint_requests WHERE id=$1 AND sub_id=$2', [reprintId, s.id])).rows[0];
        if (!rp || rp.status !== 'approved') throw conflict('Reprint is not approved', 'bad_state');
        if (rp.requested_by !== req.user.id && s.officer_id !== req.user.id) throw forbidden();
      } else {
        mustOwn(s, req.user);
        if (s.gps_lat == null) throw conflict('Capture GPS first', 'bad_state');
        if (kind === 'photo') {
          const n = (await c.query(`SELECT count(*)::int n FROM media WHERE sub_id=$1 AND kind='photo' AND deleted_at IS NULL`, [s.id])).rows[0].n;
          if (n >= config.maxPhotos) throw conflict(`Maximum ${config.maxPhotos} photos`, 'too_many');
        } else {
          const n = (await c.query(`SELECT count(*)::int n FROM media WHERE sub_id=$1 AND kind='video' AND deleted_at IS NULL`, [s.id])).rows[0].n;
          if (n >= 20) throw conflict('Too many video segments', 'too_many');
        }
      }
      const ext = path.extname(f.originalname || '').slice(0, 8).toLowerCase() || (kind === 'photo' ? '.jpg' : '.mp4');
      const key = await store(f.path, s.id, ext);
      let meta = {};
      try { meta = req.body.meta ? JSON.parse(req.body.meta) : {}; } catch { meta = {}; }
      const capturedAt = req.body.capturedAt ? new Date(req.body.capturedAt) : null;
      const m = (await c.query(`INSERT INTO media (sub_id, reprint_id, kind, sha256, size_bytes, mime, storage_key, captured_at, duration_ms, source, meta, uploaded_by)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12) RETURNING id`,
      [s.id, reprintId, kind, hash, f.size, mime, key, capturedAt && !isNaN(capturedAt) ? capturedAt : null,
        req.body.durationMs ? Math.round(Number(req.body.durationMs)) : null, String(req.body.source || 'in_app_camera').slice(0, 40), meta, req.user.id])).rows[0];
      if (kind === 'photo') await c.query('UPDATE sub_transactions SET step=GREATEST(step,3) WHERE id=$1', [s.id]);
      await appendEvent(c, s.id, req.user.id, `${kind}_uploaded`, `${kind.replace('_', ' ')} stored (sha256 ${hash.slice(0, 16)}…, ${(f.size / 1048576).toFixed(2)} MB)`, { data: { mediaId: m.id, sha256: hash } });
      return m.id;
    });
    res.status(201).json({ id: result, sha256: hash });
  } catch (e) {
    if (f) await fs.unlink(f.path).catch(() => {});
    throw e;
  }
}));

r.delete('/subs/:id/media/:mid', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user); mustOwn(s, req.user);
    const m = (await c.query('SELECT * FROM media WHERE id=$1 AND sub_id=$2 AND deleted_at IS NULL', [req.params.mid, s.id])).rows[0];
    if (!m) throw notFound('Photo not found');
    if (m.kind !== 'photo') throw bad('Only photos can be removed');
    await c.query('UPDATE media SET deleted_at=now() WHERE id=$1', [m.id]);
    await appendEvent(c, s.id, req.user.id, 'photo_removed', `Photo removed before sealing (sha256 ${m.sha256.slice(0, 16)}…)`);
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

/** Device-side custody events (recording started, app backgrounded, checklist ticks …) */
r.post('/subs/:id/events', ah(async (req, res) => {
  const list = Array.isArray(req.body.events) ? req.body.events.slice(0, 200) : [];
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user);
    const reprinter = (await c.query(`SELECT 1 FROM reprint_requests WHERE sub_id=$1 AND requested_by=$2 AND status='approved'`, [s.id, req.user.id])).rowCount;
    if (s.officer_id !== req.user.id && !reprinter) throw forbidden();
    for (const e of list) {
      const type = str(e.type, { min: 1, max: 40, name: 'type' }).toLowerCase().replace(/[^a-z0-9_]/g, '_');
      await appendEvent(c, s.id, req.user.id, `device_${type}`, str(e.message, { min: 1, max: 500, name: 'message' }),
        { clientAt: e.clientAt, videoOffsetMs: Number(e.videoOffsetMs), data: e.data && typeof e.data === 'object' ? e.data : null });
    }
  });
  res.json({ ok: true, count: list.length });
}));

/**
 * Authorise one barcode label. Call BEFORE sending to the printer; the response is the
 * exact label content. Original H/V labels can be issued once each (DB-enforced).
 */
r.post('/subs/:id/prints', ah(async (req, res) => {
  const copy = String(req.body.copy || '').toUpperCase();
  if (!['H', 'V'].includes(copy)) throw bad('copy must be H or V');
  const out = await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user);
    let rp = null;
    if (req.body.reprintId) {
      rp = (await c.query('SELECT r.*, u.name AS decided_name FROM reprint_requests r LEFT JOIN users u ON u.id=r.decided_by WHERE r.id=$1 AND r.sub_id=$2', [req.body.reprintId, s.id])).rows[0];
      if (!rp) throw notFound('Reprint request not found');
      if (rp.status !== 'approved') throw conflict('Reprint is not approved', 'not_approved');
      if (!rp.copies.includes(copy)) throw conflict(`Reprint #${rp.seq_no} does not include label ${copy}`, 'not_approved');
      if (rp.requested_by !== req.user.id && s.officer_id !== req.user.id) throw forbidden();
    } else {
      mustOwn(s, req.user);
      const ev = await evidence(s.id, c);
      if (s.gps_lat == null) throw conflict('Capture GPS first', 'bad_state');
      if (ev.photos.length < config.minPhotos) throw conflict(`Take at least ${config.minPhotos} photos first`, 'bad_state');
    }
    let row;
    try {
      row = (await c.query(`INSERT INTO label_prints (sub_id, copy, reprint_id, reprint_no, printed_by, printer, video_offset_ms)
        VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING id, printed_at`,
      [s.id, copy, rp?.id ?? null, rp?.seq_no ?? 0, req.user.id, String(req.body.printer || '').slice(0, 80) || null,
        Number.isFinite(Number(req.body.videoOffsetMs)) ? Math.round(Number(req.body.videoOffsetMs)) : null])).rows[0];
    } catch (e) {
      if (e.code === '23505') throw conflict(rp ? `Label ${copy} for reprint #${rp.seq_no} was already printed` : `Label ${copy} was already printed. Request a reprint with a reason.`, 'already_printed');
      throw e;
    }
    await appendEvent(c, s.id, req.user.id, 'label_printed', `${rp ? `Reprint #${rp.seq_no} ` : ''}Label ${copy} issued${req.body.printer ? ' to ' + req.body.printer : ''}`,
      { videoOffsetMs: Number(req.body.videoOffsetMs), data: { printId: row.id, copy, reprintNo: rp?.seq_no ?? 0 } });
    return {
      printId: row.id,
      label: {
        sampleCode: s.sample_code, copy, testName: s.test_name, txnNo: s.txn_no,
        place: `${s.village}, ${s.district}`, officer: `${req.user.name} (${req.user.emp_code})`,
        printedAt: row.printed_at.toISOString(), reprintNo: rp?.seq_no ?? 0, approvedBy: rp?.decided_name ?? null,
        instruction: copy === 'H' ? 'Apply HORIZONTALLY across the seal' : 'Apply VERTICALLY across the seal',
      },
    };
  });
  res.status(201).json(out);
}));

/** Printer jam / Bluetooth failure: the attempt is kept but no longer counts, so it may be retried. */
r.post('/subs/:id/prints/:pid/failed', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user);
    const p = (await c.query('SELECT * FROM label_prints WHERE id=$1 AND sub_id=$2', [req.params.pid, s.id])).rows[0];
    if (!p) throw notFound('Print not found');
    if (p.printed_by !== req.user.id) throw forbidden();
    if (p.status !== 'sent') throw conflict('Already reported', 'bad_state');
    if (Date.now() - new Date(p.printed_at).getTime() > config.printFailWindowMin * 60000)
      throw conflict(`Failures must be reported within ${config.printFailWindowMin} minutes – request a reprint instead`, 'too_late');
    if (s.status === 'sealed' && p.reprint_no === 0) throw conflict('Sample already sealed', 'bad_state');
    await c.query(`UPDATE label_prints SET status='failed' WHERE id=$1`, [p.id]);
    await appendEvent(c, s.id, req.user.id, 'label_failed', `Label ${p.copy}${p.reprint_no ? ` (reprint #${p.reprint_no})` : ''} reported as NOT printed: ${str(req.body.reason, { max: 200 }) || 'printer error'}`);
  });
  res.json({ ok: true });
}));

r.post('/subs/:id/seal', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user); mustOwn(s, req.user);
    const ev = await evidence(s.id, c);
    if (!s.fields || !Object.keys(s.fields).length) throw conflict('Sample details missing', 'incomplete');
    if (s.gps_lat == null) throw conflict('GPS missing', 'incomplete');
    if (ev.photos.length < config.minPhotos) throw conflict(`At least ${config.minPhotos} photos required`, 'incomplete');
    if (!ev.videos.length) throw conflict('Upload the sealing video first', 'incomplete');
    const copies = ev.originalPrints.map((p) => p.copy);
    if (!copies.includes('H') || !copies.includes('V')) throw conflict('Both labels H and V must be printed', 'incomplete');
    // A reprint asked for during this sealing video must be approved and printed before the sample can be sealed.
    const openReprints = (await c.query(`SELECT r.*, coalesce((SELECT array_agg(DISTINCT p.copy::text) FROM label_prints p
        WHERE p.reprint_id = r.id AND p.status = 'sent'), '{}') AS printed
      FROM reprint_requests r WHERE r.sub_id = $1 AND r.status IN ('pending','approved') ORDER BY r.seq_no`, [s.id])).rows;
    for (const rp of openReprints) {
      if (rp.status === 'pending') throw conflict(`Reprint #${rp.seq_no} is waiting for supervisor approval. Keep recording and print it once approved.`, 'reprint_pending');
      if (!rp.copies.every((x) => rp.printed.includes(x))) throw conflict(`Print the approved reprint #${rp.seq_no} (label ${rp.copies.join(' + ')}) before sealing.`, 'reprint_not_printed');
    }
    const checklist = {};
    for (const k of SEAL_CHECKS) { if (req.body.checklist?.[k] !== true) throw conflict('Complete the sealing checklist', 'incomplete'); checklist[k] = true; }
    let vg = null, d = null;
    if (req.body.videoGps && req.body.videoGps.lat != null) {
      vg = { lat: num(req.body.videoGps.lat, { min: -90, max: 90 }), lng: num(req.body.videoGps.lng, { min: -180, max: 180 }), accuracy: Number(req.body.videoGps.accuracy) || null };
      d = distanceM(vg, { lat: s.gps_lat, lng: s.gps_lng });
    }
    const sealedAt = new Date();
    const payload = sealPayload({ ...s, checklist, sealed_at: sealedAt }, ev.photos, ev.videos, ev.originalPrints);
    const hash = sha256(payload);
    await c.query(`UPDATE sub_transactions SET status='sealed', step=5, checklist=$2, sealed_at=$3, seal_hash=$4,
      video_gps_lat=$5, video_gps_lng=$6, video_gps_accuracy=$7, video_distance_m=$8 WHERE id=$1`,
    [s.id, checklist, sealedAt, hash, vg?.lat ?? null, vg?.lng ?? null, vg?.accuracy ?? null, d]);
    for (const rp of openReprints) {
      await c.query(`UPDATE reprint_requests SET status='printed', completed_at=now() WHERE id=$1`, [rp.id]);
      await appendEvent(c, s.id, req.user.id, 'reprint_completed', `Reprint #${rp.seq_no} printed and applied during the sealing video`);
    }
    await appendEvent(c, s.id, req.user.id, 'sealed', `SAMPLE SEALED · seal hash ${hash.slice(0, 16)}…${d != null ? ` · video ${Math.round(d)} m from point` : ''}`, { data: { sealHash: hash } });
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

export default r;
