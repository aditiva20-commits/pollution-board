import fs from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { pool } from '../src/db.js';

const dir = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'migrations');
await pool.query('CREATE TABLE IF NOT EXISTS schema_migrations (name text PRIMARY KEY, applied_at timestamptz NOT NULL DEFAULT now())');
const done = new Set((await pool.query('SELECT name FROM schema_migrations')).rows.map((r) => r.name));
for (const f of (await fs.readdir(dir)).filter((x) => x.endsWith('.sql')).sort()) {
  if (done.has(f)) continue;
  const sql = await fs.readFile(path.join(dir, f), 'utf8');
  const c = await pool.connect();
  try {
    await c.query('BEGIN'); await c.query(sql);
    await c.query('INSERT INTO schema_migrations (name) VALUES ($1)', [f]);
    await c.query('COMMIT'); console.log('applied', f);
  } catch (e) { await c.query('ROLLBACK'); console.error('failed', f, e.message); process.exitCode = 1; break; }
  finally { c.release(); }
}
await pool.end();
