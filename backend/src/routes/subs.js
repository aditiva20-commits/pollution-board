import { Router } from 'express';
import multer from 'multer';
import fs from 'node:fs/promises';
import path from 'node:path';
import { query, tx } from '../db.js';
import { config } from '../config.js';
import { ah, bad, forbidden, conflict, notFound, str, num, sha256, sha256File, distanceM } from '../util.js';
import { requireRole, assertRegion } from '../auth.js';
import { createSub } from './transactions.js';
import { appendEvent, getSubRow, subDetail, evidence, sealPayload } from '../custody.js';
import { tmpDir } from '../storage.js';
import { acceptFile } from '../media.js';
import { makeLabelToken } from '../labeltoken.js';
import { buildProforma } from '../proforma.js';
import { isPhotoMode, stagePhotos, STAGES, checkPhotoSeal } from '../photo.js';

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

// Proforma (test requisition + acknowledgement) as PDF
r.get('/subs/:id/proforma.pdf', ah(async (req, res) => {
  const d = await subDetail(await getSubRow('s.id', req.params.id, req.user));
  const pdf = await buildProforma(d);
  res.setHeader('Content-Type', 'application/pdf');
  res.setHeader('Content-Disposition', `attachment; filename="Proforma-${d.sampleCode}.pdf"`);
  res.send(pdf);
}));

// ── Collection points of a test: live GPS + one photo each (photo uploaded as kind 'point_photo' with pointId) ──
function pointInput(b) {
  const g = (b && b.gps) || {};
  if (g.lat == null || g.lng == null) throw bad('Capture the live GPS location of the collection point');
  const lat = num(g.lat, { min: -90, max: 90, name: 'Latitude' }), lng = num(g.lng, { min: -180, max: 180, name: 'Longitude' });
  const acc = g.accuracy == null ? null : num(g.accuracy, { min: 0, max: 100000, name: 'Accuracy' });
  if (acc != null && acc > config.gpsMaxAccuracyM) throw bad(`GPS accuracy ±${Math.round(acc)} m is too weak (need ±${config.gpsMaxAccuracyM} m)`, 'weak_gps');
  return { lat, lng, acc, mocked: !!g.mocked, name: String(b.name || '').trim().slice(0, 120), description: String(b.description || '').trim().slice(0, 500) || null };
}

async function addPoint(c, s, user, p) {
  if (s.status === 'open') {
    // adding where the sample comes from starts the test for this officer
    await c.query(`UPDATE sub_transactions SET status='in_progress', officer_id=$2, started_at=now(), step=1 WHERE id=$1`, [s.id, user.id]);
    await appendEvent(c, s.id, user.id, 'claimed', `Test started by ${user.name} (${user.emp_code})`);
    s.status = 'in_progress'; s.officer_id = user.id;
  }
  mustOwn(s, user);
  const printed = (await c.query(`SELECT 1 FROM label_prints WHERE sub_id=$1 AND status='sent' LIMIT 1`, [s.id])).rowCount;
  if (printed) throw conflict('Collection points cannot be added after labels are printed', 'labels_printed');
  const seq = (await c.query('SELECT coalesce(max(seq),0)+1 AS n FROM collection_points WHERE sub_id=$1', [s.id])).rows[0].n;
  const name = p.name || `Collection point ${seq}`;
  await c.query(`INSERT INTO collection_points (txn_id, sub_id, seq, name, description, lat, lng, accuracy, mocked, created_by)
    VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`, [s.txn_id, s.id, seq, name, p.description, p.lat, p.lng, p.acc, p.mocked, user.id]);
  if (s.gps_lat == null) {
    // the first collection point is the sample point used for the location checks
    await c.query(`UPDATE sub_transactions SET gps_lat=$2, gps_lng=$3, gps_accuracy=$4, gps_captured_at=now(), gps_mocked=$5 WHERE id=$1`,
      [s.id, p.lat, p.lng, p.acc ?? 0, p.mocked]);
  }
  await appendEvent(c, s.id, user.id, 'point_added',
    `Collection point “${name}” at ${p.lat.toFixed(6)}, ${p.lng.toFixed(6)}${p.acc != null ? ` ±${Math.round(p.acc)} m` : ''}${p.mocked ? ' (MOCK)' : ''}`,
    { data: { seq, lat: p.lat, lng: p.lng, acc: p.acc } });
}

r.post('/subs/:id/points', ah(async (req, res) => {
  if (!field(req)) throw forbidden();
  const p = pointInput(req.body);
  await tx(async (c) => addPoint(c, await lockSub(c, req.params.id, req.user), req.user, p));
  res.status(201).json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

// A new collection point of a test at this establishment. Every collection point is its own sample
// (own code, details, photos, signatures, seal and labels). Re-uses an untouched test of the same type.
r.post('/transactions/:id/test-points', ah(async (req, res) => {
  if (!field(req)) throw forbidden();
  const p = pointInput(req.body);
  const testCode = String(req.body.testCode || '');
  const subId = await tx(async (c) => {
    const t = (await c.query('SELECT id, txn_no, region_code FROM transactions WHERE id=$1 FOR UPDATE', [req.params.id])).rows[0];
    if (!t) throw notFound('Collection not found');
    assertRegion(req.user, t.region_code);
    let id = (await c.query(`SELECT s.id FROM sub_transactions s WHERE s.txn_id=$1 AND s.test_code=$2 AND s.status='open'
        AND NOT EXISTS (SELECT 1 FROM collection_points cp WHERE cp.sub_id=s.id) ORDER BY s.sample_code LIMIT 1`, [t.id, testCode])).rows[0]?.id;
    if (!id) id = await createSub(c, t, testCode, req.user.id, null, true);
    await addPoint(c, await lockSub(c, id, req.user), req.user, p);
    return id;
  });
  res.status(201).json(await subDetail(await getSubRow('s.id', subId, req.user)));
}));

r.delete('/subs/:id/points/:pid', ah(async (req, res) => {
  await tx(async (c) => {
    const s = await lockSub(c, req.params.id, req.user); mustOwn(s, req.user);
    const printed = (await c.query(`SELECT 1 FROM label_prints WHERE sub_id=$1 AND status='sent' LIMIT 1`, [s.id])).rowCount;
    if (printed) throw conflict('Collection points cannot change after labels are printed', 'labels_printed');
    const p = (await c.query('SELECT * FROM collection_points WHERE id::text=$1 AND sub_id=$2', [String(req.params.pid), s.id])).rows[0];
    if (!p) throw notFound('Collection point not found');
    if (p.photo_media_id) await c.query('UPDATE media SET deleted_at=now() WHERE id=$1', [p.photo_media_id]);
    await c.query('DELETE FROM collection_points WHERE id=$1', [p.id]);
    await appendEvent(c, s.id, req.user.id, 'point_removed', `Collection point ${p.seq} “${p.name}” removed`);
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

/** Upload one evidence file in a single request (photos, short videos). Large videos use /uploads (resumable). */
r.post('/subs/:id/media', upload.single('file'), ah(async (req, res) => {
  const f = req.file;
  if (!f) throw bad('No file uploaded');
  const out = await acceptFile({ user: req.user, subId: req.params.id, kind: String(req.body.kind || ''), tmpPath: f.path,
    mime: f.mimetype, originalName: f.originalname, fields: req.body });
  res.status(201).json(out);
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
    const labReceiving = ['lab', 'admin'].includes(req.user.role) && s.status === 'sealed'
      && !(await c.query('SELECT 1 FROM lab_receipts WHERE sub_id=$1', [s.id])).rowCount;
    if (s.officer_id !== req.user.id && !reprinter && !labReceiving) throw forbidden();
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
      if (isPhotoMode(s)) {
        const st = stagePhotos(ev.photos);
        const miss = STAGES.filter((x) => x.phase === 'before' && !st[x.key]);
        if (miss.length) throw conflict(`Photograph first: ${miss.map((x) => x.label).join(', ')}`, 'bad_state');
      } else if (ev.photos.length < config.minPhotos) throw conflict(`Take at least ${config.minPhotos} photos first`, 'bad_state');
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
      { videoOffsetMs: Number(req.body.videoOffsetMs), data: { printId: row.id, copy, reprintNo: rp?.seq_no ?? 0, video: rp && s.status === 'sealed' ? 'reprint' : 'collection' } });
    return {
      printId: row.id,
      label: {
        qr: makeLabelToken({ printId: row.id, code: s.sample_code, copy }),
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
    if (s.points_required && !ev.points.length) throw conflict('Add at least one collection point (GPS + photo) first', 'incomplete');
    const noPhoto = ev.points.find((p) => !p.photo_sha);
    if (noPhoto) throw conflict(`Take the photo of collection point ${noPhoto.seq} “${noPhoto.name}” first`, 'incomplete');
    if (s.gps_lat == null) throw conflict('GPS missing', 'incomplete');
    const photoMode = isPhotoMode(s);
    if (!photoMode) {
      if (ev.photos.length < config.minPhotos) throw conflict(`At least ${config.minPhotos} photos required`, 'incomplete');
      if (!ev.videos.length) throw conflict('Upload the sealing video first', 'incomplete');
    }
    const copies = ev.originalPrints.map((p) => p.copy);
    if (!copies.includes('H') || !copies.includes('V')) throw conflict('Both labels H and V must be printed', 'incomplete');
    // A reprint asked for during this sealing video must be approved and printed before the sample can be sealed.
    const openReprints = (await c.query(`SELECT r.*, coalesce((SELECT array_agg(DISTINCT p.copy::text) FROM label_prints p
        WHERE p.reprint_id = r.id AND p.status = 'sent'), '{}') AS printed
      FROM reprint_requests r WHERE r.sub_id = $1 AND r.status IN ('pending','approved') ORDER BY r.seq_no`, [s.id])).rows;
    for (const rp of openReprints) {
      if (rp.status === 'pending') throw conflict(photoMode ? `Reprint #${rp.seq_no} is waiting for supervisor approval. Print it once approved, then photograph the new label.`
        : `Reprint #${rp.seq_no} is waiting for supervisor approval. Keep recording and print it once approved.`, 'reprint_pending');
      if (!rp.copies.every((x) => rp.printed.includes(x))) throw conflict(`Print the approved reprint #${rp.seq_no} (label ${rp.copies.join(' + ')}) before sealing.`, 'reprint_not_printed');
    }
    let checklist = {}, extra = { sealNo: null, witness: null };
    if (photoMode) {
      const p = checkPhotoSeal(s, ev, req.body);
      checklist = p.checklist; extra = { sealNo: p.sealNo, witness: p.witness };
    } else {
      for (const k of SEAL_CHECKS) { if (req.body.checklist?.[k] !== true) throw conflict('Complete the sealing checklist', 'incomplete'); checklist[k] = true; }
    }
    let vg = null, d = null;
    if (req.body.videoGps && req.body.videoGps.lat != null) {
      vg = { lat: num(req.body.videoGps.lat, { min: -90, max: 90 }), lng: num(req.body.videoGps.lng, { min: -180, max: 180 }), accuracy: Number(req.body.videoGps.accuracy) || null };
      d = distanceM(vg, { lat: s.gps_lat, lng: s.gps_lng });
    }
    const sealedAt = new Date();
    const payload = sealPayload({ ...s, checklist, sealed_at: sealedAt, seal_no: extra.sealNo, witness: extra.witness }, ev.photos, ev.videos, ev.originalPrints, ev.points, ev.signatures);
    const hash = sha256(payload);
    await c.query(`UPDATE sub_transactions SET status='sealed', step=5, checklist=$2, sealed_at=$3, seal_hash=$4,
      video_gps_lat=$5, video_gps_lng=$6, video_gps_accuracy=$7, video_distance_m=$8, seal_no=$9, witness=$10 WHERE id=$1`,
    [s.id, checklist, sealedAt, hash, vg?.lat ?? null, vg?.lng ?? null, vg?.accuracy ?? null, d, extra.sealNo, extra.witness]);
    for (const rp of openReprints) {
      await c.query(`UPDATE reprint_requests SET status='printed', completed_at=now() WHERE id=$1`, [rp.id]);
      await appendEvent(c, s.id, req.user.id, 'reprint_completed', `Reprint #${rp.seq_no} printed and applied ${photoMode ? 'before sealing (label photo re-taken)' : 'during the sealing video'}`);
    }
    await appendEvent(c, s.id, req.user.id, 'sealed', `SAMPLE SEALED · seal hash ${hash.slice(0, 16)}…${extra.sealNo ? ` · seal no. ${extra.sealNo} · witness ${extra.witness.name}` : ''}${d != null ? ` · ${photoMode ? 'device' : 'video'} ${Math.round(d)} m from point` : ''}`, { data: { sealHash: hash } });
  });
  res.json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

export default r;
