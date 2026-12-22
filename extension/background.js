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
  const tabId = sess(ip).tab;
  if (tabId != null) {
    try { await chrome.tabs.get(tabId); return await inTab(tabId, ip, path, opts); }
    catch { sess(ip).tab = null; /* المستخدم سكّر التبويب: نرجع للطريقة العادية */ }
  }
  const ctl = new AbortController(); const to = setTimeout(() => ctl.abort(), opts.timeout || 8000);
  try {
    const r = await fetch(`http://${ip}${path}`, { credentials: 'include', cache: 'no-store', signal: ctl.signal, ...opts });
    const text = await r.text();
    const h = r.headers.get('__RequestVerificationToken') || r.headers.get('__requestverificationtoken');
    if (h) sess(ip).tokens = h.split('#').filter(Boolean);
    return { status: r.status, text };
  } finally { clearTimeout(to); }
}
const sess = (ip) => { if (!sessions.has(ip)) sessions.set(ip, { tokens: [], tab: null }); return sessions.get(ip); };

/* ---------- طلب من داخل صفحة الراوتر نفسها (نفس طريقة تطبيق الآيفون) ---------- */
async function inTab(tabId, ip, path, opts = {}) {
  const [{ result } = {}] = await chrome.scripting.executeScript({
    target: { tabId }, world: 'MAIN',
    args: [path, opts.method || 'GET', opts.headers || {}, opts.body ?? null],
    func: async (path, method, headers, body) => {
      try {
        const r = await fetch(path, { method, headers, body, credentials: 'include', cache: 'no-store' });
        return { status: r.status, text: await r.text(), tok: r.headers.get('__RequestVerificationToken') || '' };
      } catch (e) { return { status: 0, text: '', tok: '', err: String(e) }; }
    }
  });
  if (!result || result.status === 0) throw new Error('tab fetch');
  if (result.tok) sess(ip).tokens = result.tok.split('#').filter(Boolean);
  return { status: result.status, text: result.text };
}
async function openRouterTab(ip) {
  const tab = await chrome.tabs.create({ url: `http://${ip}/`, active: false });
  await new Promise((resolve) => {
    const done = () => { chrome.tabs.onUpdated.removeListener(on); clearTimeout(t); resolve(); };
    const on = (id, info) => { if (id === tab.id && info.status === 'complete') done(); };
    const t = setTimeout(done, 15000);
    chrome.tabs.onUpdated.addListener(on);
  });
  return tab.id;
}

/* ---------- جلسة الراوتر: بعض الإصدارات ترسل SessionID داخل الرد بدل الكوكي ---------- */
async function ensureSession(ip) {
  try {
    const r = await http(ip, '/api/webserver/SesTokInfo');
    const ses = tag(r.text, 'SesInfo'), tok = tag(r.text, 'TokInfo');
    if (tok) sess(ip).tokens = [tok];
    const m = /SessionID=([^;]+)/.exec(ses);
    if (m && chrome.cookies) await chrome.cookies.set({ url: `http://${ip}/`, name: 'SessionID', value: m[1], path: '/' }).catch(() => {});
  } catch {}
}
// توكن الدخول بنفس ترتيب صفحة الراوتر/التطبيق: /token أول ثم SesTokInfo
async function loginToken(ip) {
  try { const b = await http(ip, '/api/webserver/token'); const t = tag(b.text, 'token'); if (t) return t.slice(-32); } catch {}
  return freshToken(ip);
}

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

// يحسب clientproof (نفس حساب صفحة الراوتر، مطابق لتطبيق الآيفون)
async function scramProof(password, saltHex, iter, nonce, server) {
  const base = await crypto.subtle.importKey('raw', enc(password), 'PBKDF2', false, ['deriveBits']);
  const salted = new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt: unhex(saltHex), iterations: iter }, base, 256));
  const clientKey = await hmac(enc('Client Key'), salted);
  const storedKey = await sha256(clientKey);
  const sig = await hmac(enc(`${nonce},${server},${server}`), storedKey);
  return hex(clientKey.map((b, i) => b ^ sig[i]));
}

async function scramLogin(ip, user, password) {
  const tok = await loginToken(ip);
  const nonce = hex(crypto.getRandomValues(new Uint8Array(32)));
  const r1 = await http(ip, '/api/user/challenge_login', {
    method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': tok },
    body: `<?xml version="1.0" encoding="UTF-8"?><request><username>${esc(user)}</username><firstnonce>${nonce}</firstnonce><mode>1</mode></request>`
  });
  const c1 = errCode(r1.text);
  if (c1) return { ok: false, code: c1 };
  const salt = tag(r1.text, 'salt'), iter = +tag(r1.text, 'iterations'), server = tag(r1.text, 'servernonce');
  if (!salt || !iter || !server) return { ok: false, code: 'NO_SCRAM' };
  const proof = await scramProof(password, salt, iter, nonce, server);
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

const WRONG = ['108006', '108007', '108010'];
const loggedIn = async (ip) => { try { return tag((await http(ip, '/api/user/state-login')).text, 'State') === '0'; } catch { return false; } };

// الدخول من داخل صفحة الراوتر: SCRAM بنفس طلبات الصفحة، وإذا ما تدعمه نعبّي نموذج الدخول ونضغط
async function pageLogin(ip, user, password, allowScram) {
  const tabId = await openRouterTab(ip);
  const run = async (func, args = []) => (await chrome.scripting.executeScript({ target: { tabId }, world: 'MAIN', func, args }))[0]?.result;
  const pageState = () => run(async () => { try { const t = await (await fetch('/api/user/state-login', { credentials: 'include', cache: 'no-store' })).text(); return /<State>\s*0\s*<\/State>/.test(t); } catch { return false; } });
  try {
    if (await pageState()) return { ok: true, tabId };
    let res = { ok: false, code: 'NO_SCRAM' };
    if (allowScram) {
      const nonce = hex(crypto.getRandomValues(new Uint8Array(32)));
      const ch = await run(async (U, NONCE) => {
        const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
        const get = async (u) => (await fetch(u, { credentials: 'include', cache: 'no-store' })).text();
        let tok = '';
        try { tok = (parse(await get('/api/webserver/token')).querySelector('token')?.textContent || '').slice(-32); } catch {}
        if (!tok) { try { tok = parse(await get('/api/webserver/SesTokInfo')).querySelector('TokInfo')?.textContent || ''; } catch {} }
        try {
          const r = await fetch('/api/user/challenge_login', { method: 'POST', credentials: 'include',
            headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': tok },
            body: '<?xml version="1.0" encoding="UTF-8"?><request><username>' + U + '</username><firstnonce>' + NONCE + '</firstnonce><mode>1</mode></request>' });
          const d = parse(await r.text());
          const code = d.querySelector('error code')?.textContent; if (code) return { error: code };
          const g = (n) => d.querySelector(n)?.textContent || '';
          return { salt: g('salt'), iterations: g('iterations'), servernonce: g('servernonce'), token: (r.headers.get('__RequestVerificationToken') || '').split('#')[0] || tok };
        } catch { return { error: 'js' }; }
      }, [esc(user), nonce]);
      if (ch?.error) res = { ok: false, code: ch.error };
      else if (ch?.salt && ch?.servernonce && +ch.iterations) {
        const proof = await scramProof(password, ch.salt, +ch.iterations, nonce, ch.servernonce);
        const fin = await run(async (PROOF, FINAL, TOK) => {
          try {
            const r = await fetch('/api/user/authentication_login', { method: 'POST', credentials: 'include',
              headers: { 'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8', '__RequestVerificationToken': TOK },
              body: '<?xml version="1.0" encoding="UTF-8"?><request><clientproof>' + PROOF + '</clientproof><finalnonce>' + FINAL + '</finalnonce></request>' });
            const t = await r.text();
            return t.includes('<error>') ? (new DOMParser().parseFromString(t, 'text/xml').querySelector('error code')?.textContent || 'ERR') : 'OK';
          } catch { return 'js'; }
        }, [proof, ch.servernonce, ch.token]);
        res = fin === 'OK' ? { ok: true } : { ok: false, code: fin };
      }
      if (res.ok && (await pageState())) return { ok: true, tabId };
      if (WRONG.includes(res.code) || res.code === '108003') { chrome.tabs.remove(tabId).catch(() => {}); return res; }
    }
    // نموذج الدخول في الصفحة (محاولة وحدة عشان ما ينقفل الحساب)
    for (let i = 0; i < 12; i++) {
      const r = await run((U, P) => {
        const visible = (el) => !!el && el.offsetParent !== null;
        const pw = [...document.querySelectorAll('input[type="password"]')].find(visible);
        if (!pw) return 'NO_FORM';
        const setVal = (el, v) => { Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(el, v); ['input', 'change', 'keyup', 'blur'].forEach(t => el.dispatchEvent(new Event(t, { bubbles: true }))); };
        const u = document.querySelector('#login_username, #username, #userName, input[name="username"]') || [...document.querySelectorAll('input[type="text"]')].find(visible);
        if (u && visible(u) && U) setVal(u, U);
        setVal(pw, P);
        const named = document.querySelector('#login_btn, #pop_login, #loginBtn, #login_button, #btnLogin, button[type="submit"], input[type="submit"]');
        const byText = [...document.querySelectorAll('button, a, div, span, input[type="button"]')].find(b => visible(b) && /^(log ?in|sign ?in|تسجيل الدخول|تسجيل دخول|دخول|登录)$/i.test((b.innerText || b.value || '').trim()));
        const btn = named && visible(named) ? named : byText;
        if (btn) { btn.click(); return 'CLICKED'; }
        pw.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', keyCode: 13, which: 13, bubbles: true }));
        if (pw.form?.requestSubmit) pw.form.requestSubmit();
        return 'ENTER';
      }, [user, password]);
      if (r === 'CLICKED' || r === 'ENTER') {
        for (let k = 0; k < 10; k++) { await new Promise(z => setTimeout(z, 600)); if (await pageState()) return { ok: true, tabId }; }
        break;
      }
      await new Promise(z => setTimeout(z, 700));
    }
    chrome.tabs.remove(tabId).catch(() => {});
    return { ok: false, code: res.code === 'NO_SCRAM' ? 'PAGE' : res.code };
  } catch (e) { chrome.tabs.remove(tabId).catch(() => {}); return { ok: false, code: 'PAGE' }; }
}

async function login(ip, user, password) {
  await spoofHeaders(ip);
  const s = sess(ip);
  if (s.tab != null) { chrome.tabs.remove(s.tab).catch(() => {}); s.tab = null; }
  await ensureSession(ip);
  // ١) الدخول المباشر من الإضافة
  let r = await scramLogin(ip, user, password).catch(() => ({ ok: false, code: 'NO_SCRAM' }));
  if (r.code === '108003') return { ...r, stage: 'direct' };
  if (!r.ok && !WRONG.includes(r.code)) {
    const l = await legacyLogin(ip, user, password).catch(() => ({ ok: false, code: 'NET' }));
    if (l.ok || WRONG.includes(l.code) || l.code === '108003') r = { ...l, legacy: true };
  }
  if (r.ok && (await loggedIn(ip))) { await freshToken(ip); return { ok: true, stage: 'direct' }; }
  // ٢) نفس طريقة التطبيق: من داخل صفحة الراوتر (لو المباشر انرفض بسبب الجلسة مو الباسورد)
  const directCode = r.ok ? 'SESSION' : r.code;
  // لو الراوتر ما يدعم SCRAM (دخل بالطريقة القديمة) ما نعيد SCRAM في الصفحة، عشان ما تكثر المحاولات
  const p = await pageLogin(ip, user, password, !r.legacy);
  if (!p.ok) return { ok: false, code: p.code || directCode, stage: 'page', direct: directCode };
  // نتأكد هل الإضافة صارت تقدر تقرأ بنفسها، وإلا نخلي تبويب الراوتر مفتوح ونمرّر الطلبات عن طريقه
  if (await loggedIn(ip)) { chrome.tabs.remove(p.tabId).catch(() => {}); }
  else { s.tab = p.tabId; }
  await freshToken(ip);
  return { ok: true, stage: s.tab != null ? 'tab' : 'page' };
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

/* ---------- فحص بورتات جهاز في الشبكة (TCP) ----------
   fetch ما يقول سبب الفشل، فنقراه من webRequest: مرفوض = مقفول، رد غير مفهوم = فيه برنامج يسمع = مفتوح */
const portErr = new Map();
chrome.webRequest.onErrorOccurred.addListener((d) => { const k = /[?&]pgchk=([\w-]+)/.exec(d.url)?.[1]; if (k && portErr.has(k)) portErr.set(k, d.error); }, { urls: ['http://*/*'] });
// بورتات كروم يمنع الاتصال فيها
const BLOCKED = new Set([1, 7, 9, 11, 13, 15, 17, 19, 20, 21, 22, 23, 25, 37, 42, 43, 53, 69, 77, 79, 87, 95, 101, 102, 103, 104, 109, 110, 111, 113, 115, 117, 119, 123, 135, 137, 139, 143, 161, 179, 389, 427, 465, 512, 513, 514, 515, 526, 530, 531, 532, 540, 548, 554, 556, 563, 587, 601, 636, 989, 990, 993, 995, 1719, 1720, 1723, 2049, 3659, 4045, 4190, 5060, 5061, 6000, 6566, 6665, 6666, 6667, 6668, 6669, 6679, 6697, 10080]);
async function probePort(ip, port) {
  if (BLOCKED.has(port)) return 'blocked';
  const k = crypto.randomUUID(); portErr.set(k, ''); let late = false;
  const ctl = new AbortController(); const t = setTimeout(() => { late = true; ctl.abort(); }, 2500);
  try { await fetch(`http://${ip}:${port}/?pgchk=${k}`, { mode: 'no-cors', cache: 'no-store', credentials: 'omit', redirect: 'manual', signal: ctl.signal }); return 'open'; }
  catch {
    if (late) return 'silent';
    await new Promise(r => setTimeout(r, 30)); const e = portErr.get(k) || '';
    if (/INVALID_HTTP_RESPONSE|EMPTY_RESPONSE|CONNECTION_CLOSED|CONNECTION_RESET|SOCKET_NOT_CONNECTED|INVALID_REDIRECT|RESPONSE_HEADERS|CONTENT_LENGTH/.test(e)) return 'open';
    if (/CONNECTION_REFUSED/.test(e)) return 'closed';
    if (/UNREACHABLE|DISCONNECTED/.test(e)) return 'offline';
    return /UNSAFE_PORT|BLOCKED/.test(e) ? 'blocked' : 'silent';
  } finally { clearTimeout(t); portErr.delete(k); ctl.abort(); }
}
handlers.portCheck = async ({ ip, ports }) => {
  assertIP(ip);
  const q = [...new Set((Array.isArray(ports) ? ports : []).map(Number))].filter(p => Number.isInteger(p) && p > 0 && p < 65536).slice(0, 40); const out = {};
  await Promise.all(Array.from({ length: 8 }, async () => { while (q.length) { const p = q.shift(); out[p] = await probePort(ip, p); } }));
  return out;
};

chrome.runtime.onMessageExternal.addListener((msg, sender, reply) => {
  const fn = handlers[msg?.cmd];
  if (!fn) { reply({ error: 'أمر غير معروف', code: 'BAD_CMD' }); return false; }
  fn(msg.args || {}).then(data => reply({ data }), e => reply({ error: e.message || 'خطأ', code: e.code || 'ERR' }));
  return true; // رد غير متزامن
});

chrome.action.onClicked.addListener(() => chrome.tabs.create({ url: 'https://pingah.pages.dev/#router' }));
