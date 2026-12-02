import { Router } from 'express';
import bcrypt from 'bcryptjs';
import rateLimit from 'express-rate-limit';
import { query } from '../db.js';
import { ah, str, HttpError } from '../util.js';
import { signToken, publicUser, requireAuth } from '../auth.js';

const r = Router();
const DUMMY_HASH = bcrypt.hashSync('timing-equaliser', 10);
const limiter = rateLimit({ windowMs: 15 * 60 * 1000, limit: 30, standardHeaders: 'draft-7', legacyHeaders: false });

/** Public: list of regions for the login screen */
r.get('/regions', ah(async (_req, res) => {
  const { rows } = await query('SELECT code, name, lat, lng FROM regions WHERE active ORDER BY name');
  res.json(rows);
}));

/** Login requires region + email + mobile + password to all match. */
r.post('/auth/login', limiter, ah(async (req, res) => {
  const regionCode = str(req.body.regionCode, { min: 1, max: 20, name: 'Region' });
  const email = str(req.body.email, { min: 3, max: 200, name: 'Email' }).toLowerCase();
  const mobile = str(req.body.mobile, { min: 10, max: 15, name: 'Mobile' }).replace(/\D/g, '').slice(-10);
  const password = String(req.body.password || '');
  const fail = new HttpError(401, 'Region, email, mobile and password do not match an account', 'bad_credentials');

  const { rows } = await query('SELECT * FROM users WHERE lower(email)=$1', [email]);
  const u = rows[0];
  if (!u) { await bcrypt.compare(password, DUMMY_HASH); throw fail; }
  if (!u.active) throw new HttpError(403, 'Account disabled. Contact your administrator.', 'disabled');
  if (u.locked_until && new Date(u.locked_until) > new Date())
    throw new HttpError(423, 'Too many failed attempts. Try again in 15 minutes.', 'locked');

  const ok = (await bcrypt.compare(password, u.password_hash)) && u.region_code === regionCode
    && u.mobile.replace(/\D/g, '').slice(-10) === mobile;
  if (!ok) {
    const n = u.failed_logins + 1;
    if (n >= 5) await query(`UPDATE users SET failed_logins=0, locked_until=now()+interval '15 minutes' WHERE id=$1`, [u.id]);
    else await query('UPDATE users SET failed_logins=$2 WHERE id=$1', [u.id, n]);
    throw fail;
  }
  await query('UPDATE users SET failed_logins=0, locked_until=NULL WHERE id=$1', [u.id]);
  res.json({ token: signToken(u), user: publicUser(u) });
}));

r.get('/me', requireAuth, (req, res) => res.json(publicUser(req.user)));

export default r;
