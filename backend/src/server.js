import { createApp } from './app.js';
import { config } from './config.js';
import { ensureStorage } from './storage.js';
import { pool } from './db.js';

await ensureStorage();
await pool.query('SELECT 1');
const server = createApp().listen(config.port, () => console.log(`Pollution Board API listening on :${config.port}`));
server.requestTimeout = 30 * 60 * 1000; // large video uploads on slow field networks

const stop = () => server.close(() => pool.end().then(() => process.exit(0)));
process.on('SIGTERM', stop);
process.on('SIGINT', stop);
