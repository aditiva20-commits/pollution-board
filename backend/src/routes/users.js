import { Router } from 'express';
import { query, tx } from '../db.js';
import { ah, bad, notFound, conflict, str } from '../util.js';
import { requireRole, publicUser } from '../auth.js';

const r = Router();
const ROLES = ['officer', 'supervisor', 'lab', 'admin'];
const mobile10 = (v) => {
  const m = str(v, { min: 10, max: 15, name: 'Mobile' }).replace(/\D/g, '').slice(-10);
  if (m.length !== 10) throw bad('Mobile must have 10 digits');
  return m;
};

r.get('/users', requireRole('admin'), ah(async (_req, res) => {
  const { rows } = await query(`SELECT u.*, (SELECT max(last_seen_at) FROM sessions s WHERE s.user_id=u.id) AS last_seen,
      (SELECT count(*) FROM sessions s WHERE s.user_id=u.id AND s.revoked_at IS NULL AND s.expires_at > now())::int AS active_sessions
    FROM users u ORDER BY region_code, name`);
  res.json(rows.map((u) => ({ ...publicUser(u), active: u.active, lastSeen: u.last_seen, activeSessions: u.active_sessions })));
}));

/** Users sign in with region + mobile + one-time code; no password is stored. */
r.post('/users', requireRole('admin'), ah(async (req, res) => {
  const b = req.body || {};
  const role = String(b.role || '');
  if (!ROLES.includes(role)) throw bad('Invalid role');
  try {
    const { rows } = await query(`INSERT INTO users (emp_code, name, email, mobile, password_hash, region_code, role)
      VALUES ($1,$2,$3,$4,NULL,$5,$6) RETURNING *`, [
      str(b.empCode, { min: 1, max: 40, name: 'Employee code' }), str(b.name, { min: 1, max: 120, name: 'Name' }),
      str(b.email, { min: 3, max: 200, name: 'Email' }).toLowerCase(), mobile10(b.mobile),
      str(b.regionCode, { min: 1, max: 20, name: 'Region' }), role]);
    res.status(201).json(publicUser(rows[0]));
  } catch (e) {
    if (e.code === '23505') throw conflict('This email, employee code or mobile number (in this region) already exists', 'duplicate');
    if (e.code === '23503') throw bad('Unknown region');
    throw e;
  }
}));

r.patch('/users/:id', requireRole('admin'), ah(async (req, res) => {
  const b = req.body || {};
  const id = Number(req.params.id);
  const sets = [], params = [id];
  const add = (col, v) => { params.push(v); sets.push(`${col}=$${params.length}`); };
  if (b.active !== undefined) add('active', !!b.active);
  if (b.role !== undefined) { if (!ROLES.includes(b.role)) throw bad('Invalid role'); add('role', b.role); }
  if (b.regionCode !== undefined) add('region_code', String(b.regionCode));
  if (b.mobile !== undefined) add('mobile', mobile10(b.mobile));
  if (b.email !== undefined) add('email', str(b.email, { min: 3, max: 200, name: 'Email' }).toLowerCase());
  if (b.name !== undefined) add('name', str(b.name, { min: 1, max: 120, name: 'Name' }));
  if (!sets.length) throw bad('Nothing to change');
  if (id === req.user.id && (b.active === false || (b.role && b.role !== 'admin'))) throw bad('You cannot disable or demote your own account');
  const row = await tx(async (c) => {
    let rows;
    try { ({ rows } = await c.query(`UPDATE users SET ${sets.join(', ')} WHERE id=$1 RETURNING *`, params)); }
    catch (e) { if (e.code === '23505') throw conflict('This email or mobile number is already used', 'duplicate'); throw e; }
    if (!rows[0]) throw notFound('User not found');
    // Any change to who the user is or what they may do ends their current sessions.
    if (b.active === false || b.role !== undefined || b.regionCode !== undefined || b.mobile !== undefined) {
      await c.query('UPDATE sessions SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL', [id]);
    }
    return rows[0];
  });
  res.json(publicUser(row));
}));

/** "Sign out everywhere" – e.g. a lost phone. */
r.post('/users/:id/revoke-sessions', requireRole('admin'), ah(async (req, res) => {
  const { rowCount } = await query('UPDATE sessions SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL', [Number(req.params.id)]);
  res.json({ revoked: rowCount });
}));

export default r;
