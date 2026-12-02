import pg from 'pg';
import { config } from './config.js';

// Return BIGINT/NUMERIC as JS numbers (counts, sizes are far below 2^53)
pg.types.setTypeParser(20, (v) => Number(v));

// Hosted databases (Supabase, Render, Neon…) need TLS: set DATABASE_SSL=true or use a URL with sslmode=require
const ssl = process.env.DATABASE_SSL === 'true' || /sslmode=require|supabase\.(co|com)/.test(config.databaseUrl)
  ? { rejectUnauthorized: false } : undefined;
export const pool = new pg.Pool({
  connectionString: config.databaseUrl.replace(/[?&]sslmode=[^&]*/, ''), ssl,
  max: Number(process.env.DB_POOL_MAX || 10), idleTimeoutMillis: 30000,
});

export const query = (text, params) => pool.query(text, params);

/** Run fn inside a transaction; fn receives a client with .query */
export async function tx(fn) {
  const client = await pool.connect();
  try {
    await client.query('BEGIN');
    const out = await fn(client);
    await client.query('COMMIT');
    return out;
  } catch (e) {
    await client.query('ROLLBACK').catch(() => {});
    throw e;
  } finally {
    client.release();
  }
}
