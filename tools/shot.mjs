import { chromium } from 'playwright';
const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1280, height: 900 } });
await ctx.addInitScript(() => {
  const X = (o) => '<?xml version="1.0" encoding="UTF-8"?><response>' + Object.entries(o).map(([k, v]) => `<${k}>${v}</${k}>`).join('') + '</response>';
  let t = 0;
  const R = (p) => {
    t++; const j = (n) => (Math.sin(t / 3) * n).toFixed(0);
    if (p === '/api/device/signal') return X({ band: '20MHz@1650(B3) 100MHz@636666(N78)', rsrp: `${-92 + +j(2)}dBm`, sinr: `${18 + +j(1)}dB`, rsrq: '-11dB', rssi: '-63dBm', pci: '214', cell_id: '35781122', tac: '0x2B5A', cqi0: '11', dl_mcs: 'mcsDownCarrier1Code0:22 mcsDownCarrier1Code1:0', nrrsrp: '-88dBm', nrsinr: '21dB' });
    if (p === '/api/device/seccellinfo') return X({ nrseccell_list: '636666,n78,100MHz,412,-88,-11,-60,21;627264,n78,40MHz,412,-95,-13,-66,14', nrcqi0: '13', nrdlmcs: '24', nrbler: '2', nrrank: '4' });
    if (p === '/api/net/current-plmn') return X({ FullName: 'Mobily', ShortName: 'Mobily', Numeric: '42003' });
    if (p === '/api/monitoring/status') return X({ CurrentNetworkTypeEx: '111' });
    if (p === '/api/user/state-login') return X({ State: '0' });
    if (p === '/api/net/net-mode') return X({ NetworkMode: '00', LTEBand: '7FFFFFFFFFFFFFFF', NetworkBand: '3FFFFFFF' });
    return '<?xml version="1.0" encoding="UTF-8"?><error><code>100002</code></error>';
  };
  const H = { hello: { version: '1.0.5' }, detect: [{ ip: '192.168.8.1', hilink: true, name: 'ZOWEE 5G' }], hasSaved: true, autoLogin: true, state: true, login: { ok: true } };
  window.chrome = { runtime: { lastError: undefined, sendMessage: (id, msg, cb) => setTimeout(() => {
    if (msg.cmd === 'get') return cb({ data: R(msg.args.path) });
    if (msg.cmd in H) return cb({ data: H[msg.cmd] });
    cb({ error: 'x', code: 'X' });
  }, 15) } };
});
const p = await ctx.newPage(); const logs = []; p.on('pageerror', e => logs.push('PAGEERROR ' + e.message));
await p.goto('http://localhost:8000/', { waitUntil: 'networkidle' }); await p.waitForTimeout(1500);
await p.screenshot({ path: 'shots/bg.png', clip: { x: 0, y: 500, width: 640, height: 400 } });
await p.click('.tabs a[data-tab="router"]'); await p.waitForTimeout(3000);
const c = await p.$('#cSig'); console.log('SIG', !!c);
if (c) { await c.scrollIntoViewIfNeeded(); await p.waitForTimeout(7000); await c.screenshot({ path: 'shots/signal.png' }); }
await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(1200);
if (c) await c.screenshot({ path: 'shots/signal-phone.png' });
await p.setViewportSize({ width: 1280, height: 900 });
await p.click('.tabs a[data-tab="load"]'); await p.waitForTimeout(800);
await p.click('#loadStart'); await p.waitForTimeout(35000);
await p.screenshot({ path: 'shots/load.png' });
console.log('LOADSRV', await p.$eval('#loadSrv', e => e.textContent));
console.log(logs.join('\n'));
await b.close();
