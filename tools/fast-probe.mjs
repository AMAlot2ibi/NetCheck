const html = await (await fetch('https://fast.com/')).text();
const js = html.match(/src="(\/app-[^"]+\.js)"/)?.[1];
const code = await (await fetch('https://fast.com' + js)).text();
const token = code.match(/token:"([a-zA-Z0-9]+)"/)?.[1];
const base = `https://api.fast.com/netflix/speedtest/v2?https=true&token=${token}&urlCount=5`;
for (const origin of ['https://pingah.pages.dev', 'https://fast.com', 'null']) {
  const r = await fetch(base, { headers: { Origin: origin } });
  console.log(`origin ${origin}: ${r.status} ACAO=${r.headers.get('access-control-allow-origin')} vary=${r.headers.get('vary')}`);
}
const o = await fetch(base, { method: 'OPTIONS', headers: { Origin: 'https://pingah.pages.dev', 'Access-Control-Request-Method': 'GET' } });
console.log('OPTIONS', o.status, o.headers.get('access-control-allow-origin'));
const jp = await fetch(base + '&callback=cb');
console.log('jsonp', jp.status, (await jp.text()).slice(0, 40));
// هل الروابط مربوطة بالـ IP؟ نشوف شكلها
const j = await (await fetch(base)).json();
console.log('url sample:', j.targets[0].url.replace(/t=[^&]+/, 't=…'));
console.log('code mentions:', (code.match(/api\.fast\.com[^"']{0,80}/g) || []).slice(0, 3));
