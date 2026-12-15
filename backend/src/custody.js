import { query } from './db.js';
import { canonical, sha256, iso, notFound } from './util.js';
import { assertRegion } from './auth.js';
import { isPhotoMode, stagePhotos, photoFlags, STAGES } from './photo.js';

const eventHashInput = (e, prev) => canonical({
  sub: e.sub_id, at: iso(e.at), actor: e.actor_id ?? null, type: e.type, message: e.message,
  videoOffsetMs: e.video_offset_ms ?? null, clientAt: iso(e.client_at), data: e.data ?? null, prev: prev ?? null,
});

/** Append one event to the sample's hash chain. Must run inside a transaction (client). */
export async function appendEvent(client, subId, actorId, type, message, opts = {}) {
  await client.query('SELECT pg_advisory_xact_lock(hashtext($1))', [subId]);
  const { rows } = await client.query('SELECT hash FROM custody_events WHERE sub_id=$1 ORDER BY id DESC LIMIT 1', [subId]);
  const prev = rows[0]?.hash ?? null;
  const e = {
    sub_id: subId, at: new Date(), actor_id: actorId ?? null, type, message: String(message).slice(0, 1000),
    video_offset_ms: Number.isFinite(opts.videoOffsetMs) ? Math.round(opts.videoOffsetMs) : null,
    client_at: opts.clientAt ? new Date(opts.clientAt) : null, data: opts.data ?? null,
  };
  if (e.client_at && isNaN(e.client_at)) e.client_at = null;
  const hash = sha256(eventHashInput(e, prev));
  await client.query(
    `INSERT INTO custody_events (sub_id, at, client_at, actor_id, type, message, video_offset_ms, data, prev_hash, hash)
     VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10)`,
    [subId, e.at, e.client_at, e.actor_id, type, e.message, e.video_offset_ms, e.data, prev, hash]);
  return hash;
}

export async function verifyChain(subId) {
  const { rows } = await query('SELECT * FROM custody_events WHERE sub_id=$1 ORDER BY id', [subId]);
  let prev = null;
  for (const e of rows) {
    if ((e.prev_hash ?? null) !== prev) return { ok: false, count: rows.length, brokenAt: e.id };
    if (sha256(eventHashInput(e, prev)) !== e.hash) return { ok: false, count: rows.length, brokenAt: e.id };
    prev = e.hash;
  }
  return { ok: true, count: rows.length };
}

/** The exact record whose SHA-256 becomes the seal hash. */
// Collection points (own GPS + photo) are part of the sealed record when the test has any.
const pointsPart = (points) => (points && points.length
  ? { points: points.map((p) => [p.seq, p.name, p.lat, p.lng, p.accuracy, p.photo_sha]) } : {});
// Witness / collector signatures are sealed too (only added when present, so older seals still verify)
const signPart = (sigs) => (sigs && sigs.length ? { signatures: sigs.map((m) => [m.meta?.signer, m.sha256]) } : {});

export function sealPayload(s, photos, videos, prints, points = [], sigs = []) {
  if (isPhotoMode(s)) {
    const st = stagePhotos(photos);
    return canonical({
      mode: 'photo', sampleCode: s.sample_code, txnNo: s.txn_no, testCode: s.test_code, officer: s.officer_emp_code,
      fields: s.fields, remarks: s.remarks ?? '',
      gps: { lat: s.gps_lat, lng: s.gps_lng, accuracy: s.gps_accuracy, capturedAt: iso(s.gps_captured_at) },
      stages: STAGES.map((x) => [x.key, st[x.key]?.sha256 ?? null, iso(st[x.key]?.uploaded_at)]),
      photos: photos.map((p) => p.sha256),
      labels: prints.map((p) => [p.copy, iso(p.printed_at)]),
      sealNo: s.seal_no, witness: s.witness ?? null,
      checklist: s.checklist, sealedAt: iso(s.sealed_at),
      ...pointsPart(points),
      ...signPart(sigs),
    });
  }
  return canonical({
    sampleCode: s.sample_code, txnNo: s.txn_no, testCode: s.test_code, officer: s.officer_emp_code,
    fields: s.fields, remarks: s.remarks ?? '',
    gps: { lat: s.gps_lat, lng: s.gps_lng, accuracy: s.gps_accuracy, capturedAt: iso(s.gps_captured_at) },
    photos: photos.map((p) => p.sha256),
    videos: videos.map((v) => v.sha256),
    labels: prints.map((p) => [p.copy, iso(p.printed_at)]),
    checklist: s.checklist, sealedAt: iso(s.sealed_at),
    ...pointsPart(points),
    ...signPart(sigs),
  });
}

const SUB_SQL = `
  SELECT s.*, t.txn_no, t.region_code, t.site_name, t.owner_name, t.owner_mobile, t.village, t.district, t.purpose, t.address AS site_address, t.created_at AS txn_created_at,
         t.site_lat, t.site_lng, t.site_accuracy, t.site_place_source, t.site_category, t.evidence_mode,
         tt.name AS test_name, tt.short AS test_short, tt.fields AS test_fields,
         u.name AS officer_name, u.emp_code AS officer_emp_code,
         cp.seq AS point_seq, cp.name AS point_name, cp.description AS point_description, cp.lat AS point_lat, cp.lng AS point_lng, cp.accuracy AS point_accuracy
  FROM sub_transactions s
  JOIN transactions t ON t.id = s.txn_id
  JOIN test_types tt ON tt.code = s.test_code
  LEFT JOIN users u ON u.id = s.officer_id
  LEFT JOIN collection_points cp ON cp.id = s.point_id`;

export async function getSubRow(where, param, user, client = { query }) {
  const { rows } = await client.query(`${SUB_SQL} WHERE ${where} = $1`, [param]);
  const s = rows[0];
  if (!s) throw notFound('Sample not found');
  if (user) assertRegion(user, s.region_code);
  return s;
}

/** Media/prints in the order that the seal uses. */
export async function evidence(subId, client = { query }) {
  const media = (await client.query(
    `SELECT m.*, u.name AS uploaded_by_name FROM media m JOIN users u ON u.id=m.uploaded_by
     WHERE m.sub_id=$1 AND m.deleted_at IS NULL ORDER BY m.captured_at NULLS LAST, m.uploaded_at, m.id`, [subId])).rows;
  const prints = (await client.query(
    `SELECT p.*, u.name AS printed_by_name FROM label_prints p JOIN users u ON u.id=p.printed_by
     WHERE p.sub_id=$1 ORDER BY p.id`, [subId])).rows;
  const points = (await client.query(
    `SELECT cp.*, m.sha256 AS photo_sha FROM collection_points cp LEFT JOIN media m ON m.id=cp.photo_media_id AND m.deleted_at IS NULL
     WHERE cp.sub_id=$1 ORDER BY cp.seq`, [subId])).rows;
  return {
    media, prints, points,
    signatures: media.filter((m) => m.kind === 'signature').sort((a, b) => String(a.meta?.signer).localeCompare(String(b.meta?.signer))),
    // photos that belong to the sealed record (reprint photos taken after sealing are kept separately)
    photos: media.filter((m) => m.kind === 'photo' && !m.reprint_id),
    videos: media.filter((m) => m.kind === 'video'),
    originalPrints: prints.filter((p) => p.reprint_no === 0 && p.status === 'sent').sort((a, b) => a.copy.localeCompare(b.copy)),
  };
}

const mediaOut = (m) => ({
  id: m.id, kind: m.kind, reprintId: m.reprint_id, sha256: m.sha256, sizeBytes: m.size_bytes, mime: m.mime,
  capturedAt: iso(m.captured_at), durationMs: m.duration_ms, source: m.source, meta: m.meta,
  uploadedBy: m.uploaded_by_name, uploadedAt: iso(m.uploaded_at),
});

/** Full JSON for one sample (sub-transaction) */
export async function subDetail(s) {
  const ev = await evidence(s.id);
  const reprints = (await query(
    `SELECT r.*, a.name AS by_name, a.emp_code AS by_code, d.name AS decided_name
     FROM reprint_requests r JOIN users a ON a.id=r.requested_by LEFT JOIN users d ON d.id=r.decided_by
     WHERE r.sub_id=$1 ORDER BY r.seq_no`, [s.id])).rows;
  const events = (await query(
    `SELECT e.at, e.type, e.message, e.video_offset_ms, e.data->>'video' AS video, u.name AS actor FROM custody_events e
     LEFT JOIN users u ON u.id=e.actor_id WHERE e.sub_id=$1 ORDER BY e.id`, [s.id])).rows;
  const lab = (await query(
    `SELECT l.*, u.name AS by_name FROM lab_receipts l JOIN users u ON u.id=l.received_by WHERE l.sub_id=$1`, [s.id])).rows[0];
  return {
    id: s.id, txnId: s.txn_id, txnNo: s.txn_no, regionCode: s.region_code,
    site: { name: s.site_name, owner: s.owner_name, ownerMobile: s.owner_mobile, village: s.village, district: s.district, purpose: s.purpose,
      address: s.site_address ?? null, createdAt: iso(s.txn_created_at),
      gps: s.site_lat == null ? null : { lat: s.site_lat, lng: s.site_lng, accuracy: s.site_accuracy }, placeSource: s.site_place_source, category: s.site_category },
    points: ev.points.map((p) => ({ id: p.id, seq: p.seq, name: p.name, description: p.description,
      gps: { lat: p.lat, lng: p.lng, accuracy: p.accuracy, mocked: p.mocked }, photoId: p.photo_media_id, createdAt: iso(p.created_at) })),
    pointsRequired: !!s.points_required,
    point: s.point_id ? { id: s.point_id, seq: s.point_seq, name: s.point_name, description: s.point_description,
      gps: { lat: s.point_lat, lng: s.point_lng, accuracy: s.point_accuracy } } : null,
    testCode: s.test_code, testName: s.test_name, testShort: s.test_short, testFields: s.test_fields,
    evidenceMode: s.evidence_mode || 'video', sealNo: s.seal_no ?? null, witness: s.witness ?? null,
    sampleCode: s.sample_code, status: s.status, step: s.step,
    officer: s.officer_id ? { id: s.officer_id, name: s.officer_name, empCode: s.officer_emp_code } : null,
    startedAt: iso(s.started_at), fields: s.fields, remarks: s.remarks,
    gps: s.gps_lat == null ? null : { lat: s.gps_lat, lng: s.gps_lng, accuracy: s.gps_accuracy, capturedAt: iso(s.gps_captured_at), mocked: s.gps_mocked },
    videoGps: s.video_gps_lat == null ? null : { lat: s.video_gps_lat, lng: s.video_gps_lng, accuracy: s.video_gps_accuracy },
    videoDistanceM: s.video_distance_m, checklist: s.checklist, sealedAt: iso(s.sealed_at), sealHash: s.seal_hash,
    media: ev.media.map(mediaOut),
    prints: ev.prints.map((p) => ({ id: p.id, copy: p.copy, reprintNo: p.reprint_no, reprintId: p.reprint_id, status: p.status, printedAt: iso(p.printed_at), printedBy: p.printed_by_name, printer: p.printer, videoOffsetMs: p.video_offset_ms })),
    reprints: reprints.map((r) => ({ id: r.id, seqNo: r.seq_no, copies: r.copies, reason: r.reason, status: r.status,
      requestedBy: { id: r.requested_by, name: r.by_name, empCode: r.by_code }, requestedAt: iso(r.requested_at),
      decidedBy: r.decided_name || null, decidedAt: iso(r.decided_at), remark: r.decision_remark, completedAt: iso(r.completed_at),
      printedCopies: ev.prints.filter((p) => p.reprint_id === r.id && p.status === 'sent').map((p) => p.copy) })),
    events: events.map((e) => ({ at: iso(e.at), type: e.type, message: e.message, actor: e.actor, videoOffsetMs: e.video_offset_ms, video: e.video || (e.video_offset_ms != null ? 'collection' : null) })),
    labReceipt: lab ? { by: lab.by_name, at: iso(lab.received_at), condition: lab.seal_condition, remark: lab.remark, integrityOk: lab.integrity_ok,
      sealNoChecked: lab.seal_no_checked ?? null, sealNoMatch: lab.seal_no_match ?? null } : null,
    flags: [...flags(s, ev), ...(() => { const n = events.filter((e) => e.type === 'device_app_background').length; return n ? [`App left the foreground ${n}× during recording`] : []; })()],
  };
}

export function flags(s, ev) {
  const f = isPhotoMode(s) ? photoFlags(s, ev) : [];
  if (s.gps_mocked) f.push('GPS reported as mock / simulated location');
  if (s.video_distance_m != null && s.video_distance_m > Number(process.env.LOCATION_MISMATCH_M || 150))
    f.push(`Video recorded ${Math.round(s.video_distance_m)} m from the sample point`);
  if (ev.photos.some((p) => p.source && p.source !== 'in_app_camera')) f.push('Some photos were not taken with the in-app camera');
  if (ev.videos.length > 1) f.push(`Recording was interrupted: video has ${ev.videos.length} segments`);
  const names = { video: 'Sealing video', reprint_video: 'Reprint video', lab_video: 'Lab video' };
  for (const m of ev.media) {
    const iss = m.meta?.videoIssues;
    if (Array.isArray(iss) && iss.length) f.push(`${names[m.kind] || 'Video'}: ${iss.join('; ')}`);
  }
  const failed = ev.prints.filter((p) => p.status === 'failed').length;
  if (failed) f.push(`${failed} label print attempt(s) reported as failed`);
  return f;
}
