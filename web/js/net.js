// محركات القياس من المتصفح (Cloudflare speed + AWS ping + DNS عبر HTTPS)
const CF = 'https://speed.cloudflare.com';

export const median = (a) => { if (!a.length) return null; const s = [...a].sort((x, y) => x - y); const m = s.length >> 1; return s.length % 2 ? s[m] : (s[m - 1] + s[m]) / 2; };
export const jitterOf = (a) => a.length < 2 ? null : a.slice(1).reduce((t, v, i) => t + Math.abs(v - a[i]), 0) / (a.length - 1);
export const sleep = (ms) => new Promise(r => setTimeout(r, ms));

/** زمن الطلب بدقة: نستخدم Resource Timing إذا السيرفر يسمح، وإلا الفرق الزمني */
async function timedFetch(url, opts = {}, timeout = 2500) {
  const ctl = new AbortController(); const to = setTimeout(() => ctl.abort(), timeout);
  const u = url + (url.includes('?') ? '&' : '?') + 'r=' + Math.random().toString(36).slice(2);
  const t0 = performance.now();
  try {
    const res = await fetch(u, { cache: 'no-store', signal: ctl.signal, ...opts });
    if (opts.mode !== 'no-cors') await res.arrayBuffer();
    const t1 = performance.now();
    const e = performance.getEntriesByName(u).pop();
    if (e && e.responseStart > 0 && e.requestStart > 0) return e.responseStart - e.requestStart;
    return t1 - t0;
  } catch { return null; } finally { clearTimeout(to); }
}

export const cfPing = () => timedFetch(`${CF}/__down?bytes=0`);

/** سيرفر الفحص: Cloudflare افتراضياً، أو سيرفر Speedtest (Ookla) يختاره المستخدم */
export const CLOUDFLARE = {
  kind: 'cf', label: 'Cloudflare',
  ping: () => cfPing(),
  down: (r) => `${CF}/__down?bytes=50000000&r=${r}`,
  up: () => `${CF}/__up`
};
export function ooklaServer(s) {
  const base = `https://${s.host}`;
  return {
    kind: 'ookla', label: `${s.sponsor} · ${s.name}`, host: s.host, sponsor: s.sponsor, name: s.name,
    // طلب عادي (CORS): السيرفر اللي ما يسمح للمتصفح ما يرد هنا، فما يطلع في القائمة
    ping: () => timedFetch(`${base}/hello`),
    down: (r) => `${base}/download?size=25000000&nocache=${r}`,
    up: (r) => `${base}/upload?nocache=${r}`
  };
}

/** سيرفر FAST.com (Netflix Open Connect): الروابط تسمح للمتصفح (CORS *) */
export function fastServer(t) {
  const at = (range) => t.url.replace('/speedtest?', `/speedtest/range/${range}?`);
  return {
    kind: 'fast', label: `FAST · ${t.city}`, city: t.city, country: t.country, host: t.url.split('/')[2],
    ping: () => timedFetch(at('0-0')),
    down: () => at('0-26214400'),
    up: () => t.url,
    at: Date.now()
  };
}
/** مجموعة سيرفرات FAST: التنزيل والرفع يتوزعون عليها زي fast.com، والبنق على الأقرب */
export function fastPool(list) {
  let i = 0; const next = () => list[i++ % list.length];
  return { kind: 'fast', city: list[0].city, host: list[0].host, size: list.length,
    ping: () => list[0].ping(), down: () => next().down(), up: () => next().up() };
}
/** سيرفرات FAST عن طريق دالة الموقع (احتياط لما الإضافة مو موجودة: ممكن تطلع بعيدة) */
export async function fastTargetsViaSite() {
  try { const r = await fetch('api/fast', { cache: 'no-store' }); const j = await r.json(); return j.targets || []; } catch { return []; }
}

/** قائمة سيرفرات Speedtest في مدينة (عن طريق دالة الموقع /api/servers) */
export async function speedtestServers(city) {
  try { const r = await fetch(`api/servers?city=${encodeURIComponent(city)}`, { cache: 'no-store' }); if (!r.ok) return []; return await r.json(); } catch { return []; }
}
export const awsPing = (region) => timedFetch(`https://dynamodb.${region}.amazonaws.com/ping`, { mode: 'no-cors' });

export async function cfMeta() {
  try { const r = await fetch(`${CF}/meta`, { cache: 'no-store' }); return await r.json(); } catch { return null; }
}

/**
 * قياس الإنتاجية الحية: نافذة متحركة ١.٥ ثانية تُحدّث كل ٢٥٠ms.
 * onLive(mbps) للعرض الهادئ، والنتيجة النهائية تستبعد أول ١.٥ ثانية (تسخين).
 */
function meter(onLive) {
  let bytes = 0; const t0 = performance.now(); const hist = [[t0, 0]];
  const iv = setInterval(() => {
    const now = performance.now(); hist.push([now, bytes]);
    while (hist.length > 2 && now - hist[0][0] > 1500) hist.shift();
    const dt = (now - hist[0][0]) / 1000;
    if (dt > 0.2) onLive?.(((bytes - hist[0][1]) * 8) / dt / 1e6);
  }, 250);
  let warmBytes = null, warmT = null;
  return {
    add(n) { bytes += n; const now = performance.now(); if (warmBytes == null && now - t0 > 1500) { warmBytes = bytes; warmT = now; } },
    get bytes() { return bytes; },
    stop() {
      clearInterval(iv); const now = performance.now();
      if (bytes === 0) return null;
      if (warmBytes == null) return (bytes * 8) / ((now - t0) / 1000) / 1e6;
      return ((bytes - warmBytes) * 8) / ((now - warmT) / 1000) / 1e6;
    }
  };
}

export async function download({ seconds = 10, streams = 4, onLive, signal, server = CLOUDFLARE } = {}) {
  const m = meter(onLive); const end = performance.now() + seconds * 1000;
  const worker = async () => {
    while (performance.now() < end && !signal?.aborted) {
      const ctl = new AbortController(); const stop = () => ctl.abort();
      signal?.addEventListener('abort', stop, { once: true });
      const killer = setTimeout(stop, Math.max(0, end - performance.now()));
      try {
        const res = await fetch(server.down(Math.random().toString(36).slice(2)), { cache: 'no-store', signal: ctl.signal });
        if (!res.ok || !res.body) throw new Error('bad');
        const reader = res.body.getReader();
        for (;;) { const { done, value } = await reader.read(); if (done) break; m.add(value.byteLength); }
      } catch { if (!ctl.signal.aborted) await sleep(250); /* السيرفر رفض أو انقطع */ } finally { clearTimeout(killer); }
    }
  };
  await Promise.all(Array.from({ length: streams }, worker));
  return m.stop();
}

export async function upload({ seconds = 8, streams = 3, onLive, signal, server = CLOUDFLARE } = {}) {
  const m = meter(onLive); const end = performance.now() + seconds * 1000;
  const blob = new Blob([new Uint8Array(4 * 1024 * 1024)]);
  const worker = () => new Promise((resolve) => {
    const loop = () => {
      if (performance.now() >= end || signal?.aborted) return resolve();
      const xhr = new XMLHttpRequest(); let sent = 0;
      xhr.open('POST', server.up(Math.random().toString(36).slice(2)));
      xhr.upload.onprogress = (e) => { m.add(e.loaded - sent); sent = e.loaded; };
      xhr.onloadend = () => (sent === 0 ? setTimeout(loop, 250) : loop());
      const killer = setTimeout(() => xhr.abort(), Math.max(0, end - performance.now()));
      xhr.addEventListener('loadend', () => clearTimeout(killer));
      signal?.addEventListener('abort', () => xhr.abort(), { once: true });
      xhr.send(blob);
    };
    loop();
  });
  await Promise.all(Array.from({ length: streams }, worker));
  return m.stop();
}

/** حمل في الخلفية (لاختبار البنق تحت الضغط) */
export function backgroundLoad(kind, seconds, server = CLOUDFLARE) {
  const ctl = new AbortController();
  const p = (kind === 'down' ? download : upload)({ seconds, signal: ctl.signal, server });
  return { done: p, stop: () => ctl.abort() };
}

// مزوّدو DNS عبر HTTPS (JSON). بعض المزوّدين ما يسمحون من المتصفح، ونعرضهم كذا.
export const DNS_PROVIDERS = [
  { name: 'Cloudflare', ip: '1.1.1.1', url: n => `https://cloudflare-dns.com/dns-query?name=${n}&type=A` },
  { name: 'Google', ip: '8.8.8.8', url: n => `https://dns.google/resolve?name=${n}&type=A` },
  { name: 'Quad9', ip: '9.9.9.9', url: n => `https://dns.quad9.net:5053/dns-query?name=${n}&type=A` },
  { name: 'AdGuard', ip: '94.140.14.14', url: n => `https://dns.adguard-dns.com/resolve?name=${n}&type=A` },
  { name: 'NextDNS', ip: '45.90.28.0', url: n => `https://dns.nextdns.io/dns-query?name=${n}&type=A` },
  { name: 'Alibaba', ip: '223.5.5.5', url: n => `https://dns.alidns.com/resolve?name=${n}&type=1` },
  { name: 'Control D', ip: '76.76.2.0', url: n => `https://freedns.controld.com/p0?name=${n}&type=A` }
];
const DOMAINS = ['google.com', 'youtube.com', 'playstation.com', 'callofduty.com', 'whatsapp.net', 'apple.com', 'snapchat.com', 'tiktok.com'];

export async function dnsTest(p) {
  const q = async (name) => {
    const t0 = performance.now();
    try {
      const r = await fetch(p.url(name), { headers: { accept: 'application/dns-json' }, cache: 'no-store' });
      if (!r.ok) return null; await r.text(); return performance.now() - t0;
    } catch { return null; }
  };
  if ((await q('example.com')) == null) return { ...p, ms: null };   // تسخين + تحقق
  const xs = [];
  for (const d of DOMAINS) { const v = await q(d); if (v != null) xs.push(v); }
  return { ...p, ms: median(xs) };
}

// مناطق AWS القريبة من الخليج + أشهر مناطق سيرفرات الألعاب (نعرض بس اللي بنقها 100ms أو أقل)
export const REGIONS = [
  { id: 'me-south-1', name: 'البحرين', lat: 26.07, lng: 50.56 },
  { id: 'me-central-1', name: 'الإمارات', lat: 24.45, lng: 54.38 },
  { id: 'ap-south-1', name: 'مومباي', lat: 19.07, lng: 72.88 },
  { id: 'ap-south-2', name: 'حيدر أباد', lat: 17.39, lng: 78.49 },
  { id: 'eu-central-1', name: 'فرانكفورت', lat: 50.11, lng: 8.68 },
  { id: 'eu-central-2', name: 'زيورخ', lat: 47.37, lng: 8.54 },
  { id: 'eu-south-1', name: 'ميلان', lat: 45.46, lng: 9.19 },
  { id: 'eu-south-2', name: 'إسبانيا', lat: 41.65, lng: -0.88 },
  { id: 'eu-west-3', name: 'باريس', lat: 48.86, lng: 2.35 },
  { id: 'eu-west-2', name: 'لندن', lat: 51.51, lng: -0.13 },
  { id: 'eu-west-1', name: 'أيرلندا', lat: 53.35, lng: -6.26 },
  { id: 'eu-north-1', name: 'ستوكهولم', lat: 59.33, lng: 18.06 },
  { id: 'af-south-1', name: 'كيب تاون', lat: -33.92, lng: 18.42 },
  { id: 'ap-southeast-1', name: 'سنغافورة', lat: 1.35, lng: 103.82 },
  { id: 'us-east-1', name: 'فرجينيا', lat: 38.9, lng: -77.4 }
];
export const PING_LIMIT = 100;

const REGION_HOSTS = (id) => [`https://dynamodb.${id}.amazonaws.com/ping`, `https://ec2.${id}.amazonaws.com/ping`, `https://s3.${id}.amazonaws.com/`];
const okHost = {};
export async function regionPing(id, n = 4) {
  // نختار أول عنوان يرد (التسخين فيه مصافحة TLS)، وبعدها نقيس عليه
  let url = okHost[id];
  if (!url) for (const u of REGION_HOSTS(id)) { if ((await timedFetch(u, { mode: 'no-cors' })) != null) { url = okHost[id] = u; break; } }
  if (!url) return null;
  await timedFetch(url, { mode: 'no-cors' });
  const xs = [];
  for (let i = 0; i < n; i++) { const v = await timedFetch(url, { mode: 'no-cors' }); if (v != null) xs.push(v); }
  return xs.length ? Math.min(...xs) : null;
}
