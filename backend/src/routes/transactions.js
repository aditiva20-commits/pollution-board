import { Router } from 'express';
import { query, tx } from '../db.js';
import { ah, str, num, bad, notFound, iso } from '../util.js';
import { requireRole, assertRegion } from '../auth.js';
import { appendEvent } from '../custody.js';

const r = Router();

r.get('/test-types', ah(async (_req, res) => {
  const { rows } = await query('SELECT code, short, name, description, fields FROM test_types WHERE active ORDER BY sort, name');
  res.json(rows);
}));

const PURPOSES = ['Routine survey', 'Complaint', 'Consent / compliance monitoring', 'Enforcement', 'Research', 'Court directed'];
r.get('/purposes', (_req, res) => res.json(PURPOSES));

export async function createSub(client, txn, testCode, actorId, pointId = null, pointsRequired = false) {
  const t = (await client.query('SELECT code, short FROM test_types WHERE code=$1 AND active', [testCode])).rows[0];
  if (!t) throw bad(`Unknown test type ${testCode}`);
  await client.query('SELECT 1 FROM transactions WHERE id=$1 FOR UPDATE', [txn.id]);
  const n = (await client.query('SELECT count(*)::int AS n FROM sub_transactions WHERE txn_id=$1 AND test_code=$2', [txn.id, testCode])).rows[0].n + 1;
  const code = `${txn.txn_no}-${t.short}${n}`;
  const s = (await client.query('INSERT INTO sub_transactions (txn_id, test_code, sample_code, point_id, points_required) VALUES ($1,$2,$3,$4,$5) RETURNING id',
    [txn.id, testCode, code, pointId, pointsRequired])).rows[0];
  await appendEvent(client, s.id, actorId, 'created', `Test ${code} created${pointId ? ' at a collection point' : ''}`);
  return s.id;
}

const listSql = `
  SELECT t.*, u.name AS created_by_name,
    COALESCE(json_agg(json_build_object('id', s.id, 'testCode', s.test_code, 'testName', tt.name, 'testShort', tt.short,
      'sampleCode', s.sample_code, 'status', s.status, 'officer', ou.name,
      'pendingReprints', (SELECT count(*) FROM reprint_requests rr WHERE rr.sub_id=s.id AND rr.status='pending'),
      'approvedReprints', (SELECT count(*) FROM reprint_requests rr WHERE rr.sub_id=s.id AND rr.status='approved'),
      'received', EXISTS(SELECT 1 FROM lab_receipts l WHERE l.sub_id=s.id), 'pointId', s.point_id,
      'pointCount', (SELECT count(*) FROM collection_points cp WHERE cp.sub_id=s.id),
      'firstPoint', (SELECT json_build_object('id', cp.id, 'name', cp.name, 'description', cp.description, 'photoId', cp.photo_media_id,
         'gps', json_build_object('lat', cp.lat, 'lng', cp.lng, 'accuracy', cp.accuracy)) FROM collection_points cp WHERE cp.sub_id=s.id ORDER BY cp.seq LIMIT 1))
      ORDER BY s.created_at) FILTER (WHERE s.id IS NOT NULL), '[]') AS subs,
    (SELECT coalesce(json_agg(json_build_object('id', p.id, 'seq', p.seq, 'name', p.name, 'description', p.description,
       'gps', json_build_object('lat', p.lat, 'lng', p.lng, 'accuracy', p.accuracy, 'mocked', p.mocked), 'createdAt', p.created_at) ORDER BY p.seq), '[]')
     FROM collection_points p WHERE p.txn_id=t.id AND p.sub_id IS NULL) AS points
  FROM transactions t
  JOIN users u ON u.id=t.created_by
  LEFT JOIN sub_transactions s ON s.txn_id=t.id
  LEFT JOIN test_types tt ON tt.code=s.test_code
  LEFT JOIN users ou ON ou.id=s.officer_id`;

const txnOut = (t) => ({
  id: t.id, txnNo: t.txn_no, regionCode: t.region_code, purpose: t.purpose,
  site: { name: t.site_name, owner: t.owner_name, ownerMobile: t.owner_mobile, village: t.village, district: t.district, address: t.address,
    gps: t.site_lat == null ? null : { lat: t.site_lat, lng: t.site_lng, accuracy: t.site_accuracy, mocked: t.site_mocked },
    place: t.site_place_source ? { source: t.site_place_source, ref: t.site_place_ref, category: t.site_category, distanceM: t.site_place_distance_m } : null },
  evidenceMode: t.evidence_mode || 'video',
  createdBy: t.created_by_name, createdAt: iso(t.created_at), subs: t.subs, points: t.points || [],
});

r.get('/transactions', ah(async (req, res) => {
  const q = String(req.query.q || '').trim();
  const params = [];
  const where = [];
  if (req.user.role !== 'admin') { params.push(req.user.region_code); where.push(`t.region_code=$${params.length}`); }
  if (q) {
    params.push(`%${q.toLowerCase()}%`);
    where.push(`(lower(t.txn_no) LIKE $${params.length} OR lower(t.site_name) LIKE $${params.length} OR lower(t.village) LIKE $${params.length}
      OR lower(coalesce(t.owner_name,'')) LIKE $${params.length}
      OR EXISTS (SELECT 1 FROM sub_transactions x WHERE x.txn_id=t.id AND lower(x.sample_code) LIKE $${params.length}))`);
  }
  // filters: city/district, date range (dd in India time), sample type
  const district = String(req.query.district || '').trim();
  if (district) { params.push(district.toLowerCase()); where.push(`lower(t.district)=$${params.length}`); }
  const day = (v) => (/^\d{4}-\d{2}-\d{2}$/.test(String(v || '')) ? String(v) : null);
  if (day(req.query.from)) { params.push(day(req.query.from)); where.push(`(t.created_at AT TIME ZONE 'Asia/Kolkata')::date >= $${params.length}::date`); }
  if (day(req.query.to)) { params.push(day(req.query.to)); where.push(`(t.created_at AT TIME ZONE 'Asia/Kolkata')::date <= $${params.length}::date`); }
  const testCode = String(req.query.testCode || '').trim();
  if (testCode) { params.push(testCode); where.push(`EXISTS (SELECT 1 FROM sub_transactions y WHERE y.txn_id=t.id AND y.test_code=$${params.length})`); }
  // each app lists only its own kind of collection (video app / photo app)
  if (req.query.mode === 'video' || req.query.mode === 'photo') { params.push(req.query.mode); where.push(`t.evidence_mode=$${params.length}`); }
  const limit = Math.min(Number(req.query.limit) || 50, 200);
  const offset = Math.max(Number(req.query.offset) || 0, 0);
  const { rows } = await query(`${listSql} ${where.length ? 'WHERE ' + where.join(' AND ') : ''}
    GROUP BY t.id, u.name ORDER BY t.created_at DESC LIMIT ${limit} OFFSET ${offset}`, params);
  res.json(rows.map(txnOut));
}));

// Values for the home-screen filters
r.get('/transactions/filters', ah(async (req, res) => {
  const params = [];
  let where = '';
  if (req.user.role !== 'admin') { params.push(req.user.region_code); where = 'WHERE region_code=$1'; }
  const districts = (await query(`SELECT min(district) AS d FROM transactions ${where} GROUP BY lower(district) ORDER BY 1`, params)).rows.map((x) => x.d).filter(Boolean);
  const types = (await query('SELECT code, name FROM test_types WHERE active ORDER BY sort, name')).rows;
  res.json({ districts, testTypes: types });
}));

r.get('/transactions/:id', ah(async (req, res) => {
  const { rows } = await query(`${listSql} WHERE t.id=$1 GROUP BY t.id, u.name`, [req.params.id]);
  if (!rows[0]) throw notFound('Transaction not found');
  assertRegion(req.user, rows[0].region_code);
  res.json(txnOut(rows[0]));
}));

r.post('/transactions', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const b = req.body || {};
  const site = {
    name: str(b.siteName, { min: 1, max: 200, name: 'Site name' }),
    owner: str(b.ownerName, { max: 200, name: 'Owner name' }),
    mobile: str(b.ownerMobile, { max: 15, name: 'Owner mobile' }),
    village: str(b.village, { min: 1, max: 120, name: 'Village / locality' }),
    district: str(b.district, { min: 1, max: 120, name: 'District' }),
    address: str(b.address, { max: 500, name: 'Address' }),
  };
  const purpose = str(b.purpose || PURPOSES[0], { min: 1, max: 100, name: 'Purpose' });
  // Live GPS of the site (required for new collections) and how the establishment was chosen
  const g = b.siteGps || {};
  if (g.lat == null || g.lng == null) throw bad('Capture the live GPS location of the site first');
  const gps = { lat: num(g.lat, { min: -90, max: 90, name: 'Latitude' }), lng: num(g.lng, { min: -180, max: 180, name: 'Longitude' }),
    accuracy: g.accuracy == null ? null : num(g.accuracy, { min: 0, max: 100000, name: 'Accuracy' }), mocked: !!g.mocked };
  const pl = b.place || {};
  const picked = pl.source === 'osm' || pl.source === 'google';
  const placeRef = picked ? str(pl.ref, { max: 120, name: 'Place' }) || null : null;
  const placeSource = !picked ? 'manual' : String(placeRef || '').startsWith('google:') ? 'google' : 'osm';
  const placeCategory = str(pl.category, { max: 80, name: 'Category' }) || null;
  const placeDist = pl.distanceM == null || placeSource === 'manual' ? null : num(pl.distanceM, { min: 0, max: 100000, name: 'Distance' });
  const mode = b.evidenceMode === 'photo' ? 'photo' : 'video';
  // Tests are normally added per collection point afterwards; older app versions still send them here.
  const tests = Array.isArray(b.tests) ? [...new Set(b.tests.map(String))] : [];

  const id = await tx(async (c) => {
    const d = new Date();
    const yymm = String(d.getFullYear()).slice(2) + String(d.getMonth() + 1).padStart(2, '0');
    const region = req.user.region_code;
    const n = (await c.query(`INSERT INTO txn_counters (region_code, yymm, last) VALUES ($1,$2,1)
      ON CONFLICT (region_code, yymm) DO UPDATE SET last = txn_counters.last + 1 RETURNING last`, [region, yymm])).rows[0].last;
    const txnNo = `${region}${yymm}-${String(n).padStart(4, '0')}`;
    const t = (await c.query(`INSERT INTO transactions (txn_no, region_code, purpose, site_name, owner_name, owner_mobile, village, district, address, created_by,
        site_lat, site_lng, site_accuracy, site_mocked, site_place_source, site_place_ref, site_category, site_place_distance_m, evidence_mode)
      VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19) RETURNING id, txn_no`,
    [txnNo, region, purpose, site.name, site.owner, site.mobile, site.village, site.district, site.address, req.user.id,
      gps.lat, gps.lng, gps.accuracy, gps.mocked, placeSource, placeRef, placeCategory, placeDist, mode])).rows[0];
    // current app: every test gets its own collection points (b.pointsPerTest); older app versions do not send it
    for (const code of tests) await createSub(c, t, code, req.user.id, null, b.pointsPerTest === true);
    return t.id;
  });
  const { rows } = await query(`${listSql} WHERE t.id=$1 GROUP BY t.id, u.name`, [id]);
  res.status(201).json(txnOut(rows[0]));
}));

async function insertPoint(c, txnId, p, userId) {
  await c.query('SELECT 1 FROM transactions WHERE id=$1 FOR UPDATE', [txnId]);
  const seq = (await c.query('SELECT coalesce(max(seq),0)+1 AS n FROM collection_points WHERE txn_id=$1 AND sub_id IS NULL', [txnId])).rows[0].n;
  return (await c.query(`INSERT INTO collection_points (txn_id, seq, name, description, lat, lng, accuracy, mocked, created_by)
    VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9) RETURNING id, seq`,
  [txnId, seq, p.name || `Collection point ${seq}`, p.description, p.gps.lat, p.gps.lng, p.gps.accuracy, !!p.gps.mocked, userId])).rows[0];
}

// A collection point: its own live location and the tests taken there.
r.post('/transactions/:id/points', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const t = (await query('SELECT id, txn_no, region_code FROM transactions WHERE id=$1', [req.params.id])).rows[0];
  if (!t) throw notFound('Transaction not found');
  assertRegion(req.user, t.region_code);
  const b = req.body || {};
  const g = b.gps || {};
  if (g.lat == null || g.lng == null) throw bad('Capture the live GPS location of the collection point');
  const gps = { lat: num(g.lat, { min: -90, max: 90, name: 'Latitude' }), lng: num(g.lng, { min: -180, max: 180, name: 'Longitude' }),
    accuracy: g.accuracy == null ? null : num(g.accuracy, { min: 0, max: 100000, name: 'Accuracy' }), mocked: !!g.mocked };
  const name = str(b.name, { max: 120, name: 'Point name' }) || null;
  const description = str(b.description, { max: 500, name: 'Description' }) || null;
  const tests = Array.isArray(b.tests) ? [...new Set(b.tests.map(String))] : [];
  if (!tests.length) throw bad('Choose at least one test for this collection point');
  await tx(async (c) => {
    const p = await insertPoint(c, t.id, { name, description, gps }, req.user.id);
    for (const code of tests) await createSub(c, t, code, req.user.id, p.id);
  });
  const { rows } = await query(`${listSql} WHERE t.id=$1 GROUP BY t.id, u.name`, [t.id]);
  res.status(201).json(txnOut(rows[0]));
}));

// Tests to perform at an establishment (several at once)
r.post('/transactions/:id/tests', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const t = (await query('SELECT id, txn_no, region_code FROM transactions WHERE id=$1', [req.params.id])).rows[0];
  if (!t) throw notFound('Transaction not found');
  assertRegion(req.user, t.region_code);
  const tests = Array.isArray(req.body.tests) ? [...new Set(req.body.tests.map(String))] : [];
  if (!tests.length) throw bad('Choose at least one test');
  // one entry per test type: its collection points are added inside it (each becomes its own sample)
  await tx(async (c) => {
    const have = new Set((await c.query('SELECT DISTINCT test_code FROM sub_transactions WHERE txn_id=$1', [t.id])).rows.map((x) => x.test_code));
    for (const code of tests) if (!have.has(code)) await createSub(c, t, code, req.user.id, null, true);
  });
  const { rows } = await query(`${listSql} WHERE t.id=$1 GROUP BY t.id, u.name`, [t.id]);
  res.status(201).json(txnOut(rows[0]));
}));

r.post('/transactions/:id/subs', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const t = (await query('SELECT id, txn_no, region_code FROM transactions WHERE id=$1', [req.params.id])).rows[0];
  if (!t) throw notFound('Transaction not found');
  assertRegion(req.user, t.region_code);
  let pointId = null;
  if (req.body.pointId) {
    const p = (await query('SELECT id FROM collection_points WHERE id::text=$1 AND txn_id=$2', [String(req.body.pointId), t.id])).rows[0];
    if (!p) throw bad('Unknown collection point');
    pointId = p.id;
  }
  const subId = await tx((c) => createSub(c, t, String(req.body.testCode || ''), req.user.id, pointId, req.body.pointsPerTest === true));
  res.status(201).json({ id: subId });
}));

export default r;
