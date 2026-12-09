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

async function createSub(client, txn, testCode, actorId) {
  const t = (await client.query('SELECT code, short FROM test_types WHERE code=$1 AND active', [testCode])).rows[0];
  if (!t) throw bad(`Unknown test type ${testCode}`);
  await client.query('SELECT 1 FROM transactions WHERE id=$1 FOR UPDATE', [txn.id]);
  const n = (await client.query('SELECT count(*)::int AS n FROM sub_transactions WHERE txn_id=$1 AND test_code=$2', [txn.id, testCode])).rows[0].n + 1;
  const code = `${txn.txn_no}-${t.short}${n}`;
  const s = (await client.query('INSERT INTO sub_transactions (txn_id, test_code, sample_code) VALUES ($1,$2,$3) RETURNING id',
    [txn.id, testCode, code])).rows[0];
  await appendEvent(client, s.id, actorId, 'created', `Test ${code} created`);
  return s.id;
}

const listSql = `
  SELECT t.*, u.name AS created_by_name,
    COALESCE(json_agg(json_build_object('id', s.id, 'testCode', s.test_code, 'testName', tt.name, 'testShort', tt.short,
      'sampleCode', s.sample_code, 'status', s.status, 'officer', ou.name,
      'pendingReprints', (SELECT count(*) FROM reprint_requests rr WHERE rr.sub_id=s.id AND rr.status='pending'),
      'approvedReprints', (SELECT count(*) FROM reprint_requests rr WHERE rr.sub_id=s.id AND rr.status='approved'),
      'received', EXISTS(SELECT 1 FROM lab_receipts l WHERE l.sub_id=s.id))
      ORDER BY s.created_at) FILTER (WHERE s.id IS NOT NULL), '[]') AS subs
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
  createdBy: t.created_by_name, createdAt: iso(t.created_at), subs: t.subs,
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
  // each app lists only its own kind of collection (video app / photo app)
  if (req.query.mode === 'video' || req.query.mode === 'photo') { params.push(req.query.mode); where.push(`t.evidence_mode=$${params.length}`); }
  const limit = Math.min(Number(req.query.limit) || 50, 200);
  const offset = Math.max(Number(req.query.offset) || 0, 0);
  const { rows } = await query(`${listSql} ${where.length ? 'WHERE ' + where.join(' AND ') : ''}
    GROUP BY t.id, u.name ORDER BY t.created_at DESC LIMIT ${limit} OFFSET ${offset}`, params);
  res.json(rows.map(txnOut));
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
  const tests = Array.isArray(b.tests) ? [...new Set(b.tests.map(String))] : [];
  if (!tests.length) throw bad('Choose at least one test');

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
    for (const code of tests) await createSub(c, t, code, req.user.id);
    return t.id;
  });
  const { rows } = await query(`${listSql} WHERE t.id=$1 GROUP BY t.id, u.name`, [id]);
  res.status(201).json(txnOut(rows[0]));
}));

r.post('/transactions/:id/subs', requireRole('officer', 'supervisor'), ah(async (req, res) => {
  const t = (await query('SELECT id, txn_no, region_code FROM transactions WHERE id=$1', [req.params.id])).rows[0];
  if (!t) throw notFound('Transaction not found');
  assertRegion(req.user, t.region_code);
  const subId = await tx((c) => createSub(c, t, String(req.body.testCode || ''), req.user.id));
  res.status(201).json({ id: subId });
}));

export default r;
