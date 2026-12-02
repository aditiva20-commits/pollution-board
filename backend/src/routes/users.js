import { Router } from 'express';
import bcrypt from 'bcryptjs';
import { query } from '../db.js';
import { ah, bad, notFound, conflict, str } from '../util.js';
import { requireRole, publicUser } from '../auth.js';

const r = Router();
const ROLES = ['officer', 'supervisor', 'lab', 'admin'];

r.get('/users', requireRole('admin'), ah(async (_req, res) => {
  const { rows } = await query('SELECT * FROM users ORDER BY region_code, name');
  res.json(rows.map((u) => ({ ...publicUser(u), active: u.active })));
}));

r.post('/users', requireRole('admin'), ah(async (req, res) => {
  const b = req.body || {};
  const role = String(b.role || '');
  if (!ROLES.includes(role)) throw bad('Invalid role');
  const password = String(b.password || '');
  if (password.length < 8) throw bad('Password must be at least 8 characters');
  try {
    const { rows } = await query(`INSERT INTO users (emp_code, name, email, mobile, password_hash, region_code, role)
      VALUES ($1,$2,$3,$4,$5,$6,$7) RETURNING *`, [
      str(b.empCode, { min: 1, max: 40, name: 'Employee code' }), str(b.name, { min: 1, max: 120, name: 'Name' }),
      str(b.email, { min: 3, max: 200, name: 'Email' }).toLowerCase(), str(b.mobile, { min: 10, max: 15, name: 'Mobile' }),
      await bcrypt.hash(password, 10), str(b.regionCode, { min: 1, max: 20, name: 'Region' }), role]);
    res.status(201).json(publicUser(rows[0]));
  } catch (e) {
    if (e.code === '23505') throw conflict('Email or employee code already exists', 'duplicate');
    if (e.code === '23503') throw bad('Unknown region');
    throw e;
  }
}));

r.patch('/users/:id', requireRole('admin'), ah(async (req, res) => {
  const b = req.body || {};
  const sets = [], params = [Number(req.params.id)];
  const add = (col, v) => { params.push(v); sets.push(`${col}=$${params.length}`); };
  if (b.active !== undefined) add('active', !!b.active);
  if (b.role !== undefined) { if (!ROLES.includes(b.role)) throw bad('Invalid role'); add('role', b.role); }
  if (b.regionCode !== undefined) add('region_code', String(b.regionCode));
  if (b.mobile !== undefined) add('mobile', str(b.mobile, { min: 10, max: 15, name: 'Mobile' }));
  if (b.password !== undefined) { if (String(b.password).length < 8) throw bad('Password must be at least 8 characters'); add('password_hash', await bcrypt.hash(String(b.password), 10)); }
  if (!sets.length) throw bad('Nothing to change');
  const { rows } = await query(`UPDATE users SET ${sets.join(', ')} WHERE id=$1 RETURNING *`, params);
  if (!rows[0]) throw notFound('User not found');
  res.json(publicUser(rows[0]));
}));

export default r;
