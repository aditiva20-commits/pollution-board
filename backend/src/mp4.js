// Minimal MP4 / MOV reader: finds the video track's codec, resolution, frame rate, bitrate and duration
// from the file's 'moov' metadata, without decoding any video. Used to confirm field videos meet the
// recording standard (1080p, 30 fps, H.264, ~3 Mbit/s).
import fs from 'node:fs/promises';

const CONTAINERS = new Set(['moov', 'trak', 'mdia', 'minf', 'stbl', 'edts']);
const CODECS = { avc1: 'H.264', avc3: 'H.264', hvc1: 'HEVC (H.265)', hev1: 'HEVC (H.265)', mp4v: 'MPEG-4', vp09: 'VP9', av01: 'AV1' };

async function findTopBox(fh, size, type) {
  let pos = 0;
  const h = Buffer.alloc(16);
  while (pos + 8 <= size) {
    await fh.read(h, 0, 16, pos);
    let len = h.readUInt32BE(0);
    const t = h.toString('latin1', 4, 8);
    let hdr = 8;
    if (len === 1) { len = Number(h.readBigUInt64BE(8)); hdr = 16; } else if (len === 0) len = size - pos;
    if (len < hdr) return null;
    if (t === type) {
      const buf = Buffer.alloc(len - hdr);
      await fh.read(buf, 0, buf.length, pos + hdr);
      return buf;
    }
    pos += len;
  }
  return null;
}

function* boxes(buf, start = 0, end = buf.length) {
  let p = start;
  while (p + 8 <= end) {
    let len = buf.readUInt32BE(p);
    const type = buf.toString('latin1', p + 4, p + 8);
    let hdr = 8;
    if (len === 1) { len = Number(buf.readBigUInt64BE(p + 8)); hdr = 16; } else if (len === 0) len = end - p;
    if (len < hdr || p + len > end) return;
    yield { type, s: p + hdr, e: p + len };
    p += len;
  }
}

function track(buf, s, e) {
  const t = {};
  const walk = (a, b) => {
    for (const x of boxes(buf, a, b)) {
      if (CONTAINERS.has(x.type)) walk(x.s, x.e);
      else if (x.type === 'tkhd') { t.width = buf.readUInt32BE(x.e - 8) / 65536; t.height = buf.readUInt32BE(x.e - 4) / 65536; }
      else if (x.type === 'mdhd') {
        const v = buf[x.s];
        if (v === 1) { t.timescale = buf.readUInt32BE(x.s + 20); t.duration = Number(buf.readBigUInt64BE(x.s + 24)); }
        else { t.timescale = buf.readUInt32BE(x.s + 12); t.duration = buf.readUInt32BE(x.s + 16); }
      } else if (x.type === 'hdlr') t.handler ??= buf.toString('latin1', x.s + 8, x.s + 12); // QuickTime adds a 2nd (data) handler
      else if (x.type === 'stsd' && buf.readUInt32BE(x.s + 4) > 0) t.fourcc = buf.toString('latin1', x.s + 12, x.s + 16);
      else if (x.type === 'stts') {
        let n = 0; const count = buf.readUInt32BE(x.s + 4);
        for (let i = 0; i < count; i++) n += buf.readUInt32BE(x.s + 8 + i * 8);
        t.frames = n;
      } else if (x.type === 'stsz') {
        const fixed = buf.readUInt32BE(x.s + 4), count = buf.readUInt32BE(x.s + 8);
        let bytes = 0;
        if (fixed) bytes = fixed * count; else for (let i = 0; i < count; i++) bytes += buf.readUInt32BE(x.s + 12 + i * 4);
        t.bytes = bytes;
      }
    }
  };
  walk(s, e);
  return t;
}

/** Returns { codec, fourcc, width, height, fps, videoKbps, durationSec } or null if not an MP4/MOV. */
export async function probeVideo(path) {
  const fh = await fs.open(path, 'r');
  try {
    const { size } = await fh.stat();
    const moov = await findTopBox(fh, size, 'moov');
    if (!moov) return null;
    for (const b of boxes(moov)) {
      if (b.type !== 'trak') continue;
      const t = track(moov, b.s, b.e);
      if (t.handler !== 'vide') continue;
      const sec = t.timescale ? t.duration / t.timescale : 0;
      return {
        codec: CODECS[t.fourcc] || t.fourcc || 'unknown', fourcc: t.fourcc,
        width: Math.round(t.width || 0), height: Math.round(t.height || 0),
        fps: sec && t.frames ? Math.round((t.frames / sec) * 100) / 100 : null,
        videoKbps: sec && t.bytes ? Math.round((t.bytes * 8) / sec / 1000) : null,
        durationSec: Math.round(sec * 10) / 10,
      };
    }
    return null;
  } finally {
    await fh.close();
  }
}

/** Human-readable problems compared with the recording standard; empty when it meets it. */
export function videoIssues(p) {
  if (!p) return ['video format could not be read (not MP4/MOV)'];
  const out = [];
  if (p.fourcc !== 'avc1' && p.fourcc !== 'avc3') out.push(`codec is ${p.codec}, expected H.264`);
  if (Math.min(p.width, p.height) < 1080) out.push(`resolution ${p.width}×${p.height}, expected 1080p`);
  if (p.fps && (p.fps < 24 || p.fps > 31)) out.push(`${p.fps} fps, expected 30`);
  return out;
}
