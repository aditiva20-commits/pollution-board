// Establishment → tests → collection points per test (live GPS + one photo each); home filters.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import { createApp } from '../src/app.js';
import { ensureStorage } from '../src/storage.js';
import { pool, query } from '../src/db.js';
import { signToken } from '../src/auth.js';

let server, base;
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex');
const tokenFor = async (mobile) => {
  const u = (await query(`SELECT * FROM users WHERE mobile=$1`, [mobile])).rows[0];
  const s = (await query(`INSERT INTO sessions (user_id, expires_at, client) VALUES ($1, now() + interval '1 day', 'test') RETURNING id`, [u.id])).rows[0];
  return signToken(u, s.id);
};
before(async () => { await ensureStorage(); server = createApp().listen(0); base = `http://127.0.0.1:${server.address().port}/api`; });
after(async () => { server.close(); await pool.end(); });
async function call(token, method, path, body) {
  const res = await fetch(base + path, { method, headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: body ? JSON.stringify(body) : undefined });
  return { status: res.status, data: await res.json() };
}
async function upload(token, subId, kind, extra = {}) {
  const bytes = crypto.randomBytes(2000);
  const fd = new FormData();
  fd.append('kind', kind); fd.append('sha256', sha(bytes)); fd.append('capturedAt', new Date().toISOString());
  for (const [k, v] of Object.entries(extra)) fd.append(k, v);
  fd.append('file', new Blob([bytes], { type: 'image/jpeg' }), 'p.jpg');
  const res = await fetch(`${base}/subs/${subId}/media`, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: fd });
  return { status: res.status, data: await res.json() };
}

test('establishment → tests → collection points with GPS and a photo each', async () => {
  const ravi = await tokenFor('9876500001'), priya = await tokenFor('9876500002');
  const district = `Testpur${Date.now() % 100000}`;
  const t = await call(ravi, 'POST', '/transactions', { siteName: 'Uttam Lawn', village: 'Sadrauna', district, purpose: 'Complaint',
    siteGps: { lat: 26.80, lng: 80.86, accuracy: 8 }, place: { source: 'manual' }, tests: ['SOIL'], pointsPerTest: true });
  assert.equal(t.status, 201, JSON.stringify(t.data));
  assert.equal(t.data.subs.length, 1); assert.deepEqual(t.data.points, []);
  const r = await call(ravi, 'POST', `/transactions/${t.data.id}/tests`, { tests: ['GROUND_WATER', 'SOIL'] });
  assert.equal(r.status, 201); assert.equal(r.data.subs.length, 2, 'a test type already added is not added twice');
  const soil = r.data.subs.find((s) => s.testCode === 'SOIL');

  // points: GPS required; adding the first point starts the test and sets the sample point
  assert.equal((await call(ravi, 'POST', `/subs/${soil.id}/points`, { name: 'Lawn corner' })).status, 400);
  let d = await call(ravi, 'POST', `/subs/${soil.id}/points`, { name: 'Lawn corner', description: 'North-east', gps: { lat: 26.8003, lng: 80.8601, accuracy: 5 } });
  assert.equal(d.status, 201, JSON.stringify(d.data));
  assert.equal(d.data.status, 'in_progress'); assert.equal(d.data.officer.name, 'Ravi Kumar');
  assert.equal(d.data.gps.lat, 26.8003);
  assert.equal((await call(priya, 'POST', `/subs/${soil.id}/points`, { gps: { lat: 26.8, lng: 80.86, accuracy: 5 } })).status, 403, 'only the collecting officer');
  d = await call(ravi, 'POST', `/subs/${soil.id}/points`, { gps: { lat: 26.8006, lng: 80.8604, accuracy: 6 } });
  assert.equal(d.data.points.length, 2); assert.equal(d.data.points[1].name, 'Collection point 2');
  assert.equal(d.data.gps.lat, 26.8003, 'sample point stays the first point');
  const [p1, p2] = d.data.points;

  // one photo per point (a new one replaces the old)
  assert.equal((await upload(ravi, soil.id, 'point_photo', { pointId: 'nope' })).status, 400);
  assert.equal((await upload(ravi, soil.id, 'point_photo', { pointId: p1.id })).status, 201);
  assert.equal((await upload(ravi, soil.id, 'point_photo', { meta: JSON.stringify({ pointId: p1.id }) })).status, 201, 'pointId inside meta');
  d = await call(ravi, 'GET', `/subs/${soil.id}`);
  assert.ok(d.data.points[0].photoId); assert.equal(d.data.points[1].photoId, null);
  assert.equal(d.data.media.filter((m) => m.kind === 'point_photo').length, 1, 'replaced photo is set aside');

  // remove a point
  d = await call(ravi, 'DELETE', `/subs/${soil.id}/points/${p2.id}`);
  assert.equal(d.status, 200); assert.equal(d.data.points.length, 1);

  // list shows point counts per test
  const list = await call(ravi, 'GET', `/transactions?district=${district}`);
  assert.equal(list.data[0].subs.find((s) => s.id === soil.id).pointCount, 1);

  // seal needs points with photos (checked before the rest of the checklist)
  // a new collection point of the same test becomes its own sample
  const np = await call(ravi, 'POST', `/transactions/${t.data.id}/test-points`, { testCode: 'SOIL', name: 'Lawn west', gps: { lat: 26.8009, lng: 80.8599, accuracy: 7 } });
  assert.equal(np.status, 201, JSON.stringify(np.data));
  const soil2 = np.data;
  assert.notEqual(soil2.id, soil.id); assert.match(soil2.sampleCode, /-SL2$/); assert.equal(soil2.status, 'in_progress');
  assert.equal(soil2.points.length, 1); assert.equal(soil2.points[0].name, 'Lawn west');
  // the untouched groundwater test is used for its first point instead of making another
  const gw = await call(ravi, 'POST', `/transactions/${t.data.id}/test-points`, { testCode: 'GROUND_WATER', name: 'Borewell 1', gps: { lat: 26.8, lng: 80.86, accuracy: 5 } });
  assert.equal(gw.data.id, r.data.subs.find((s) => s.testCode === 'GROUND_WATER').id);
  const tx2 = await call(ravi, 'GET', `/transactions/${t.data.id}`);
  assert.equal(tx2.data.subs.length, 3); assert.equal(tx2.data.subs.find((s) => s.id === gw.data.id).firstPoint.name, 'Borewell 1');
  assert.equal((await call(ravi, 'PUT', `/subs/${soil2.id}/details`, { fields: { depthCm: '15', landUse: 'Industrial premises', pattern: 'Grab', cores: '5', suspected: '', weightG: '500' } })).status, 200);
  const sealTry = await call(ravi, 'POST', `/subs/${soil2.id}/seal`, {});
  assert.equal(sealTry.status, 409); assert.match(sealTry.data.error, /collection point/);

  // home filters
  const f = await call(ravi, 'GET', '/transactions/filters');
  assert.ok(f.data.districts.includes(district));
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&testCode=STACK`)).data.length, 0);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&testCode=GROUND_WATER`)).data.length, 1);
  const today = new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&from=${today}&to=${today}`)).data.length, 1);
});
