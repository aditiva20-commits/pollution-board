import { Router } from 'express';
import { query, tx } from '../db.js';
import { ah, bad, forbidden, conflict, notFound, str, iso } from '../util.js';
import { requireRole, assertRegion } from '../auth.js';
import { appendEvent, getSubRow, subDetail } from '../custody.js';
import { isPhotoMode } from '../photo.js';

const r = Router();

/** Officer asks for a reprint of label(s) that were already issued. */
r.post('/subs/:id/reprints', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const copies = [...new Set((Array.isArray(req.body.copies) ? req.body.copies : []).map((x) => String(x).toUpperCase()))].filter((x) => ['H', 'V'].includes(x)).sort();
  if (!copies.length) throw bad('Choose label H, V or both');
  const reason = str(req.body.reason, { min: 10, max: 1000, name: 'Reason' });
  await tx(async (c) => {
    await c.query('SELECT 1 FROM sub_transactions WHERE id=$1 FOR UPDATE', [req.params.id]);
    const s = await getSubRow('s.id', req.params.id, req.user, c);
    const issued = (await c.query(`SELECT DISTINCT copy FROM label_prints WHERE sub_id=$1 AND status='sent'`, [s.id])).rows.map((x) => x.copy);
    const missing = copies.filter((x) => !issued.includes(x));
    if (missing.length) throw conflict(`Label ${missing.join(', ')} has not been printed yet – print it normally`, 'not_printed');
    const open = (await c.query(`SELECT 1 FROM reprint_requests WHERE sub_id=$1 AND status IN ('pending','approved')`, [s.id])).rowCount;
    if (open) throw conflict('A reprint request for this sample is already open', 'open_request');
    const n = (await c.query('SELECT coalesce(max(seq_no),0)+1 AS n FROM reprint_requests WHERE sub_id=$1', [s.id])).rows[0].n;
    await c.query('INSERT INTO reprint_requests (sub_id, seq_no, copies, reason, requested_by) VALUES ($1,$2,$3,$4,$5)', [s.id, n, copies, reason, req.user.id]);
    await appendEvent(c, s.id, req.user.id, 'reprint_requested', `Reprint #${n} of label ${copies.join('+')} requested: ${reason}`, { videoOffsetMs: Number(req.body.videoOffsetMs) });
  });
  res.status(201).json(await subDetail(await getSubRow('s.id', req.params.id, req.user)));
}));

/** Supervisor queue */
r.get('/reprints', requireRole('supervisor', 'admin'), ah(async (req, res) => {
  const status = ['pending', 'approved', 'rejected', 'printed'].includes(req.query.status) ? req.query.status : null;
  const params = [];
  const where = [];
  if (status) { params.push(status); where.push(`r.status=$${params.length}`); }
  if (req.user.role !== 'admin') { params.push(req.user.region_code); where.push(`t.region_code=$${params.length}`); }
  const { rows } = await query(`
    SELECT r.*, s.sample_code, s.id AS sub_id, tt.name AS test_name, t.txn_no, t.site_name, t.village,
      a.name AS by_name, a.emp_code AS by_code, d.name AS decided_name,
      (SELECT count(*) FROM label_prints p WHERE p.sub_id=s.id AND p.status='sent') AS labels_issued
    FROM reprint_requests r JOIN sub_transactions s ON s.id=r.sub_id JOIN transactions t ON t.id=s.txn_id
    JOIN test_types tt ON tt.code=s.test_code JOIN users a ON a.id=r.requested_by LEFT JOIN users d ON d.id=r.decided_by
    ${where.length ? 'WHERE ' + where.join(' AND ') : ''} ORDER BY r.requested_at DESC LIMIT 200`, params);
  res.json(rows.map((x) => ({
    id: x.id, subId: x.sub_id, sampleCode: x.sample_code, testName: x.test_name, txnNo: x.txn_no, site: `${x.site_name}, ${x.village}`,
    seqNo: x.seq_no, copies: x.copies, reason: x.reason, status: x.status, requestedBy: { name: x.by_name, empCode: x.by_code },
    requestedAt: iso(x.requested_at), decidedBy: x.decided_name, decidedAt: iso(x.decided_at), remark: x.decision_remark, labelsIssued: x.labels_issued,
  })));
}));

r.post('/reprints/:id/decision', requireRole('supervisor', 'admin'), ah(async (req, res) => {
  const approve = req.body.approve === true;
  const remark = str(req.body.remark, { min: approve ? 0 : 3, max: 500, name: 'Remark' });
  await tx(async (c) => {
    const rp = (await c.query('SELECT * FROM reprint_requests WHERE id=$1 FOR UPDATE', [req.params.id])).rows[0];
    if (!rp) throw notFound('Request not found');
    const s = await getSubRow('s.id', rp.sub_id, req.user, c);
    if (rp.status !== 'pending') throw conflict('Already decided', 'bad_state');
    if (rp.requested_by === req.user.id) throw forbidden('You cannot approve your own request');
    await c.query(`UPDATE reprint_requests SET status=$2, decided_by=$3, decided_at=now(), decision_remark=$4 WHERE id=$1`,
      [rp.id, approve ? 'approved' : 'rejected', req.user.id, remark || null]);
    await appendEvent(c, s.id, req.user.id, approve ? 'reprint_approved' : 'reprint_rejected',
      `Reprint #${rp.seq_no} ${approve ? 'APPROVED' : 'REJECTED'} by ${req.user.name}${remark ? ': ' + remark : ''}`);
  });
  res.json({ ok: true });
}));

/** After the reprinted labels are applied on camera and the video uploaded. */
r.post('/reprints/:id/complete', ah(async (req, res) => {
  let subId;
  await tx(async (c) => {
    const rp = (await c.query('SELECT * FROM reprint_requests WHERE id=$1 FOR UPDATE', [req.params.id])).rows[0];
    if (!rp) throw notFound('Request not found');
    const s = await getSubRow('s.id', rp.sub_id, req.user, c);
    subId = s.id;
    if (rp.status !== 'approved') throw conflict('Reprint is not in approved state', 'bad_state');
    if (rp.requested_by !== req.user.id && s.officer_id !== req.user.id) throw forbidden();
    const printed = (await c.query(`SELECT copy FROM label_prints WHERE reprint_id=$1 AND status='sent'`, [rp.id])).rows.map((x) => x.copy);
    if (rp.copies.some((x) => !printed.includes(x))) throw conflict('Print all approved labels first', 'incomplete');
    if (isPhotoMode(s)) {
      const ph = (await c.query(`SELECT 1 FROM media WHERE reprint_id=$1 AND kind='photo' AND deleted_at IS NULL`, [rp.id])).rowCount;
      if (!ph) throw conflict('Photograph the new label on the seal first', 'incomplete');
    } else {
      const vid = (await c.query(`SELECT 1 FROM media WHERE reprint_id=$1 AND kind='reprint_video' AND deleted_at IS NULL`, [rp.id])).rowCount;
      if (!vid) throw conflict('Upload the relabelling video first', 'incomplete');
    }
    await c.query(`UPDATE reprint_requests SET status='printed', completed_at=now() WHERE id=$1`, [rp.id]);
    await appendEvent(c, s.id, req.user.id, 'reprint_completed', `Reprint #${rp.seq_no} labels applied ${isPhotoMode(s) ? '(photographed)' : 'on camera'}`);
  });
  res.json(await subDetail(await getSubRow('s.id', subId, req.user)));
}));

export default r;
