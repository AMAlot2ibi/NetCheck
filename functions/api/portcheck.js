// هل البورت يوصل من الإنترنت؟ نفحص عنوان صاحب الطلب نفسه بس، عشان ما يصير الموقع أداة فحص لعناوين الناس
import { connect } from 'cloudflare:sockets';
const v4 = (s) => { const p = String(s || '').split('.'); return p.length === 4 && p.every(x => /^\d{1,3}$/.test(x) && +x < 256); };
const reserved = (ip) => { const [a, b] = ip.split('.').map(Number); return a === 0 || a === 10 || a === 127 || a >= 224 || (a === 100 && b >= 64 && b < 128) || (a === 169 && b === 254) || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168); };
const no = (error, status = 400) => Response.json({ error }, { status, headers: { 'cache-control': 'no-store' } });

async function probe(hostname, port) {
  let s, t;
  try {
    s = connect({ hostname, port }); s.closed.catch(() => {});
    await Promise.race([s.opened, new Promise((_, r) => { t = setTimeout(() => r(new Error('timeout')), 4000); })]);
    return true;
  } catch { return false; } finally { clearTimeout(t); try { s?.close().catch(() => {}); } catch {} }
}

export async function onRequestPost({ request, data }) {
  if (!data.user) return no('سجّل دخول أول.', 401);
  if (new URL(request.url).origin !== request.headers.get('origin')) return no('طلب غير مسموح.', 403);
  let b; try { b = await request.json(); } catch { return no('طلب غير صحيح.'); }
  const ports = [...new Set((Array.isArray(b.ports) ? b.ports : []).map(Number))].filter(p => Number.isInteger(p) && p > 0 && p < 65536 && p !== 25).slice(0, 20);
  if (!ports.length) return no('ما فيه بورتات للفحص.');
  let ip = request.headers.get('cf-connecting-ip') || '';
  if (!v4(ip)) { // متصل بـ IPv6: ما نقدر نثبت الـ IPv4 حقه، فنقبله من المدير بس
    if (!data.user.admin) return no('اتصالك بالموقع عن طريق IPv6، والفحص من الإنترنت يحتاج IPv4.');
    ip = String(b.ip || '');
  }
  if (!v4(ip) || reserved(ip)) return no('ما قدرنا نعرف عنوانك العام.');
  const results = {}; const q = [...ports];
  await Promise.all(Array.from({ length: 5 }, async () => { while (q.length) { const p = q.shift(); results[p] = await probe(ip, p); } }));
  return Response.json({ results }, { headers: { 'cache-control': 'no-store' } });
}
