import jwt from 'jsonwebtoken';
import { config } from './config.js';
import { query } from './db.js';
import { HttpError, forbidden } from './util.js';

/**
 * Access token = JWT (HS256, signed with JWT_SECRET) carrying the user id and a server-side session id (sid).
 * Every request checks that the session still exists and is not revoked or expired, so sign-out and
 * disabling a user take effect immediately even though the token itself is still validly signed.
 */
export const SESSION_DAYS = Number(process.env.SESSION_DAYS || 7);
export const signToken = (u, sid) =>
  jwt.sign({ sub: String(u.id), sid, role: u.role, region: u.region_code }, config.jwtSecret,
    { algorithm: 'HS256', expiresIn: `${SESSION_DAYS}d`, issuer: 'pollution-board' });

/** Verifies the bearer token and its session, and loads the (still active) user on req.user */
export async function requireAuth(req, _res, next) {
  try {
    const h = req.headers.authorization || '';
    const token = h.startsWith('Bearer ') ? h.slice(7) : null;
    if (!token) throw new HttpError(401, 'Sign in required', 'unauthenticated');
    let payload;
    try { payload = jwt.verify(token, config.jwtSecret, { algorithms: ['HS256'], issuer: 'pollution-board' }); }
    catch { throw new HttpError(401, 'Session expired, sign in again', 'unauthenticated'); }
    if (!payload.sid) throw new HttpError(401, 'Please sign in again', 'unauthenticated');
    const { rows } = await query(
      `SELECT u.id, u.emp_code, u.name, u.email, u.mobile, u.region_code, u.role, u.active,
              s.id AS sid, s.last_seen_at
       FROM sessions s JOIN users u ON u.id = s.user_id
       WHERE s.id = $1 AND u.id = $2 AND s.revoked_at IS NULL AND s.expires_at > now()`, [payload.sid, Number(payload.sub)]);
    const u = rows[0];
    if (!u) throw new HttpError(401, 'Signed out – please sign in again', 'unauthenticated');
    if (!u.active) throw new HttpError(401, 'Account disabled', 'unauthenticated');
    if (Date.now() - new Date(u.last_seen_at).getTime() > 5 * 60 * 1000) {
      query('UPDATE sessions SET last_seen_at = now() WHERE id = $1', [u.sid]).catch(() => {});
    }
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
