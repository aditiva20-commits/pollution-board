// Protected QR content for seal labels.
// The QR holds "UPPCB1:" + an AES-256-GCM encrypted, authenticated token. A normal camera app only sees
// unreadable text; the Pollution Board app sends it to the server, which decrypts it and checks it against
// the label that was really printed (a forged, copied-from-another-sample or cancelled label is refused).
import crypto from 'node:crypto';
import { config } from './config.js';

const PREFIX = 'UPPCB1:';
const key = () => crypto.createHash('sha256').update(`${config.jwtSecret}:label-qr`).digest();

export function makeLabelToken({ printId, code, copy }) {
  const iv = crypto.randomBytes(12);
  const c = crypto.createCipheriv('aes-256-gcm', key(), iv);
  const body = Buffer.concat([c.update(JSON.stringify({ p: String(printId), c: code, k: copy }), 'utf8'), c.final()]);
  return PREFIX + Buffer.concat([iv, body, c.getAuthTag()]).toString('base64url');
}

/** Returns {printId, code, copy} or null when the token is not one of ours / was altered. */
export function readLabelToken(token) {
  const t = String(token || '').trim();
  if (!t.startsWith(PREFIX)) return null;
  try {
    const raw = Buffer.from(t.slice(PREFIX.length), 'base64url');
    if (raw.length < 12 + 16 + 2) return null;
    const d = crypto.createDecipheriv('aes-256-gcm', key(), raw.subarray(0, 12));
    d.setAuthTag(raw.subarray(raw.length - 16));
    const j = JSON.parse(Buffer.concat([d.update(raw.subarray(12, raw.length - 16)), d.final()]).toString('utf8'));
    return { printId: j.p, code: j.c, copy: j.k };
  } catch {
    return null;
  }
}
