// Establishment first, then collection points (own GPS + tests); home filters.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { createApp } from '../src/app.js';
import { ensureStorage } from '../src/storage.js';
import { pool, query } from '../src/db.js';
import { signToken } from '../src/auth.js';

let server, base;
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

test('establishment, then collection points with their own GPS and tests', async () => {
  const ravi = await tokenFor('9876500001');
  const district = `Testpur${Date.now() % 100000}`;
  const t = await call(ravi, 'POST', '/transactions', { siteName: 'Uttam Lawn', village: 'Sadrauna', district, purpose: 'Complaint',
    evidenceMode: 'photo', siteGps: { lat: 26.80, lng: 80.86, accuracy: 8 }, place: { source: 'manual' } });
  assert.equal(t.status, 201, JSON.stringify(t.data));
  assert.equal(t.data.subs.length, 0); assert.deepEqual(t.data.points, []);

  assert.equal((await call(ravi, 'POST', `/transactions/${t.data.id}/points`, { name: 'Drain outlet', tests: ['SOIL'] })).status, 400, 'GPS required');
  assert.equal((await call(ravi, 'POST', `/transactions/${t.data.id}/points`, { name: 'Drain outlet', gps: { lat: 26.8, lng: 80.86 } })).status, 400, 'tests required');
  let r = await call(ravi, 'POST', `/transactions/${t.data.id}/points`, { name: 'Drain outlet', description: 'Behind kitchen', gps: { lat: 26.8003, lng: 80.8601, accuracy: 5 }, tests: ['SOIL', 'GROUND_WATER'] });
  assert.equal(r.status, 201, JSON.stringify(r.data));
  r = await call(ravi, 'POST', `/transactions/${t.data.id}/points`, { gps: { lat: 26.8006, lng: 80.8604, accuracy: 6 }, tests: ['SOIL'] });
  assert.equal(r.data.points.length, 2);
  assert.equal(r.data.points[1].name, 'Collection point 2');
  assert.equal(r.data.subs.length, 3);
  const p1 = r.data.points[0];
  assert.equal(r.data.subs.filter((s) => s.pointId === p1.id).length, 2);
  const codes = r.data.subs.map((s) => s.sampleCode).sort();
  assert.ok(codes.includes(`${t.data.txnNo}-SL2`), codes.join(','));

  const sub = r.data.subs.find((s) => s.pointId === p1.id);
  const d = await call(ravi, 'GET', `/subs/${sub.id}`);
  assert.equal(d.data.point.name, 'Drain outlet'); assert.equal(d.data.point.gps.lat, 26.8003);

  // home filters
  const f = await call(ravi, 'GET', '/transactions/filters');
  assert.ok(f.data.districts.includes(district)); assert.ok(f.data.testTypes.length > 3);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district.toLowerCase()}`)).data.length, 1);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&testCode=STACK`)).data.length, 0);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&testCode=GROUND_WATER`)).data.length, 1);
  const today = new Date(Date.now() + 5.5 * 3600e3).toISOString().slice(0, 10);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&from=${today}&to=${today}`)).data.length, 1);
  assert.equal((await call(ravi, 'GET', `/transactions?district=${district}&to=2020-01-01`)).data.length, 0);
});
