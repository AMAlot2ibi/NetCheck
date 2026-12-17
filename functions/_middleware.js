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

function page({ msg = '', status = 401 } = {}) {
  const html = `<!doctype html><html lang="ar" dir="rtl" data-theme="sand"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">
<title>بِنقة · دخول</title><link rel="icon" href="/assets/icon.svg" type="image/svg+xml">
<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
<link href="https://fonts.googleapis.com/css2?family=Alexandria:wght@200;300;400;500&display=swap" rel="stylesheet">
<style>
:root{--bg:#000;--fg:#F5F5F5;--muted:#A3A3A3;--acc:#FF8A3D;--a:255,138,61;--bad:#FF6B6B;--panel:rgba(0,0,0,.75)}
:root[data-theme=sand]{--bg:#262523;--fg:#EDE6DA;--muted:#B3AA9C;--acc:#D8BD94;--a:216,189,148;--bad:#E39A8F;--panel:rgba(38,37,35,.8)}
*{box-sizing:border-box}html,body{margin:0;min-height:100vh;background:var(--bg);color:var(--fg);font-family:Alexandria,system-ui,sans-serif}
body{display:grid;place-items:center;padding:24px;overflow:hidden}
.rings{position:fixed;width:min(110vmin,900px);aspect-ratio:1;opacity:.5;pointer-events:none}
.rings i{position:absolute;border-radius:50%;border:1px solid rgba(var(--a),.14);animation:br 4.8s ease-in-out infinite}
.rings i:nth-child(1){inset:0}.rings i:nth-child(2){inset:7%;border-color:rgba(var(--a),.24);animation-delay:.4s}
.rings i:nth-child(3){inset:14%;border-color:rgba(var(--a),.36);animation-delay:.8s}.rings i:nth-child(4){inset:21%;border:1.5px solid rgba(var(--a),.6);background:rgba(var(--a),.05);animation-delay:1.2s}
form,.rings{z-index:1}.bgm{position:fixed;inset:0;opacity:.75;pointer-events:none}.bgm::after{content:"";position:absolute;inset:0;background:radial-gradient(ellipse 75% 70% at 50% 50%,rgba(38,37,35,0) 45%,rgba(216,189,148,.14) 85%,rgba(216,189,148,.28) 100%)}.bg-ping{transform-origin:720px 700px;animation:bgp 2.6s ease-out infinite}@keyframes bgp{from{transform:scale(1);opacity:.7}to{transform:scale(9);opacity:0}}
@keyframes br{0%,100%{transform:scale(1);opacity:.6}50%{transform:scale(1.045);opacity:1}}
form{position:relative;width:min(400px,100%);display:flex;flex-direction:column;gap:16px;padding:32px;border:1px solid rgba(255,255,255,.12);border-radius:28px;background:var(--panel);backdrop-filter:blur(12px);animation:up .6s cubic-bezier(.22,1,.36,1)}
@keyframes up{from{opacity:0;transform:translateY(20px)}to{opacity:1;transform:none}}
.brand{display:flex;align-items:center;gap:10px;font-size:20px;font-weight:500}
h1{margin:0;font-weight:300;font-size:36px;line-height:1.2}
label{display:flex;flex-direction:column;gap:6px;font-size:14px;color:var(--muted)}
input{font:inherit;font-size:17px;color:var(--fg);background:rgba(255,255,255,.03);border:1px solid rgba(255,255,255,.12);border-radius:14px;min-height:52px;padding:0 16px;direction:ltr}
input:focus{outline:none;border-color:var(--acc)}
button{font:inherit;font-size:17px;font-weight:500;min-height:54px;border-radius:999px;border:1.5px solid var(--acc);background:rgba(var(--a),.08);color:var(--acc);cursor:pointer}
button:hover{background:rgba(var(--a),.2)}button:disabled{opacity:.45;cursor:not-allowed}
.msg{margin:0;font-size:14px;color:var(--bad)}
:focus-visible{outline:2px solid var(--acc);outline-offset:3px}
@media (prefers-reduced-motion:reduce){*{animation:none!important}}
</style></head><body>
<div class="bgm" aria-hidden="true"><svg viewBox="0 0 1440 900" preserveAspectRatio="xMidYMid slice" width="100%" height="100%"><defs><pattern id="bgd" width="22" height="22" patternUnits="userSpaceOnUse"><circle cx="11" cy="11" r="1.6" fill="#EDE6DA" fill-opacity=".12"></circle></pattern><radialGradient id="bgfade"><stop offset="0" stop-color="#fff"></stop><stop offset=".7" stop-color="#fff" stop-opacity=".6"></stop><stop offset="1" stop-color="#fff" stop-opacity="0"></stop></radialGradient><mask id="bgm"><ellipse cx="720" cy="560" rx="680" ry="340" fill="url(#bgfade)"></ellipse></mask></defs><rect width="1440" height="900" fill="url(#bgd)" mask="url(#bgm)"></rect><path d="M720 700 Q640.0 590 560 780" fill="none" stroke="#D8BD94" stroke-opacity=".22" stroke-dasharray="3 5"></path><circle cx="560" cy="780" r="4" fill="#D8BD94" fill-opacity=".5"></circle><text x="560" y="768" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".45">جدة</text><path d="M720 700 Q770.0 540 820 650" fill="none" stroke="#D8BD94" stroke-opacity=".22" stroke-dasharray="3 5"></path><circle cx="820" cy="650" r="4" fill="#D8BD94" fill-opacity=".5"></circle><text x="820" y="638" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".45">الدمام</text><path d="M720 700 Q795.0 525 870 635" fill="none" stroke="#D8BD94" stroke-opacity=".22" stroke-dasharray="3 5"></path><circle cx="870" cy="635" r="4" fill="#D8BD94" fill-opacity=".5"></circle><text x="870" y="623" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".45">البحرين</text><path d="M720 700 Q880.0 590 1040 700" fill="none" stroke="#D8BD94" stroke-opacity=".22" stroke-dasharray="3 5"></path><circle cx="1040" cy="700" r="4" fill="#D8BD94" fill-opacity=".5"></circle><text x="1040" y="688" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".45">دبي</text><path d="M720 700 Q510.0 360 300 470" fill="none" stroke="#D8BD94" stroke-opacity=".22" stroke-dasharray="3 5"></path><circle cx="300" cy="470" r="4" fill="#D8BD94" fill-opacity=".5"></circle><text x="300" y="458" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".45">فرانكفورت</text><circle cx="720" cy="700" r="6" fill="#D8BD94"></circle><circle cx="720" cy="700" r="6" fill="none" stroke="#D8BD94" class="bg-ping"></circle><text x="720" y="684" text-anchor="middle" font-size="12" fill="#D8BD94" fill-opacity=".55">الرياض</text><path d="M0 820 L0 814 L20 820 L40 814 L60 820 L80 802 L100 820 L120 814 L140 820 L160 814 L180 820 L200 814 L220 820 L240 802 L260 820 L280 814 L300 820 L320 814 L340 820 L360 814 L380 820 L400 802 L420 820 L440 814 L460 820 L480 814 L500 820 L520 814 L540 820 L560 802 L580 820 L600 814 L620 820 L640 814 L660 820 L680 814 L700 820 L720 802 L740 820 L760 814 L780 820 L800 814 L820 820 L840 814 L860 820 L880 802 L900 820 L920 814 L940 820 L960 814 L980 820 L1000 814 L1020 820 L1040 802 L1060 820 L1080 814 L1100 820 L1120 814 L1140 820 L1160 814 L1180 820 L1200 802 L1220 820 L1240 814 L1260 820 L1280 814 L1300 820 L1320 814 L1340 820 L1360 802 L1380 820 L1400 814 L1420 820 L1440 814" fill="none" stroke="#D8BD94" stroke-opacity=".25" stroke-width="1.5"></path><text x="60" y="680" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">ping 1.1.1.1  time=9.4 ms</text><text x="60" y="700" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">ping 1.1.1.1  time=9.1 ms</text><text x="60" y="720" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">dig playstation.com  @1.1.1.1  12 ms</text><text x="60" y="740" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">GET /__down?bytes=25000000  200</text><text x="60" y="760" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">RSRP -92 dBm  SINR 20 dB  n78</text><text x="60" y="780" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">traceroute me-south-1  hops=7</text><text x="60" y="800" text-anchor="start" direction="ltr" font-size="11" fill="#EDE6DA" fill-opacity=".09" font-family="ui-monospace, monospace">upload 84.2 Mbps  jitter 3 ms</text></svg></div>
<div class="rings" aria-hidden="true"><i></i><i></i><i></i><i></i></div>
<form method="post" action="/__login" autocomplete="on">
<div class="brand"><img src="/assets/icon.svg" alt="" width="36" height="36"> بِنقة</div>
<h1>الدخول للموقع</h1>
<label>اسم المستخدم<input name="u" autocomplete="username" required autofocus></label>
<label>الرقم السري<input name="p" type="password" autocomplete="current-password" required></label>
${msg ? `<p class="msg" role="alert">${esc(msg)}</p>` : ''}
<button type="submit">دخول</button>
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
    const WRONG = 'اسم المستخدم أو الرقم السري غلط.';
    let f = await getFails(env, ip);
    // موقوف: نرد بنفس رسالة الغلط بدون ما نوضح إنه موقوف أو كم باقي، وما نمدد الوقت
    if (f.until > now) return page({ msg: WRONG });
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
    await putFails(env, ip, f.count >= MAX_TRIES ? { count: 0, until: now + LOCK_SECONDS } : f);
    return page({ msg: WRONG });
  }

  if (await validSession(request, env)) {
    const res = await next();
    return res;
  }

  if (url.pathname.startsWith('/api/')) return new Response('unauthorized', { status: 401 });
  return page();
}
