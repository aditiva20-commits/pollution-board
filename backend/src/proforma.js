// "Proforma" – the Central Laboratory test requisition, filled from the sample's record, plus the
// acknowledgement of where, when and by whom the sample was collected (signatures, collection points, seal).
// Layout follows UPPCB/CL/PR/7.3.3/1 (water) and 7.3.3/2 (waste water); other tests use the same frame.
import PDFDocument from 'pdfkit';
import { query } from './db.js';
import { readStream } from './storage.js';

const WATER = new Set(['SURFACE_WATER', 'GROUND_WATER']);
const WASTE = new Set(['EFFLUENT', 'SEWAGE']);
const IST = (v) => (v ? new Date(v).toLocaleString('en-IN', { timeZone: 'Asia/Kolkata', day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false }) : '—');
const ROLE = { officer: 'Field Officer', supervisor: 'Regional Officer', lab: 'Laboratory', admin: 'Administrator' };

async function bufferOf(key) {
  const chunks = [];
  for await (const ch of readStream(key)) chunks.push(ch);
  return Buffer.concat(chunks);
}

/** d = subDetail(...) of the sample. Returns a PDF Buffer. */
export async function buildProforma(d) {
  const sub = (await query(`SELECT s.id, s.officer_id, t.region_code, t.address AS site_address FROM sub_transactions s JOIN transactions t ON t.id=s.txn_id WHERE s.id=$1`, [d.id])).rows[0];
  const region = (await query('SELECT * FROM regions WHERE code=$1', [sub.region_code])).rows[0] || {};
  const officer = sub.officer_id ? (await query('SELECT name, emp_code, role FROM users WHERE id=$1', [sub.officer_id])).rows[0] : null;
  const media = (await query(`SELECT id, kind, storage_key, meta FROM media WHERE sub_id=$1 AND deleted_at IS NULL AND kind IN ('signature','point_photo')`, [d.id])).rows;
  const sig = {};
  for (const m of media.filter((x) => x.kind === 'signature')) {
    try { sig[m.meta?.signer] = await bufferOf(m.storage_key); } catch { /* file missing: leave blank */ }
  }
  const pointPhoto = {};
  for (const m of media.filter((x) => x.kind === 'point_photo')) {
    try { pointPhoto[m.id] = await bufferOf(m.storage_key); } catch { /* ignore */ }
  }

  const f = d.fields || {};
  const site = d.site || {};
  const w = d.witness || {};
  const pts = d.points || [];
  const water = WATER.has(d.testCode), waste = WASTE.has(d.testCode);
  const docNo = water ? 'UPPCB/CL/PR/7.3.3/1' : waste ? 'UPPCB/CL/PR/7.3.3/2' : 'UPPCB/CL/PR/7.3.3';
  const title = water ? 'TEST REQUISITION – WATER LABORATORY' : waste ? 'TEST REQUISITION – WASTE WATER LABORATORY' : `TEST REQUISITION – ${String(d.testName).toUpperCase()}`;
  const collectedAt = d.sealedAt || pts[0]?.createdAt || d.startedAt;

  const doc = new PDFDocument({ size: 'A4', margins: { top: 36, bottom: 40, left: 42, right: 42 }, info: { Title: `Proforma ${d.sampleCode}`, Author: 'U.P. Pollution Control Board' } });
  const out = [];
  doc.on('data', (b) => out.push(b));
  const done = new Promise((r) => doc.on('end', r));
  const L = doc.page.margins.left, R = doc.page.width - doc.page.margins.right, W = R - L;
  let page = 1;

  const header = () => {
    const y = doc.y;
    doc.lineWidth(0.8).rect(L, y, W, 44).stroke();
    doc.font('Times-Bold').fontSize(13).text('CENTRAL LABORATORY, U.P. POLLUTION CONTROL BOARD, Lucknow', L, y + 4, { width: W, align: 'center' });
    doc.moveTo(L, y + 20).lineTo(R, y + 20).stroke();
    const cols = [docNo, 'Issue No. 01', `Sample: ${d.sampleCode}`, `Page ${page}`];
    const cw = W / cols.length;
    doc.font('Times-Roman').fontSize(9);
    cols.forEach((c, i) => {
      if (i) doc.moveTo(L + cw * i, y + 20).lineTo(L + cw * i, y + 44).stroke();
      doc.text(c, L + cw * i + 4, y + 28, { width: cw - 8 });
    });
    doc.y = y + 54;
  };
  const ensure = (h) => {
    if (doc.y + h > doc.page.height - doc.page.margins.bottom) {
      doc.addPage(); page++; header();
    }
  };
  const heading = (t) => {
    ensure(30);
    doc.font('Times-Bold').fontSize(13).text(t, L, doc.y, { width: W, align: 'center', underline: true });
    doc.moveDown(0.6);
  };
  let n = 0;
  const row = (label, value, { num = true, indent = 0 } = {}) => {
    const v = value == null || value === '' ? '—' : String(value);
    doc.font('Times-Roman').fontSize(10.5);
    const lw = 220 - indent;
    const lab = `${num ? `${++n}. ` : ''}${label}`;
    const h = Math.max(doc.heightOfString(lab, { width: lw }), doc.heightOfString(v, { width: W - 240 }));
    ensure(h + 6);
    const y = doc.y;
    doc.font(num ? 'Times-Bold' : 'Times-Roman').text(lab, L + indent, y, { width: lw });
    doc.font('Times-Roman').text(':', L + 222, y);
    doc.text(v, L + 236, y, { width: W - 240 });
    doc.y = y + h + 5;
  };
  const sub_ = (label, value) => row(label, value, { num: false, indent: 16 });

  header();
  heading(title);

  row('Name & Address of Regional Office', [region.name, region.address].filter(Boolean).join(', '));
  if (water) {
    row('Sample category', f.sampleCategory || (d.testCode === 'GROUND_WATER' ? 'Underground water' : 'Surface water'));
    row('Sample source / Location / Sampling point', [site.name, f.waterBody || f.source, f.point, pts.map((p) => p.name).join('; ')].filter(Boolean).join(' – '));
    row('Sample type (Grab / Composite)', f.sampleType);
    row('Date and time of collection', IST(collectedAt));
    row('Field parameters analysed', [f.fieldParams, f.tempC != null && f.tempC !== '' ? `Temp ${f.tempC} °C` : null, f.fieldPh ? `pH ${f.fieldPh}` : null].filter(Boolean).join(', '));
    row('Parameters to be analysed / methods to be used', f.params);
    row('Preservation made', `${f.preservative || '—'} · as per APHA 1060 C (1-42 to 1-47) 23rd Ed. 2017`);
    row('Environmental conditions', '');
    sub_('Weather', f.weather); sub_('Colour / intensity', [f.colour, f.intensity].filter(Boolean).join(' / '));
    sub_('Odour', f.odour); sub_('Visible effluent discharge in proximity', f.effluentNearby);
    sub_('Human activities around sampling station', f.humanActivity);
    row('Reporting official (name & designation)', officer ? `${officer.name} (${officer.emp_code}), ${ROLE[officer.role] || officer.role}` : '—');
  } else if (waste) {
    row('Name & Address of the Industry / factory', [site.name, sub.site_address, site.village, site.district].filter(Boolean).join(', '));
    row('Category & type of Industry', f.industryCategory);
    row('Representative of industry present at the time of sampling', '');
    sub_('a) Name', w.name); sub_('b) Designation', w.designation);
    row('Reporting officer', '');
    sub_('a) Name', officer ? `${officer.name} (${officer.emp_code})` : '—'); sub_('b) Designation', officer ? ROLE[officer.role] || officer.role : '—');
    sub_('Others present', f.othersPresent);
    row('Date & time of sample collection', IST(collectedAt));
    row('Products of the factory', f.products);
    row('Production capacity', f.capacity);
    row('List of raw materials used in process', '');
    sub_('a) Main raw materials', f.rawMain); sub_('b) Anticipated pollutants', f.pollutants); sub_('c) Other raw materials & waste products', f.rawOther);
    row('Quantity of the waste water discharge in 24 hrs', '');
    sub_('a) Quantity in m³/day', f.dischargeM3); sub_('b) How assessed', f.dischargeHow);
    row('Description about sampling point', '');
    sub_('a) Description', [f.point, f.pointDesc].filter(Boolean).join(' – '));
    sub_('b) Sketch', pts.length ? `${pts.length} collection point(s) with GPS and photo – see annexure` : '—');
    row('Method of sampling (grab / composite)', f.sampleType);
    row('Facsimile of the seal affixed on the sample container', d.sealNo ? `Seal no. ${d.sealNo}; labels H & V (QR) with code ${d.sampleCode}` : `Labels H & V (QR) with code ${d.sampleCode}`);
    row('Effluent discharge point', f.dischargeTo);
    row('Details of existing treatment plant / performance of ETP', '');
    sub_('a) Treatment units in operation', f.etpOn); sub_('b) Treatment units out of operation', f.etpOff);
    row('Parameters to be analysed / methods (E(P) Act 1986 standards)', '');
    sub_('a) General', f.paramsGeneral); sub_('b) Special', f.paramsSpecial);
    row('Preservation made', `${f.preservative || '—'} · as per APHA 1060 C (1-43 to 1-46) 23rd Ed. 2017`);
  } else {
    row('Name & Address of the site', [site.name, sub.site_address, site.village, site.district].filter(Boolean).join(', '));
    row('Representative present at sampling', [w.name, w.designation].filter(Boolean).join(', '));
    row('Reporting officer', officer ? `${officer.name} (${officer.emp_code}), ${ROLE[officer.role] || officer.role}` : '—');
    row('Date & time of sample collection', IST(collectedAt));
    for (const fd of d.testFields || []) row(fd.label, f[fd.key]);
  }

  // signatures
  ensure(110);
  doc.moveDown(0.6);
  const sy = doc.y;
  const sigBox = (x, label, buf, name) => {
    doc.lineWidth(0.5).rect(x, sy, 220, 64).stroke();
    if (buf) { try { doc.image(buf, x + 6, sy + 4, { fit: [208, 56], align: 'center', valign: 'center' }); } catch { /* bad image */ } }
    doc.font('Times-Roman').fontSize(9.5).text(label, x, sy + 68, { width: 220, align: 'center' });
    doc.font('Times-Bold').text(name || '', x, sy + 81, { width: 220, align: 'center' });
  };
  sigBox(L, water ? 'Signature of witness' : 'Signature of representative of the factory', sig.witness, w.name);
  sigBox(R - 220, 'Signature of Reporting Officer / Requisitioner', sig.collector, officer?.name);
  doc.y = sy + 100;

  // status of sample preservation
  ensure(90);
  doc.moveDown(0.4);
  doc.font('Times-Bold').fontSize(12).text('Status of Sample Preservation and type of containers used', L, doc.y, { width: W, align: 'center', underline: true });
  doc.moveDown(0.4);
  const cols = [['S. No.', 34], ['Field code', 92], ['Brief description', 140], ['Type of container', 70], ['Mode of preservation', 82], ['Any other information', 93]];
  const tx = (cells, bold) => {
    doc.font(bold ? 'Times-Bold' : 'Times-Roman').fontSize(9);
    const hh = Math.max(...cells.map((c, i) => doc.heightOfString(String(c), { width: cols[i][1] - 6 }))) + 8;
    ensure(hh);
    const y = doc.y; let x = L;
    cells.forEach((c, i) => { doc.rect(x, y, cols[i][1], hh).stroke(); doc.text(String(c), x + 3, y + 4, { width: cols[i][1] - 6 }); x += cols[i][1]; });
    doc.y = y + hh;
  };
  tx(cols.map((c) => c[0]), true);
  tx(['1', d.sampleCode, `${d.testName}${pts.length ? ` – ${pts.map((p) => p.name).join(', ')}` : ''}`, f.container || '—', f.preservative || '—',
    [f.tempC != null && f.tempC !== '' ? `Temp ${f.tempC} °C` : null, f.fieldPh ? `pH ${f.fieldPh}` : null, d.remarks || null].filter(Boolean).join('; ') || '—']);

  // laboratory use
  const lab = d.labReceipt;
  ensure(150);
  doc.moveDown(0.8);
  doc.font('Times-Bold').fontSize(12).text('FOR CENTRAL LABORATORY / HEAD OFFICE USE', L, doc.y, { width: W, align: 'center' });
  doc.moveDown(0.4);
  n = 0;
  row('Sample quantity sufficient', 'Yes / No');
  row('Preservation checked', 'Yes / No');
  row('Sample is fit for analysis', 'Yes / No');
  row('Sample code(s) allotted', '');
  row('Sample received in sealed / unsealed condition', lab ? (lab.condition === 'intact' ? 'Sealed (seal intact)' : 'Seal damaged / tampered') + (lab.sealNoChecked ? ` · seal no. ${lab.sealNoChecked} ${lab.sealNoMatch ? 'matches' : 'DOES NOT MATCH'}` : '') : '');
  row('Sample received on', lab ? IST(lab.at) : '');
  row('Any other remarks', lab?.remark || '');
  doc.font('Times-Roman').fontSize(10).text(`Name & sign. of sample receiver in lab: ${lab?.by || ''}`, L, doc.y + 6, { width: W, align: 'right' });

  // acknowledgement
  ensure(70);
  doc.moveDown(1);
  doc.font('Times-Roman').fontSize(9).text('·········································· Tear from here ··········································', L, doc.y, { width: W, align: 'center' });
  doc.font('Times-Bold').fontSize(12).text('ACKNOWLEDGEMENT', L, doc.y + 4, { width: W, align: 'center' });
  doc.font('Times-Roman').fontSize(10.5).text(
    `1 no. ${d.testName} sample (${d.sampleCode}) collected at ${[site.name, site.village, site.district].filter(Boolean).join(', ')} ` +
    `on ${IST(collectedAt)} by ${officer ? `${officer.name} (${officer.emp_code})` : '—'} ${lab ? `has been received at UPPCB, Central Lab / Head Office – Lucknow on ${IST(lab.at)}.` : 'has been received at UPPCB, Central Lab / Head Office – Lucknow on ____________.'}`,
    L, doc.y + 6, { width: W });

  // annexure: where and by whom – collection points with GPS and photos, seal
  doc.addPage(); page++; header();
  heading('ANNEXURE – WHERE, WHEN AND BY WHOM THE SAMPLE WAS COLLECTED');
  n = 0;
  row('Sample code / test', `${d.sampleCode} – ${d.testName}`);
  row('Establishment', [site.name, sub.site_address, site.village, site.district].filter(Boolean).join(', '));
  row('Collected by', officer ? `${officer.name} (${officer.emp_code}), ${ROLE[officer.role] || officer.role}, ${region.name || ''}` : '—');
  row('Witness', [w.name, w.designation, w.mobile].filter(Boolean).join(', '));
  row('Sample point GPS', d.gps ? `${d.gps.lat.toFixed(6)}, ${d.gps.lng.toFixed(6)} (±${Math.round(d.gps.accuracy || 0)} m)` : '—');
  row('Sealed at', IST(d.sealedAt));
  row('Seal number', d.sealNo);
  row('Seal hash (SHA-256)', d.sealHash);
  doc.moveDown(0.5);
  doc.font('Times-Bold').fontSize(12).text(`Collection points (${pts.length})`, L, doc.y);
  doc.moveDown(0.3);
  for (const p of pts) {
    ensure(120);
    const y = doc.y;
    const img = p.photoId && pointPhoto[p.photoId];
    if (img) { try { doc.image(img, L, y, { fit: [140, 105] }); } catch { /* ignore */ } } else doc.rect(L, y, 140, 105).stroke();
    doc.font('Times-Bold').fontSize(11).text(`${p.seq}. ${p.name}`, L + 152, y);
    doc.font('Times-Roman').fontSize(10)
      .text(p.description || '', L + 152, doc.y, { width: W - 152 })
      .text(`GPS ${p.gps.lat.toFixed(6)}, ${p.gps.lng.toFixed(6)}${p.gps.accuracy != null ? ` (±${Math.round(p.gps.accuracy)} m)` : ''}`, L + 152, doc.y)
      .text(`Recorded ${IST(p.createdAt)}`, L + 152, doc.y)
      .fillColor('#1a4fa0').text('Open in Google Maps', L + 152, doc.y, { link: `https://maps.google.com/?q=${p.gps.lat},${p.gps.lng}`, underline: true }).fillColor('black');
    doc.y = y + 115;
  }
  if (!pts.length) doc.font('Times-Roman').fontSize(10).text('No collection points recorded for this test.');
  doc.moveDown(0.5);
  doc.font('Times-Italic').fontSize(8.5).fillColor('#555').text(
    `Generated ${IST(new Date())} from the Pollution Board record of ${d.sampleCode}. Photos and signatures are fingerprinted (SHA-256) and the sealed record is hash-locked; ` +
    'verify with the integrity check in the app or portal.', L, doc.y, { width: W });
  doc.end();
  await done;
  return Buffer.concat(out);
}
