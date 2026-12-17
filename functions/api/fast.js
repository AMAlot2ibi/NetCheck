// سيرفرات FAST.com (Netflix Open Connect) — نجيب قائمة أقرب السيرفرات من واجهة Fast
// المتصفح ما يقدر يطلبها مباشرة (Fast تسمح لموقعها فقط)، فنطلبها من هنا ونرجع الروابط.
// القياس نفسه (تنزيل/رفع/بنق) يصير من متصفح المستخدم مباشرة على سيرفرات Netflix.
let TOKEN = null, TOKEN_AT = 0;
const UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15';

async function getToken(force) {
  if (!force && TOKEN && Date.now() - TOKEN_AT < 6 * 3600e3) return TOKEN;
  const html = await (await fetch('https://fast.com/', { headers: { 'User-Agent': UA } })).text();
  const js = html.match(/src="(\/app-[^"]+\.js)"/)?.[1];
  if (!js) throw new Error('no app js');
  const code = await (await fetch('https://fast.com' + js, { headers: { 'User-Agent': UA } })).text();
  const t = code.match(/token:"([a-zA-Z0-9]+)"/)?.[1];
  if (!t) throw new Error('no token');
  TOKEN = t; TOKEN_AT = Date.now();
  return t;
}

async function targets(force) {
  const token = await getToken(force);
  const r = await fetch(`https://api.fast.com/netflix/speedtest/v2?https=true&token=${token}&urlCount=5`, {
    headers: { 'User-Agent': UA, Origin: 'https://fast.com', Referer: 'https://fast.com/' }
  });
  if (!r.ok) throw Object.assign(new Error('api ' + r.status), { status: r.status });
  return r.json();
}

export async function onRequestGet() {
  try {
    let j;
    try { j = await targets(false); } catch (e) { j = await targets(true); } // التوكن تغيّر؟ نجيب الجديد
    const out = (j.targets || []).map(t => ({ url: t.url, city: t.location?.city?.trim() || '', country: t.location?.country || '' }));
    return Response.json({ targets: out, client: { city: j.client?.location?.city || '', country: j.client?.location?.country || '' } }, { headers: { 'cache-control': 'no-store' } });
  } catch (e) {
    return Response.json({ targets: [], error: String(e.message || e) }, { status: 502, headers: { 'cache-control': 'no-store' } });
  }
}
