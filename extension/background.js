// بِنقة — جسر الراوتر (Manifest V3)
// يستقبل أوامر من موقع بِنقة فقط (externally_connectable)، ويتصل بعناوين الشبكة المحلية فقط.

const VERSION = chrome.runtime.getManifest().version;
const sessions = new Map(); // ip -> { tokens: [] }

/* ---------- حماية: عناوين محلية بس ---------- */
function isPrivateIP(ip) {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(String(ip || ''));
  if (!m) return false;
  const [a, b] = [+m[1], +m[2]];
  if ([+m[1], +m[2], +m[3], +m[4]].some(x => x > 255)) return false;
  return a === 10 || (a === 172 && b >= 16 && b <= 31) || (a === 192 && b === 168);
}
const assertIP = (ip) => { if (!isPrivateIP(ip)) throw Object.assign(new Error('عنوان غير محلي'), { code: 'BAD_IP' }); };
const safePath = (p) => { if (!/^\/api\/[A-Za-z0-9_\-\/]+$/.test(p)) throw Object.assign(new Error('مسار غير مسموح'), { code: 'BAD_PATH' }); return p; };

/* ---------- بعض الراوترات تتحقق من Origin/Referer ---------- */
async function spoofHeaders(ip) {
  await chrome.declarativeNetRequest.updateSessionRules({
    removeRuleIds: [1],
    addRules: [{
      id: 1, priority: 1,
      action: { type: 'modifyHeaders', requestHeaders: [
        { header: 'origin', operation: 'set', value: `http://${ip}` },
        { header: 'referer', operation: 'set', value: `http://${ip}/html/home.html` }
      ] },
      condition: { urlFilter: `|http://${ip}/`, initiatorDomains: [chrome.runtime.id], resourceTypes: ['xmlhttprequest', 'other'] }
    }]
  });
}

/* ---------- XML بسيط (ما فيه DOMParser في الـ service worker) ---------- */
const tag = (xml, t) => { const m = new RegExp(`<${t}>([\\s\\S]*?)</${t}>`).exec(xml); return m ? m[1].trim() : ''; };
const errCode = (xml) => (/<error>/.test(xml) ? tag(xml, 'code') : '');
const LOGIN_ERRS = new Set(['100003', '125002', '125003', '108003']);
const esc = (s) => String(s).replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');

async function http(ip, path, opts = {}) {
  const ctl = new AbortController(); const to = setTimeout(() => ctl.abort(), opts.timeout || 8000);
  try {
    const r = await fetch(`http://${ip}${path}`, { credentials: 'include', cache: 'no-store', signal: ctl.signal, ...opts });
    const text = await r.text();
    const h = r.headers.get('__RequestVerificationToken') || r.headers.get('__requestverificationtoken');
    if (h) sess(ip).tokens = h.split('#').filter(Boolean);
    return { status: r.status, text };
  } finally { clearTimeout(to); }
}
const sess = (ip) => { if (!sessions.has(ip)) sessions.set(ip, { tokens: [] }); return sessions.get(ip); };

async function freshToken(ip) {
  const s = sess(ip);
  try {
    const a = await http(ip, '/api/webserver/SesTokInfo');
    const t = tag(a.text, 'TokInfo'); if (t) { s.tokens = [t]; return t; }
  } catch {}
  try {
    const b = await http(ip, '/api/webserver/token');
    const t = tag(b.text, 'token'); if (t) { s.tokens = [t.slice(-32)]; return s.tokens[0]; }
  } catch {}
  return '';
}
async function nextToken(ip) { const s = sess(ip); return s.tokens.shift() || (await freshToken(ip)); }

async function post(ip, path, body, { json = false } = {}) {
  const send = async () => http(ip, path, {
    method: 'POST', body,
    headers: { 'Content-Type': json ? 'application/json;charset=UTF-8' : 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': await nextToken(ip) }
  });
  let r = await send();
  let c = errCode(r.text);
  if (c === '125002' || c === '125003') { await freshToken(ip); r = await send(); c = errCode(r.text); }
  if (c === '100003' && (await autoLogin(ip))) { r = await send(); }
  return r.text;
}
async function get(ip, path) {
  let r = await http(ip, path);
  if (errCode(r.text) === '100003' && (await autoLogin(ip))) r = await http(ip, path);
  return r.text;
}

/* ---------- الدخول: SCRAM (الأجهزة الجديدة) ثم الطريقة القديمة ---------- */
const hex = (buf) => [...new Uint8Array(buf)].map(b => b.toString(16).padStart(2, '0')).join('');
const unhex = (h) => new Uint8Array(h.match(/../g).map(x => parseInt(x, 16)));
const enc = (s) => new TextEncoder().encode(s);
async function hmac(keyBytes, msgBytes) {
  const k = await crypto.subtle.importKey('raw', keyBytes, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', k, msgBytes));
}
const sha256 = async (b) => new Uint8Array(await crypto.subtle.digest('SHA-256', b));

async function scramLogin(ip, user, password) {
  const tok = await freshToken(ip);
  const nonce = hex(crypto.getRandomValues(new Uint8Array(32)));
  const r1 = await http(ip, '/api/user/challenge_login', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': tok },
    body: `<?xml version="1.0" encoding="UTF-8"?><request><username>${esc(user)}</username><firstnonce>${nonce}</firstnonce><mode>1</mode></request>`
  });
  const c1 = errCode(r1.text);
  if (c1) return { ok: false, code: c1 };
  const salt = tag(r1.text, 'salt'), iter = +tag(r1.text, 'iterations'), server = tag(r1.text, 'servernonce');
  if (!salt || !iter || !server) return { ok: false, code: 'NO_SCRAM' };
  const base = await crypto.subtle.importKey('raw', enc(password), 'PBKDF2', false, ['deriveBits']);
  const salted = new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: unhex(salt), iterations: iter }, base, 256));
  // نفس حساب صفحة الراوتر (مطابق لتطبيق الآيفون)
  const clientKey = await hmac(enc('Client Key'), salted);
  const storedKey = await sha256(clientKey);
  const sig = await hmac(enc(`${nonce},${server},${server}`), storedKey);
  const proof = hex(clientKey.map((b, i) => b ^ sig[i]));
  const r2 = await http(ip, '/api/user/authentication_login', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': sess(ip).tokens[0] || tok },
    body: `<?xml version="1.0" encoding="UTF-8"?><request><clientproof>${proof}</clientproof><finalnonce>${server}</finalnonce></request>`
  });
  const c2 = errCode(r2.text);
  return c2 ? { ok: false, code: c2 } : { ok: true };
}

async function legacyLogin(ip, user, password) {
  const tok = await freshToken(ip);
  const b64 = (s) => btoa(s);
  const inner = b64(hex(await sha256(enc(password))));
  const pw = b64(hex(await sha256(enc(user + inner + tok))));
  const r = await http(ip, '/api/user/login', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': tok },
    body: `<?xml version="1.0" encoding="UTF-8"?><request><Username>${esc(user)}</Username><Password>${pw}</Password><password_type>4</password_type></request>`
  });
  const c = errCode(r.text);
  return c ? { ok: false, code: c } : { ok: true };
}

async function login(ip, user, password) {
  await spoofHeaders(ip);
  let r = await scramLogin(ip, user, password).catch(() => ({ ok: false, code: 'NO_SCRAM' }));
  if (!r.ok && !['108006', '108007', '108003', '108010'].includes(r.code)) r = await legacyLogin(ip, user, password).catch(() => ({ ok: false, code: 'NET' }));
  if (r.ok) await freshToken(ip);
  return r;
}

async function autoLogin(ip) {
  const { creds = {} } = await chrome.storage.local.get('creds');
  const c = creds[ip]; if (!c) return false;
  return (await login(ip, c.user, c.password)).ok;
}

/* ---------- التعرّف على الراوتر ---------- */
async function detect(ip) {
  await spoofHeaders(ip);
  try {
    const b = await http(ip, '/api/device/basic_information', { timeout: 3000 });
    if (b.status < 400 && (/<response>/.test(b.text) || /<error>\s*<code>/.test(b.text))) {
      return { ip, hilink: true, name: tag(b.text, 'devicename') || tag(b.text, 'DeviceName') || 'Huawei / ZOWEE', sw: tag(b.text, 'SoftwareVersion') };
    }
  } catch {}
  try {
    const r = await http(ip, '/', { timeout: 3000 });
    if (r.status >= 400) return null;
    const t = /<title>([^<]*)<\/title>/i.exec(r.text)?.[1]?.trim() || '';
    return { ip, hilink: false, name: t || 'راوتر' };
  } catch { return null; }
}

/* ---------- الأوامر ---------- */
const handlers = {
  hello: async () => ({ version: VERSION }),
  detect: async ({ ip }) => { if (ip) { assertIP(ip); return [await detect(ip)].filter(Boolean); }
    const ips = ['192.168.8.1', '192.168.1.1', '192.168.100.1', '192.168.0.1', '192.168.3.1', '192.168.31.1', '10.0.0.1'];
    return (await Promise.all(ips.map(i => detect(i).catch(() => null)))).filter(Boolean); },
  login: async ({ ip, user = 'admin', password = '', remember = false }) => {
    assertIP(ip);
    const r = await login(ip, user, password);
    const { creds = {} } = await chrome.storage.local.get('creds');
    if (r.ok && remember) creds[ip] = { user, password };
    if (r.ok && !remember) delete creds[ip];
    await chrome.storage.local.set({ creds });
    return r;
  },
  hasSaved: async ({ ip }) => { assertIP(ip); const { creds = {} } = await chrome.storage.local.get('creds'); return !!creds[ip]; },
  autoLogin: async ({ ip }) => { assertIP(ip); await spoofHeaders(ip); return autoLogin(ip); },
  forget: async ({ ip }) => { const { creds = {} } = await chrome.storage.local.get('creds'); delete creds[ip]; await chrome.storage.local.set({ creds }); return true; },
  state: async ({ ip }) => { assertIP(ip); const t = await get(ip, '/api/user/state-login'); return tag(t, 'State') === '0'; },
  get: async ({ ip, path }) => { assertIP(ip); return get(ip, safePath(path)); },
  post: async ({ ip, path, body, json }) => { assertIP(ip); return post(ip, safePath(path), String(body ?? ''), { json: !!json }); }
};

/* ---------- سيرفرات FAST (Netflix): نطلب القائمة من جهاز المستخدم عشان تطلع الأقرب له ---------- */
let fastToken = null;
async function fastTokenGet(force) {
  if (fastToken && !force) return fastToken;
  const html = await (await fetch('https://fast.com/', { cache: 'no-store' })).text();
  const js = html.match(/src="(\/app-[^"]+\.js)"/)?.[1];
  if (!js) throw Object.assign(new Error('ما لقينا كود FAST'), { code: 'FAST' });
  const code = await (await fetch('https://fast.com' + js)).text();
  const t = code.match(/token:"([a-zA-Z0-9]+)"/)?.[1];
  if (!t) throw Object.assign(new Error('ما لقينا مفتاح FAST'), { code: 'FAST' });
  return (fastToken = t);
}
async function fastList(force) {
  const r = await fetch(`https://api.fast.com/netflix/speedtest/v2?https=true&token=${await fastTokenGet(force)}&urlCount=5`, { cache: 'no-store' });
  if (!r.ok) throw Object.assign(new Error('FAST ' + r.status), { code: 'FAST' });
  return r.json();
}
handlers.fastTargets = async () => {
  let j; try { j = await fastList(false); } catch { j = await fastList(true); }
  return {
    targets: (j.targets || []).map(t => ({ url: t.url, city: (t.location?.city || '').trim(), country: t.location?.country || '' })),
    client: { city: j.client?.location?.city || '', country: j.client?.location?.country || '', isp: j.client?.isp || '' }
  };
};

chrome.runtime.onMessageExternal.addListener((msg, sender, reply) => {
  const fn = handlers[msg?.cmd];
  if (!fn) { reply({ error: 'أمر غير معروف', code: 'BAD_CMD' }); return false; }
  fn(msg.args || {}).then(data => reply({ data }), e => reply({ error: e.message || 'خطأ', code: e.code || 'ERR' }));
  return true; // رد غير متزامن
});

chrome.action.onClicked.addListener(() => chrome.tabs.create({ url: 'https://pingah.pages.dev/#router' }));
