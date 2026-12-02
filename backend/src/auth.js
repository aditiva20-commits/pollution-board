import jwt from 'jsonwebtoken';
import { config } from './config.js';
import { query } from './db.js';
import { HttpError, forbidden } from './util.js';

export const signToken = (u) =>
  jwt.sign({ sub: String(u.id), role: u.role, region: u.region_code }, config.jwtSecret, { expiresIn: config.jwtTtl });

/** Verifies the bearer token and loads the (still active) user on req.user */
export async function requireAuth(req, _res, next) {
  try {
    const h = req.headers.authorization || '';
    const token = h.startsWith('Bearer ') ? h.slice(7) : null;
    if (!token) throw new HttpError(401, 'Sign in required', 'unauthenticated');
    let payload;
    try { payload = jwt.verify(token, config.jwtSecret); }
    catch { throw new HttpError(401, 'Session expired, sign in again', 'unauthenticated'); }
    const { rows } = await query(
      'SELECT id, emp_code, name, email, mobile, region_code, role, active FROM users WHERE id=$1', [Number(payload.sub)]);
    const u = rows[0];
    if (!u || !u.active) throw new HttpError(401, 'Account disabled', 'unauthenticated');
    req.user = u;
    next();
  } catch (e) { next(e); }
}

export const requireRole = (...roles) => (req, _res, next) =>
  roles.includes(req.user.role) ? next() : next(forbidden(`Requires role: ${roles.join(' or ')}`));

export const publicUser = (u) => u && ({
  id: u.id, empCode: u.emp_code, name: u.name, email: u.email, mobile: u.mobile,
  regionCode: u.region_code, role: u.role,
});

/** Users only see data from their own region; admins see everything. */
export function assertRegion(user, regionCode) {
  if (user.role !== 'admin' && user.region_code !== regionCode) throw forbidden('This record belongs to another region');
}
