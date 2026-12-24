import { Router } from 'express';
import rateLimit from 'express-rate-limit';
import { query, tx } from '../db.js';
import { ah, str, HttpError } from '../util.js';
import { signToken, publicUser, requireAuth, SESSION_DAYS } from '../auth.js';
import { newCode, hashCode, sameHash, deliver, otpSettings, staticOtpHash } from '../otp.js';

const r = Router();
const limiter = rateLimit({ windowMs: 15 * 60 * 1000, limit: 40, standardHeaders: 'draft-7', legacyHeaders: false });
const MAX_TRIES = 5;

/** Public: list of regions for the login screen */
r.get('/regions', ah(async (_req, res) => {
  const { rows } = await query('SELECT code, name, address, lat, lng FROM regions WHERE active ORDER BY name');
  res.json(rows);
}));

/** Public: which OTP channels are available (the login screen shows "send by email instead" only if email works). */
r.get('/auth/otp/channels', (_req, res) => {
  const s = otpSettings();
  res.json({ sms: s.sms, email: s.email, testMode: s.test, fixedCode: !!s.fixed, ttlMin: s.ttlMin });
});

/** Step 1: region + registered mobile number → a 6-digit code by SMS (or email). */
r.post('/auth/otp/request', limiter, ah(async (req, res) => {
  const regionCode = str(req.body.regionCode, { min: 1, max: 20, name: 'Region' });
  const mobile = str(req.body.mobile, { min: 10, max: 15, name: 'Mobile number' }).replace(/\D/g, '').slice(-10);
  if (mobile.length !== 10) throw new HttpError(400, 'Enter the 10-digit mobile number', 'bad_mobile');
  const { rows } = await query(
    `SELECT * FROM users WHERE region_code=$1 AND right(regexp_replace(mobile,'\\D','','g'),10)=$2 AND active`, [regionCode, mobile]);
  const u = rows[0];
  if (!u) throw new HttpError(404, 'No active account with this mobile number in this regional area', 'no_account');

  const recent = (await query(
    `SELECT count(*)::int AS hour, max(created_at) AS last FROM otp_codes WHERE user_id=$1 AND created_at > now() - interval '1 hour'`, [u.id])).rows[0];
  if (recent.last && Date.now() - new Date(recent.last).getTime() < 30000) {
    const wait = Math.ceil((30000 - (Date.now() - new Date(recent.last).getTime())) / 1000);
    throw new HttpError(429, `Please wait ${wait} seconds before asking for another code`, 'otp_wait');
  }
  if (recent.hour >= 6) throw new HttpError(429, 'Too many codes requested. Try again in an hour.', 'otp_limit');

  const s = otpSettings();
  // Staff given a personal code use it (until SMS or email is connected); no message is sent.
  if (u.static_otp_hash && !s.sms && !s.email && !s.test) {
    const row = (await query(
      `INSERT INTO otp_codes (user_id, code_hash, channel, sent_to, expires_at, ip)
       VALUES ($1, 'personal', 'personal', 'your personal code', now() + ($2 || ' minutes')::interval, $3) RETURNING id`, [u.id, String(s.ttlMin), req.ip])).rows[0];
    return res.json({ requestId: row.id, channel: 'personal', sentTo: 'your personal sign-in code', codeLength: 6, expiresInSec: s.ttlMin * 60 });
  }
  const code = s.fixed ?? newCode();
  const row = (await query(
    `INSERT INTO otp_codes (user_id, code_hash, channel, sent_to, expires_at, ip)
     VALUES ($1, 'pending', 'pending', '', now() + ($2 || ' minutes')::interval, $3) RETURNING id`, [u.id, String(s.ttlMin), req.ip])).rows[0];
  let d;
  try {
    d = await deliver(u, code, { preferEmail: req.body.channel === 'email' });
  } catch (e) {
    await query(`UPDATE otp_codes SET used_at = now(), channel = 'failed' WHERE id = $1`, [row.id]);
    throw new HttpError(e.status || 502, e.message, 'otp_delivery');
  }
  await query('UPDATE otp_codes SET code_hash=$2, channel=$3, sent_to=$4 WHERE id=$1', [row.id, hashCode(row.id, code), d.channel, d.sentTo]);
  res.json({ requestId: row.id, channel: d.channel, sentTo: d.sentTo, codeLength: code.length, expiresInSec: s.ttlMin * 60,
    ...(d.testCode ? { testCode: d.testCode } : {}),
    ...(d.channel === 'fixed' ? { notice: `SMS is not set up yet – use the temporary common code ${code}` } : {}) });
}));

/** Step 2: the code → session + access token. */
r.post('/auth/otp/verify', limiter, ah(async (req, res) => {
  const requestId = str(req.body.requestId, { min: 10, max: 60, name: 'Request' });
  const code = String(req.body.code || '').replace(/\D/g, '');
  if (code.length < 4 || code.length > 6) throw new HttpError(400, 'Enter the code', 'bad_code');
  const client = req.body.client === 'portal' ? 'portal' : 'app';
  const out = await tx(async (c) => {
    const o = (await c.query('SELECT * FROM otp_codes WHERE id=$1 FOR UPDATE', [requestId])).rows[0];
    if (!o || o.channel === 'pending' || o.channel === 'failed') throw new HttpError(400, 'Ask for a new code', 'otp_invalid');
    if (o.used_at) throw new HttpError(400, 'This code was already used. Ask for a new one.', 'otp_used');
    if (new Date(o.expires_at) < new Date()) throw new HttpError(400, 'The code has expired. Ask for a new one.', 'otp_expired');
    if (o.attempts >= MAX_TRIES) throw new HttpError(429, 'Too many wrong codes. Ask for a new one.', 'otp_locked');
    const owner = o.channel === 'personal' ? (await c.query('SELECT emp_code, static_otp_hash FROM users WHERE id=$1', [o.user_id])).rows[0] : null;
    const good = owner
      ? !!owner.static_otp_hash && sameHash(staticOtpHash(owner.emp_code, code), owner.static_otp_hash)
      : sameHash(hashCode(o.id, code), o.code_hash);
    if (!good) {
      await c.query('UPDATE otp_codes SET attempts = attempts + 1 WHERE id=$1', [o.id]);
      const left = MAX_TRIES - o.attempts - 1;
      return { fail: left > 0 ? `Wrong code – ${left} ${left === 1 ? 'try' : 'tries'} left` : 'Too many wrong codes. Ask for a new one.' };
    }
    await c.query('UPDATE otp_codes SET used_at = now() WHERE id=$1', [o.id]);
    const u = (await c.query('SELECT * FROM users WHERE id=$1 AND active', [o.user_id])).rows[0];
    if (!u) throw new HttpError(403, 'Account disabled. Contact your administrator.', 'disabled');
    const sess = (await c.query(
      `INSERT INTO sessions (user_id, expires_at, client, user_agent, ip) VALUES ($1, now() + ($2 || ' days')::interval, $3, $4, $5) RETURNING id, expires_at`,
      [u.id, String(SESSION_DAYS), client, String(req.headers['user-agent'] || '').slice(0, 200), req.ip])).rows[0];
    return { token: signToken(u, sess.id), user: publicUser(u), expiresAt: sess.expires_at.toISOString() };
  });
  if (out.fail) throw new HttpError(401, out.fail, 'otp_wrong');
  res.json(out);
}));

r.post('/auth/logout', requireAuth, ah(async (req, res) => {
  await query('UPDATE sessions SET revoked_at = now() WHERE id = $1', [req.user.sid]);
  res.json({ ok: true });
}));

r.get('/me', requireAuth, (req, res) => res.json(publicUser(req.user)));

export default r;
