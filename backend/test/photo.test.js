// Photo-only edition: staged photos, server-proven order, seal number, witness, lab check.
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
before(async () => {
  await ensureStorage();
  server = createApp().listen(0);
  base = `http://127.0.0.1:${server.address().port}/api`;
});
after(async () => { server.close(); await pool.end(); });

async function call(token, method, path, body) {
  const res = await fetch(base + path, { method, headers: { 'Content-Type': 'application/json', Authorization: `Bearer ${token}` }, body: body ? JSON.stringify(body) : undefined });
  return { status: res.status, data: await res.json() };
}
async function photo(token, subId, stage, { kind = 'photo', gps = { lat: 26.8711, lng: 80.9302, accuracy: 6 }, reprintId, extra = {} } = {}) {
  const bytes = crypto.randomBytes(3000);
  const fd = new FormData();
  fd.append('kind', kind); fd.append('sha256', sha(bytes)); fd.append('capturedAt', new Date().toISOString());
  fd.append('meta', JSON.stringify({ stage, gps }));
  if (reprintId) fd.append('reprintId', reprintId);
  for (const [k, v] of Object.entries(extra)) fd.append(k, v);
  fd.append('file', new Blob([bytes], { type: 'image/jpeg' }), 'p.jpg');
  const res = await fetch(`${base}/subs/${subId}/media`, { method: 'POST', headers: { Authorization: `Bearer ${token}` }, body: fd });
  return { status: res.status, data: await res.json() };
}

test('photo-only collection: staged photos, seal number, witness, lab check', async () => {
  const ravi = await tokenFor('9876500001'), anil = await tokenFor('9876500009'), lab = await tokenFor('9876500010');
  const t = await call(ravi, 'POST', '/transactions', { siteName: 'Kanha Dyes, Amausi', village: 'Amausi', district: 'Lucknow', purpose: 'Routine monitoring',
    tests: ['SOIL'], evidenceMode: 'photo', siteGps: { lat: 26.8711, lng: 80.9302, accuracy: 6 }, place: { source: 'manual' } });
  assert.equal(t.status, 201, JSON.stringify(t.data)); assert.equal(t.data.evidenceMode, 'photo');
  const sub = t.data.subs[0];
  await call(ravi, 'POST', `/subs/${sub.id}/claim`);
  assert.equal((await call(ravi, 'PUT', `/subs/${sub.id}/details`, { fields: { depthCm: '15', landUse: 'Industrial premises', pattern: 'Grab', cores: '5', suspected: '', weightG: '500' } })).status, 200);
  await call(ravi, 'PUT', `/subs/${sub.id}/location`, { lat: 26.8712, lng: 80.9301, accuracy: 5 });
  // a collection point with its photo becomes part of the sealed record
  const cp = await call(ravi, 'POST', `/subs/${sub.id}/points`, { name: 'Drain outfall', gps: { lat: 26.8712, lng: 80.9302, accuracy: 4 } });
  assert.equal(cp.status, 201, JSON.stringify(cp.data));
  assert.equal((await photo(ravi, sub.id, 'point', { kind: 'point_photo', extra: { pointId: cp.data.points[0].id } })).status, 201);

  // no video in this process
  const vb = crypto.randomBytes(1000); const fd = new FormData(); fd.append('kind', 'video'); fd.append('sha256', sha(vb)); fd.append('file', new Blob([vb], { type: 'video/mp4' }), 'v.mp4');
  assert.equal((await (await fetch(`${base}/subs/${sub.id}/media`, { method: 'POST', headers: { Authorization: `Bearer ${ravi}` }, body: fd })).json()).code, 'photo_mode');

  assert.equal((await photo(ravi, sub.id, 'nonsense')).status, 400);
  assert.equal((await photo(ravi, sub.id, 'label_h')).data.code, 'bad_state', 'label photo before printing is refused');
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/prints`, { copy: 'H' })).status, 409, 'cannot print before the four photos');
  for (const st of ['site', 'collection', 'container']) assert.equal((await photo(ravi, sub.id, st)).status, 201);
  assert.equal((await photo(ravi, sub.id, 'sealed', { gps: { lat: 26.90, lng: 80.95, accuracy: 5 } })).status, 201); // far away → flagged
  assert.equal((await photo(ravi, sub.id, 'sealed')).status, 201, 're-take replaces the earlier photo');
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/prints`, { copy: 'H' })).status, 201);
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/prints`, { copy: 'V' })).status, 201);
  assert.equal((await photo(ravi, sub.id, 'container')).data.code, 'labels_printed', 'no photos of the open sample after printing');
  assert.equal((await photo(ravi, sub.id, 'label_h')).status, 201);
  const checklist = { containerSealed: true, sealNoMatches: true, labelHApplied: true, labelVApplied: true };
  let r = await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, sealNo: 'TS-448812', witness: { name: 'Mohan Lal' } });
  assert.equal(r.status, 409); assert.match(r.data.error, /Label V/);
  assert.equal((await photo(ravi, sub.id, 'label_v')).status, 201);
  assert.equal((await photo(ravi, sub.id, 'witness')).status, 201);
  // both signatures are required
  r = await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, sealNo: 'TS-448812', witness: { name: 'Mohan Lal' } });
  assert.match(r.data.error, /witness signature/);
  assert.equal((await photo(ravi, sub.id, 'sig', { kind: 'signature', extra: { signer: 'nobody' } })).status, 400);
  assert.equal((await photo(ravi, sub.id, 'sig', { kind: 'signature', extra: { signer: 'witness' } })).status, 201);
  assert.equal((await photo(ravi, sub.id, 'sig', { kind: 'signature', extra: { signer: 'witness' } })).status, 201, 'signing again replaces');
  r = await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, sealNo: 'TS-448812', witness: { name: 'Mohan Lal' } });
  assert.match(r.data.error, /sample collector/);
  assert.equal((await photo(ravi, sub.id, 'sig', { kind: 'signature', extra: { signer: 'collector' } })).status, 201);
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, witness: { name: 'Mohan Lal' } })).data.code, 'seal_no');
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, sealNo: 'TS-448812' })).data.code, 'witness');
  r = await call(ravi, 'POST', `/subs/${sub.id}/seal`, { checklist, sealNo: 'ts-448812', witness: { name: 'Mohan Lal', designation: 'Plant manager', mobile: '+91 98765 11111' } });
  assert.equal(r.status, 200, JSON.stringify(r.data));
  assert.equal(r.data.status, 'sealed'); assert.equal(r.data.sealNo, 'TS-448812'); assert.equal(r.data.witness.mobile, '9876511111');
  assert.equal(r.data.media.filter((m) => m.kind === 'photo').length, 7, 'the far-away sealed photo was replaced');
  assert.equal(r.data.media.filter((m) => m.kind === 'signature').length, 2);

  // protected QR on the labels
  const prints = (await query(`SELECT id FROM label_prints WHERE sub_id=$1 AND copy='H'`, [sub.id])).rows;
  const { makeLabelToken } = await import('../src/labeltoken.js');
  const tok = makeLabelToken({ printId: prints[0].id, code: sub.sampleCode, copy: 'H' });
  assert.ok(tok.startsWith('UPPCB1:') && !tok.includes(sub.sampleCode), 'sample code not readable in the QR');
  let q = await call(ravi, 'POST', '/labels/resolve', { token: tok });
  assert.equal(q.status, 200); assert.equal(q.data.sampleCode, sub.sampleCode); assert.equal(q.data.valid, true);
  assert.equal((await call(ravi, 'POST', '/labels/resolve', { token: tok.slice(0, -3) + 'AAA' })).data.code, 'not_our_label', 'altered QR refused');
  assert.equal((await call(ravi, 'POST', '/labels/resolve', { token: sub.sampleCode })).status, 400);

  // proforma PDF
  const pf = await fetch(`${base}/subs/${sub.id}/proforma.pdf`, { headers: { Authorization: `Bearer ${ravi}` } });
  assert.equal(pf.status, 200); assert.equal(pf.headers.get('content-type'), 'application/pdf');
  const pdf = Buffer.from(await pf.arrayBuffer());
  assert.equal(pdf.subarray(0, 4).toString(), '%PDF');
  (await import('node:fs')).writeFileSync('/tmp/proforma-test.pdf', pdf);
  await assert.rejects(query(`UPDATE collection_points SET name='x' WHERE sub_id=$1`, [sub.id]), /immutable/);
  assert.ok(!r.data.flags.some((f) => /m from the sample point/.test(f)), JSON.stringify(r.data.flags));
  assert.ok(r.data.events.some((e) => /re-taken/.test(e.message)));

  // database refuses later edits of seal number / witness
  await assert.rejects(query(`UPDATE sub_transactions SET seal_no='X' WHERE id=$1`, [sub.id]), /immutable/);
  await assert.rejects(query(`UPDATE transactions SET evidence_mode='video' WHERE id=$1`, [t.data.id]), /cannot change/);

  // --- lab: seal number hidden, photos required, number must match
  const look = await call(lab, 'GET', `/samples/${sub.sampleCode}`);
  assert.equal(look.data.sealNo, null); assert.equal(look.data.sealNoHidden, true);
  r = await call(lab, 'POST', `/samples/${sub.sampleCode}/receipt`, { condition: 'intact', sealNo: 'TS-448812' });
  assert.equal(r.data.code, 'lab_photos_required');
  for (const st of ['lab_packet', 'lab_seal', 'lab_labels']) assert.equal((await photo(lab, sub.id, st, { kind: 'lab_photo' })).status, 201);
  assert.equal((await call(lab, 'POST', `/samples/${sub.sampleCode}/receipt`, { condition: 'intact', sealNo: 'TS-999' })).data.code, 'seal_no_mismatch');
  r = await call(lab, 'POST', `/samples/${sub.sampleCode}/receipt`, { condition: 'intact', sealNo: ' ts-448812 ' });
  assert.equal(r.status, 201, JSON.stringify(r.data));
  assert.equal(r.data.labReceipt.sealNoMatch, true); assert.equal(r.data.labReceipt.integrityOk, true);

  // --- reprint after sealing: photographed instead of filmed
  const rq = await call(ravi, 'POST', `/subs/${sub.id}/reprints`, { copies: ['H'], reason: 'Label H scuffed in transport' });
  const rp = rq.data.reprints[0];
  await call(anil, 'POST', `/reprints/${rp.id}/decision`, { approve: true });
  assert.equal((await photo(ravi, sub.id, 'reprint_applied', { reprintId: rp.id })).status, 409, 'print first');
  assert.equal((await call(ravi, 'POST', `/subs/${sub.id}/prints`, { copy: 'H', reprintId: rp.id })).status, 201);
  assert.equal((await call(ravi, 'POST', `/reprints/${rp.id}/complete`)).data.code, 'incomplete');
  assert.equal((await photo(ravi, sub.id, 'reprint_applied', { reprintId: rp.id })).status, 201);
  r = await call(ravi, 'POST', `/reprints/${rp.id}/complete`);
  assert.equal(r.status, 200, JSON.stringify(r.data)); assert.equal(r.data.reprints[0].status, 'printed');

  // the seal still verifies after the reprint photo was added
  const v = await call(lab, 'POST', `/samples/${sub.sampleCode}/verify`);
  assert.equal(v.data.ok, true, JSON.stringify(v.data.items));

  // video-mode lab receiving does not accept lab photos
  const vt = await call(ravi, 'POST', '/transactions', { siteName: 'V', village: 'V', district: 'V', tests: ['SOIL'], siteGps: { lat: 26.8, lng: 80.9, accuracy: 5 } });
  assert.equal(vt.data.evidenceMode, 'video');
});
