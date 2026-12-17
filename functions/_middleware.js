// قفل موقع بِنقة: يوزر ورقم سري، و٣ محاولات غلط = إيقاف ١٥ دقيقة (من نفس الجهاز/الشبكة)
// بيانات الدخول من متغيرات سرية في Cloudflare: SITE_USER و SITE_PASS
// عدّاد المحاولات في Workers KV (AUTH_KV)

const COOKIE = 'pg_s';
const SESSION_DAYS = 7;
const MAX_TRIES = 3;
const LOCK_SECONDS = 15 * 60;

const enc = new TextEncoder();
const b64url = (buf) => btoa(String.fromCharCode(...new Uint8Array(buf))).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');

async function hmac(key, msg) {
  const k = await crypto.subtle.importKey('raw', enc.encode(key), { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return b64url(await crypto.subtle.sign('HMAC', k, enc.encode(msg)));
}
async function sameText(a, b) {
  // مقارنة بزمن ثابت: نقارن بصمتين بنفس الطول
  const [x, y] = await Promise.all([crypto.subtle.digest('SHA-256', enc.encode(a)), crypto.subtle.digest('SHA-256', enc.encode(b))]);
  const p = new Uint8Array(x), q = new Uint8Array(y); let d = 0;
  for (let i = 0; i < p.length; i++) d |= p[i] ^ q[i];
  return d === 0;
}
const sessionKey = (env) => `pingah-session|${env.SITE_USER}|${env.SITE_PASS}`;

async function validSession(request, env) {
  const c = request.headers.get('Cookie') || '';
  const m = new RegExp(`(?:^|;\\s*)${COOKIE}=([^;]+)`).exec(c);
  if (!m) return false;
  const [exp, sig] = decodeURIComponent(m[1]).split('.');
  if (!exp || !sig || Date.now() / 1000 > +exp) return false;
  return sameText(sig, await hmac(sessionKey(env), exp));
}

async function getFails(env, ip) {
  if (!env.AUTH_KV) return { count: 0, until: 0 };
  try { return (await env.AUTH_KV.get(`fail:${ip}`, 'json')) || { count: 0, until: 0 }; } catch { return { count: 0, until: 0 }; }
}
async function putFails(env, ip, v) {
  if (!env.AUTH_KV) return;
  await env.AUTH_KV.put(`fail:${ip}`, JSON.stringify(v), { expirationTtl: Math.max(60, LOCK_SECONDS * 2) });
}

const esc = (s) => String(s).replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));

function page({ msg = '', locked = 0, status = 401 } = {}) {
  const mins = Math.ceil(locked / 60);
  const html = `<!doctype html><html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">
<title>بِنقة · دخول</title><link rel="icon" href="/assets/icon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Alexandria:wght@200;300;400;500&display=swap" rel="stylesheet">
<style>
*{box-sizing:border-box}html,body{margin:0;min-height:100vh;background:#000;color:#F5F5F5;font-family:Alexandria,system-ui,sans-serif}
body{display:grid;place-items:center;padding:24px;overflow:hidden}
.rings{position:fixed;width:min(110vmin,900px);aspect-ratio:1;opacity:.5;pointer-events:none}
.rings i{position:absolute;border-radius:50%;border:1px solid rgba(255,138,61,.14);animation:br 4.8s ease-in-out infinite}
.rings i:nth-child(1){inset:0}.rings i:nth-child(2){inset:7%;border-color:rgba(255,138,61,.24);animation-delay:.4s}
.rings i:nth-child(3){inset:14%;border-color:rgba(255,138,61,.36);animation-delay:.8s}.rings i:nth-child(4){inset:21%;border:1.5px solid rgba(255,138,61,.6);background:rgba(255,138,61,.05);animation-delay:1.2s}
@keyframes br{0%,100%{transform:scale(1);opacity:.6}50%{transform:scale(1.045);opacity:1}}
form{position:relative;width:min(400px,100%);display:flex;flex-direction:column;gap:16px;padding:32px;border:1px solid rgba(255,255,255,.12);border-radius:28px;background:rgba(0,0,0,.75);backdrop-filter:blur(12px);animation:up .6s cubic-bezier(.22,1,.36,1)}
@keyframes up{from{opacity:0;transform:translateY(20px)}to{opacity:1;transform:none}}
.brand{display:flex;align-items:center;gap:10px;font-size:20px;font-weight:500}
h1{margin:0;font-weight:300;font-size:36px;line-height:1.2}
label{display:flex;flex-direction:column;gap:6px;font-size:14px;color:#A3A3A3}
input{font:inherit;font-size:17px;color:#fff;background:rgba(255,255,255,.03);border:1px solid rgba(255,255,255,.12);border-radius:14px;min-height:52px;padding:0 16px;direction:ltr}
input:focus{outline:none;border-color:#FF8A3D}
button{font:inherit;font-size:17px;font-weight:500;min-height:54px;border-radius:999px;border:1.5px solid #FF8A3D;background:rgba(255,138,61,.08);color:#FF8A3D;cursor:pointer}
button:hover{background:rgba(255,138,61,.2)}button:disabled{opacity:.45;cursor:not-allowed}
.msg{margin:0;font-size:14px;color:${locked ? '#FFCC4D' : '#FF6B6B'}}
:focus-visible{outline:2px solid #FF8A3D;outline-offset:3px}
@media (prefers-reduced-motion:reduce){*{animation:none!important}}
</style></head><body>
<div class="rings" aria-hidden="true"><i></i><i></i><i></i><i></i></div>
<form method="post" action="/__login" autocomplete="on">
<div class="brand"><img src="/assets/icon.svg" alt="" width="36" height="36"> بِنقة</div>
<h1>الدخول للموقع</h1>
<label>اسم المستخدم<input name="u" autocomplete="username" required ${locked ? 'disabled' : 'autofocus'}></label>
<label>الرقم السري<input name="p" type="password" autocomplete="current-password" required ${locked ? 'disabled' : ''}></label>
${msg ? `<p class="msg" role="alert">${esc(msg)}</p>` : ''}
<button type="submit" ${locked ? 'disabled' : ''}>${locked ? `انتظر ${mins} دقيقة` : 'دخول'}</button>
</form></body></html>`;
  return new Response(html, { status, headers: { 'content-type': 'text/html; charset=utf-8', 'cache-control': 'no-store', 'x-robots-tag': 'noindex' } });
}

export async function onRequest(context) {
  const { request, env, next } = context;
  const url = new URL(request.url);

  // أيقونة صفحة الدخول بس متاحة بدون دخول، ومحركات البحث ممنوعة
  if (url.pathname === '/assets/icon.svg') return next();
  if (url.pathname === '/robots.txt') return new Response('User-agent: *\nDisallow: /\n', { headers: { 'content-type': 'text/plain' } });

  if (!env.SITE_USER || !env.SITE_PASS) {
    return page({ msg: 'الموقع مقفل: بيانات الدخول ما انضبطت بعد.', status: 503 });
  }

  if (url.pathname === '/__logout') {
    return new Response(null, { status: 302, headers: { Location: '/', 'Set-Cookie': `${COOKIE}=; Path=/; Max-Age=0; HttpOnly; Secure; SameSite=Lax` } });
  }

  if (url.pathname === '/__login' && request.method === 'POST') {
    const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
    const now = Math.floor(Date.now() / 1000);
    let f = await getFails(env, ip);
    if (f.until > now) return page({ msg: 'محاولات كثيرة غلط. حاول مرة ثانية بعد انتهاء الوقت.', locked: f.until - now, status: 429 });
    if (f.until && f.until <= now) f = { count: 0, until: 0 };

    const form = await request.formData().catch(() => null);
    const u = String(form?.get('u') || '').trim(), p = String(form?.get('p') || '');
    const ok = (await sameText(u, env.SITE_USER)) & (await sameText(p, env.SITE_PASS));
    if (ok) {
      await putFails(env, ip, { count: 0, until: 0 });
      const exp = String(now + SESSION_DAYS * 86400);
      const val = `${exp}.${await hmac(sessionKey(env), exp)}`;
      return new Response(null, { status: 303, headers: { Location: '/', 'Set-Cookie': `${COOKIE}=${encodeURIComponent(val)}; Path=/; Max-Age=${SESSION_DAYS * 86400}; HttpOnly; Secure; SameSite=Lax` } });
    }
    f.count += 1;
    if (f.count >= MAX_TRIES) {
      f = { count: 0, until: now + LOCK_SECONDS };
      await putFails(env, ip, f);
      return page({ msg: '٣ محاولات غلط. انقفل الدخول ١٥ دقيقة.', locked: LOCK_SECONDS, status: 429 });
    }
    await putFails(env, ip, f);
    const left = MAX_TRIES - f.count;
    return page({ msg: `اسم المستخدم أو الرقم السري غلط. باقي لك ${left === 1 ? 'محاولة وحدة' : 'محاولتين'}.` });
  }

  if (await validSession(request, env)) {
    const res = await next();
    return res;
  }

  // صفحة الدخول (ولو كان مقفول نوضح الوقت المتبقي)
  const ip = request.headers.get('CF-Connecting-IP') || 'unknown';
  const f = await getFails(env, ip); const now = Math.floor(Date.now() / 1000);
  if (url.pathname.startsWith('/api/')) return new Response('unauthorized', { status: 401 });
  return page({ locked: f.until > now ? f.until - now : 0, msg: f.until > now ? 'محاولات كثيرة غلط. حاول بعد انتهاء الوقت.' : '' });
}
