const ORIGIN = 'https://pingah.pages.dev';
const html = await (await fetch('https://fast.com/')).text();
const js = html.match(/src="(\/app-[^"]+\.js)"/)?.[1];
console.log('app js:', js);
const code = await (await fetch('https://fast.com' + js)).text();
const token = code.match(/token:"([a-zA-Z0-9]+)"/)?.[1];
console.log('token found:', !!token, token?.length);
const api = `https://api.fast.com/netflix/speedtest/v2?https=true&token=${token}&urlCount=5`;
const r = await fetch(api, { headers: { Origin: ORIGIN } });
console.log('api status', r.status, 'ACAO', r.headers.get('access-control-allow-origin'));
const j = await r.json();
console.log('client', JSON.stringify(j.client));
for (const t of j.targets) {
  const u = t.url;
  const g = await fetch(u.replace('/speedtest?', '/speedtest/range/0-200000?'), { headers: { Origin: ORIGIN } });
  const b = await g.arrayBuffer();
  const p = await fetch(u, { method: 'POST', headers: { Origin: ORIGIN, 'Content-Type': 'application/octet-stream' }, body: new Uint8Array(100000) });
  const o = await fetch(u, { method: 'OPTIONS', headers: { Origin: ORIGIN, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type' } });
  console.log(`${t.location.city},${t.location.country} GET ${g.status} ${b.byteLength}B ACAO=${g.headers.get('access-control-allow-origin')} | POST ${p.status} ACAO=${p.headers.get('access-control-allow-origin')} | OPTIONS ${o.status} ACAO=${o.headers.get('access-control-allow-origin')} ACAH=${o.headers.get('access-control-allow-headers')}`);
}
