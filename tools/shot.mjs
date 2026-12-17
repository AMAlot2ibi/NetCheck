import { chromium } from 'playwright';
const b = await chromium.launch(); const p = await b.newPage({ viewport: { width: 1280, height: 900 } });
await p.goto('http://localhost:8000/', { waitUntil: 'networkidle' }); await p.waitForTimeout(1200);
await p.click('.tabs a[data-tab="map"]'); await p.waitForTimeout(5000);
await (await p.$('.map-wrap')).screenshot({ path: 'shots/map.png' });
await p.setViewportSize({ width: 390, height: 844 }); await p.waitForTimeout(1500);
await (await p.$('#dcMap')).screenshot({ path: 'shots/map-phone.png' });
await b.close();
