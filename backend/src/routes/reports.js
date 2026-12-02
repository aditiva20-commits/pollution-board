// Read-only reporting for the web portal dashboard.
import { Router } from 'express';
import { query } from '../db.js';
import { ah, bad, iso } from '../util.js';

const r = Router();
const MISMATCH = Number(process.env.LOCATION_MISMATCH_M || 150);

/** Builds the WHERE clause shared by all report queries (region scope + filters). */
function scope(req) {
  const params = [];
  const where = [];
  const add = (sql, v) => { params.push(v); where.push(sql.replace('?', `$${params.length}`)); };
  if (req.user.role === 'admin') {
    if (req.query.region) add('t.region_code = ?', String(req.query.region));
  } else add('t.region_code = ?', req.user.region_code);
  const day = (v, name) => { if (!/^\d{4}-\d{2}-\d{2}$/.test(String(v))) throw bad(`${name} must be YYYY-MM-DD`); return String(v); };
  if (req.query.from) add(`s.created_at >= (?::date)::timestamp AT TIME ZONE 'Asia/Kolkata'`, day(req.query.from, 'from'));
  if (req.query.to) add(`s.created_at < ((?::date) + 1)::timestamp AT TIME ZONE 'Asia/Kolkata'`, day(req.query.to, 'to'));
  if (req.query.status) {
    const st = String(req.query.status);
    if (st === 'awaiting_lab') where.push(`s.status = 'sealed' AND l.sub_id IS NULL`);
    else if (st === 'received') where.push('l.sub_id IS NOT NULL');
    else if (['open', 'in_progress', 'sealed'].includes(st)) add('s.status = ?::sub_status', st);
    else throw bad('Unknown status filter');
  }
  if (req.query.test) add('s.test_code = ?', String(req.query.test));
  if (req.query.officer) add('s.officer_id = ?', Number(req.query.officer));
  if (req.query.q) {
    const q = `%${String(req.query.q).toLowerCase()}%`;
    params.push(q);
    const n = `$${params.length}`;
    where.push(`(lower(s.sample_code) LIKE ${n} OR lower(t.txn_no) LIKE ${n} OR lower(t.site_name) LIKE ${n}
      OR lower(t.village) LIKE ${n} OR lower(t.district) LIKE ${n} OR lower(coalesce(t.owner_name,'')) LIKE ${n})`);
  }
  if (req.query.flagged === 'true') where.push(`(${FLAG_SQL})`);
  return { params, where: where.length ? 'WHERE ' + where.join(' AND ') : '' };
}

const FROM = `FROM sub_transactions s
  JOIN transactions t ON t.id = s.txn_id
  JOIN test_types tt ON tt.code = s.test_code
  LEFT JOIN users u ON u.id = s.officer_id
  LEFT JOIN lab_receipts l ON l.sub_id = s.id`;

const FLAG_SQL = `coalesce(s.gps_mocked,false) OR coalesce(s.video_distance_m,0) > ${MISMATCH}
  OR (SELECT count(*) FROM media m WHERE m.sub_id=s.id AND m.kind='video' AND m.deleted_at IS NULL) > 1
  OR EXISTS (SELECT 1 FROM label_prints p WHERE p.sub_id=s.id AND p.status='failed')
  OR EXISTS (SELECT 1 FROM custody_events e WHERE e.sub_id=s.id AND e.type='device_app_background')
  OR EXISTS (SELECT 1 FROM media m WHERE m.sub_id=s.id AND m.kind='photo' AND m.deleted_at IS NULL AND m.source <> 'in_app_camera')
  OR l.seal_condition = 'damaged' OR l.integrity_ok = false`;

r.get('/reports/summary', ah(async (req, res) => {
  const { params, where } = scope(req);
  const totals = (await query(`SELECT
      count(*)::int AS tests,
      count(DISTINCT s.txn_id)::int AS collections,
      count(*) FILTER (WHERE s.status='open')::int AS open,
      count(*) FILTER (WHERE s.status='in_progress')::int AS in_progress,
      count(*) FILTER (WHERE s.status='sealed')::int AS sealed,
      count(*) FILTER (WHERE s.status='sealed' AND l.sub_id IS NULL)::int AS awaiting_lab,
      count(*) FILTER (WHERE l.seal_condition='intact')::int AS received_intact,
      count(*) FILTER (WHERE l.seal_condition='damaged')::int AS received_damaged,
      count(*) FILTER (WHERE ${FLAG_SQL})::int AS flagged,
      count(DISTINCT s.officer_id)::int AS officers,
      round(avg(EXTRACT(EPOCH FROM (s.sealed_at - s.started_at)) / 60) FILTER (WHERE s.status='sealed'))::int AS avg_minutes_to_seal
    ${FROM} ${where}`, params)).rows[0];

  const reprints = (await query(`SELECT
      count(*) FILTER (WHERE r.status='pending')::int AS pending,
      count(*) FILTER (WHERE r.status='approved')::int AS approved,
      count(*) FILTER (WHERE r.status='printed')::int AS printed,
      count(*) FILTER (WHERE r.status='rejected')::int AS rejected
    FROM reprint_requests r JOIN sub_transactions s ON s.id=r.sub_id JOIN transactions t ON t.id=s.txn_id
      JOIN test_types tt ON tt.code = s.test_code LEFT JOIN users u ON u.id=s.officer_id LEFT JOIN lab_receipts l ON l.sub_id=s.id
    ${where}`, params)).rows[0];

  const byDay = (await query(`SELECT to_char(s.created_at AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD') AS day,
      count(*) FILTER (WHERE s.status='sealed')::int AS sealed,
      count(*) FILTER (WHERE s.status='in_progress')::int AS in_progress,
      count(*) FILTER (WHERE s.status='open')::int AS open
    ${FROM} ${where} GROUP BY 1 ORDER BY 1`, params)).rows;

  const byTest = (await query(`SELECT s.test_code AS code, tt.name, count(*)::int AS total,
      count(*) FILTER (WHERE s.status='sealed')::int AS sealed
    ${FROM} ${where} GROUP BY 1, 2 ORDER BY 3 DESC, 2`, params)).rows;

  const byOfficer = (await query(`SELECT u.id, u.name, u.emp_code, count(*)::int AS started,
      count(*) FILTER (WHERE s.status='sealed')::int AS sealed,
      count(*) FILTER (WHERE s.status='in_progress')::int AS in_progress,
      max(coalesce(s.sealed_at, s.started_at)) AS last_activity
    ${FROM} ${where} ${where ? 'AND' : 'WHERE'} s.officer_id IS NOT NULL GROUP BY 1, 2, 3 ORDER BY 4 DESC, 2 LIMIT 50`, params)).rows;

  const recent = (await query(`SELECT e.at, e.type, e.message, a.name AS actor, s.sample_code
    FROM custody_events e JOIN sub_transactions s ON s.id=e.sub_id JOIN transactions t ON t.id=s.txn_id
      JOIN test_types tt ON tt.code = s.test_code LEFT JOIN users u ON u.id=s.officer_id
      LEFT JOIN lab_receipts l ON l.sub_id=s.id LEFT JOIN users a ON a.id=e.actor_id
    ${where} ${where ? 'AND' : 'WHERE'} e.type NOT LIKE 'device_%'
    ORDER BY e.id DESC LIMIT 15`, params)).rows;

  res.json({
    totals, reprints, byDay, byTest,
    byOfficer: byOfficer.map((o) => ({ id: o.id, name: o.name, empCode: o.emp_code, started: o.started, sealed: o.sealed, inProgress: o.in_progress, lastActivity: iso(o.last_activity) })),
    recent: recent.map((e) => ({ at: iso(e.at), type: e.type, message: e.message, actor: e.actor, sampleCode: e.sample_code })),
    generatedAt: new Date().toISOString(),
  });
}));

r.get('/reports/samples', ah(async (req, res) => {
  const { params, where } = scope(req);
  const limit = Math.min(Math.max(Number(req.query.limit) || 50, 1), 5000);
  const offset = Math.max(Number(req.query.offset) || 0, 0);
  const total = (await query(`SELECT count(*)::int AS n ${FROM} ${where}`, params)).rows[0].n;
  const rows = (await query(`SELECT s.id, s.sample_code, s.status, s.created_at, s.started_at, s.sealed_at,
      s.gps_lat, s.gps_lng, s.gps_mocked, s.video_distance_m, tt.name AS test_name, s.test_code,
      t.txn_no, t.site_name, t.village, t.district, t.purpose, t.region_code, u.name AS officer, u.emp_code,
      l.seal_condition, l.received_at, l.integrity_ok,
      (SELECT count(*) FROM media m WHERE m.sub_id=s.id AND m.kind='photo' AND m.deleted_at IS NULL)::int AS photos,
      (SELECT count(*) FROM media m WHERE m.sub_id=s.id AND m.kind='video' AND m.deleted_at IS NULL)::int AS video_segments,
      (SELECT count(*) FROM reprint_requests rr WHERE rr.sub_id=s.id)::int AS reprints,
      (${FLAG_SQL}) AS flagged
    ${FROM} ${where} ORDER BY s.created_at DESC LIMIT ${limit} OFFSET ${offset}`, params)).rows;
  res.json({
    total,
    rows: rows.map((x) => ({
      id: x.id, sampleCode: x.sample_code, status: x.status, testCode: x.test_code, testName: x.test_name,
      txnNo: x.txn_no, site: x.site_name, village: x.village, district: x.district, purpose: x.purpose, region: x.region_code,
      officer: x.officer, empCode: x.emp_code, createdAt: iso(x.created_at), startedAt: iso(x.started_at), sealedAt: iso(x.sealed_at),
      gps: x.gps_lat == null ? null : { lat: x.gps_lat, lng: x.gps_lng, mocked: x.gps_mocked },
      videoDistanceM: x.video_distance_m, labCondition: x.seal_condition, receivedAt: iso(x.received_at), integrityOk: x.integrity_ok,
      photos: x.photos, videoSegments: x.video_segments, reprints: x.reprints, flagged: x.flagged,
    })),
  });
}));

/** Filter options for the portal (officers in scope). */
r.get('/reports/options', ah(async (req, res) => {
  const params = [];
  let w = 'WHERE active';
  if (req.user.role !== 'admin') { params.push(req.user.region_code); w += ' AND region_code=$1'; }
  const officers = (await query(`SELECT id, name, emp_code, region_code FROM users ${w} AND role IN ('officer','supervisor') ORDER BY name`, params)).rows;
  const regions = (await query('SELECT code, name FROM regions WHERE active ORDER BY name')).rows;
  res.json({ officers: officers.map((o) => ({ id: o.id, name: o.name, empCode: o.emp_code, region: o.region_code })), regions });
}));

export default r;
