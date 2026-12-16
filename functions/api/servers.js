// قائمة سيرفرات Speedtest (Ookla) داخل السعودية حسب المدينة — يُستدعى من موقع بِنقة
const TERMS = {
  riyadh: ['Riyadh'],
  dammam: ['Dammam', 'Khobar', 'Dhahran'],
  jeddah: ['Jeddah', 'Jiddah', 'Makkah']
};

export async function onRequestGet({ request }) {
  const city = new URL(request.url).searchParams.get('city') || 'riyadh';
  const terms = TERMS[city] || TERMS.riyadh;
  const out = []; const seen = new Set();
  for (const t of terms) {
    try {
      const r = await fetch(`https://www.speedtest.net/api/js/servers?engine=js&https_functional=true&limit=40&search=${encodeURIComponent(t)}`, {
        headers: { 'User-Agent': 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15', Referer: 'https://www.speedtest.net/' },
        cf: { cacheTtl: 3600, cacheEverything: true }
      });
      if (!r.ok) continue;
      for (const d of await r.json()) {
        if (String(d.cc || '').toUpperCase() !== 'SA' || !d.host || seen.has(d.host)) continue;
        seen.add(d.host);
        out.push({ id: d.id, host: d.host, name: d.name, sponsor: d.sponsor });
      }
    } catch { /* نكمل بالكلمة اللي بعدها */ }
  }
  return Response.json(out, { headers: { 'cache-control': 'public, max-age=1800' } });
}
