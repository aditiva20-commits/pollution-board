// Nearby establishments and address lookup from OpenStreetMap, done by the server for the app:
//   • Overpass API – named factories, industrial sites, treatment plants, hospitals, hotels, shops, offices …
//   • Nominatim    – village / locality and district for a GPS point
// Both public services ask for light use: results are cached, requests go out one at a time with a gap,
// and requests carry an identifying User-Agent. Data © OpenStreetMap contributors (ODbL).
import { distanceM } from './util.js';

// Several public Overpass servers: when one refuses or cannot be reached, the next is tried.
const OVERPASS = () => (process.env.OVERPASS_URL ? process.env.OVERPASS_URL.split(',') : [
  'https://overpass-api.de/api/interpreter',
  'https://overpass.private.coffee/api/interpreter',
  'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  'https://overpass.osm.jp/api/interpreter',
]).map((u) => u.trim()).filter(Boolean);
const NOMINATIM = () => process.env.NOMINATIM_URL || 'https://nominatim.openstreetmap.org';
const PHOTON = () => process.env.PHOTON_URL || 'https://photon.komoot.io';
// Optional: Google Places (same places as Google Maps; needs a billed Google Cloud key)
const GOOGLE_KEY = () => process.env.GOOGLE_PLACES_API_KEY || '';
export const placesSource = () => (GOOGLE_KEY() ? 'google' : 'osm');
const why = (e) => `${e.message}${e.cause ? ` (${e.cause.code || e.cause.message || e.cause})` : ''}`;
const UA = `PollutionBoard/1.0 (sample custody app${process.env.OSM_CONTACT ? '; ' + process.env.OSM_CONTACT : ''})`;

// ---- small TTL cache + one-at-a-time queue per service ----
const cache = new Map();
function cached(key) {
  const v = cache.get(key);
  if (v && v.exp > Date.now()) return v.val;
  cache.delete(key);
  return undefined;
}
function remember(key, val, ttlMs) {
  if (cache.size > 2000) cache.delete(cache.keys().next().value);
  cache.set(key, { val, exp: Date.now() + ttlMs });
}
const queues = { overpass: Promise.resolve(), nominatim: Promise.resolve() };
const last = { overpass: 0, nominatim: 0 };
function throttled(name, gapMs, fn) {
  const run = queues[name].then(async () => {
    const wait = last[name] + gapMs - Date.now();
    if (wait > 0) await new Promise((r) => setTimeout(r, wait));
    try { return await fn(); } finally { last[name] = Date.now(); }
  });
  queues[name] = run.catch(() => {});
  return run;
}

const CATEGORY = [
  ['man_made', { works: 'Factory / works', wastewater_plant: 'Wastewater treatment plant', water_works: 'Water works', chimney: 'Chimney' }],
  ['industrial', null, 'Industrial'],
  ['landuse', { industrial: 'Industrial area', commercial: 'Commercial area', landfill: 'Landfill' }],
  ['amenity', { hospital: 'Hospital', clinic: 'Clinic', fuel: 'Fuel station', marketplace: 'Market', school: 'School', college: 'College', university: 'University', restaurant: 'Restaurant', waste_disposal: 'Waste disposal', recycling: 'Recycling' }],
  ['tourism', { hotel: 'Hotel', guest_house: 'Guest house' }],
  ['craft', null, 'Workshop'],
  ['office', null, 'Office'],
  ['shop', null, 'Shop'],
  ['building', { industrial: 'Industrial building', warehouse: 'Warehouse', factory: 'Factory', commercial: 'Commercial building', hospital: 'Hospital' }],
];
function category(tags) {
  for (const [key, map, generic] of CATEGORY) {
    const v = tags[key];
    if (!v) continue;
    if (map && map[v]) return map[v];
    if (generic) return v === 'yes' ? generic : `${generic}: ${v.replace(/_/g, ' ')}`;
  }
  return 'Place';
}

function overpassQuery(lat, lng, r) {
  const a = `(around:${r},${lat},${lng})`;
  return `[out:json][timeout:20];(
nwr${a}["name"]["man_made"~"^(works|wastewater_plant|water_works|chimney)$"];
nwr${a}["name"]["industrial"];
nwr${a}["name"]["landuse"~"^(industrial|commercial|landfill)$"];
nwr${a}["name"]["amenity"~"^(hospital|clinic|fuel|marketplace|school|college|university|restaurant|waste_disposal|recycling)$"];
nwr${a}["name"]["tourism"~"^(hotel|guest_house)$"];
nwr${a}["name"]["craft"];
nwr${a}["name"]["office"];
nwr${a}["name"]["shop"];
nwr${a}["name"]["building"~"^(industrial|warehouse|factory|commercial|hospital)$"];
);out center tags 120;`;
}

/** Named establishments within `radius` metres, nearest first. */
export async function nearbyPlaces(lat, lng, radius = 800) {
  const r = Math.max(100, Math.min(2000, Math.round(radius)));
  const key = `n:${lat.toFixed(3)},${lng.toFixed(3)},${r}`; // ~100 m grid
  const hit = cached(key);
  if (hit) return hit;
  if (GOOGLE_KEY()) {
    try {
      const out = await googleNearby(lat, lng, r);
      remember(key, out, 30 * 60 * 1000);
      return out;
    } catch (e) {
      console.log(`nearby places (Google): ${why(e)} – falling back to OpenStreetMap`);
    }
  }
  const json = await throttled('overpass', 1000, async () => {
    const errors = [];
    for (const url of OVERPASS()) {
      try {
        const res = await fetch(url, {
          method: 'POST',
          headers: { 'Content-Type': 'application/x-www-form-urlencoded', 'User-Agent': UA, Accept: 'application/json' },
          body: 'data=' + encodeURIComponent(overpassQuery(lat, lng, r)),
          signal: AbortSignal.timeout(20000),
        });
        if (!res.ok) throw new Error(`HTTP ${res.status}`);
        return await res.json();
      } catch (e) {
        errors.push(`${new URL(url).host}: ${why(e)}`);
      }
    }
    throw new Error(`all Overpass servers failed – ${errors.join('; ')}`);
  });
  const seen = new Set();
  const places = [];
  for (const e of json.elements || []) {
    const p = { lat: e.lat ?? e.center?.lat, lng: e.lon ?? e.center?.lon };
    const name = e.tags?.name?.trim();
    if (!name || p.lat == null) continue;
    const d = distanceM({ lat, lng }, p);
    const k = name.toLowerCase();
    if (seen.has(k)) continue;
    seen.add(k);
    const t = e.tags;
    places.push({
      ref: `osm:${e.type}/${e.id}`, name, category: category(t), distanceM: Math.round(d), lat: p.lat, lng: p.lng,
      address: [t['addr:housenumber'], t['addr:street'], t['addr:suburb'] || t['addr:city']].filter(Boolean).join(', ') || null,
    });
  }
  places.sort((a, b) => a.distanceM - b.distanceM);
  const out = places.slice(0, 60);
  remember(key, out, 30 * 60 * 1000);
  return out;
}

const GTYPE = (t) => (t || '').replace(/_/g, ' ').replace(/^\w/, (c) => c.toUpperCase());
async function googleNearby(lat, lng, r) {
  const res = await fetch('https://places.googleapis.com/v1/places:searchNearby', {
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'X-Goog-Api-Key': GOOGLE_KEY(),
      'X-Goog-FieldMask': 'places.id,places.displayName,places.location,places.primaryTypeDisplayName,places.primaryType,places.shortFormattedAddress',
    },
    body: JSON.stringify({ maxResultCount: 20, rankPreference: 'DISTANCE', languageCode: 'en',
      locationRestriction: { circle: { center: { latitude: lat, longitude: lng }, radius: r } } }),
    signal: AbortSignal.timeout(15000),
  });
  if (!res.ok) throw new Error(`Google Places HTTP ${res.status}: ${(await res.text()).slice(0, 200)}`);
  const j = await res.json();
  return (j.places || []).filter((p) => p.displayName?.text && p.location).map((p) => ({
    ref: `google:${p.id}`, name: p.displayName.text, category: p.primaryTypeDisplayName?.text || GTYPE(p.primaryType) || 'Place',
    distanceM: Math.round(distanceM({ lat, lng }, { lat: p.location.latitude, lng: p.location.longitude })),
    lat: p.location.latitude, lng: p.location.longitude, address: p.shortFormattedAddress || null,
  })).sort((a, b) => a.distanceM - b.distanceM);
}

/** Village / locality, district and a one-line address for a point. */
export async function reverseGeocode(lat, lng) {
  const key = `r:${lat.toFixed(4)},${lng.toFixed(4)}`;
  const hit = cached(key);
  if (hit) return hit;
  const url = `${NOMINATIM()}/reverse?format=jsonv2&addressdetails=1&zoom=16&lat=${lat}&lon=${lng}`;
  let j;
  try {
    j = await throttled('nominatim', 1100, async () => {
      const res = await fetch(url, { headers: { 'User-Agent': UA, 'Accept-Language': 'en', Referer: 'https://pollution-board-api.onrender.com' }, signal: AbortSignal.timeout(12000) });
      if (!res.ok) throw new Error(`Nominatim HTTP ${res.status}`);
      return res.json();
    });
  } catch (e) {
    // fallback: Photon (also OpenStreetMap data)
    console.log(`reverse geocode: ${why(e)} – trying Photon`);
    const res = await fetch(`${PHOTON()}/reverse?lat=${lat}&lon=${lng}&lang=en`, { headers: { 'User-Agent': UA }, signal: AbortSignal.timeout(12000) })
      .catch((e2) => { throw new Error(`Nominatim: ${why(e)}; Photon: ${why(e2)}`); });
    if (!res.ok) throw new Error(`Photon HTTP ${res.status}`);
    const f = (await res.json()).features?.[0]?.properties || {};
    j = { address: { village: f.locality || f.district || f.name, state_district: f.county || f.city, state: f.state, postcode: f.postcode },
      display_name: [f.name, f.street, f.locality || f.district, f.city, f.state, f.postcode].filter(Boolean).join(', ') || null };
  }
  const a = j.address || {};
  const out = {
    village: a.village || a.suburb || a.neighbourhood || a.hamlet || a.town || a.city_district || a.city || null,
    district: a.state_district || a.county || a.city || null,
    state: a.state || null,
    postcode: a.postcode || null,
    address: j.display_name || null,
  };
  if (out.district) out.district = out.district.replace(/ district$/i, '');
  remember(key, out, 24 * 60 * 60 * 1000);
  return out;
}

export const attribution = '© OpenStreetMap contributors';
