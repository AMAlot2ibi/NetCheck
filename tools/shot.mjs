import { chromium } from 'playwright';
const b = await chromium.launch(); const ctx = await b.newContext({ viewport: { width: 1280, height: 900 } });
// نحاكي إضافة قديمة (1.0.3) عشان نشوف التنبيه
await ctx.addInitScript(() => { window.chrome = { runtime: { lastError: undefined, sendMessage: (id, msg, cb) => setTimeout(() => cb(msg.cmd === 'hello' ? { data: { version: '1.0.3' } } : { error: 'x', code: 'X' }), 20) } }; });
const p = await ctx.newPage(); const logs = []; p.on('pageerror', e => logs.push('PAGEERROR ' + e.message));
await p.goto('http://localhost:8000/', { waitUntil: 'networkidle' }); await p.waitForTimeout(2000);
await p.screenshot({ path: 'shots/top.png', clip: { x: 0, y: 0, width: 1280, height: 200 } });
await p.click('#extUpdate'); await p.waitForTimeout(2000);
await p.screenshot({ path: 'shots/router.png' });
await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(800);
await p.screenshot({ path: 'shots/phone.png', clip: { x: 0, y: 0, width: 390, height: 260 } });
console.log('VISIBLE', await p.$eval('#extUpdate', e => !e.hidden && e.textContent.trim()));
console.log(logs.join('\n'));
await b.close();
