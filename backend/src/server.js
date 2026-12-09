import dns from 'node:dns';
import { createApp } from './app.js';
import { config } from './config.js';
import { ensureStorage } from './storage.js';
import { pool } from './db.js';
import { cleanupUploads } from './routes/uploads.js';
import { storageReport } from './storage_report.js';
import { nearbyPlaces, reverseGeocode, placesSource } from './places.js';

dns.setDefaultResultOrder('ipv4first'); // some map services are unreachable over IPv6 from the host
await ensureStorage();
await pool.query('SELECT 1');
await cleanupUploads().catch((e) => console.error('upload cleanup', e.message));
const server = createApp().listen(config.port, () => console.log(`Pollution Board API listening on :${config.port}`));
server.requestTimeout = 30 * 60 * 1000; // large video uploads on slow field networks

storageReport().catch((e) => console.error('storage report', e.message));
// One lookup at start-up (Amausi industrial area, Lucknow) so the log shows whether place search works from this server.
if (process.env.NODE_ENV === 'production') {
  setTimeout(async () => {
    try {
      const p = await nearbyPlaces(26.7712, 80.8802, 800);
      console.log(`places self-test (${placesSource()}): ${p.length} places · ${p.slice(0, 5).map((x) => `${x.name} [${x.category}, ${x.distanceM} m]`).join(' | ')}`);
    } catch (e) { console.log(`places self-test failed: ${e.message}`); }
    try {
      const a = await reverseGeocode(26.7712, 80.8802);
      console.log(`address self-test: ${a.village} · ${a.district}`);
    } catch (e) { console.log(`address self-test failed: ${e.message}`); }
  }, 3000);
}

const stop = () => server.close(() => pool.end().then(() => process.exit(0)));
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
