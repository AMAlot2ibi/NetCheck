const ORIGIN = 'https://pingah.pages.dev';
const seen = new Set();
for (const term of ['Riyadh', 'Dammam', 'Khobar', 'Dhahran', 'Jeddah', 'Makkah', 'Madinah', 'Saudi']) {
  const r = await fetch(`https://www.speedtest.net/api/js/servers?engine=js&https_functional=true&limit=50&search=${term}`, { headers: { 'User-Agent': 'Mozilla/5.0', Referer: 'https://www.speedtest.net/' } });
  for (const d of await r.json()) {
    if (String(d.cc).toUpperCase() !== 'SA' || seen.has(d.host)) continue; seen.add(d.host);
    let acao = 'ERR';
    try { const x = await fetch(`https://${d.host}/hello`, { headers: { Origin: ORIGIN }, signal: AbortSignal.timeout(6000) }); acao = x.headers.get('access-control-allow-origin'); } catch (e) { acao = 'ERR ' + (e.cause?.code || e.name); }
    console.log(`${acao === ORIGIN || acao === '*' ? 'OK ' : 'NO '} ${d.name.padEnd(10)} ${d.sponsor.padEnd(32)} ${d.host}  [${acao}]`);
  }
}
