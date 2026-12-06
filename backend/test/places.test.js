// Nearby establishments + address lookup, against stand-in Overpass / Nominatim servers.
import { test, before, after } from 'node:test';
import assert from 'node:assert/strict';
import http from 'node:http';
import { createApp } from '../src/app.js';
import { pool, query } from '../src/db.js';

let api, mock, base, hits = { overpass: 0, nominatim: 0 }, lastUA = '';
before(async () => {
  mock = http.createServer(async (req, res) => {
    lastUA = req.headers['user-agent'] || '';
    let body = ''; for await (const c of req) body += c;
    res.setHeader('Content-Type', 'application/json');
    if (req.url.startsWith('/interpreter')) {
      hits.overpass++;
      const q = decodeURIComponent(body.slice(5));
      assert.match(q, /around:800,26\.85,80\.95/);
      return res.end(JSON.stringify({ elements: [
        { type: 'way', id: 1, center: { lat: 26.8530, lon: 80.9500 }, tags: { name: 'Jindal Steel Works', man_made: 'works', 'addr:street': 'Industrial Road' } },
        { type: 'node', id: 2, lat: 26.8502, lon: 80.9501, tags: { name: 'City Hospital', amenity: 'hospital' } },
        { type: 'node', id: 3, lat: 26.8510, lon: 80.9510, tags: { name: 'city hospital', shop: 'chemist' } }, // duplicate name
        { type: 'node', id: 4, lat: 26.8505, lon: 80.9505, tags: { amenity: 'fuel' } },                    // no name
      ] }));
    }
    if (req.url.startsWith('/reverse')) {
      hits.nominatim++;
      return res.end(JSON.stringify({ display_name: 'Sector 9, Gomti Nagar, Lucknow, Uttar Pradesh, 226010, India',
        address: { suburb: 'Gomti Nagar', city: 'Lucknow', state_district: 'Lucknow District', state: 'Uttar Pradesh', postcode: '226010' } }));
    }
    res.statusCode = 404; res.end('{}');
  }).listen(0);
  process.env.OVERPASS_URL = `http://127.0.0.1:${mock.address().port}/interpreter`;
  process.env.NOMINATIM_URL = `http://127.0.0.1:${mock.address().port}`;
  process.env.OTP_TEST_MODE = 'true';
  api = createApp().listen(0);
  base = `http://127.0.0.1:${api.address().port}/api`;
  await query('DELETE FROM otp_codes');
});
after(async () => { api.close(); mock.close(); await pool.end(); });

const j = async (path, token) => { const r = await fetch(base + path, { headers: token ? { Authorization: `Bearer ${token}` } : {} }); return { status: r.status, data: await r.json() }; };

test('nearby establishments and address for the live GPS point', async () => {
  const rq = await (await fetch(base + '/auth/otp/request', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ regionCode: 'LKO', mobile: '9876500002' }) })).json();
  const tok = (await (await fetch(base + '/auth/otp/verify', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ requestId: rq.requestId, code: rq.testCode }) })).json()).token;

  assert.equal((await j('/places/nearby?lat=26.85&lng=80.95')).status, 401, 'signed-in users only');
  const n = await j('/places/nearby?lat=26.85&lng=80.95', tok);
  assert.equal(n.status, 200);
  assert.deepEqual(n.data.places.map((p) => p.name), ['City Hospital', 'Jindal Steel Works'], 'named, de-duplicated, nearest first');
  assert.equal(n.data.places[1].category, 'Factory / works');
  assert.equal(n.data.places[1].address, 'Industrial Road');
  assert.ok(n.data.places[1].distanceM > 300 && n.data.places[1].distanceM < 400);
  assert.match(n.data.attribution, /OpenStreetMap/);
  assert.match(lastUA, /PollutionBoard/);
  await j('/places/nearby?lat=26.8501&lng=80.9502', tok); // same ~100 m cell → cache
  assert.equal(hits.overpass, 1, 'cached');

  const r = await j('/places/reverse?lat=26.85&lng=80.95', tok);
  assert.equal(r.status, 200);
  assert.equal(r.data.village, 'Gomti Nagar'); assert.equal(r.data.district, 'Lucknow');
  assert.equal((await j('/places/reverse?lat=999&lng=80.95', tok)).status, 400);
  process.env.OVERPASS_URL = 'http://127.0.0.1:1/down';
  const down = await j('/places/nearby?lat=10&lng=10', tok);
  assert.equal(down.status, 503); assert.match(down.data.error, /Other/);
});
