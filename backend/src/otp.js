// One-time password delivery.
//   1. SMS through MSG91 (needs MSG91_AUTH_KEY + MSG91_OTP_TEMPLATE_ID, a DLT-approved template)
//   2. Email through Brevo's HTTPS API (needs BREVO_API_KEY + OTP_EMAIL_FROM) – works on hosts that block SMTP
//   3. Test mode (OTP_TEST_MODE=true): no message is sent; the code is returned to the app and shown on screen.
//   4. Temporary fixed code: while NO SMS or email service is configured, every account uses the same code
//      (OTP_FIXED_CODE, default 1111). It switches off automatically once MSG91 or Brevo is configured.
//      Set OTP_FIXED_CODE=off to disable it earlier. Anyone who knows a registered mobile number can sign in
//      while it is active, so it is only a stop-gap.
import crypto from 'node:crypto';
import { config } from './config.js';

const env = (k) => (process.env[k] || '').trim();
export const otpSettings = () => {
  const sms = !!(env('MSG91_AUTH_KEY') && env('MSG91_OTP_TEMPLATE_ID'));
  const email = !!(env('BREVO_API_KEY') && env('OTP_EMAIL_FROM'));
  const test = env('OTP_TEST_MODE') === 'true';
  const fc = env('OTP_FIXED_CODE') || '1111';
  const fixed = !sms && !email && !test && fc.toLowerCase() !== 'off' && /^\d{4,6}$/.test(fc) ? fc : null;
  return { sms, email, test, fixed, ttlMin: Number(process.env.OTP_TTL_MIN || 5) };
};

export const newCode = () => String(crypto.randomInt(0, 1_000_000)).padStart(6, '0');
export const hashCode = (id, code) => crypto.createHmac('sha256', config.jwtSecret).update(`${id}:${code}`).digest('hex');
/** Personal (static) sign-in code of a staff member, stored only as this keyed hash. */
export const staticOtpHash = (empCode, code) => crypto.createHmac('sha256', config.jwtSecret).update(`static:${empCode}:${code}`).digest('hex');
export const sameHash = (a, b) => a.length === b.length && crypto.timingSafeEqual(Buffer.from(a), Buffer.from(b));
export const maskMobile = (m) => `+91 ••••••${String(m).slice(-4)}`;
export const maskEmail = (e) => { const [u, d] = String(e).split('@'); return `${u.slice(0, 2)}${'•'.repeat(Math.max(1, u.length - 2))}@${d}`; };

async function post(url, headers, body) {
  const res = await fetch(url, { method: 'POST', headers: { 'Content-Type': 'application/json', ...headers }, body: JSON.stringify(body), signal: AbortSignal.timeout(15000) });
  const text = await res.text();
  if (!res.ok) throw new Error(`${new URL(url).host} ${res.status}: ${text.slice(0, 200)}`);
  return text;
}

async function sendSms(mobile, code, ttlMin) {
  const url = new URL(env('MSG91_OTP_URL') || 'https://control.msg91.com/api/v5/otp');
  url.searchParams.set('template_id', env('MSG91_OTP_TEMPLATE_ID'));
  url.searchParams.set('mobile', `91${String(mobile).replace(/\D/g, '').slice(-10)}`);
  url.searchParams.set('otp', code);
  url.searchParams.set('otp_expiry', String(ttlMin));
  const text = await post(url.toString(), { authkey: env('MSG91_AUTH_KEY') }, {});
  if (/"type"\s*:\s*"error"/i.test(text)) throw new Error(`MSG91: ${text.slice(0, 200)}`);
}

async function sendEmail(user, code, ttlMin) {
  await post('https://api.brevo.com/v3/smtp/email', { 'api-key': env('BREVO_API_KEY'), accept: 'application/json' }, {
    sender: { email: env('OTP_EMAIL_FROM'), name: env('OTP_EMAIL_NAME') || 'Pollution Board' },
    to: [{ email: user.email, name: user.name }],
    subject: `${code} is your Pollution Board sign-in code`,
    textContent: `Your Pollution Board sign-in code is ${code}. It expires in ${ttlMin} minutes. Do not share it with anyone.`,
    htmlContent: `<p>Your Pollution Board sign-in code is</p><p style="font-size:28px;font-weight:700;letter-spacing:4px">${code}</p><p>It expires in ${ttlMin} minutes. Do not share it with anyone. If you did not try to sign in, tell your administrator.</p>`,
  });
}

/** Sends the code: SMS first, email if SMS is not set up or fails. Returns { channel, sentTo, testCode? }. */
export async function deliver(user, code, { preferEmail = false } = {}) {
  const s = otpSettings();
  const errors = [];
  if (s.sms && !preferEmail) {
    try { await sendSms(user.mobile, code, s.ttlMin); return { channel: 'sms', sentTo: maskMobile(user.mobile) }; }
    catch (e) { errors.push(e.message); console.error('OTP SMS failed:', e.message); }
  }
  if (s.email) {
    try { await sendEmail(user, code, s.ttlMin); return { channel: 'email', sentTo: maskEmail(user.email) }; }
    catch (e) { errors.push(e.message); console.error('OTP email failed:', e.message); }
  }
  if (s.test) return { channel: 'test', sentTo: 'this screen (test mode)', testCode: code };
  if (s.fixed) return { channel: 'fixed', sentTo: 'the temporary common code' };
  const err = new Error(errors.length ? 'Could not send the code right now. Try again in a minute.' : 'Sign-in codes are not set up on the server yet. Contact your administrator.');
  err.status = 503;
  throw err;
}
