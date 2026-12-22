// أدوات مشتركة لبوابة الدخول ولوحة المدير (حسابات، جلسات، سجل)
// - المدير: بيانات الدخول من المتغيرات السرية SITE_USER و SITE_PASS
// - باقي المستخدمين: في Workers KV (AUTH_KV) بمفتاح user:<الاسم>، والرقم السري محفوظ مشفّر (PBKDF2)
// - السجل: log:<وقت معكوس> في KV، وينحذف لحاله بعد ٣٠ يوم

export const COOKIE = 'pg_s';
export const SESSION_SECONDS = 16 * 60; // ١٥ دقيقة بدون تفاعل + دقيقة سماح، وتتجدد من /api/alive وقت التفاعل
/** كوكي الجلسة: بدون Max-Age عشان تنمسح مع إغلاق المتصفح */
export const sessionCookie = (val) => `${COOKIE}=${encodeURIComponent(val)}; Path=/; HttpOnly; Secure; SameSite=Lax`;
export const LOG_DAYS = 30;
const PBKDF2_ITER = 60000;

const enc = new TextEncoder();
export const b64url = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const b64urlText = (s) => b64url(enc.encode(s));
const fromB64urlText = (s) => { try { return new TextDecoder().decode(Uint8Array.from(atob(s.replace(/-/g, '+').replace(/_/g, '/')), c => c.charCodeAt(0))); } catch { return ''; } };

export async function hmac(key, msg) {
  const k = await crypto.subtle.importKey('raw', enc.encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return b64url(await crypto.subtle.sign('HMAC', k, enc.encode(msg)));
}
export async function sameText(a, b) {
  // مقارنة بزمن ثابت: نقارن بصمتين بنفس الطول
  const [x, y] = await Promise.all([crypto.subtle.digest('SHA-256', enc.encode(a)), crypto.subtle.digest('SHA-256', enc.encode(b))]);
  const p = new Uint8Array(x), q = new Uint8Array(y); let d = 0;
  for (let i = 0; i < p.length; i++) d |= p[i] ^ q[i];
  return d === 0;
}
const sessionKey = (env) => `pingah-session-v2|${env.SITE_USER}|${env.SITE_PASS}`;

/* ---------- الرقم السري ---------- */
async function pbkdf2(password, saltB64, iter) {
  const salt = Uint8Array.from(atob(saltB64), c => c.charCodeAt(0));
  const key = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return b64url(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: iter }, key, 256));
}
export async function hashPassword(password) {
  const salt = btoa(String.fromCharCode(...crypto.getRandomValues(new Uint8Array(16))));
  return { salt, iter: PBKDF2_ITER, hash: await pbkdf2(password, salt, PBKDF2_ITER) };
}
const DUMMY = { salt: 'AAAAAAAAAAAAAAAAAAAAAA==', iter: PBKDF2_ITER, hash: 'x' };

/* ---------- المستخدمين ---------- */
export const USERNAME_RE = /^[A-Za-z0-9_\-]{3,32}$/;
export const isAdminName = (env, u) => sameText(u, env.SITE_USER);
export async function getUser(env, u) {
  if (!env.AUTH_KV || !USERNAME_RE.test(u)) return null;
  try { return await env.AUTH_KV.get(`user:${u.toLowerCase()}`, 'json'); } catch { return null; }
}
export async function putUser(env, rec) {
  // نخزن الملخص في metadata عشان قائمة المستخدمين تنقرى بطلب واحد
  const meta = { u: rec.u, created: rec.created, by: rec.by, disabled: !!rec.disabled };
  await env.AUTH_KV.put(`user:${rec.u.toLowerCase()}`, JSON.stringify(rec), { metadata: meta });
}
export async function listUsers(env) {
  const out = []; let cursor;
  do {
    const r = await env.AUTH_KV.list({ prefix: 'user:', cursor });
    r.keys.forEach(k => k.metadata && out.push(k.metadata)); cursor = r.list_complete ? null : r.cursor;
  } while (cursor);
  return out;
}

/* ---------- رقم المدير السري ----------
   يبدأ من SITE_PASS. لو المدير غيّره من الموقع ينحفظ مشفّر في KV ويصير هو المعتمد.
   للاسترجاع: غيّر SITE_PASS في GitHub، والرقم اللي في KV ينلغى لأنه مربوط بالقيمة القديمة. */
const basisOf = async (env) => b64url(await crypto.subtle.digest('SHA-256', enc.encode(`basis|${env.SITE_PASS}`)));
async function adminCred(env) {
  if (!env.AUTH_KV) return null;
  try { const r = await env.AUTH_KV.get('admin:cred', 'json'); return r && r.basis === (await basisOf(env)) ? r : null; } catch { return null; }
}
async function adminPasswordOk(env, p) {
  const r = await adminCred(env);
  if (!r) return sameText(p, env.SITE_PASS);
  return sameText(await pbkdf2(p, r.salt, r.iter), r.hash);
}
const adminV = async (env) => (await adminCred(env))?.v || 0;

/** يغيّر الرقم السري للمستخدم الحالي (مدير أو مستخدم) بعد التأكد من القديم. يرجع {name, admin, v} أو رسالة خطأ */
export async function changeOwnPassword(env, who, current, next) {
  if (String(next).length < 8) return { error: 'الرقم السري الجديد ٨ خانات على الأقل.' };
  const ok = await checkLogin(env, who.name, current);
  if (!ok) return { error: 'الرقم السري الحالي غلط.' };
  if (ok.admin) {
    const v = (await adminV(env)) + 1;
    await env.AUTH_KV.put('admin:cred', JSON.stringify({ ...(await hashPassword(next)), v, basis: await basisOf(env), at: Date.now() }));
    return { name: ok.name, admin: true, v };
  }
  const rec = await getUser(env, ok.name);
  const v = (rec.v || 1) + 1;
  await putUser(env, { ...rec, ...(await hashPassword(next)), v });
  return { name: rec.u, admin: false, v };
}

/** يتحقق من اسم المستخدم والرقم السري. يرجع {name, admin, v} أو null */
export async function checkLogin(env, u, p) {
  if (await sameText(u, env.SITE_USER)) {
    return (await adminPasswordOk(env, p)) ? { name: env.SITE_USER, admin: true, v: await adminV(env) } : null;
  }
  const rec = await getUser(env, u);
  const r = rec || DUMMY; // نحسب حتى لو المستخدم مو موجود، عشان الوقت ما يفضح وجوده
  const h = await pbkdf2(p, r.salt, r.iter || PBKDF2_ITER);
  if (!rec || rec.disabled || !(await sameText(h, rec.hash))) return null;
  return { name: rec.u, admin: false, v: rec.v || 1 };
}

/* ---------- الجلسة: user.v.exp.sig ---------- */
export async function makeSession(env, who) {
  const exp = String(Math.floor(Date.now() / 1000) + SESSION_SECONDS);
  const body = `${b64urlText(who.name)}.${who.v}.${exp}`;
  return `${body}.${await hmac(sessionKey(env), body)}`;
}
export async function readSession(request, env) {
  const c = request.headers.get('Cookie') || '';
  const m = new RegExp(`(?:^|;\\s*)${COOKIE}=([^;]+)`).exec(c);
  if (!m) return null;
  const parts = decodeURIComponent(m[1]).split('.');
  if (parts.length !== 4) return null;
  const [u64, v, exp, sig] = parts;
  const left = +exp - Date.now() / 1000;
  if (!(left > 0) || left > SESSION_SECONDS + 5) return null; // منتهية، أو من النظام القديم (٧ أيام)
  if (!(await sameText(sig, await hmac(sessionKey(env), `${u64}.${v}.${exp}`)))) return null;
  const name = fromB64urlText(u64);
  if (await sameText(name, env.SITE_USER)) return String(await adminV(env)) === v ? { name: env.SITE_USER, admin: true, v: +v } : null;
  // مستخدم عادي: لازم يكون موجود ومو موقوف، ونفس "نسخة" الرقم السري (إعادة التعيين تطلّع الجلسات القديمة)
  const rec = await getUser(env, name);
  if (!rec || rec.disabled || String(rec.v || 1) !== v) return null;
  return { name: rec.u, admin: false };
}

/* ---------- السجل ---------- */
function device(ua = '') {
  const os = /iPhone/.test(ua) ? 'iPhone' : /iPad/.test(ua) ? 'iPad' : /Android/.test(ua) ? 'Android' : /Windows/.test(ua) ? 'Windows' : /Mac OS X|Macintosh/.test(ua) ? 'Mac' : /Linux/.test(ua) ? 'Linux' : 'جهاز';
  const br = /Edg\//.test(ua) ? 'Edge' : /OPR\//.test(ua) ? 'Opera' : /SamsungBrowser/.test(ua) ? 'Samsung' : /CriOS|Chrome\//.test(ua) ? 'Chrome' : /FxiOS|Firefox\//.test(ua) ? 'Firefox' : /Safari\//.test(ua) ? 'Safari' : '';
  return br ? `${os} · ${br}` : os;
}
export async function logEvent(env, request, ev) {
  if (!env.AUTH_KV) return;
  const t = Date.now();
  const cf = request.cf || {};
  const meta = {
    t, type: ev.type, u: String(ev.u || '').slice(0, 40), ...(ev.by ? { by: String(ev.by).slice(0, 40) } : {}),
    ip: request.headers.get('CF-Connecting-IP') || '', city: String(cf.city || '').slice(0, 40), cc: cf.country || '',
    dev: device(request.headers.get('User-Agent') || '')
  };
  const key = `log:${String(1e13 - t).padStart(13, '0')}:${crypto.getRandomValues(new Uint32Array(1))[0].toString(36)}`;
  try { await env.AUTH_KV.put(key, '', { metadata: meta, expirationTtl: LOG_DAYS * 86400 }); } catch {}
}
export async function readLog(env, sinceMs) {
  const out = []; let cursor;
  do {
    const r = await env.AUTH_KV.list({ prefix: 'log:', cursor, limit: 1000 });
    for (const k of r.keys) { if (!k.metadata) continue; if (k.metadata.t < sinceMs) return out; out.push(k.metadata); }
    cursor = r.list_complete ? null : r.cursor;
  } while (cursor && out.length < 5000);
  return out;
}
