// End-to-end test of the custody workflow against a real PostgreSQL database.
// Needs: DATABASE_URL pointing at a migrated + seeded database. Run: npm test
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs/promises';
import { createApp } from '../src/app.js';
import { ensureStorage, filePath } from '../src/storage.js';
import { pool, query } from '../src/db.js';

let server, base;
process.env.OTP_TEST_MODE = 'true';
const FIX = new URL('./fixtures/', import.meta.url);
const sha = (b) => crypto.createHash('sha256').update(b).digest('hex');

before(async () => {
  await ensureStorage();
  await query('DELETE FROM otp_codes'); // fresh OTP throttles for this run
  server = createApp().listen(0);
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { server.close(); await pool.end(); });

async function call(token, method, path, body) {
  const res = await fetch(base + path, {
    method, headers: { 'Content-Type': 'application/json', ...(token ? { Authorization: `Bearer ${token}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const data = res.headers.get('content-type')?.includes('json') ? await res.json() : await res.text();
  return { status: res.status, data };
}
const login = async (_email, mobile, regionCode = 'LKO') => {
  const rq = await call(null, 'POST', '/auth/otp/request', { regionCode, mobile });
  assert.equal(rq.status, 200, JSON.stringify(rq.data));
  assert.equal(rq.data.channel, 'test'); assert.match(rq.data.testCode, /^\d{6}$/);
  const r = await call(null, 'POST', '/auth/otp/verify', { requestId: rq.data.requestId, code: rq.data.testCode });
  assert.equal(r.status, 200, JSON.stringify(r.data));
  return r.data.token;
};
async function upload(token, subId, kind, bytes, extra = {}) {
  const fd = new FormData();
  fd.append('kind', kind);
  fd.append('sha256', extra.sha256 ?? sha(bytes));
  fd.append('capturedAt', new Date().toISOString());
  fd.append('source', 'in_app_camera');
  if (extra.reprintId) fd.append('reprintId', extra.reprintId);
  fd.append('file', new Blob([bytes], { type: kind === 'photo' ? 'image/jpeg' : 'video/mp4' }), kind === 'photo' ? 'p.jpg' : 'v.mp4');
  const res = await fetch(`${base}/subs/${subId}/media`, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: fd });
  return { status: res.status, data: await res.json() };
}

test('full custody workflow with tamper protections', async () => {
  // --- login rules
  // --- OTP login: no passwords; region + mobile must match; codes are single-use with limited tries
  assert.ok([401, 404].includes((await call(null, 'POST', '/auth/login', { regionCode: 'LKO', email: 'ravi@demo.pb.gov.in', password: 'Demo@1234' })).status), 'password login removed');
  assert.equal((await call(null, 'POST', '/auth/otp/request', { regionCode: 'KNP', mobile: '9876500001' })).status, 404, 'wrong region');
  assert.equal((await call(null, 'POST', '/auth/otp/request', { regionCode: 'LKO', mobile: '9999999999' })).status, 404, 'unknown mobile');
  const rq1 = await call(null, 'POST', '/auth/otp/request', { regionCode: 'LKO', mobile: '9876500001' });
  assert.equal((await call(null, 'POST', '/auth/otp/request', { regionCode: 'LKO', mobile: '9876500001' })).status, 429, '30 s between codes');
  const wrong = rq1.data.testCode === '000000' ? '111111' : '000000';
  const bad1 = await call(null, 'POST', '/auth/otp/verify', { requestId: rq1.data.requestId, code: wrong });
  assert.equal(bad1.status, 401); assert.match(bad1.data.error, /4 tries left/);
  const okv = await call(null, 'POST', '/auth/otp/verify', { requestId: rq1.data.requestId, code: rq1.data.testCode });
  assert.equal(okv.status, 200); assert.equal(okv.data.user.empCode, 'PB-OFF-101');
  assert.equal((await call(null, 'POST', '/auth/otp/verify', { requestId: rq1.data.requestId, code: rq1.data.testCode })).status, 400, 'single use');
  const t1 = okv.data.token;
  assert.equal((await call(t1, 'GET', '/me')).status, 200);
  assert.equal((await call(t1, 'POST', '/auth/logout')).status, 200);
  assert.equal((await call(t1, 'GET', '/me')).status, 401, 'token stops working after sign-out');
  // temporary fixed code while no SMS/email service is configured
  process.env.OTP_TEST_MODE = 'false';
  await query(`DELETE FROM otp_codes`);
  const fx = await call(null, 'POST', '/auth/otp/request', { regionCode: 'LKO', mobile: '9876500009' });
  assert.equal(fx.data.channel, 'fixed'); assert.equal(fx.data.codeLength, 4); assert.equal(fx.data.testCode, undefined);
  assert.equal((await call(null, 'POST', '/auth/otp/verify', { requestId: fx.data.requestId, code: '2222' })).status, 401);
  assert.equal((await call(null, 'POST', '/auth/otp/verify', { requestId: fx.data.requestId, code: '1111' })).status, 200);
  process.env.BREVO_API_KEY = 'x'; process.env.OTP_EMAIL_FROM = 'otp@example.org';
  assert.equal((await call(null, 'GET', '/auth/otp/channels')).data.fixedCode, false, 'fixed code switches off once email/SMS is configured');
  delete process.env.BREVO_API_KEY; delete process.env.OTP_EMAIL_FROM;
  process.env.OTP_TEST_MODE = 'true';
  await query(`DELETE FROM otp_codes`); // reset the 30 s throttle for the logins below
  const ravi = await login('ravi@demo.pb.gov.in', '9876500001');
  const priya = await login('priya@demo.pb.gov.in', '9876500002');
  const anil = await login('anil@demo.pb.gov.in', '9876500009');
  const lab = await login('lab@demo.pb.gov.in', '9876500010');
  const suresh = await login('suresh@demo.pb.gov.in', '9876500003', 'KNP');

  // --- transaction with two sub-transactions
  const types = (await call(ravi, 'GET', '/test-types')).data;
  assert.ok(types.length >= 9);
  assert.equal((await call(ravi, 'POST', '/transactions', { siteName: 'X', village: 'Y', district: 'Z', tests: ['SOIL'] })).status, 400, 'site GPS required');
  const t = await call(ravi, 'POST', '/transactions', { siteName: 'Gomti outfall near Daliganj', village: 'Daliganj', district: 'Lucknow', purpose: 'Complaint', tests: ['SURFACE_WATER', 'SOIL'],
    siteGps: { lat: 26.8711, lng: 80.9302, accuracy: 7 }, place: { source: 'manual' } });
  assert.equal(t.status, 201, JSON.stringify(t.data));
  assert.equal(t.data.subs.length, 2);
  const water = t.data.subs.find((s) => s.testCode === 'SURFACE_WATER');
  const soil = t.data.subs.find((s) => s.testCode === 'SOIL');
  assert.match(water.sampleCode, /^LKO\d{4}-\d{4}-SW1$/);
  assert.equal(t.data.site.gps.lat, 26.8711); assert.equal(t.data.site.place.source, 'manual');

  // other region cannot see it
  assert.equal((await call(suresh, 'GET', `/transactions/${t.data.id}`)).status, 403);

  // --- different officers take different tests
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/claim`)).status, 200);
  assert.equal((await call(priya, 'POST', `/subs/${soil.id}/claim`)).status, 200);
  assert.equal((await call(priya, 'POST', `/subs/${water.id}/claim`)).status, 409, 'already claimed');
  assert.equal((await call(priya, 'PUT', `/subs/${water.id}/details`, { fields: {} })).status, 403, 'not her test');

  // --- details, GPS
  const fields = { waterBody: 'Gomti', point: 'Downstream', depthM: '0.3', container: 'PET 1 L', volumeMl: '1000', preservative: 'None (ice box 4 °C)', tempC: '22',
    sampleCategory: 'Surface water', sampleType: 'Grab', params: 'pH, BOD, COD, DO, faecal coliforms', weather: 'Clear', colour: 'Turbid', intensity: 'Moderate',
    odour: 'H2S', effluentNearby: 'Moderate', humanActivity: 'Fishing' };
  assert.equal((await call(ravi, 'PUT', `/subs/${water.id}/details`, { fields: { ...fields, point: 'Somewhere' } })).status, 400);
  assert.equal((await call(ravi, 'PUT', `/subs/${water.id}/details`, { fields, remarks: 'Foul smell, dark colour' })).status, 200);
  assert.equal((await call(ravi, 'PUT', `/subs/${water.id}/location`, { lat: 26.87, lng: 80.93, accuracy: 400 })).status, 400, 'weak GPS rejected');
  assert.equal((await call(ravi, 'PUT', `/subs/${water.id}/location`, { lat: 26.8712, lng: 80.9301, accuracy: 8 })).status, 200);

  // --- photos (hash must match)
  const p1 = crypto.randomBytes(5000), p2 = crypto.randomBytes(6000);
  assert.equal((await upload(ravi, water.id, 'photo', p1, { sha256: sha(p2) })).status, 409, 'hash mismatch detected');
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'H' })).status, 409, 'cannot print before photos');
  assert.equal((await upload(ravi, water.id, 'photo', p1)).status, 201);
  assert.equal((await upload(ravi, water.id, 'photo', p2)).status, 201);
  const big = await upload(ravi, water.id, 'photo', crypto.randomBytes(3.2 * 1024 * 1024));
  assert.equal(big.status, 413); assert.equal(big.data.code, 'photo_too_large');

  // --- labels: each original prints once; a jammed print can be retried
  const h = await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'H', printer: 'BT-58', videoOffsetMs: 41000 });
  assert.equal(h.status, 201); assert.equal(h.data.label.copy, 'H');
  const v1 = await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'V', printer: 'BT-58' });
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints/${v1.data.printId}/failed`, { reason: 'paper jam' })).status, 200);
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'V', printer: 'BT-58' })).status, 201, 'retry after failure');
  const dup = await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'H' });
  assert.equal(dup.status, 409); assert.equal(dup.data.code, 'already_printed');

  // --- device events + video + seal
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/events`, { events: [
    { type: 'recording_started', message: 'Recording started', videoOffsetMs: 0, clientAt: new Date().toISOString() },
    { type: 'checklist', message: 'Sample packed and sealed on camera', videoOffsetMs: 30000 }] })).status, 200);
  const checklist = { sampleCollected: true, packedAndSealed: true, labelHApplied: true, labelVApplied: true };
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/seal`, { checklist })).status, 409, 'video required');
  const video = await fs.readFile(new URL('h264_1080p30.mp4', FIX));
  const vu = await upload(ravi, water.id, 'video', video);
  assert.equal(vu.status, 201); assert.equal(vu.data.video.codec, 'H.264'); assert.deepEqual(vu.data.videoIssues, []);
  const seg2 = await upload(ravi, water.id, 'video', await fs.readFile(new URL('h264_480p.mp4', FIX)));
  assert.equal(seg2.status, 201, 'second segment after interruption'); assert.match(seg2.data.videoIssues[0], /expected 1080p/);
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/seal`, { checklist: { ...checklist, labelVApplied: false } })).status, 409);
  const sealed = await call(ravi, 'POST', `/subs/${water.id}/seal`, { checklist, videoGps: { lat: 26.8713, lng: 80.9302, accuracy: 6 } });
  assert.equal(sealed.status, 200, JSON.stringify(sealed.data));
  assert.equal(sealed.data.status, 'sealed');
  assert.match(sealed.data.sealHash, /^[0-9a-f]{64}$/);
  assert.equal((await call(ravi, 'PUT', `/subs/${water.id}/details`, { fields })).status, 409, 'sealed is read-only');

  // database itself refuses edits to sealed evidence and the log
  await assert.rejects(query(`UPDATE sub_transactions SET remarks='edited' WHERE id=$1`, [water.id]), /immutable/);
  await assert.rejects(query(`DELETE FROM custody_events WHERE sub_id=$1`, [water.id]), /append-only/);
  await assert.rejects(query(`UPDATE label_prints SET copy='V' WHERE sub_id=$1`, [water.id]), /immutable/);

  // --- reprint: request, self-approval blocked, supervisor approves, print once, relabel video, complete
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/reprints`, { copies: ['V'], reason: 'short' })).status, 400);
  const rq = await call(ravi, 'POST', `/subs/${water.id}/reprints`, { copies: ['V'], reason: 'Label V torn while tying the seal in rain' });
  assert.equal(rq.status, 201);
  const reprint = rq.data.reprints[0];
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'V', reprintId: reprint.id })).status, 409, 'not yet approved');
  assert.equal((await call(ravi, 'POST', `/reprints/${reprint.id}/decision`, { approve: true })).status, 403, 'officer cannot approve');
  const queue = (await call(anil, 'GET', '/reprints?status=pending')).data;
  assert.ok(queue.some((x) => x.id === reprint.id));
  assert.equal((await call(anil, 'POST', `/reprints/${reprint.id}/decision`, { approve: true, remark: 'OK, record relabelling' })).status, 200);
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'H', reprintId: reprint.id })).status, 409, 'only approved copy');
  const rpv = await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'V', reprintId: reprint.id });
  assert.equal(rpv.status, 201); assert.equal(rpv.data.label.reprintNo, 1); assert.equal(rpv.data.label.approvedBy, 'Anil Verma');
  assert.equal((await call(ravi, 'POST', `/subs/${water.id}/prints`, { copy: 'V', reprintId: reprint.id })).status, 409, 'reprint prints once');
  assert.equal((await call(ravi, 'POST', `/reprints/${reprint.id}/complete`)).status, 409, 'video required');
  assert.equal((await upload(ravi, water.id, 'reprint_video', crypto.randomBytes(50000), { reprintId: reprint.id })).status, 201);
  const done = await call(ravi, 'POST', `/reprints/${reprint.id}/complete`);
  assert.equal(done.status, 200); assert.equal(done.data.reprints[0].status, 'printed');

  // --- lab: lookup, integrity pass, receipt
  const found = await call(lab, 'GET', `/samples/${water.sampleCode}`);
  assert.equal(found.status, 200); assert.equal(found.data.media.length, 5);
  assert.ok(found.data.flags.some((f) => f.includes('2 segments')));
  assert.ok(found.data.flags.some((f) => f.includes('expected 1080p')), JSON.stringify(found.data.flags));
  const ok = await call(lab, 'POST', `/samples/${water.sampleCode}/verify`);
  assert.equal(ok.data.ok, true, JSON.stringify(ok.data));
  const vid = found.data.media.find((m) => m.kind === 'video' && m.sizeBytes === video.length);
  const file = await fetch(`${base}/media/${vid.id}/file`, { headers: { Authorization: `Bearer ${lab}`, Range: 'bytes=0-99' } });
  assert.equal(file.status, 206); assert.equal((await file.arrayBuffer()).byteLength, 100);
  assert.equal((await call(ravi, 'POST', `/samples/${water.sampleCode}/receipt`, { condition: 'intact' })).status, 403);
  const noVid = await call(lab, 'POST', `/samples/${water.sampleCode}/receipt`, { condition: 'intact' });
  assert.equal(noVid.status, 409); assert.equal(noVid.data.code, 'lab_video_required');
  assert.equal((await upload(ravi, water.id, 'lab_video', video)).status, 403, 'only lab records the receiving video');
  // lab video through the resumable upload API, sent in two chunks with a "dropped connection" in between
  const labVid = Buffer.concat([video, crypto.randomBytes(5 * 1024 * 1024)]); // > 1 chunk
  const init = await call(lab, 'POST', `/subs/${water.id}/uploads`, { kind: 'lab_video', sizeBytes: labVid.length, sha256: sha(labVid), mime: 'video/mp4', fileName: 'lab.mp4', meta: { video: 'lab' } });
  assert.equal(init.status, 201); assert.equal(init.data.totalChunks, 2);
  const put = (i) => fetch(`${base}/uploads/${init.data.uploadId}/chunks/${i}`, { method: 'PUT', headers: { Authorization: `Bearer ${lab}`, 'Content-Type': 'application/octet-stream' }, body: labVid.subarray(i * init.data.chunkBytes, (i + 1) * init.data.chunkBytes) });
  assert.equal((await put(1)).status, 200);
  assert.equal((await call(lab, 'POST', `/uploads/${init.data.uploadId}/complete`)).status, 409, 'missing chunk');
  const again = await call(lab, 'POST', `/subs/${water.id}/uploads`, { kind: 'lab_video', sizeBytes: labVid.length, sha256: sha(labVid), mime: 'video/mp4', fileName: 'lab.mp4' });
  assert.equal(again.data.uploadId, init.data.uploadId, 'resumes the same upload'); assert.deepEqual(again.data.received, [1]);
  assert.equal((await put(0)).status, 200);
  const labDone = await call(lab, 'POST', `/uploads/${init.data.uploadId}/complete`);
  assert.equal(labDone.status, 201, JSON.stringify(labDone.data)); assert.equal(labDone.data.sha256, sha(labVid));
  assert.equal((await call(lab, 'POST', `/subs/${water.id}/events`, { events: [{ type: 'lab_check', message: 'Label H intact', videoOffsetMs: 4000, data: { video: 'lab' } }] })).status, 200);
  const rc = await call(lab, 'POST', `/samples/${water.sampleCode}/receipt`, { condition: 'intact', remark: 'Both labels intact' });
  assert.equal(rc.status, 201); assert.equal(rc.data.labReceipt.integrityOk, true);

  // --- reprint requested DURING the sealing video blocks sealing until approved AND printed
  const sf = { depthCm: '15', landUse: 'Agricultural', pattern: 'Grab', cores: '5', suspected: '', weightG: '500' };
  assert.equal((await call(priya, 'PUT', `/subs/${soil.id}/details`, { fields: sf })).status, 200);
  assert.equal((await call(priya, 'PUT', `/subs/${soil.id}/location`, { lat: 26.87, lng: 80.93, accuracy: 9 })).status, 200);
  await upload(priya, soil.id, 'photo', crypto.randomBytes(2000)); await upload(priya, soil.id, 'photo', crypto.randomBytes(2000));
  assert.equal((await call(priya, 'POST', `/subs/${soil.id}/prints`, { copy: 'H' })).status, 201);
  assert.equal((await call(priya, 'POST', `/subs/${soil.id}/prints`, { copy: 'V' })).status, 201);
  await upload(priya, soil.id, 'video', crypto.randomBytes(30000));
  const srq = await call(priya, 'POST', `/subs/${soil.id}/reprints`, { copies: ['V'], reason: 'Power cut while printing label V' });
  assert.equal(srq.status, 201);
  const sRep = srq.data.reprints[0];
  const sealBlocked = await call(priya, 'POST', `/subs/${soil.id}/seal`, { checklist });
  assert.equal(sealBlocked.status, 409); assert.equal(sealBlocked.data.code, 'reprint_pending');
  assert.equal((await call(anil, 'POST', `/reprints/${sRep.id}/decision`, { approve: true })).status, 200);
  const sealBlocked2 = await call(priya, 'POST', `/subs/${soil.id}/seal`, { checklist });
  assert.equal(sealBlocked2.status, 409); assert.equal(sealBlocked2.data.code, 'reprint_not_printed');
  assert.equal((await call(priya, 'POST', `/subs/${soil.id}/prints`, { copy: 'V', reprintId: sRep.id })).status, 201);
  const soilSealed = await call(priya, 'POST', `/subs/${soil.id}/seal`, { checklist });
  assert.equal(soilSealed.status, 200, JSON.stringify(soilSealed.data));
  assert.equal(soilSealed.data.reprints[0].status, 'printed');
  assert.ok(soilSealed.data.events.some((e) => e.type === 'reprint_completed'));

  // --- reports for the web portal
  const sum = await call(anil, 'GET', '/reports/summary');
  assert.equal(sum.status, 200);
  assert.ok(sum.data.totals.tests >= 2 && sum.data.totals.sealed >= 1 && sum.data.totals.received_intact >= 1, JSON.stringify(sum.data.totals));
  assert.ok(sum.data.byTest.some((x) => x.code === 'SURFACE_WATER' && x.sealed >= 1));
  const list = await call(anil, 'GET', '/reports/samples?status=sealed&q=' + encodeURIComponent(water.sampleCode));
  assert.equal(list.data.total, 1); assert.equal(list.data.rows[0].flagged, true, 'interrupted video flagged');
  assert.equal((await call(suresh, 'GET', '/reports/samples?q=' + encodeURIComponent(water.sampleCode))).data.total, 0, 'other region sees nothing');
  assert.equal((await call(anil, 'GET', '/reports/summary?from=bad')).status, 400);
  const portal = await fetch(base.replace('/api', '/'));
  assert.equal(portal.status, 200); assert.match(await portal.text(), /Pollution Board Portal/);

  // --- tampering with a stored file is detected (local disk driver)
  if ((process.env.STORAGE_DRIVER || 'local') !== 'local') return;
  const row = (await query('SELECT storage_key FROM media WHERE id=$1', [vid.id])).rows[0];
  await fs.chmod(filePath(row.storage_key), 0o644);
  await fs.appendFile(filePath(row.storage_key), 'x');
  const bad = await call(lab, 'POST', `/samples/${water.sampleCode}/verify`);
  assert.equal(bad.data.ok, false);
  assert.ok(bad.data.items.some((i) => i.note === 'file content changed'));
});
