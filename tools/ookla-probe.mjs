// يفحص: هل سيرفرات Speedtest تسمح للمتصفح (CORS) أو عبر WebSocket من موقع بِنقة؟
import WebSocket from 'ws';
const ORIGIN = 'https://pingah.pages.dev';
const hosts = process.argv.slice(2);
const t = (ms) => new Promise(r => setTimeout(r, ms));
for (const host of hosts) {
  console.log(`\n=== ${host}`);
  for (const path of ['/hello', '/download?size=100000', '/upload']) {
    try {
      const r = await fetch(`https://${host}${path}`, { method: path === '/upload' ? 'POST' : 'GET', body: path === '/upload' ? 'x'.repeat(1000) : undefined, headers: { Origin: ORIGIN } });
      const b = await r.arrayBuffer();
      console.log(`HTTP ${path}: ${r.status} bytes=${b.byteLength} ACAO=${r.headers.get('access-control-allow-origin')}`);
    } catch (e) { console.log(`HTTP ${path}: ERR ${e.cause?.code || e.message}`); }
  }
  try {
    const r = await fetch(`https://${host}/upload`, { method: 'OPTIONS', headers: { Origin: ORIGIN, 'Access-Control-Request-Method': 'POST', 'Access-Control-Request-Headers': 'content-type' } });
    console.log(`HTTP OPTIONS /upload: ${r.status} ACAO=${r.headers.get('access-control-allow-origin')} ACAM=${r.headers.get('access-control-allow-methods')}`);
  } catch (e) { console.log('OPTIONS ERR', e.message); }
  for (const wsPath of ['/ws', '/ws?', '/']) {
    await new Promise((resolve) => {
      const ws = new WebSocket(`wss://${host}${wsPath}`, { origin: ORIGIN, handshakeTimeout: 5000 });
      const log = []; let dl = 0; const timer = setTimeout(() => { ws.terminate(); resolve(); }, 8000);
      ws.on('open', async () => {
        log.push('open'); ws.send('HI'); await t(500); ws.send(`PING ${Date.now()}`); await t(500); ws.send('DOWNLOAD 200000'); await t(1500);
        ws.send('UPLOAD 100000 0'); ws.send(Buffer.alloc(100000 - 'UPLOAD 100000 0\n'.length, 65)); await t(1500);
        console.log(`WS ${wsPath}: ${log.join(' | ')} | downloaded=${dl}`); clearTimeout(timer); ws.close(); resolve();
      });
      ws.on('message', (d, bin) => { const s = bin ? `<bin ${d.length}>` : d.toString().slice(0, 60); if (bin || /^DOWNLOAD/.test(s)) dl += d.length; if (log.length < 8) log.push(s.trim()); });
      ws.on('error', (e) => { console.log(`WS ${wsPath}: ERR ${e.message}`); clearTimeout(timer); resolve(); });
      ws.on('unexpected-response', (q, r) => { console.log(`WS ${wsPath}: HTTP ${r.statusCode}`); clearTimeout(timer); resolve(); });
    });
  }
}
