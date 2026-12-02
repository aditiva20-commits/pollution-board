// Seeds regions, the sample-test catalogue and demo users. Safe to run repeatedly.
import bcrypt from 'bcryptjs';
import { pool } from '../src/db.js';

const regions = [
  ['LKO', 'Regional Office – Lucknow', 26.8467, 80.9462],
  ['KNP', 'Regional Office – Kanpur', 26.4499, 80.3319],
  ['VNS', 'Regional Office – Varanasi', 25.3176, 82.9739],
  ['AGR', 'Regional Office – Agra', 27.1767, 78.0081],
];

const sel = (key, label, options, required = true) => ({ key, label, type: 'select', options, required });
const txt = (key, label, required = true) => ({ key, label, type: 'text', required });
const nm = (key, label, required = true) => ({ key, label, type: 'number', required });
const dt = (key, label, type = 'datetime', required = true) => ({ key, label, type, required });
const CONTAINERS = ['PET 1 L', 'Glass 1 L (amber)', 'Sterile bottle 250 ml (microbiology)', 'BOD bottle 300 ml', 'Glass vial 40 ml (VOC)'];
const PRESERV = ['None (ice box 4 °C)', 'HNO3 to pH<2 (metals)', 'H2SO4 to pH<2 (COD/NH3-N)', 'NaOH to pH>12 (cyanide)', 'Sodium thiosulphate (microbiology)', 'Winkler fixation (DO)'];

const tests = [
  ['SURFACE_WATER', 'SW', 'Surface water', 'River, lake or drain – pH, DO, BOD, COD, coliforms, metals', [
    txt('waterBody', 'Water body / drain name'), sel('point', 'Sampling point', ['Upstream', 'Midstream', 'Downstream', 'Confluence', 'Bathing ghat']),
    nm('depthM', 'Sampling depth (m)'), sel('container', 'Container', CONTAINERS), nm('volumeMl', 'Volume (ml)'), sel('preservative', 'Preservative', PRESERV),
    nm('tempC', 'Water temperature (°C)'), nm('fieldPh', 'Field pH', false)]],
  ['GROUND_WATER', 'GW', 'Groundwater', 'Borewell or hand pump – TDS, hardness, fluoride, nitrate, arsenic, metals', [
    sel('source', 'Source', ['Borewell', 'Hand pump', 'Open well', 'Piezometer', 'Tube well']), nm('wellDepthM', 'Well depth (m)', false),
    nm('purgeMin', 'Purging time (minutes)'), sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV), nm('tempC', 'Water temperature (°C)')]],
  ['EFFLUENT', 'EF', 'Industrial effluent', 'Consent compliance – pH, TSS, BOD, COD, oil & grease, metals', [
    txt('industry', 'Industry name'), txt('consentNo', 'Consent (CTO) number'), sel('point', 'Sampling point', ['ETP inlet', 'ETP outlet', 'Final discharge', 'Bypass / drain', 'CETP inlet', 'CETP outlet']),
    sel('sampleType', 'Sample type', ['Grab', 'Composite']), nm('compositeHours', 'Composite duration (hours, 0 for grab)'), nm('flowKld', 'Flow at time of sampling (KLD)', false),
    sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV), nm('tempC', 'Temperature (°C)'), nm('fieldPh', 'Field pH', false)]],
  ['SEWAGE', 'SE', 'Sewage / STP', 'STP performance – BOD, COD, TSS, faecal coliforms', [
    txt('stp', 'STP / outfall name'), nm('capacityMld', 'Design capacity (MLD)', false), sel('point', 'Sampling point', ['STP inlet', 'STP outlet', 'Untreated outfall']),
    sel('sampleType', 'Sample type', ['Grab', 'Composite']), sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV)]],
  ['SOIL', 'SL', 'Soil', 'Contamination survey – heavy metals, pH, pesticides, hydrocarbons', [
    nm('depthCm', 'Sampling depth (cm)'), sel('landUse', 'Land use', ['Agricultural', 'Industrial premises', 'Dump site vicinity', 'Residential', 'Riverbank']),
    sel('pattern', 'Sampling pattern', ['Grab', 'Composite – zig-zag', 'Composite – grid']), nm('cores', 'Number of cores composited'),
    txt('suspected', 'Suspected contaminant / source', false), nm('weightG', 'Sample weight (g)')]],
  ['SLUDGE_HW', 'HW', 'Sludge / hazardous waste', 'TCLP, heavy metals, calorific value', [
    txt('source', 'Generator / source'), txt('category', 'HW category (Schedule I/II)'), sel('form', 'Physical form', ['Sludge', 'Solid', 'Liquid', 'Ash', 'Spent catalyst']),
    nm('quantityKg', 'Sample quantity (kg)'), sel('container', 'Container', ['HDPE jar', 'Glass jar', 'Double-layer poly bag'])]],
  ['AMBIENT_AIR', 'AA', 'Ambient air (filter)', 'PM10 / PM2.5 gravimetric, metals on filter', [
    txt('station', 'Monitoring station'), sel('sampler', 'Sampler', ['RDS (PM10)', 'Fine particulate sampler (PM2.5)', 'Handy sampler (gases)']),
    txt('filterId', 'Filter / absorbing solution ID'), dt('startAt', 'Sampling start'), dt('endAt', 'Sampling end'), nm('flowLpm', 'Average flow (L/min)')]],
  ['STACK', 'ST', 'Stack emission', 'Particulate matter, SO2, NOx from chimney', [
    txt('industry', 'Industry name'), txt('stackId', 'Stack ID / attached unit'), nm('heightM', 'Stack height (m)'), txt('fuel', 'Fuel used'),
    sel('parameter', 'Parameter', ['Particulate matter', 'SO2', 'NOx', 'HCl / Cl2', 'Multiple']), nm('isokineticPct', 'Isokinetic variation (%)', false)]],
  ['SOLID_WASTE', 'MW', 'Municipal solid waste / compost', 'Composition, moisture, compost quality (FCO)', [
    txt('site', 'Facility / dump site'), sel('material', 'Material', ['Mixed MSW', 'Compost', 'RDF', 'Leachate', 'Legacy waste']),
    sel('method', 'Method', ['Quartering', 'Grab', 'Composite']), nm('weightKg', 'Sample weight (kg)')]],
];

const users = [
  ['PB-OFF-101', 'Ravi Kumar', 'ravi@demo.pb.gov.in', '9876500001', 'LKO', 'officer'],
  ['PB-OFF-102', 'Priya Sharma', 'priya@demo.pb.gov.in', '9876500002', 'LKO', 'officer'],
  ['PB-SUP-201', 'Anil Verma', 'anil@demo.pb.gov.in', '9876500009', 'LKO', 'supervisor'],
  ['PB-LAB-301', 'Dr. Meena Rao', 'lab@demo.pb.gov.in', '9876500010', 'LKO', 'lab'],
  ['PB-OFF-103', 'Suresh Iyer', 'suresh@demo.pb.gov.in', '9876500003', 'KNP', 'officer'],
  ['PB-ADM-001', 'System Admin', 'admin@demo.pb.gov.in', '9876500000', 'LKO', 'admin'],
];

for (const [code, name, lat, lng] of regions)
  await pool.query('INSERT INTO regions (code,name,lat,lng) VALUES ($1,$2,$3,$4) ON CONFLICT (code) DO UPDATE SET name=EXCLUDED.name, lat=EXCLUDED.lat, lng=EXCLUDED.lng', [code, name, lat, lng]);
for (const [i, [code, short, name, desc, fields]] of tests.entries())
  await pool.query(`INSERT INTO test_types (code,short,name,description,fields,sort) VALUES ($1,$2,$3,$4,$5,$6)
    ON CONFLICT (code) DO UPDATE SET name=EXCLUDED.name, description=EXCLUDED.description, fields=EXCLUDED.fields, sort=EXCLUDED.sort`,
  [code, short, name, desc, JSON.stringify(fields), i]);
if (process.env.SEED_DEMO_USERS !== 'false') {
  const hash = await bcrypt.hash(process.env.DEMO_PASSWORD || 'Demo@1234', 10);
  for (const [emp, name, email, mobile, region, role] of users)
    await pool.query(`INSERT INTO users (emp_code,name,email,mobile,password_hash,region_code,role) VALUES ($1,$2,$3,$4,$5,$6,$7)
      ON CONFLICT (emp_code) DO NOTHING`, [emp, name, email, mobile, hash, region, role]);
}
console.log(`Seeded ${regions.length} regions, ${tests.length} test types${process.env.SEED_DEMO_USERS !== 'false' ? `, ${users.length} demo users` : ''}`);
await pool.end();
