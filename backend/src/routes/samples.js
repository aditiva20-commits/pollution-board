import { Router } from 'express';
import { query, tx } from '../db.js';
import { ah, bad, conflict, forbidden, notFound, str, sha256, iso } from '../util.js';
import { requireRole } from '../auth.js';
import { appendEvent, getSubRow, subDetail, evidence, sealPayload, verifyChain } from '../custody.js';
import { stat, readStream, hashStored } from '../storage.js';
import { isPhotoMode, LAB_STAGES, stagePhotos } from '../photo.js';
import { readLabelToken } from '../labeltoken.js';

const r = Router();
const code = (req) => String(req.params.code || '').trim().toUpperCase();

/** Look up a sealed sample by its barcode */
// Scanned protected QR → which sample and label it is (and whether that label is genuine and still valid)
r.post('/labels/resolve', ah(async (req, res) => {
  const t = readLabelToken(req.body?.token);
  if (!t) throw bad('This QR code was not issued by Pollution Board', 'not_our_label');
  const p = (await query(`SELECT lp.status, lp.reprint_no, lp.printed_at, s.sample_code, t.region_code
    FROM label_prints lp JOIN sub_transactions s ON s.id=lp.sub_id JOIN transactions t ON t.id=s.txn_id WHERE lp.id::text=$1`, [t.printId])).rows[0];
  if (!p || p.sample_code !== t.code) throw bad('This QR code does not match any printed label', 'unknown_label');
  if (req.user.role !== 'admin' && req.user.region_code !== p.region_code) throw forbidden('This sample belongs to another region');
  res.json({ sampleCode: p.sample_code, copy: t.copy, reprintNo: p.reprint_no, printedAt: p.printed_at,
    valid: p.status === 'sent', note: p.status === 'sent' ? null : 'This label was reported as not printed / cancelled – do not accept it' });
}));

r.get('/samples/:code', ah(async (req, res) => {
  const d = await subDetail(await getSubRow('s.sample_code', code(req), req.user));
  // photo mode: the lab reads the seal number off the packet itself, so it is not shown before the receipt
  if (req.user.role === 'lab' && d.sealNo && !d.labReceipt) { d.sealNo = null; d.sealNoHidden = true; }
  res.json(d);
}));

async function integrity(s) {
  const ev = await evidence(s.id);
  const items = [];
  for (const m of ev.media) {
    let ok = false, note = null;
    try { ok = (await hashStored(m.storage_key)) === m.sha256; if (!ok) note = 'file content changed'; }
    catch { note = 'file missing'; }
    items.push({ label: { photo: 'Photo', video: 'Sealing video', reprint_video: 'Reprint video', lab_video: 'Lab receiving video', lab_photo: 'Lab receiving photo' }[m.kind] || m.kind, mediaId: m.id, ok, note });
  }
  let sealOk = null;
  if (s.status === 'sealed') sealOk = sha256(sealPayload(s, ev.photos, ev.videos, ev.originalPrints, ev.points, ev.signatures)) === s.seal_hash;
  const chain = await verifyChain(s.id);
  items.push({ label: isPhotoMode(s) ? 'Sealed record (details, GPS, stage photos, seal no., witness, labels)' : 'Sealed record (details, GPS, photos, video, labels)', ok: sealOk === true, note: sealOk === null ? 'not sealed' : sealOk ? null : 'record differs from seal' });
  items.push({ label: `Custody log (${chain.count} events, hash-chained)`, ok: chain.ok, note: chain.ok ? null : `chain broken at event ${chain.brokenAt}` });
  return { ok: items.every((i) => i.ok), items, checkedAt: new Date().toISOString() };
}

r.post('/samples/:code/verify', ah(async (req, res) => {
  const s = await getSubRow('s.sample_code', code(req), req.user);
  const report = await integrity(s);
  await tx((c) => appendEvent(c, s.id, req.user.id, 'integrity_check', `Integrity check by ${req.user.name}: ${report.ok ? 'PASS' : 'FAIL'}`, { data: report }));
  res.json(report);
}));

r.post('/samples/:code/receipt', requireRole('lab', 'admin'), ah(async (req, res) => {
  const s = await getSubRow('s.sample_code', code(req), req.user);
  if (s.status !== 'sealed') throw conflict('Sample is not sealed', 'bad_state');
  const condition = String(req.body.condition || '');
  if (!['intact', 'damaged'].includes(condition)) throw bad('condition must be intact or damaged');
  const remark = str(req.body.remark, { min: condition === 'damaged' ? 5 : 0, max: 1000, name: 'Remark' });
  let sealCheck = { checked: null, match: null };
  if (isPhotoMode(s)) {
    const lab = (await query(`SELECT * FROM media WHERE sub_id=$1 AND kind='lab_photo' AND deleted_at IS NULL ORDER BY uploaded_at`, [s.id])).rows;
    const st = stagePhotos(lab);
    const miss = LAB_STAGES.filter((x) => !st[x.key]);
    if (miss.length) throw conflict(`Photograph first: ${miss.map((x) => x.label).join(', ')}`, 'lab_photos_required');
    const checked = String(req.body.sealNo || '').trim().toUpperCase();
    if (!checked) throw bad('Enter the seal number printed on the packet', 'seal_no');
    sealCheck = { checked, match: checked === s.seal_no };
    if (!sealCheck.match && condition !== 'damaged') throw conflict(`Seal number ${checked} does not match the sealed record – record the packet as damaged/tampered with a remark`, 'seal_no_mismatch');
  } else if (process.env.REQUIRE_LAB_VIDEO !== 'false') {
    const v = (await query(`SELECT 1 FROM media WHERE sub_id=$1 AND kind='lab_video' AND deleted_at IS NULL`, [s.id])).rowCount;
    if (!v) throw conflict('Record the lab receiving video in the app first', 'lab_video_required');
  }
  const report = await integrity(s);
  await tx(async (c) => {
    try {
      await c.query(`INSERT INTO lab_receipts (sub_id, received_by, seal_condition, remark, integrity_ok, integrity_report, seal_no_checked, seal_no_match)
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8)`, [s.id, req.user.id, condition, remark || null, report.ok, report, sealCheck.checked, sealCheck.match]);
    } catch (e) { if (e.code === '23505') throw conflict('Receipt already recorded', 'duplicate'); throw e; }
    await appendEvent(c, s.id, req.user.id, 'lab_received', `Received at lab · seal ${condition.toUpperCase()}${sealCheck.checked ? ` · seal no. ${sealCheck.checked} ${sealCheck.match ? 'MATCHES' : 'DOES NOT MATCH'}` : ''} · integrity ${report.ok ? 'PASS' : 'FAIL'}${remark ? ' · ' + remark : ''}`);
  });
  res.status(201).json(await subDetail(s));
}));

/** Stream an evidence file (supports Range for video players) */
r.get('/media/:id/file', ah(async (req, res) => {
  const m = (await query('SELECT * FROM media WHERE id=$1', [req.params.id])).rows[0];
  if (!m) throw notFound('File not found');
  await getSubRow('s.id', m.sub_id, req.user);
  const st = await stat(m.storage_key).catch(() => null);
  if (!st) throw notFound('File missing from storage');
  res.setHeader('Content-Type', m.mime || 'application/octet-stream');
  res.setHeader('Accept-Ranges', 'bytes');
  res.setHeader('X-Content-SHA256', m.sha256);
  res.setHeader('Cache-Control', 'private, max-age=3600');
  const range = /bytes=(\d*)-(\d*)/.exec(req.headers.range || '');
  if (range) {
    const start = range[1] ? Number(range[1]) : Math.max(0, st.size - Number(range[2]));
    const end = range[1] && range[2] ? Math.min(Number(range[2]), st.size - 1) : st.size - 1;
    if (start >= st.size || start > end) { res.status(416).setHeader('Content-Range', `bytes */${st.size}`); return res.end(); }
    res.status(206).setHeader('Content-Range', `bytes ${start}-${end}/${st.size}`);
    res.setHeader('Content-Length', end - start + 1);
    return readStream(m.storage_key, { start, end }).pipe(res);
  }
  res.setHeader('Content-Length', st.size);
  readStream(m.storage_key).pipe(res);
}));

/** Lab dashboard: recently sealed samples in the region */
r.get('/samples', ah(async (req, res) => {
  const params = [];
  let where = `s.status='sealed'`;
  if (req.user.role !== 'admin') { params.push(req.user.region_code); where += ` AND t.region_code=$${params.length}`; }
  if (req.query.mode === 'video' || req.query.mode === 'photo') { params.push(req.query.mode); where += ` AND t.evidence_mode=$${params.length}`; }
  const { rows } = await query(`SELECT s.id, s.sample_code, s.sealed_at, tt.name AS test_name, t.site_name, t.village, u.name AS officer,
      l.seal_condition, t.evidence_mode FROM sub_transactions s JOIN transactions t ON t.id=s.txn_id JOIN test_types tt ON tt.code=s.test_code
      JOIN users u ON u.id=s.officer_id LEFT JOIN lab_receipts l ON l.sub_id=s.id
      WHERE ${where} ORDER BY s.sealed_at DESC LIMIT 200`, params);
  res.json(rows.map((x) => ({ id: x.id, sampleCode: x.sample_code, sealedAt: iso(x.sealed_at), testName: x.test_name,
    site: `${x.site_name}, ${x.village}`, officer: x.officer, received: x.seal_condition, evidenceMode: x.evidence_mode })));
}));

export default r;
