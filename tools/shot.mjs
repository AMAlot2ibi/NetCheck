import { chromium } from 'playwright';
const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1280, height: 900 } });
await ctx.addInitScript(() => {
  const X = (o) => '<?xml version="1.0" encoding="UTF-8"?><response>' + Object.entries(o).map(([k, v]) => `<${k}>${v}</${k}>`).join('') + '</response>';
  const R = (p) => {
    if (p === '/api/device/signal') return X({ band: '20MHz@1650(B3) 100MHz@636666(N78)', rsrp: '-92dBm', sinr: '18dB', rsrq: '-11dB', rssi: '-63dBm', pci: '214', cell_id: '35781122', tac: '0x2B5A', cqi0: '11', dl_mcs: '22', nrrsrp: '-88dBm', nrsinr: '21dB', nei_cellid: 'No1:46No2:47' });
    if (p === '/api/device/seccellinfo') return X({ nrseccell_list: '636666,n78,100MHz,412,-88,-11,-60,21;627264,n78,40MHz,412,-95,-13,-66,14' });
    if (p === '/api/net/current-plmn') return X({ FullName: 'Mobily', Numeric: '42003' });
    if (p === '/api/monitoring/status') return X({ CurrentNetworkTypeEx: '111' });
    if (p === '/api/net/net-mode') return X({ NetworkMode: '00', LTEBand: '7FFFFFFFFFFFFFFF' });
    if (p === '/api/net/lock-freq') return '<?xml version="1.0" encoding="UTF-8"?><response><lte_info><lock_mode>3</lock_mode><freq_infos></freq_infos><all_bands>1,3,7,8,20,28,38,40,41,42</all_bands></lte_info><nr_info><lock_mode>3</lock_mode><freq_infos></freq_infos><all_bands>1,3,28,41,77,78,79</all_bands></nr_info></response>';
    if (p === '/api/net/lte-band-info') return X({ supported_lte_band_list: '20080000C5' });
    if (p === '/api/net/neighbor-cell-info') return '<?xml version="1.0" encoding="UTF-8"?><response><cells><cell><earfcn>1650</earfcn><pci>215</pci><rsrp>-101</rsrp></cell><cell><earfcn>3050</earfcn><band>7</band><pci>88</pci><rsrp>-104</rsrp></cell></cells></response>';
    return '<?xml version="1.0" encoding="UTF-8"?><error><code>100002</code></error>';
  };
  window.__posts = [];
  const H = { hello: { version: '1.0.5' }, detect: [{ ip: '192.168.8.1', hilink: true, name: 'ZOWEE 5G CPE' }], hasSaved: true, autoLogin: true, state: true };
  window.chrome = { runtime: { lastError: undefined, sendMessage: (id, msg, cb) => setTimeout(() => {
    if (msg.cmd === 'get') return cb({ data: R(msg.args.path) });
    if (msg.cmd === 'post') { window.__posts.push(msg.args.path + ' ' + msg.args.body); return cb({ data: '<response>OK</response>' }); }
    if (msg.cmd in H) return cb({ data: H[msg.cmd] });
    cb({ error: 'x', code: 'X' });
  }, 15) } };
});
const p = await ctx.newPage(); const logs = []; p.on('pageerror', e => logs.push('PAGEERROR ' + e.message));
p.on('dialog', d => d.accept());
await p.goto('http://localhost:8000/#router', { waitUntil: 'networkidle' }); await p.waitForTimeout(1200);
await p.click('.tabs a[data-tab="router"]'); await p.waitForTimeout(5000);
await (await p.$('#rConn')).screenshot({ path: 'shots/conn.png' });
const bc = await p.$('#cBands'); await bc.scrollIntoViewIfNeeded(); await p.waitForTimeout(800);
await bc.screenshot({ path: 'shots/bands.png' });
// اختيار باند: B3 فقط (نشيل B1 لو مختار) ونستنى التطبيق التلقائي
await p.click('.band-row[data-nr="0"][data-b="8"]'); await p.waitForTimeout(3500);
console.log('POSTS', JSON.stringify(await p.evaluate(() => window.__posts)));
await p.click('.ch[data-i="0"] .ch-head'); await p.waitForTimeout(500);
await (await p.$('#cBands')).screenshot({ path: 'shots/bands-open.png' });
await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(1000);
await (await p.$('#rConn')).screenshot({ path: 'shots/conn-phone.png' });
await (await p.$('#cBands')).screenshot({ path: 'shots/bands-phone.png' });
console.log(logs.join('\n'));
await b.close();
