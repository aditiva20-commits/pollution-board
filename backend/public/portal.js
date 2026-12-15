// API address: same server by default; set window.PB_API_BASE in config.js when the portal is hosted elsewhere.
const API = (window.PB_API_BASE || '').replace(/\/$/, '') + '/api';
// Pollution Board web portal – dashboard, samples register, approvals, users.
// Talks to the same /api as the mobile app. No build step, no external libraries.
const $ = (s, r = document) => r.querySelector(s);
const esc = (v) => String(v ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const ROLE = { officer: 'Field officer', supervisor: 'Supervisor', lab: 'Lab receiving', admin: 'Administrator' };
const STATUS = {
  sealed: { label: 'Sealed', color: 'var(--good)', icon: '✔' },
  in_progress: { label: 'In progress', color: 'var(--warning)', icon: '…' },
  open: { label: 'Not started', color: 'var(--neutral)', icon: '○' },
};
const S = { token: null, user: null, opts: null, period: '30', from: '', to: '', region: '', samplesQ: {}, page: 0 };
try { S.token = sessionStorage.getItem('pb.token'); } catch { /* storage unavailable */ }

// ---------------- helpers ----------------
const fmtDate = (iso, time = true) => {
  if (!iso) return '—';
  const d = new Date(iso);
  return d.toLocaleString('en-IN', time ? { day: '2-digit', month: 'short', year: 'numeric', hour: '2-digit', minute: '2-digit' } : { day: '2-digit', month: 'short', year: 'numeric' });
};
const ymd = (d) => `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, '0')}-${String(d.getDate()).padStart(2, '0')}`;
const n = (v) => Number(v || 0).toLocaleString('en-IN');
const pct = (a, b) => (b ? Math.round((a / b) * 100) : 0);
function toast(msg) { const t = $('#toast'); t.textContent = msg; t.hidden = false; clearTimeout(toast.t); toast.t = setTimeout(() => (t.hidden = true), 3500); }

class ApiError extends Error { constructor(status, msg, code) { super(msg); this.status = status; this.code = code; } }
async function api(path, { method = 'GET', body } = {}) {
  let res;
  try {
    res = await fetch(API + path, { method, headers: { 'Content-Type': 'application/json', ...(S.token ? { Authorization: `Bearer ${S.token}` } : {}) }, body: body ? JSON.stringify(body) : undefined });
  } catch { throw new ApiError(0, 'Cannot reach the server. Check your connection; a sleeping free server can take a minute to wake.'); }
  const data = res.headers.get('content-type')?.includes('json') ? await res.json() : null;
  if (res.status === 401 && S.token) { logout(); throw new ApiError(401, 'Session expired – sign in again'); }
  if (!res.ok) throw new ApiError(res.status, data?.error || `Server error (${res.status})`, data?.code);
  return data;
}
async function blobUrl(mediaId) {
  const res = await fetch(`${API}/media/${mediaId}/file`, { headers: { Authorization: `Bearer ${S.token}` } });
  if (!res.ok) throw new Error('File not available');
  return URL.createObjectURL(await res.blob());
}
function range() {
  const to = new Date();
  if (S.period === 'all') return {};
  if (S.period === 'custom') return { from: S.from || undefined, to: S.to || undefined };
  const from = new Date();
  if (S.period === 'year') from.setMonth(0, 1); else from.setDate(from.getDate() - Number(S.period) + 1);
  return { from: ymd(from), to: ymd(to) };
}
const qs = (o) => Object.entries(o).filter(([, v]) => v !== undefined && v !== '' && v !== null).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');
const periodLabel = () => ({ 7: 'Last 7 days', 30: 'Last 30 days', 90: 'Last 90 days', year: 'This year', all: 'All time', custom: 'Custom range' }[S.period]);

function modal(html, onSubmit) {
  const m = $('#modal');
  m.innerHTML = `<form class="box" novalidate>${html}<p class="err" id="merr"></p><div class="row"><button type="button" class="btn" data-close>Cancel</button><button class="btn pri" type="submit">${onSubmit ? 'Save' : 'Close'}</button></div></form>`;
  m.hidden = false;
  const close = () => { m.hidden = true; m.innerHTML = ''; };
  m.querySelector('[data-close]').onclick = close;
  m.onclick = (e) => { if (e.target === m) close(); };
  m.querySelector('form').onsubmit = async (e) => {
    e.preventDefault();
    if (!onSubmit) return close();
    const btn = m.querySelector('button[type=submit]'); btn.disabled = true;
    try { const fd = Object.fromEntries(new FormData(e.target)); if ((await onSubmit(fd)) !== false) close(); }
    catch (err) { $('#merr').textContent = err.message; }
    finally { btn.disabled = false; }
  };
  m.querySelector('input,select,textarea')?.focus();
}

// ---------------- Code 128-B ----------------
const C128 = '212222 222122 222221 121223 121322 131222 122213 122312 132212 221213 221312 231212 112232 122132 122231 113222 123122 123221 223211 221132 221231 213212 223112 312131 311222 321122 321221 312212 322112 322211 212123 212321 232121 111323 131123 131321 112313 132113 132311 211313 231113 231311 112133 112331 132131 113123 113321 133121 313121 211331 231131 213113 213311 213131 311123 311321 331121 312113 312311 332111 314111 221411 431111 111224 111422 121124 121421 141122 141221 112214 112412 122114 122411 142112 142211 241211 221114 413111 241112 134111 111242 121142 121241 114212 124112 124211 411212 421112 421211 212141 214121 412121 111143 111341 131141 114113 114311 411113 411311 113141 114131 311141 411131 211412 211214 211232 2331112'.split(' ');
function barcodeSvg(text) {
  const v = [104, ...[...text].map((c) => c.charCodeAt(0) - 32)];
  let sum = 104; for (let i = 1; i < v.length; i++) sum += v[i] * i;
  v.push(sum % 103, 106);
  const w = v.flatMap((x) => [...C128[x]].map(Number));
  let x = 10, r = '';
  w.forEach((b, i) => { if (i % 2 === 0) r += `<rect x="${x}" width="${b}" height="60"/>`; x += b; });
  return `<svg viewBox="0 0 ${x + 10} 60" preserveAspectRatio="none" role="img" aria-label="Barcode ${esc(text)}"><g fill="#000">${r}</g></svg>`;
}

// ---------------- auth ----------------
function logout() {
  if (S.token) fetch(API + '/auth/logout', { method: 'POST', headers: { Authorization: `Bearer ${S.token}` } }).catch(() => {});
  S.token = null; S.user = null; try { sessionStorage.removeItem('pb.token'); } catch { /* ignore */ } location.hash = ''; render(); }

async function loginView() {
  let regions = [], ch = {};
  try { regions = await api('/regions'); ch = await api('/auth/otp/channels'); } catch (e) { toast(e.message); }
  let lastRegion = '';
  try { lastRegion = localStorage.getItem('pb.region') || ''; } catch { /* ignore */ }
  $('#root').innerHTML = `<div class="login"><div class="card">
    <div class="logo"><img src="logo.png" alt=""><div><h1>Pollution Board</h1><div class="muted">Sample custody portal</div></div></div>
    <form id="lf" novalidate>
      <label class="f">Regional area<select name="regionCode" required>${regions.map((r) => `<option value="${esc(r.code)}" ${r.code === lastRegion ? 'selected' : ''}>${esc(r.name)}</option>`).join('')}</select></label>
      <label class="f">Registered mobile number<input name="mobile" inputmode="numeric" maxlength="10" autocomplete="tel" placeholder="10 digits" required></label>
      <button class="btn pri" id="send">Send sign-in code</button>
      ${ch.sms && ch.email ? '<button type="button" class="btn" id="sendmail">Send the code to my email instead</button>' : ''}
    </form>
    <form id="vf" novalidate hidden>
      <p id="sentto" class="muted" style="margin:0"></p>
      <p id="testcode" class="note" hidden></p>
      <label class="f">Sign-in code<input name="code" inputmode="numeric" maxlength="6" autocomplete="one-time-code" required style="font-size:24px;letter-spacing:8px;text-align:center"></label>
      <button class="btn pri">Sign in</button>
      <div style="display:flex;justify-content:space-between"><button type="button" class="btn" id="back">Change number</button><button type="button" class="btn" id="resend" disabled>Resend</button></div>
    </form>
    <p class="err" id="lerr"></p></div></div>`;
  let reqId = null, timer = null, codeLen = 6;
  const send = async (byEmail) => {
    const f = Object.fromEntries(new FormData($('#lf')));
    $('#lerr').textContent = '';
    if (!/^\d{10}$/.test(f.mobile)) { $('#lerr').textContent = 'Enter your 10-digit registered mobile number'; return; }
    try {
      const r = await api('/auth/otp/request', { method: 'POST', body: { ...f, ...(byEmail ? { channel: 'email' } : {}) } });
      reqId = r.requestId;
      try { localStorage.setItem('pb.region', f.regionCode); } catch { /* ignore */ }
      $('#lf').hidden = true; $('#vf').hidden = false;
      $('#sentto').textContent = r.channel === 'test' ? 'Test mode – SMS and email are not set up on the server yet.' : r.channel === 'fixed' ? 'Enter the sign-in code.' : `Code sent to ${r.sentTo}${r.channel === 'email' ? ' (email)' : ''}.`;
      $('#testcode').hidden = !r.testCode && !r.notice;
      if (r.testCode) $('#testcode').textContent = `Your code is ${r.testCode}. Test mode lets anyone who knows your mobile number sign in – set up SMS or email before real use.`;
      else if (r.notice) $('#testcode').textContent = `${r.notice}. Temporary: anyone who knows a registered mobile number can sign in until SMS is set up.`;
      codeLen = r.codeLength || 6;
      $('#vf [name=code]').value = ''; $('#vf [name=code]').focus();
      let left = 30; $('#resend').disabled = true; clearInterval(timer);
      timer = setInterval(() => { left--; $('#resend').textContent = left > 0 ? `Resend in ${left} s` : 'Resend'; if (left <= 0) { $('#resend').disabled = false; clearInterval(timer); } }, 1000);
    } catch (err) { $('#lerr').textContent = err.message; }
  };
  $('#lf').onsubmit = (e) => { e.preventDefault(); send(false); };
  if ($('#sendmail')) $('#sendmail').onclick = () => send(true);
  $('#back').onclick = () => { $('#vf').hidden = true; $('#lf').hidden = false; $('#lerr').textContent = ''; };
  $('#resend').onclick = () => send(false);
  $('#vf').onsubmit = async (e) => {
    e.preventDefault();
    const b = e.target.querySelector('button.pri'); b.disabled = true; $('#lerr').textContent = '';
    try {
      const r = await api('/auth/otp/verify', { method: 'POST', body: { requestId: reqId, code: new FormData(e.target).get('code'), client: 'portal' } });
      clearInterval(timer);
      S.token = r.token; S.user = r.user;
      try { sessionStorage.setItem('pb.token', r.token); } catch { /* ignore */ }
      render();
    } catch (err) { $('#lerr').textContent = err.message; } finally { b.disabled = false; }
  };
  $('#vf [name=code]').oninput = (e) => { if (e.target.value.replace(/\D/g, '').length === codeLen) $('#vf').requestSubmit(); };
}

// ---------------- shell ----------------
async function render() {
  if (!S.token) return loginView();
  if (!S.user) {
    try { S.user = await api('/me'); S.opts = await api('/reports/options'); } catch (e) { if (!S.token) return; $('#root').innerHTML = `<p class="boot">${esc(e.message)} <button class="btn" id="rt">Retry</button></p>`; $('#rt').onclick = render; return; }
  }
  if (!S.opts) S.opts = await api('/reports/options');
  const h = location.hash.slice(1) || 'dashboard';
  const page = h.split(/[/?]/)[0], arg = h.startsWith('sample/') ? h.slice(7) : '';
  const u = S.user, sup = u.role === 'supervisor' || u.role === 'admin';
  let pending = 0;
  if (sup) { try { pending = (await api('/reprints?status=pending')).length; } catch { /* ignore */ } }
  const nav = [['dashboard', 'Dashboard'], ['samples', 'Samples'], ...(sup ? [['approvals', 'Reprint approvals', pending]] : []), ...(u.role === 'admin' ? [['users', 'Users']] : [])];
  $('#root').innerHTML = `<div class="shell">
    <aside class="rail"><div class="brand"><img src="logo.png" alt="">Pollution Board</div>
      <nav class="nav">${nav.map(([k, l, b]) => `<a href="#${k}" class="${page === k || (page === 'sample' && k === 'samples') ? 'on' : ''}">${l}${b ? `<span class="badge">${b}</span>` : ''}</a>`).join('')}</nav>
      <div class="who"><span><b>${esc(u.name)}</b><br>${esc(ROLE[u.role])} · ${esc(u.regionCode)}<br></span><button id="lo">Sign out</button></div></aside>
    <main id="main"><p class="muted">Loading…</p></main></div>`;
  $('#lo').onclick = logout;
  const views = { dashboard, samples, sample: () => sampleView(decodeURIComponent(arg || '')), approvals, users };
  try { await (views[page] || dashboard)(); }
  catch (e) { $('#main').innerHTML = `<div class="card empty">${esc(e.message)}<br><br><button class="btn" id="rt">Retry</button></div>`; $('#rt').onclick = render; }
}
window.addEventListener('hashchange', render);

function periodControls() {
  const admin = S.user.role === 'admin';
  return `<label class="f">Period<select id="per">${[['7', 'Last 7 days'], ['30', 'Last 30 days'], ['90', 'Last 90 days'], ['year', 'This year'], ['all', 'All time'], ['custom', 'Custom…']].map(([v, l]) => `<option value="${v}" ${S.period === v ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
    ${S.period === 'custom' ? `<label class="f">From<input type="date" id="pfrom" value="${esc(S.from)}"></label><label class="f">To<input type="date" id="pto" value="${esc(S.to)}"></label>` : ''}
    ${admin ? `<label class="f">Region<select id="reg"><option value="">All regions</option>${S.opts.regions.map((r) => `<option value="${esc(r.code)}" ${S.region === r.code ? 'selected' : ''}>${esc(r.name)}</option>`).join('')}</select></label>` : ''}`;
}
function bindPeriod(reload) {
  $('#per').onchange = (e) => { S.period = e.target.value; reload(); };
  if ($('#pfrom')) { $('#pfrom').onchange = (e) => { S.from = e.target.value; reload(); }; $('#pto').onchange = (e) => { S.to = e.target.value; reload(); }; }
  if ($('#reg')) $('#reg').onchange = (e) => { S.region = e.target.value; reload(); };
}
const scopeQ = () => ({ ...range(), region: S.region });

// ---------------- dashboard ----------------
async function dashboard() {
  const d = await api('/reports/summary?' + qs(scopeQ()));
  const t = d.totals, rp = d.reprints;
  const regionName = S.user.role === 'admin' ? (S.region ? S.opts.regions.find((r) => r.code === S.region)?.name : 'All regions') : S.opts.regions.find((r) => r.code === S.user.regionCode)?.name;
  const link = (q) => '#samples?' + qs({ ...q });
  const tiles = [
    ['Tests performed', t.tests, `${n(t.collections)} collections · ${n(t.officers)} officers`, null, link({})],
    ['Sealed', t.sealed, `${pct(t.sealed, t.tests)}% of tests${t.avg_minutes_to_seal != null ? ` · avg ${t.avg_minutes_to_seal} min to seal` : ''}`, STATUS.sealed, link({ status: 'sealed' })],
    ['In progress', t.in_progress, 'Being collected now', STATUS.in_progress, link({ status: 'in_progress' })],
    ['Not started', t.open, 'Waiting for an officer', STATUS.open, link({ status: 'open' })],
    ['Awaiting lab', t.awaiting_lab, 'Sealed, not yet received', null, link({ status: 'awaiting_lab' })],
    ['Received at lab', t.received_intact + t.received_damaged, t.received_damaged ? `${n(t.received_damaged)} with damaged seal` : 'All seals intact', null, link({ status: 'received' })],
    ['Reprint requests', rp.pending, `pending · ${n(rp.printed)} done · ${n(rp.rejected)} rejected`, null, S.user.role === 'supervisor' || S.user.role === 'admin' ? '#approvals' : link({})],
    ['Flagged', t.flagged, 'Needs review (GPS, video, labels)', null, link({ flagged: 'true' })],
  ];
  $('#main').innerHTML = `
    <div class="head"><div><h1>${t.tests ? `${n(t.sealed)} of ${n(t.tests)} tests sealed` : 'No tests in this period'}</h1>
      <p class="muted">${esc(periodLabel())} · ${esc(regionName || '')} · updated ${fmtDate(d.generatedAt)}</p></div>
      <button class="btn" id="refresh">Refresh</button></div>
    <div class="filters">${periodControls()}</div>
    <div class="tiles">${tiles.map(([k, v, s, st, href]) => `<a class="tile" href="${href}"><div class="k">${st ? `<span class="dot" style="background:${st.color}"></span>` : ''}${esc(k)}</div><div class="v">${n(v)}</div><div class="s">${esc(s)}</div></a>`).join('')}</div>
    <div class="grid2">
      <section class="card"><h2>Tests per day</h2><p class="sub">By date the test was created, coloured by its current status</p>
        <div class="legend">${Object.values(STATUS).map((s) => `<span><span class="dot" style="background:${s.color}"></span>${s.icon} ${s.label}</span>`).join('')}</div>
        <div class="fig" id="daily"></div></section>
      <section class="card"><h2>Tests by type</h2><p class="sub">Sealed of total</p><div class="hbars" id="bytype"></div></section>
    </div>
    <div class="grid2">
      <section class="card"><h2>Officers</h2><p class="sub">Tests taken in this period</p><div class="tablewrap" style="border:0"><table class="stack"><thead><tr><th>Officer</th><th class="num">Tests</th><th class="num">Sealed</th><th class="num">In progress</th><th>Last activity</th></tr></thead><tbody>
        ${d.byOfficer.length ? d.byOfficer.map((o) => `<tr><td data-l="Officer">${esc(o.name)} <span class="muted small">${esc(o.empCode)}</span></td><td class="num" data-l="Tests">${n(o.started)}</td><td class="num" data-l="Sealed">${n(o.sealed)}</td><td class="num" data-l="In progress">${n(o.inProgress)}</td><td class="nowrap" data-l="Last activity">${fmtDate(o.lastActivity)}</td></tr>`).join('') : '<tr><td colspan="5" class="empty">No officer activity in this period.</td></tr>'}
      </tbody></table></div></section>
      <section class="card"><h2>Recent activity</h2><p class="sub">Latest custody events</p>
        ${d.recent.length ? `<ul class="activity">${d.recent.slice(0, 8).map((e) => `<li><time>${fmtDate(e.at).split(', ').slice(-1)[0]}<br>${new Date(e.at).toLocaleDateString('en-IN', { day: '2-digit', month: 'short' })}</time><span><a href="#sample/${encodeURIComponent(e.sampleCode)}">${esc(e.sampleCode)}</a> · ${esc(e.message)}${e.actor ? ` <span class="muted">— ${esc(e.actor)}</span>` : ''}</span></li>`).join('')}</ul>` : '<p class="empty">Nothing yet.</p>'}
      </section>
    </div>`;
  bindPeriod(render);
  $('#refresh').onclick = render;
  drawDaily($('#daily'), d.byDay);
  const max = Math.max(1, ...d.byTest.map((x) => x.total));
  $('#bytype').innerHTML = d.byTest.length ? d.byTest.map((x) => `<a class="hbar" href="${link({ test: x.code })}" style="color:inherit;text-decoration:none" data-tip="${esc(x.name)}|${x.sealed}|${x.total - x.sealed}">
      <span>${esc(x.name)}</span><span class="track" style="width:${(x.total / max) * 100}%">${x.sealed ? `<span class="seg" style="flex:${x.sealed};background:var(--good)"></span>` : ''}${x.total - x.sealed ? `<span class="seg" style="flex:${x.total - x.sealed};background:var(--neutral)"></span>` : ''}</span>
      <span class="n">${n(x.sealed)}/${n(x.total)}</span></a>`).join('') : '<p class="empty">No tests yet.</p>';
  $('#bytype').querySelectorAll('[data-tip]').forEach((el) => {
    const [name, sealed, other] = el.dataset.tip.split('|');
    hover(el, () => `<b>${esc(name)}</b><div class="r"><span>✔ Sealed</span><b>${sealed}</b></div><div class="r"><span>Not sealed yet</span><b>${other}</b></div>`);
  });
}

function hover(el, html) {
  const tip = $('#tip');
  el.addEventListener('mousemove', (e) => { tip.innerHTML = html(e); tip.hidden = false; const x = Math.min(e.clientX + 14, innerWidth - tip.offsetWidth - 8); tip.style.left = x + 'px'; tip.style.top = (e.clientY + 14) + 'px'; });
  el.addEventListener('mouseleave', () => (tip.hidden = true));
}

/** Stacked daily columns (sealed / in progress / not started), one y-axis, hover tooltip per day. */
function drawDaily(box, rows) {
  const r = range();
  const map = new Map(rows.map((x) => [x.day, x]));
  let start = r.from ? new Date(r.from + 'T00:00') : rows.length ? new Date(rows[0].day + 'T00:00') : new Date();
  const end = r.to ? new Date(r.to + 'T00:00') : new Date();
  let days = [];
  for (let d = new Date(start); d <= end && days.length < 400; d.setDate(d.getDate() + 1)) {
    const k = ymd(d); const v = map.get(k) || { sealed: 0, in_progress: 0, open: 0 };
    days.push({ label: k, sealed: v.sealed, in_progress: v.in_progress, open: v.open });
  }
  if (days.length > 92) { // weekly buckets for long ranges
    const w = [];
    for (let i = 0; i < days.length; i += 7) {
      const ch = days.slice(i, i + 7);
      w.push({ label: ch[0].label, week: true, sealed: ch.reduce((a, b) => a + b.sealed, 0), in_progress: ch.reduce((a, b) => a + b.in_progress, 0), open: ch.reduce((a, b) => a + b.open, 0) });
    }
    days = w;
  }
  if (!days.some((d) => d.sealed + d.in_progress + d.open)) { box.innerHTML = '<p class="empty">No tests in this period.</p>'; return; }
  const keys = ['sealed', 'in_progress', 'open'];
  const draw = () => {
    const W = box.clientWidth, H = box.clientHeight, L = 34, B = 26, T = 8;
    if (W < 80 || H < 80) return; // not laid out yet; ResizeObserver redraws
    const max = Math.max(1, ...days.map((d) => d.sealed + d.in_progress + d.open));
    const step = Math.max(1, Math.ceil(max / 4)); const top = step * Math.ceil(max / step);
    const y = (v) => T + (H - T - B) * (1 - v / top);
    const slot = (W - L) / days.length, bw = Math.max(2, Math.min(28, slot - Math.max(2, slot * 0.25)));
    let g = '';
    for (let v = 0; v <= top; v += step) g += `<line x1="${L}" x2="${W}" y1="${y(v)}" y2="${y(v)}" stroke="${v ? 'var(--line)' : 'var(--axis)'}"/><text x="${L - 6}" y="${y(v) + 4}" text-anchor="end" font-size="11" fill="var(--ink-2)">${v}</text>`;
    const every = Math.ceil(days.length / Math.max(2, Math.floor((W - L) / 70)));
    days.forEach((d, i) => {
      const x = L + i * slot + (slot - bw) / 2;
      let acc = 0;
      const segs = keys.filter((k) => d[k]);
      segs.forEach((k, j) => {
        const y0 = y(acc), y1 = y(acc + d[k]); acc += d[k];
        const h = Math.max(1, y0 - y1 - (j < segs.length - 1 ? 2 : 0));
        const last = j === segs.length - 1, rr = last ? Math.min(4, bw / 2, h) : 0;
        g += last && rr ? `<path d="M${x},${y0} V${y0 - h + rr} Q${x},${y0 - h} ${x + rr},${y0 - h} H${x + bw - rr} Q${x + bw},${y0 - h} ${x + bw},${y0 - h + rr} V${y0} Z" fill="${STATUS[k].color}"/>`
          : `<rect x="${x}" y="${y0 - h}" width="${bw}" height="${h}" fill="${STATUS[k].color}"/>`;
      });
      if (i % every === 0 && W > 260) g += `<text x="${x + bw / 2}" y="${H - 8}" text-anchor="middle" font-size="11" fill="var(--ink-2)">${new Date(d.label + 'T00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short' })}</text>`;
      g += `<rect x="${L + i * slot}" y="${T}" width="${slot}" height="${H - T - B}" fill="transparent" data-i="${i}"/>`;
    });
    box.innerHTML = `<svg role="img" aria-label="Tests per day">${g}</svg>`;
    box.querySelectorAll('[data-i]').forEach((el) => hover(el, () => {
      const d = days[+el.dataset.i];
      const when = new Date(d.label + 'T00:00').toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' });
      return `<b>${d.week ? 'Week of ' : ''}${when}</b>${keys.map((k) => `<div class="r"><span><span class="dot" style="background:${STATUS[k].color}"></span> ${STATUS[k].label}</span><b>${d[k]}</b></div>`).join('')}`;
    }));
  };
  draw();
  new ResizeObserver(() => draw()).observe(box);
}

// ---------------- samples register ----------------
function readSamplesQ() {
  const q = Object.fromEntries(new URLSearchParams(location.hash.split('?')[1] || ''));
  S.samplesQ = q; S.page = 0;
}
async function samples() {
  if (location.hash.includes('?')) { readSamplesQ(); history.replaceState(null, '', '#samples'); }
  const q = S.samplesQ;
  const testTypes = await api('/test-types');
  const params = { ...scopeQ(), ...q, limit: 50, offset: S.page * 50 };
  const data = await api('/reports/samples?' + qs(params));
  const statusOpts = [['', 'Any status'], ['open', 'Not started'], ['in_progress', 'In progress'], ['sealed', 'Sealed'], ['awaiting_lab', 'Sealed · awaiting lab'], ['received', 'Received at lab']];
  $('#main').innerHTML = `
    <div class="head"><div><h1>Samples</h1><p class="muted">${n(data.total)} test${data.total === 1 ? '' : 's'} · ${esc(periodLabel())}</p></div>
      <button class="btn" id="csv">Export CSV</button></div>
    <div class="filters">
      <label class="f grow">Search<input id="fq" value="${esc(q.q || '')}" placeholder="Sample code, site, village, district, owner"></label>
      <label class="f">Status<select id="fs">${statusOpts.map(([v, l]) => `<option value="${v}" ${q.status === v ? 'selected' : ''}>${l}</option>`).join('')}</select></label>
      <label class="f">Test<select id="ft"><option value="">All tests</option>${testTypes.map((t) => `<option value="${esc(t.code)}" ${q.test === t.code ? 'selected' : ''}>${esc(t.name)}</option>`).join('')}</select></label>
      <label class="f">Officer<select id="fo"><option value="">All officers</option>${S.opts.officers.map((o) => `<option value="${o.id}" ${String(q.officer) === String(o.id) ? 'selected' : ''}>${esc(o.name)}</option>`).join('')}</select></label>
      ${periodControls()}
      <label class="f">Flags<select id="ff"><option value="">All</option><option value="true" ${q.flagged === 'true' ? 'selected' : ''}>Flagged only</option></select></label>
    </div>
    <div class="tablewrap"><table class="stack"><thead><tr><th>Sample</th><th>Test</th><th>Site</th><th>Officer</th><th>Status</th><th>Created</th><th>Sealed</th><th>Lab</th><th class="num">Photos</th><th>Flags</th></tr></thead><tbody>
      ${data.rows.length ? data.rows.map((s) => { const st = STATUS[s.status]; return `<tr tabindex="0" data-code="${esc(s.sampleCode)}">
        <td data-l="Sample"><span class="code">${esc(s.sampleCode)}</span></td><td data-l="Test">${esc(s.testName)}</td>
        <td data-l="Site">${esc(s.site)}<div class="muted small">${esc(s.village)}, ${esc(s.district)}</div></td>
        <td data-l="Officer">${esc(s.officer || '—')}</td>
        <td data-l="Status"><span class="chip"><span class="dot" style="background:${st.color}"></span>${st.icon} ${st.label}</span></td>
        <td data-l="Created" class="nowrap">${fmtDate(s.createdAt, false)}</td><td data-l="Sealed" class="nowrap">${fmtDate(s.sealedAt)}</td>
        <td data-l="Lab">${s.labCondition ? (s.labCondition === 'intact' ? '✔ Intact' : '<span class="flag">✖ Damaged</span>') : s.status === 'sealed' ? '<span class="muted">Awaiting</span>' : '—'}</td>
        <td data-l="Photos" class="num">${s.photos}</td><td data-l="Flags">${s.flagged ? '<span class="flag">⚠ Review</span>' : ''}</td></tr>`; }).join('') : '<tr><td colspan="10" class="empty">No samples match these filters.</td></tr>'}
    </tbody></table></div>
    <div class="pager"><span class="muted">${data.total ? `${S.page * 50 + 1}–${Math.min(data.total, S.page * 50 + 50)} of ${n(data.total)}` : ''}</span>
      <button class="btn" id="prev" ${S.page ? '' : 'disabled'}>Previous</button><button class="btn" id="next" ${(S.page + 1) * 50 < data.total ? '' : 'disabled'}>Next</button></div>`;
  const set = (k) => (e) => { S.samplesQ = { ...S.samplesQ, [k]: e.target.value }; S.page = 0; samples(); };
  let deb; $('#fq').oninput = (e) => { clearTimeout(deb); deb = setTimeout(() => set('q')(e), 400); };
  $('#fs').onchange = set('status'); $('#ft').onchange = set('test'); $('#fo').onchange = set('officer'); $('#ff').onchange = set('flagged');
  bindPeriod(() => { S.page = 0; samples(); });
  $('#prev').onclick = () => { S.page--; samples(); }; $('#next').onclick = () => { S.page++; samples(); };
  document.querySelectorAll('tr[data-code]').forEach((tr) => {
    const go = () => (location.hash = '#sample/' + encodeURIComponent(tr.dataset.code));
    tr.onclick = go; tr.onkeydown = (e) => { if (e.key === 'Enter') go(); };
  });
  $('#csv').onclick = async () => {
    const all = await api('/reports/samples?' + qs({ ...scopeQ(), ...S.samplesQ, limit: 5000 }));
    const cols = [['Sample code', 'sampleCode'], ['Transaction', 'txnNo'], ['Test', 'testName'], ['Site', 'site'], ['Village', 'village'], ['District', 'district'], ['Purpose', 'purpose'], ['Region', 'region'], ['Officer', 'officer'], ['Employee code', 'empCode'], ['Status', 'status'], ['Created', 'createdAt'], ['Started', 'startedAt'], ['Sealed', 'sealedAt'], ['Latitude', (r) => r.gps?.lat], ['Longitude', (r) => r.gps?.lng], ['Photos', 'photos'], ['Video segments', 'videoSegments'], ['Reprints', 'reprints'], ['Lab seal', 'labCondition'], ['Received', 'receivedAt'], ['Flagged', 'flagged']];
    const cell = (v) => { const s = v == null ? '' : String(v); return /[",\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s; };
    const csv = [cols.map((c) => c[0]).join(','), ...all.rows.map((r) => cols.map(([, k]) => cell(typeof k === 'function' ? k(r) : r[k])).join(','))].join('\r\n');
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob(['﻿' + csv], { type: 'text/csv' }));
    a.download = `pollution-board-samples-${ymd(new Date())}.csv`; a.click();
    toast(`Exported ${all.rows.length} samples`);
  };
}

// ---------------- sample detail ----------------
async function sampleView(code) {
  const s = await api('/samples/' + encodeURIComponent(code));
  const st = STATUS[s.status];
  const photoMode = s.evidenceMode === 'photo';
  const STAGE = { site: 'Site and sampling point', collection: 'Sample being collected', container: 'Filled container, closed', sealed: 'Packet sealed – seal number',
    label_h: 'Label H on the seal', label_v: 'Label V on the seal', witness: 'Witness with sealed sample', lab_packet: 'Lab: packet as received',
    lab_seal: 'Lab: seal and seal number', lab_labels: 'Lab: labels H and V', reprint_applied: 'Reprinted label applied' };
  const photos = s.media.filter((m) => m.kind === 'photo' && !m.reprintId);
  const extraPhotos = s.media.filter((m) => m.kind === 'lab_photo' || (m.kind === 'photo' && m.reprintId));
  const photoFig = (p) => `<figure><img alt="${esc(STAGE[p.meta?.stage] || 'Sample photo')}" data-m="${p.id}">${p.meta?.stage ? `<figcaption>${esc(STAGE[p.meta.stage] || p.meta.stage)}${p.meta.distanceM != null ? ` · ${p.meta.distanceM} m` : ''}</figcaption>` : ''}</figure>`;
  const videos = s.media.filter((m) => m.kind === 'video');
  const labVideos = s.media.filter((m) => m.kind === 'lab_video');
  const reprintVideos = s.media.filter((m) => m.kind === 'reprint_video');
  const sigs = s.media.filter((m) => m.kind === 'signature');
  const sides = [['At collection', 'collection', videos], ['At the lab', 'lab', labVideos], ['Reprint', 'reprint', reprintVideos]]
    .filter(([, , l]) => l.length).map(([title, tag, list]) => ({ title, tag, list, part: 0, el: null }));
  const lab = S.user.role === 'lab' || S.user.role === 'admin';
  $('#main').innerHTML = `
    <div class="head"><div><a href="#samples">← Samples</a><h1 style="margin-top:6px">${esc(s.sampleCode)}</h1>
      <p class="muted">${esc(s.testName)} · ${esc(s.txnNo)} · ${esc(s.site.name)}, ${esc(s.site.village)}, ${esc(s.site.district)}</p></div>
      <div style="display:flex;gap:8px;flex-wrap:wrap"><span class="chip">${photoMode ? '📷 Photo evidence' : '🎥 Video evidence'}</span>
      <span class="chip" style="font-size:15px"><span class="dot" style="background:${st.color}"></span>${st.icon} ${st.label}</span></div></div>
    ${s.flags.map((f) => `<p class="note">⚠ ${esc(f)}</p>`).join('')}
    ${s.labReceipt ? `<p class="note ${s.labReceipt.condition === 'intact' ? 'ok' : 'bad'}">Received at lab by ${esc(s.labReceipt.by)} · ${fmtDate(s.labReceipt.at)} · seal ${esc(s.labReceipt.condition)}${s.labReceipt.sealNoChecked ? ` · seal no. ${esc(s.labReceipt.sealNoChecked)} ${s.labReceipt.sealNoMatch ? 'matches' : '<b>DOES NOT MATCH</b>'}` : ''}${s.labReceipt.remark ? ' – ' + esc(s.labReceipt.remark) : ''}</p>` : ''}
    <div class="detail">
      <section class="card">
        ${s.status === 'sealed' ? `<p><span class="stamp">SEALED</span> <span class="muted">${fmtDate(s.sealedAt)}</span></p>` : ''}
        <div class="barcode" style="font-size:20px">${esc(s.sampleCode)}<div class="muted small" style="font-weight:400">Labels carry a protected QR – readable only in the Pollution Board app</div></div>
        <dl class="kv" style="margin-top:14px">
          <dt>Collected by</dt><dd>${s.officer ? `${esc(s.officer.name)} (${esc(s.officer.empCode)})` : '—'}</dd>
          <dt>Purpose</dt><dd>${esc(s.site.purpose)}</dd>
          <dt>Establishment</dt><dd>${esc(s.site.name)}${s.site.category ? ` · ${esc(s.site.category)}` : ''}${s.site.placeSource ? ` <span class="muted small">(${s.site.placeSource !== 'manual' ? 'picked from nearby places' : 'typed by officer'})</span>` : ''}</dd>
          <dt>Site location</dt><dd>${s.site.gps ? `${s.site.gps.lat.toFixed(6)}, ${s.site.gps.lng.toFixed(6)}${s.site.gps.accuracy != null ? ` ±${Math.round(s.site.gps.accuracy)} m` : ''} · <a href="https://www.google.com/maps?q=${s.site.gps.lat},${s.site.gps.lng}" target="_blank" rel="noopener">map</a>` : '—'}</dd>
          <dt>Owner / contact</dt><dd>${esc([s.site.owner, s.site.ownerMobile].filter(Boolean).join(' · ') || '—')}</dd>
          ${s.point ? `<dt>Collection point</dt><dd>${esc(`#${s.point.seq} ${s.point.name}`)}${s.point.description ? ` – ${esc(s.point.description)}` : ''} · <a href="https://www.google.com/maps?q=${s.point.gps.lat},${s.point.gps.lng}" target="_blank" rel="noopener">map</a></dd>` : ''}
          <dt>Sample point</dt><dd>${s.gps ? `${s.gps.lat.toFixed(6)}, ${s.gps.lng.toFixed(6)} ±${Math.round(s.gps.accuracy)} m · <a href="https://www.google.com/maps?q=${s.gps.lat},${s.gps.lng}" target="_blank" rel="noopener">map</a>` : '—'}</dd>
          ${photoMode ? `<dt>Seal number</dt><dd>${esc(s.sealNo || (s.sealNoHidden ? 'hidden until the lab enters it' : '—'))}</dd>
          <dt>Witness</dt><dd>${s.witness ? esc([s.witness.name, s.witness.designation, s.witness.mobile].filter(Boolean).join(' · ')) : '—'}</dd>`
    : `<dt>Video location</dt><dd>${s.videoDistanceM != null ? `${Math.round(s.videoDistanceM)} m from sample point` : '—'}</dd>`}
          <dt>Started</dt><dd>${fmtDate(s.startedAt)}</dd>
          <dt>Seal hash</dt><dd class="hash">${esc(s.sealHash || '—')}</dd>
        </dl>
        <h3 style="margin:16px 0 6px">${esc(s.testName)} details</h3>
        <dl class="kv">${(s.testFields || []).map((f) => `<dt>${esc(f.label)}</dt><dd>${esc(s.fields?.[f.key] ?? '—')}</dd>`).join('')}${s.remarks ? `<dt>Remarks</dt><dd>${esc(s.remarks)}</dd>` : ''}</dl>
      </section>
      <section class="card">
        <h2>Integrity check</h2><p class="sub">Re-computes every file fingerprint, the seal and the custody chain on the server</p>
        <div id="integ"></div>
        <div style="display:flex;gap:8px;flex-wrap:wrap"><button class="btn pri" id="verify">Run integrity check</button>${s.status !== 'open' && s.status !== 'in_progress' ? '<button class="btn" id="proforma">⬇ Download proforma (PDF)</button>' : ''}
</div>${lab && s.status === 'sealed' && !s.labReceipt ? `<p class="note" style="margin-top:10px">${photoMode ? 'To receive this sample, open it in the app and tap <b>Receive at lab – photos &amp; seal number</b>.' : 'To receive this sample, open it in the app and tap <b>Receive at lab – record video</b>. The receipt is saved with the lab video.'}</p>` : ''}
      </section>
    </div>
    ${photoMode ? '' : `<section class="card" style="margin-top:16px"><h2>Videos</h2>
      <p class="sub">${labVideos.length ? 'Collection and lab videos play together – compare the seal and both labels' : 'Sealing video with its custody timeline'}</p>
      ${sides.length ? `<div class="vgrid">${sides.map((sd, k) => `<div><h3>${sd.title}</h3>
        ${sd.list.length > 1 ? `<select data-part="${k}">${sd.list.map((v, i) => `<option value="${i}">Part ${i + 1} · ${Math.round((v.durationMs || 0) / 1000)} s</option>`).join('')}</select>` : ''}
        <div class="vbox" id="vbox${k}"><button class="btn" data-load="${k}">Load video</button></div>
        <p class="hash" id="vspec${k}"></p>
        <ol class="log timeline">${s.events.filter((e) => e.videoOffsetMs != null && (e.video || 'collection') === sd.tag).sort((x, y) => x.videoOffsetMs - y.videoOffsetMs).map((e) => `<li><button data-k="${k}" data-t="${e.videoOffsetMs}">${new Date(e.videoOffsetMs).toISOString().slice(14, 19)}</button> ${esc(e.message)}</li>`).join('') || '<li class="muted">No events.</li>'}</ol></div>`).join('')}</div>
      ${sides.length > 1 ? '<div class="vsync"><button class="btn pri" id="vplay">▶ Play both</button><input type="range" id="vseek" min="0" max="1000" value="0" aria-label="Position in both videos"><span id="vtime" class="muted">0:00</span></div>' : ''}` : '<p class="muted">No video uploaded.</p>'}</section>`}
    ${sigs.length ? `<section class="card" style="margin-top:16px"><h2>Signatures</h2><div class="photos">${sigs.map((g) => `<figure><img alt="Signature of the ${esc(g.meta?.signer || '')}" data-m="${g.id}" style="background:#fff;object-fit:contain"><figcaption>${g.meta?.signer === 'witness' ? 'Witness' : 'Sample collector'}</figcaption></figure>`).join('')}</div></section>` : ''}
    <section class="card" style="margin-top:16px"><h2>${photoMode ? 'Guided evidence photos' : 'Photos'} (${photos.length})</h2><div class="photos" id="photos">${photos.map(photoFig).join('') || '<p class="muted">None.</p>'}</div></section>
    ${extraPhotos.length ? `<section class="card" style="margin-top:16px"><h2>Lab & reprint photos (${extraPhotos.length})</h2><div class="photos">${extraPhotos.map(photoFig).join('')}</div></section>` : ''}
    <div class="grid2" style="margin-top:16px">
      <section class="card"><h2>Labels & reprints</h2>
        <ol class="log">${s.prints.map((p) => `<li>${p.reprintNo ? `<b>Reprint #${p.reprintNo}</b> – ` : ''}Label ${esc(p.copy)} · ${fmtDate(p.printedAt)} · ${esc(p.printedBy)}${p.status === 'failed' ? ' · <span class="flag">not printed (reported failure)</span>' : ''}</li>`).join('') || '<li class="muted">None.</li>'}</ol>
        ${s.reprints.map((r) => `<p class="small"><b>Reprint #${r.seqNo}</b> (${esc(r.copies.join(' + '))}) · ${esc(r.status)} · “${esc(r.reason)}” — ${esc(r.requestedBy.name)}${r.decidedBy ? ` · decided by ${esc(r.decidedBy)}` : ''}</p>`).join('')}</section>
      <section class="card"><h2>Custody log</h2><ol class="log">${s.events.map((e) => `<li><span class="muted">${fmtDate(e.at)}</span> · ${esc(e.message)}${e.actor ? ` — ${esc(e.actor)}` : ''}</li>`).join('')}</ol></section>
    </div>`;
  // photos
  document.querySelectorAll('img[data-m]').forEach(async (img) => {
    try { img.src = await blobUrl(img.dataset.m); img.onclick = () => modal(`<div class="lightbox"><img src="${img.src}" alt="Sample photo"></div>`); }
    catch { img.alt = 'Not available'; }
  });
  // videos – loaded on demand (they can be large); with two videos the controls drive both together
  const load = async (k) => {
    const sd = sides[k]; const v = sd.list[sd.part];
    $(`#vbox${k}`).innerHTML = '<p class="muted">Loading video…</p>';
    try {
      const url = await blobUrl(v.id);
      $(`#vbox${k}`).innerHTML = `<video controls playsinline preload="auto" src="${url}"></video>`;
      sd.el = $(`#vbox${k} video`);
      const p = v.meta?.video;
      $(`#vspec${k}`).textContent = `${p ? `${p.codec} ${p.width}×${p.height} ${p.fps ?? '?'} fps ${p.videoKbps ?? '?'} kbit/s · ` : ''}SHA-256 ${v.sha256}`;
      sd.el.ontimeupdate = syncUi;
    } catch (e) { $(`#vbox${k}`).innerHTML = `<p class="err">${esc(e.message)}</p>`; }
  };
  const ready = () => sides.map((x) => x.el).filter(Boolean);
  const longest = () => Math.max(0, ...ready().map((el) => el.duration || 0));
  function syncUi() {
    if (!$('#vseek')) return;
    const t = Math.max(0, ...ready().map((el) => el.currentTime));
    const L = longest();
    $('#vseek').value = L ? Math.round((t / L) * 1000) : 0;
    $('#vtime').textContent = `${new Date(t * 1000).toISOString().slice(14, 19)} / ${new Date(L * 1000).toISOString().slice(14, 19)}`;
    $('#vplay').textContent = ready().some((el) => !el.paused) ? '❚❚ Pause both' : '▶ Play both';
  }
  document.querySelectorAll('[data-load]').forEach((b) => (b.onclick = () => load(+b.dataset.load)));
  document.querySelectorAll('[data-part]').forEach((sel) => (sel.onchange = () => { sides[+sel.dataset.part].part = +sel.value; load(+sel.dataset.part); }));
  if ($('#vplay')) {
    $('#vplay').onclick = async () => {
      for (let k = 0; k < Math.min(2, sides.length); k++) if (!sides[k].el) await load(k);
      const els = ready();
      if (els.some((el) => !el.paused)) els.forEach((el) => el.pause()); else els.forEach((el) => el.play());
      syncUi();
    };
    $('#vseek').oninput = (e) => { const t = (e.target.value / 1000) * longest(); ready().forEach((el) => { el.currentTime = Math.min(t, el.duration || t); }); syncUi(); };
  }
  document.querySelectorAll('[data-t]').forEach((b) => (b.onclick = async () => {
    const sd = sides[+b.dataset.k];
    if (!sd.el) await load(+b.dataset.k);
    const off = Number(sd.list[sd.part].meta?.offsetMs || 0);
    sd.el.currentTime = Math.max(0, (Number(b.dataset.t) - off) / 1000); sd.el.play();
  }));
  if ($('#proforma')) $('#proforma').onclick = async () => {
    const b = $('#proforma'); b.disabled = true; b.textContent = 'Preparing…';
    try {
      const res = await fetch(`${API}/subs/${s.id}/proforma.pdf`, { headers: { Authorization: `Bearer ${S.token}` } });
      if (!res.ok) throw new Error(`Download failed (${res.status})`);
      const url = URL.createObjectURL(await res.blob());
      const a = document.createElement('a'); a.href = url; a.download = `Proforma-${s.sampleCode}.pdf`; document.body.appendChild(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 30000);
    } catch (e) { alert(e.message); } finally { b.disabled = false; b.textContent = '⬇ Download proforma (PDF)'; }
  };
  $('#verify').onclick = async () => {
    $('#integ').innerHTML = '<p class="muted">Checking…</p>';
    try {
      const r = await api(`/samples/${encodeURIComponent(code)}/verify`, { method: 'POST' });
      $('#integ').innerHTML = `<ul class="log" style="list-style:none;padding:0">${r.items.map((i) => `<li>${i.ok ? '✔' : '✖'} ${esc(i.label)}${i.note ? ` <span class="flag">${esc(i.note)}</span>` : ''}</li>`).join('')}</ul><p class="note ${r.ok ? 'ok' : 'bad'}">${r.ok ? 'Everything matches the field seal.' : 'EVIDENCE DOES NOT MATCH THE SEAL'}</p>`;
    } catch (e) { $('#integ').innerHTML = `<p class="err">${esc(e.message)}</p>`; }
  };
}

// ---------------- approvals ----------------
async function approvals() {
  const all = await api('/reprints');
  const pending = all.filter((r) => r.status === 'pending'), done = all.filter((r) => r.status !== 'pending').slice(0, 40);
  $('#main').innerHTML = `<div class="head"><div><h1>${pending.length ? `${pending.length} reprint request${pending.length > 1 ? 's' : ''} waiting` : 'No reprint requests waiting'}</h1>
    <p class="muted">An approved request lets the officer print the label once more, on camera.</p></div></div>
    <div class="tablewrap" style="margin-bottom:18px"><table class="stack"><thead><tr><th>Sample</th><th>Labels</th><th>Reason</th><th>Requested by</th><th>Issued so far</th><th></th></tr></thead><tbody>
    ${pending.map((r) => `<tr><td data-l="Sample"><a class="code" href="#sample/${encodeURIComponent(r.sampleCode)}">${esc(r.sampleCode)}</a><div class="muted small">${esc(r.testName)} · ${esc(r.site)}</div></td>
      <td data-l="Labels">${esc(r.copies.join(' + '))}</td><td data-l="Reason">“${esc(r.reason)}”</td><td data-l="Requested by">${esc(r.requestedBy.name)}<div class="muted small">${fmtDate(r.requestedAt)}</div></td>
      <td data-l="Issued so far" class="num">${r.labelsIssued}</td>
      <td class="nowrap"><button class="btn pri" data-ok="${r.id}">Approve</button> <button class="btn danger" data-no="${r.id}">Reject</button></td></tr>`).join('') || '<tr><td colspan="6" class="empty">Nothing to decide.</td></tr>'}
    </tbody></table></div>
    <h2 style="margin-bottom:8px">Recent decisions</h2>
    <div class="tablewrap"><table class="stack"><thead><tr><th>Sample</th><th>Reprint</th><th>Decision</th><th>By</th><th>When</th></tr></thead><tbody>
    ${done.map((r) => `<tr><td data-l="Sample"><a href="#sample/${encodeURIComponent(r.sampleCode)}">${esc(r.sampleCode)}</a></td><td data-l="Reprint">#${r.seqNo} · ${esc(r.copies.join(' + '))}</td><td data-l="Decision">${esc(r.status)}${r.remark ? ` – ${esc(r.remark)}` : ''}</td><td data-l="By">${esc(r.decidedBy || '')}</td><td data-l="When" class="nowrap">${fmtDate(r.decidedAt)}</td></tr>`).join('') || '<tr><td colspan="5" class="empty">None yet.</td></tr>'}
    </tbody></table></div>`;
  const decide = (id, approve) => modal(`<h2>${approve ? 'Approve' : 'Reject'} reprint</h2><label class="f">${approve ? 'Remark (optional)' : 'Reason for rejection'}<textarea name="remark" rows="3"></textarea></label>`,
    async (f) => {
      if (!approve && (f.remark || '').trim().length < 3) throw new Error('Give a reason for rejecting');
      await api(`/reprints/${id}/decision`, { method: 'POST', body: { approve, remark: f.remark } });
      toast(approve ? 'Approved' : 'Rejected'); render();
    });
  document.querySelectorAll('[data-ok]').forEach((b) => (b.onclick = () => decide(b.dataset.ok, true)));
  document.querySelectorAll('[data-no]').forEach((b) => (b.onclick = () => decide(b.dataset.no, false)));
}

// ---------------- users (admin) ----------------
async function users() {
  const list = await api('/users');
  const regionName = (c) => S.opts.regions.find((r) => r.code === c)?.name || c;
  $('#main').innerHTML = `<div class="head"><div><h1>${list.filter((u) => u.active).length} active users</h1><p class="muted">Create an account for each officer. Users sign in with their region and mobile number and a one-time code – there are no passwords.</p></div>
    <button class="btn pri" id="add">Add user</button></div>
    <div class="tablewrap"><table class="stack"><thead><tr><th>Name</th><th>Employee code</th><th>Role</th><th>Region</th><th>Email</th><th>Mobile</th><th>Status</th><th></th></tr></thead><tbody>
    ${list.map((u) => `<tr><td data-l="Name"><b>${esc(u.name)}</b></td><td data-l="Code">${esc(u.empCode)}</td><td data-l="Role">${esc(ROLE[u.role])}</td><td data-l="Region">${esc(regionName(u.regionCode))}</td>
      <td data-l="Email">${esc(u.email)}</td><td data-l="Mobile">${esc(u.mobile)}</td><td data-l="Status">${u.active ? '✔ Active' : '<span class="muted">Disabled</span>'}</td>
      <td class="nowrap"><button class="btn" data-so="${u.id}" ${u.activeSessions ? '' : 'disabled'}>Sign out everywhere${u.activeSessions ? ` (${u.activeSessions})` : ''}</button> ${u.id !== S.user.id ? `<button class="btn" data-act="${u.id}" data-on="${u.active ? 0 : 1}">${u.active ? 'Disable' : 'Enable'}</button>` : ''}</td></tr>`).join('')}
    </tbody></table></div>`;
  const regionOpts = S.opts.regions.map((r) => `<option value="${esc(r.code)}">${esc(r.name)}</option>`).join('');
  $('#add').onclick = () => modal(`<h2>Add user</h2>
    <label class="f">Full name<input name="name" required></label>
    <label class="f">Employee code<input name="empCode" required placeholder="e.g. PB-OFF-104"></label>
    <label class="f">Role<select name="role"><option value="officer">Field officer</option><option value="supervisor">Supervisor</option><option value="lab">Lab receiving</option><option value="admin">Administrator</option></select></label>
    <label class="f">Regional area<select name="regionCode">${regionOpts}</select></label>
    <label class="f">Official email<input name="email" type="email" required></label>
    <label class="f">Mobile (10 digits) – used to sign in with a one-time code<input name="mobile" inputmode="numeric" maxlength="10" required></label>`,
  async (f) => { await api('/users', { method: 'POST', body: f }); toast(`${f.name} can now sign in`); users(); });
  document.querySelectorAll('[data-so]').forEach((b) => (b.onclick = async () => {
    try { const r = await api(`/users/${b.dataset.so}/revoke-sessions`, { method: 'POST' }); toast(`Signed out of ${r.revoked} device(s)`); users(); } catch (e) { toast(e.message); }
  }));
  document.querySelectorAll('[data-act]').forEach((b) => (b.onclick = async () => {
    try { await api(`/users/${b.dataset.act}`, { method: 'PATCH', body: { active: b.dataset.on === '1' } }); users(); } catch (e) { toast(e.message); }
  }));
}

render();
