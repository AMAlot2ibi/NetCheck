// اختيار سيرفر الفحص (مشترك بين «السرعة» و«تحت الضغط»):
// FAST عن طريق الإضافة (نفس سيرفرات fast.com) ← Speedtest الرياض ← Cloudflare
import { PING_LIMIT, CLOUDFLARE, fastServer, fastPool, fastTargetsViaSite, ooklaServer, speedtestServers } from './net.js';
import { ext } from './router.js';

const FAST_CITY = { Riyadh: 'الرياض', Jeddah: 'جدة', Jiddah: 'جدة', Dammam: 'الدمام', 'Al Khobar': 'الخبر', Khobar: 'الخبر', Dhahran: 'الظهران', Makkah: 'مكة', Mecca: 'مكة', Medina: 'المدينة', Manama: 'البحرين', Dubai: 'دبي', Fujairah: 'الفجيرة', 'Kuwait City': 'الكويت', Doha: 'الدوحة', Muscat: 'مسقط', Frankfurt: 'فرانكفورت', Marseille: 'مرسيليا', London: 'لندن', Vienna: 'فيينا' };
export const cityAr = (c) => FAST_CITY[c] || c || '';

const rank = async (objs) => (await Promise.all(objs.map(async o => {
  await o.ping(); const v = [await o.ping(), await o.ping()].filter(n => n != null);
  return { o, ms: v.length ? Math.min(...v) : null };
}))).filter(x => x.ms != null && x.ms <= PING_LIMIT).sort((a, b) => a.ms - b.ms);

let cache = null; // { server, via, at }
export async function getTestServer({ fresh = false } = {}) {
  // روابط Netflix موقّعة ولها مدة، فنعيد الاختيار كل ١٠ دقايق
  if (!fresh && cache && Date.now() - cache.at < 10 * 60e3) return cache;
  let via = '', ts = [];
  try { const r = await ext.call('fastTargets'); ts = r?.targets || []; if (ts.length) via = 'ext'; } catch { /* الإضافة مو موجودة أو قديمة */ }
  if (!ts.length) { ts = await fastTargetsViaSite(); via = 'site'; }
  const seen = new Set();
  const ok = await rank(ts.map(fastServer).filter(o => !seen.has(o.host) && seen.add(o.host)));
  let server;
  if (ok.length) server = fastPool(ok.filter(x => x.ms <= ok[0].ms + 25).map(x => x.o)); // يتوزع على القريبة زي fast.com
  else {
    const best = (await rank((await speedtestServers('riyadh')).slice(0, 12).map(ooklaServer)))[0];
    if (best) { server = best.o; via = 'ookla'; } else { server = CLOUDFLARE; via = 'cf'; }
  }
  cache = { server, via, at: Date.now() };
  announce();
  return cache;
}

/* ---------- مكان واحد للسيرفر: أي تغيير يوصل لكل صفحات الموقع ---------- */
export const currentServer = () => cache;
function announce() {
  document.querySelectorAll('[data-srv]').forEach(el => (el.textContent = `${el.dataset.srv}${serverName(cache.server)}`));
  document.dispatchEvent(new CustomEvent('pingah:server', { detail: cache }));
}
let warming = null;
/** نختار السيرفر أول ما يفتح الموقع عشان كل الصفحات تعرف اسمه */
export const warmTestServer = () => (warming ||= getTestServer().catch(() => null));

/** اسم السيرفر للعرض */
export const serverName = (s) => s.kind === 'fast' ? `FAST · Netflix · ${cityAr(s.city)}`
  : s.kind === 'ookla' ? `Speedtest · ${s.sponsor.split(/[(-]/)[0].trim()} · ${cityAr(s.name)}` : 'Cloudflare';
/** سطر الحقوق */
export const serverCredit = (s) => s.kind === 'fast'
  ? `الاختبار على سيرفرات <b>FAST.com</b> من Netflix (${cityAr(s.city)}). FAST.com وNetflix علامات تجارية لشركة Netflix وجميع الحقوق لهم، وبِنقة موقع شخصي غير تابع لهم.`
  : s.kind === 'ookla' ? `الاختبار على سيرفر <b>Speedtest® by Ookla</b> · ${s.sponsor} (${cityAr(s.name)}). Speedtest علامة تجارية لشركة Ookla وجميع الحقوق لهم.`
  : 'القياس عبر شبكة Cloudflare.';
