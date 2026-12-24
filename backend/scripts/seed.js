// Seeds regions, the sample-test catalogue and demo users. Safe to run repeatedly.
import { staticOtpHash } from '../src/otp.js';
import fs from 'node:fs';
import { pool } from '../src/db.js';

// The 28 regional offices of U.P. Pollution Control Board (from UPPCB_Regional_Offices.xlsx).
// Each Regional Officer gets a sign-in (region + mobile + one-time code) with the supervisor role.
const offices = JSON.parse(fs.readFileSync(new URL('./regional_offices.json', import.meta.url), 'utf8'));

const sel = (key, label, options, required = true) => ({ key, label, type: 'select', options, required });
const txt = (key, label, required = true) => ({ key, label, type: 'text', required });
const nm = (key, label, required = true) => ({ key, label, type: 'number', required });
const dt = (key, label, type = 'datetime', required = true) => ({ key, label, type, required });
const CONTAINERS = ['PET 1 L', 'Glass 1 L (amber)', 'Sterile bottle 250 ml (microbiology)', 'BOD bottle 300 ml', 'Glass vial 40 ml (VOC)'];
const PRESERV = ['None (ice box 4 °C)', 'HNO3 to pH<2 (metals)', 'H2SO4 to pH<2 (COD/NH3-N)', 'NaOH to pH>12 (cyanide)', 'Sodium thiosulphate (microbiology)', 'Winkler fixation (DO)'];

// Fields of the Central Laboratory test requisitions (UPPCB/CL/PR/7.3.3/1 water, 7.3.3/2 waste water)
const WATER_REQ = [
  sel('sampleCategory', 'Sample category', ['Surface water', 'Underground water', 'Lake', 'Pond', 'Drain', 'Nala', 'Other']),
  sel('sampleType', 'Sample type', ['Grab', 'Composite']),
  txt('fieldParams', 'Field parameters analysed (e.g. pH 7.4, Temp 24 °C, DO 5.1)', false),
  txt('params', 'Parameters to be analysed / methods'),
  sel('weather', 'Weather', ['Clear', 'Cloudy', 'Windy', 'Raining']),
  sel('colour', 'Colour of water', ['Clear', 'Turbid', 'Green', 'Brown', 'Other']),
  sel('intensity', 'Colour intensity', ['Light', 'Moderate', 'High']),
  sel('odour', 'Odour', ['None', 'Fishy', 'H2S', 'Other']),
  sel('effluentNearby', 'Visible effluent discharge in proximity', ['None', 'Moderate', 'High', 'Algae growth', 'Presence of Eichhornia', 'Other']),
  sel('humanActivity', 'Human activities around sampling station', ['None', 'Cattle wading', 'Melon farming', 'Fishing', "Washerman's activities", 'Other']),
];
const WASTE_REQ = [
  txt('industryCategory', 'Category & type of industry (e.g. Red – Large – Textile)'),
  txt('products', 'Products of the factory'),
  txt('capacity', 'Production capacity'),
  txt('rawMain', 'Main raw materials'),
  txt('pollutants', 'Anticipated pollutants'),
  txt('rawOther', 'Other raw materials & waste products', false),
  nm('dischargeM3', 'Waste water discharge (m³/day)'),
  sel('dischargeHow', 'How the discharge was assessed', ['Flow meter', 'Water consumption records', 'Bucket & stopwatch', 'Industry records', 'Estimated']),
  txt('pointDesc', 'Description of sampling point'),
  sel('dischargeTo', 'Effluent discharge point', ['Inland surface water', 'Disposal on land', 'Public sewer', 'Land for irrigation', 'Channel / conduit']),
  txt('etpOn', 'ETP: treatment units in operation'),
  txt('etpOff', 'ETP: treatment units out of operation', false),
  txt('paramsGeneral', 'Parameters to be analysed – general (E(P) Act 1986 standards)'),
  txt('paramsSpecial', 'Parameters to be analysed – special', false),
  txt('othersPresent', 'Others present at sampling (name & designation)', false),
];

const tests = [
  ['SURFACE_WATER', 'SW', 'Surface water', 'River, lake or drain – pH, DO, BOD, COD, coliforms, metals', [
    txt('waterBody', 'Water body / drain name'), sel('point', 'Sampling point', ['Upstream', 'Midstream', 'Downstream', 'Confluence', 'Bathing ghat']),
    nm('depthM', 'Sampling depth (m)'), sel('container', 'Container', CONTAINERS), nm('volumeMl', 'Volume (ml)'), sel('preservative', 'Preservative', PRESERV),
    nm('tempC', 'Water temperature (°C)'), nm('fieldPh', 'Field pH', false), ...WATER_REQ]],
  ['GROUND_WATER', 'GW', 'Groundwater', 'Borewell or hand pump – TDS, hardness, fluoride, nitrate, arsenic, metals', [
    sel('source', 'Source', ['Borewell', 'Hand pump', 'Open well', 'Piezometer', 'Tube well']), nm('wellDepthM', 'Well depth (m)', false),
    nm('purgeMin', 'Purging time (minutes)'), sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV), nm('tempC', 'Water temperature (°C)'), ...WATER_REQ]],
  ['EFFLUENT', 'EF', 'Industrial effluent', 'Consent compliance – pH, TSS, BOD, COD, oil & grease, metals', [
    txt('industry', 'Industry name'), txt('consentNo', 'Consent (CTO) number'), sel('point', 'Sampling point', ['ETP inlet', 'ETP outlet', 'Final discharge', 'Bypass / drain', 'CETP inlet', 'CETP outlet']),
    sel('sampleType', 'Sample type', ['Grab', 'Composite']), nm('compositeHours', 'Composite duration (hours, 0 for grab)'), nm('flowKld', 'Flow at time of sampling (KLD)', false),
    sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV), nm('tempC', 'Temperature (°C)'), nm('fieldPh', 'Field pH', false), ...WASTE_REQ]],
  ['SEWAGE', 'SE', 'Sewage / STP', 'STP performance – BOD, COD, TSS, faecal coliforms', [
    txt('stp', 'STP / outfall name'), nm('capacityMld', 'Design capacity (MLD)', false), sel('point', 'Sampling point', ['STP inlet', 'STP outlet', 'Untreated outfall']),
    sel('sampleType', 'Sample type', ['Grab', 'Composite']), sel('container', 'Container', CONTAINERS), sel('preservative', 'Preservative', PRESERV), ...WASTE_REQ]],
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

for (const o of offices) {
  await pool.query(`INSERT INTO regions (code,name,lat,lng,address,officer_name,phone,email) VALUES ($1,$2,$3,$4,$5,$6,$7,$8)
    ON CONFLICT (code) DO UPDATE SET name=EXCLUDED.name, lat=EXCLUDED.lat, lng=EXCLUDED.lng, address=EXCLUDED.address,
      officer_name=EXCLUDED.officer_name, phone=EXCLUDED.phone, email=EXCLUDED.email, active=true`,
  [o.code, o.name, o.lat, o.lng, o.address, o.officer, o.phone, o.email]);
}
// Regional Officer sign-ins (supervisor role: approves label reprints, sees the region's samples)
let roUsers = 0;
for (const o of offices) {
  const emp = `RO-${o.code}`;
  const clash = (await pool.query(`SELECT 1 FROM users WHERE region_code=$1 AND right(regexp_replace(mobile,'\\D','','g'),10)=$2 AND emp_code<>$3 AND active`, [o.code, o.mobile, emp])).rowCount;
  if (clash) continue;
  await pool.query(`INSERT INTO users (emp_code,name,email,mobile,password_hash,region_code,role) VALUES ($1,$2,$3,$4,NULL,$5,'supervisor')
    ON CONFLICT (emp_code) DO UPDATE SET name=EXCLUDED.name, email=EXCLUDED.email, mobile=EXCLUDED.mobile, region_code=EXCLUDED.region_code`,
  [emp, o.officer, o.email, o.mobile, o.code]);
  roUsers++;
}
// Field staff (sample collectors) with personal sign-in codes. Kept out of the code repository:
// STAFF_USERS on the server = JSON [{ emp, name, designation, mobile, region, otp }].
let staffUsers = 0;
let staff = [];
try { staff = JSON.parse(process.env.STAFF_USERS || '[]'); } catch (e) { console.error('STAFF_USERS is not valid JSON:', e.message); }
for (const p of staff) {
  const mobile = String(p.mobile || '').replace(/\D/g, '').slice(-10);
  if (!p.emp || !p.name || mobile.length !== 10 || !p.region || !/^\d{4,6}$/.test(String(p.otp || ''))) { console.error('STAFF_USERS: skipped an incomplete entry', p.emp || p.name); continue; }
  const clash = (await pool.query(`SELECT emp_code FROM users WHERE region_code=$1 AND right(regexp_replace(mobile,'\D','','g'),10)=$2 AND emp_code<>$3 AND active`, [p.region, mobile, p.emp])).rows[0];
  if (clash) { console.error(`STAFF_USERS: ${p.emp} has the same mobile as ${clash.emp_code} in ${p.region}; skipped`); continue; }
  await pool.query(`INSERT INTO users (emp_code,name,designation,email,mobile,password_hash,region_code,role,static_otp_hash,active)
      VALUES ($1,$2,$3,$4,$5,NULL,$6,$7,$8,true)
    ON CONFLICT (emp_code) DO UPDATE SET name=EXCLUDED.name, designation=EXCLUDED.designation, mobile=EXCLUDED.mobile,
      region_code=EXCLUDED.region_code, role=EXCLUDED.role, static_otp_hash=EXCLUDED.static_otp_hash, active=true`,
  [p.emp, p.name, p.designation || null, p.email || `${p.emp.toLowerCase()}@staff.uppcb.invalid`, mobile, p.region,
    ['officer', 'supervisor', 'lab', 'admin'].includes(p.role) ? p.role : 'officer', staticOtpHash(p.emp, String(p.otp))]);
  staffUsers++;
}
for (const [i, [code, short, name, desc, fields]] of tests.entries())
  await pool.query(`INSERT INTO test_types (code,short,name,description,fields,sort) VALUES ($1,$2,$3,$4,$5,$6)
    ON CONFLICT (code) DO UPDATE SET name=EXCLUDED.name, description=EXCLUDED.description, fields=EXCLUDED.fields, sort=EXCLUDED.sort`,
  [code, short, name, desc, JSON.stringify(fields), i]);
if (process.env.SEED_DEMO_USERS !== 'false') {
  for (const [emp, name, email, mobile, region, role] of users)
    await pool.query(`INSERT INTO users (emp_code,name,email,mobile,password_hash,region_code,role) VALUES ($1,$2,$3,$4,NULL,$5,$6)
      ON CONFLICT (emp_code) DO NOTHING`, [emp, name, email, mobile, region, role]);
}
console.log(`Seeded ${offices.length} regional offices, ${roUsers} Regional Officer sign-ins, ${staffUsers} staff with personal codes, ${tests.length} test types${process.env.SEED_DEMO_USERS !== 'false' ? `, ${users.length} demo users` : ''}`);
await pool.end();
