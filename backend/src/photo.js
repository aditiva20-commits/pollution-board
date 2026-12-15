// Photo-only edition: the evidence is a fixed sequence of guided photos instead of a continuous video.
//
// What stands in for the video:
//   • Every stage photo is taken in the app, stamped with sample code, GPS and time, and fingerprinted (SHA-256).
//   • The server records when each photo ARRIVED. Label photos are only accepted after that label was printed,
//     and photos of the open sample are refused once labels exist – so the order of events is proven by the server,
//     not by the phone's clock.
//   • A numbered tamper-evident seal is photographed and its number recorded; the lab must find the same number.
//   • A witness (occupier / representative) is named and photographed with the sealed, labelled sample.
//   • Each photo's GPS is compared with the sample point; the time span of the whole sequence is checked.
import { bad, conflict, forbidden, distanceM } from './util.js';

export const STAGES = [
  { key: 'site', label: 'Site and sampling point', phase: 'before' },
  { key: 'collection', label: 'Sample being collected', phase: 'before' },
  { key: 'container', label: 'Filled container, closed', phase: 'before' },
  { key: 'sealed', label: 'Packet sealed – seal number visible', phase: 'before' },
  { key: 'label_h', label: 'Label H applied across the seal', phase: 'after', copy: 'H' },
  { key: 'label_v', label: 'Label V applied across the seal', phase: 'after', copy: 'V' },
  { key: 'witness', label: 'Witness with the sealed sample', phase: 'after' },
];
export const LAB_STAGES = [
  { key: 'lab_packet', label: 'Packet as received (all sides)' },
  { key: 'lab_seal', label: 'Seal and seal number' },
  { key: 'lab_labels', label: 'Labels H and V on the packet' },
];
export const REPRINT_STAGE = { key: 'reprint_applied', label: 'Reprinted label applied' };
export const STAGE_LABEL = Object.fromEntries([...STAGES, ...LAB_STAGES, REPRINT_STAGE].map((s) => [s.key, s.label]));
export const SPAN_FLAG_MIN = Number(process.env.PHOTO_SPAN_FLAG_MIN || 120);

export const isPhotoMode = (s) => s.evidence_mode === 'photo';
export const stageOf = (m) => (m.meta && typeof m.meta.stage === 'string' ? m.meta.stage : null);

/** Newest photo per stage (re-takes replace earlier ones). */
export function stagePhotos(photos) {
  const out = {};
  for (const p of photos) { const k = stageOf(p); if (k) out[k] = p; }
  return out;
}

/** Validates a photo upload in photo mode. Returns the cleaned meta to store. */
export async function checkStagePhoto(c, s, kind, meta) {
  const stage = String(meta.stage || '');
  const g = meta.gps && meta.gps.lat != null ? { lat: Number(meta.gps.lat), lng: Number(meta.gps.lng), accuracy: Number(meta.gps.accuracy) || null } : null;
  const point = s.gps_lat != null ? { lat: s.gps_lat, lng: s.gps_lng } : s.site_lat != null ? { lat: s.site_lat, lng: s.site_lng } : null;
  const out = { ...meta, stage, gps: g, distanceM: g && point ? Math.round(distanceM(g, point)) : null };
  if (kind === 'lab_photo') {
    if (!LAB_STAGES.some((x) => x.key === stage)) throw bad(`stage must be one of ${LAB_STAGES.map((x) => x.key).join(', ')}`);
    return out;
  }
  if (meta.reprintId || stage === REPRINT_STAGE.key) return { ...out, stage: REPRINT_STAGE.key };
  if (stage === 'extra') return out;
  const st = STAGES.find((x) => x.key === stage);
  if (!st) throw bad(`stage must be one of ${STAGES.map((x) => x.key).join(', ')}`);
  const prints = (await c.query(`SELECT copy, printed_at FROM label_prints WHERE sub_id=$1 AND status='sent' AND reprint_no=0`, [s.id])).rows;
  if (st.phase === 'before' && prints.length) throw conflict('Labels are already printed – photos of the open sample can no longer be added', 'labels_printed');
  if (st.copy && !prints.some((p) => p.copy === st.copy)) throw conflict(`Print label ${st.copy} first, then photograph it on the seal`, 'bad_state');
  if (st.key === 'witness' && !prints.length) throw conflict('Print and apply the labels first', 'bad_state');
  return out;
}

/** Re-take: earlier photo of the same stage is set aside (kept, marked removed, logged). */
export async function retireStage(c, subId, kind, stage, reprintId) {
  if (!stage || stage === 'extra') return 0;
  const r = await c.query(`UPDATE media SET deleted_at=now() WHERE sub_id=$1 AND kind=$2 AND deleted_at IS NULL AND meta->>'stage'=$3
    AND reprint_id IS NOT DISTINCT FROM $4 RETURNING id`, [subId, kind, stage, reprintId ?? null]);
  return r.rowCount;
}

export const PHOTO_CHECKS = ['containerSealed', 'sealNoMatches', 'labelHApplied', 'labelVApplied'];

/** Everything the photo-mode seal requires. Throws a 409 naming the first missing item. */
export function checkPhotoSeal(s, ev, body) {
  const st = stagePhotos(ev.photos);
  for (const x of STAGES) if (!st[x.key]) throw conflict(`Photo missing: ${x.label}`, 'incomplete');
  // label photos must have reached the server after the (latest) print of that label
  for (const x of STAGES.filter((y) => y.copy)) {
    const last = ev.prints.filter((p) => p.copy === x.copy && p.status === 'sent').map((p) => +new Date(p.printed_at)).sort().pop();
    if (last && +new Date(st[x.key].uploaded_at) < last) throw conflict(`Re-take the photo of label ${x.copy}: it was taken before the label was printed`, 'incomplete');
  }
  const signed = new Set(ev.signatures.map((m) => m.meta?.signer));
  if (!signed.has('witness')) throw conflict('Take the witness signature first', 'incomplete');
  if (!signed.has('collector')) throw conflict('Sign as the sample collector first', 'incomplete');
  const sealNo = String(body.sealNo || '').trim().toUpperCase();
  if (!/^[A-Z0-9\-/]{3,40}$/.test(sealNo)) throw bad('Enter the number printed on the tamper-evident seal (3–40 letters/digits)', 'seal_no');
  const w = body.witness || {};
  const witness = { name: String(w.name || '').trim().slice(0, 100), designation: String(w.designation || '').trim().slice(0, 100), mobile: String(w.mobile || '').replace(/\D/g, '').slice(-10) };
  if (witness.name.length < 2) throw bad('Enter the witness name', 'witness');
  const checklist = {};
  for (const k of PHOTO_CHECKS) { if (body.checklist?.[k] !== true) throw conflict('Complete the sealing checklist', 'incomplete'); checklist[k] = true; }
  return { sealNo, witness, checklist };
}

export function photoFlags(s, ev) {
  const f = [];
  const st = stagePhotos(ev.photos);
  const far = Number(process.env.LOCATION_MISMATCH_M || 150);
  for (const x of STAGES) {
    const p = st[x.key];
    if (!p) continue;
    if (!p.meta?.gps) f.push(`No GPS on photo “${x.label}”`);
    else if (p.meta.distanceM != null && p.meta.distanceM > far) f.push(`Photo “${x.label}” taken ${p.meta.distanceM} m from the sample point`);
  }
  const times = STAGES.map((x) => st[x.key]?.uploaded_at).filter(Boolean).map((t) => +new Date(t));
  if (times.length > 1) {
    const span = (Math.max(...times) - Math.min(...times)) / 60000;
    if (span > SPAN_FLAG_MIN) f.push(`Photo sequence took ${Math.round(span)} min (more than ${SPAN_FLAG_MIN} min)`);
  }
  return f;
}

export function assertLabCanPhoto(user, s) {
  if (!['lab', 'admin'].includes(user.role)) throw forbidden('Only lab staff photograph the received packet');
  if (s.status !== 'sealed') throw conflict('The sample is not sealed yet', 'bad_state');
}
