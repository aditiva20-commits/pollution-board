// Staff with personal sign-in codes (STAFF_USERS): region + mobile + their own code; others' codes fail.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import { execFileSync } from 'node:child_process';
import { createApp } from '../src/app.js';
import { pool } from '../src/db.js';

let server, base;
const post = async (p, b) => { const r = await fetch(base + p, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(b) }); return { status: r.status, data: await r.json() }; };

before(async () => {
  execFileSync('node', ['scripts/migrate.js'], { stdio: 'ignore' });
  execFileSync('node', ['scripts/seed.js'], { stdio: 'ignore', env: { ...process.env, STAFF_USERS: JSON.stringify([
    { emp: 'TST-01', name: 'Test Collector', designation: 'SA', mobile: '9000000101', region: 'LHO', otp: '482913' },
    { emp: 'TST-02', name: 'Other Collector', designation: 'LA', mobile: '9000000102', region: 'LHO', otp: '771020' },
  ]) } });
  server = createApp().listen(0); base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { await pool.query(`UPDATE users SET active=false WHERE emp_code LIKE 'TST-%'`); server.close(); await pool.end(); });

test('personal sign-in code', async () => {
  const regions = await (await fetch(`${base}/regions`)).json();
  assert.ok(regions.some((r) => r.code === 'LHO'), 'head office listed');
  let r = await post('/auth/otp/request', { regionCode: 'LHO', mobile: '9000000101' });
  assert.equal(r.status, 200, JSON.stringify(r.data)); assert.equal(r.data.channel, 'personal');
  assert.equal((await post('/auth/otp/verify', { requestId: r.data.requestId, code: '1111' })).status, 401, 'common code refused');
  assert.equal((await post('/auth/otp/verify', { requestId: r.data.requestId, code: '771020' })).status, 401, "someone else's code refused");
  r = await post('/auth/otp/verify', { requestId: r.data.requestId, code: '482913' });
  assert.equal(r.status, 200, JSON.stringify(r.data)); assert.equal(r.data.user.role, 'officer'); assert.equal(r.data.user.name, 'Test Collector');
});
