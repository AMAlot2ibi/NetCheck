// البنق تحت الضغط + مراقبة البنق + DNS + مراكز البيانات
import { getTestServer, serverName, currentServer } from './test-server.js';
import { cfPing, awsPing, backgroundLoad, median, sleep, DNS_PROVIDERS, dnsTest, REGIONS, regionPing, PING_LIMIT } from './net.js';
import { SmoothNumber } from './motion.js';
import { pref } from './store.js';

const $ = (id) => document.getElementById(id);
const ms = (v) => (v == null ? '—' : `${Math.round(v)} ms`);

/* ---------- البنق تحت الضغط ---------- */
export function initLoad() {
  const btn = $('loadStart'); let busy = false; let srv = null;
  const setBar = (id, v, max) => { $(id).style.width = v == null ? '0' : `${Math.min(100, (v / max) * 100)}%`; };
  const sample = async (secs, warm = 1200) => {
    await sleep(warm); const xs = []; const end = performance.now() + secs * 1000;
    while (performance.now() < end) { const v = await (srv ? srv.ping() : cfPing()); if (v != null) xs.push(v); await sleep(200); }
    return median(xs);
  };
  const grade = (inc) => {
    if (inc < 5) return ['A+', 'ممتاز جداً', 'البنق ما تأثر تقريباً. مثالي للألعاب حتى لو أحد يحمّل.'];
    if (inc < 30) return ['A', 'ممتاز', 'زيادة بسيطة ما تحس فيها في اللعب.'];
    if (inc < 60) return ['B', 'جيد', 'زيادة ملحوظة وقت التحميل، بس اللعب يمشي.'];
    if (inc < 200) return ['C', 'متوسط', 'وقت التحميل بتحس بلاق. فعّل QoS في الراوتر إذا يدعمه.'];
    if (inc < 400) return ['D', 'ضعيف', 'التحميل يخرب اللعب. حدّد سرعة التحميل أو فعّل QoS.'];
    return ['F', 'سيئ', 'البنق ينفجر تحت الضغط. الخط أو الراوتر يحتاج ضبط.'];
  };
  btn.addEventListener('click', async () => {
    if (busy) return; busy = true; btn.disabled = true; $('loadGrade').hidden = true;
    ['vIdle', 'vDown', 'vUp'].forEach(i => ($(i).textContent = '—')); ['bIdle', 'bDown', 'bUp'].forEach(i => setBar(i, null, 1));
    try {
      // نفس سيرفر فحص السرعة
      $('loadStatus').textContent = 'نجهّز السيرفر...';
      ({ server: srv } = await getTestServer());
      $('loadStatus').textContent = 'نقيس البنق والخط فاضي...';
      const idle = await sample(4, 0); $('vIdle').textContent = ms(idle);
      $('loadStatus').textContent = 'نحمّل بأقصى سرعة ونقيس البنق...';
      let L = backgroundLoad('down', 9, srv); const dn = await sample(6); L.stop(); await L.done.catch(() => {});
      $('vDown').textContent = ms(dn);
      $('loadStatus').textContent = 'نرفع بأقصى سرعة ونقيس البنق...';
      L = backgroundLoad('up', 9, srv); const up = await sample(6); L.stop(); await L.done.catch(() => {});
      $('vUp').textContent = ms(up);
      const max = Math.max(idle || 0, dn || 0, up || 0, 1) * 1.15;
      setBar('bIdle', idle, max); setBar('bDown', dn, max); setBar('bUp', up, max);
      const inc = Math.max((dn ?? idle) - idle, (up ?? idle) - idle, 0);
      const [g, t, x] = grade(inc);
      $('gLetter').textContent = g; $('gTitle').textContent = `${t} · زيادة ${Math.round(inc)} ms`; $('gText').textContent = x;
      $('loadGrade').hidden = false; $('loadStatus').textContent = '';
    } catch { $('loadStatus').textContent = 'تعذّر الاختبار. تأكد من الاتصال.'; }
    busy = false; btn.disabled = false; btn.textContent = 'أعد الاختبار';
  });
}

/* ---------- مراقبة البنق ---------- */
export function initMonitor() {
  const btn = $('monStart'); const sel = $('monTarget'); const cv = $('monChart');
  sel.value = pref.get('monTarget', 'srv');
  let srv = null, fails = 0;
  // لو تغيّر سيرفر الفحص (من صفحة السرعة) نكمل المراقبة عليه مباشرة
  document.addEventListener('pingah:server', (e) => { srv = e.detail.server; fails = 0; });
  sel.addEventListener('change', () => pref.set('monTarget', sel.value));
  const now = new SmoothNumber($('mNow'), { tau: 0.35 });
  let on = false, data = [], lost = 0, total = 0;

  const draw = () => {
    const dpr = devicePixelRatio || 1; const w = cv.clientWidth, h = cv.clientHeight;
    cv.width = w * dpr; cv.height = h * dpr; const c = cv.getContext('2d'); c.scale(dpr, dpr);
    c.clearRect(0, 0, w, h);
    const pts = data.slice(-120); if (!pts.length) return;
    const valid = pts.filter(v => v != null); const max = Math.max(50, ...valid) * 1.2;
    const avg = valid.reduce((a, b) => a + b, 0) / (valid.length || 1);
    c.strokeStyle = 'rgba(255,255,255,.12)'; c.setLineDash([4, 4]); c.beginPath();
    const ay = h - (avg / max) * (h - 20) - 10; c.moveTo(0, ay); c.lineTo(w, ay); c.stroke(); c.setLineDash([]);
    c.strokeStyle = getComputedStyle(document.documentElement).getPropertyValue('--acc').trim() || '#FF8A3D'; c.lineWidth = 2; c.lineJoin = 'round'; c.beginPath();
    let pen = false;
    pts.forEach((v, i) => {
      const x = (i / 119) * w;
      if (v == null) { pen = false; c.fillStyle = '#FF6B6B'; c.fillRect(x - 1, h - 12, 3, 10); return; }
      const y = h - (v / max) * (h - 20) - 10;
      pen ? c.lineTo(x, y) : c.moveTo(x, y); pen = true;
    });
    c.stroke();
  };

  const loop = async () => {
    while (on) {
      const t = sel.value;
      let v;
      if (t === 'srv') {
        if (!srv) srv = (currentServer() || await getTestServer()).server;
        v = await srv.ping();
        // روابط Netflix لها مدة: لو فشل ٣ مرات ورا بعض نجدد السيرفر
        if (v == null && ++fails >= 3) { fails = 0; srv = (await getTestServer({ fresh: true })).server; } else if (v != null) fails = 0;
      } else v = await awsPing(t);
      total++; if (v == null) lost++;
      data.push(v); if (data.length > 3600) data.shift();
      const valid = data.filter(x => x != null);
      now.set(v ?? undefined);
      $('mAvg').textContent = valid.length ? Math.round(valid.reduce((a, b) => a + b, 0) / valid.length) : '—';
      $('mMax').textContent = valid.length ? Math.round(Math.max(...valid)) : '—';
      $('mLoss').textContent = ((lost / total) * 100).toFixed(1);
      draw(); await sleep(1000);
    }
  };
  btn.addEventListener('click', () => {
    on = !on; btn.textContent = on ? 'إيقاف' : 'ابدأ';
    if (on) { data = []; lost = 0; total = 0; if (sel.value !== 'srv') awsPing(sel.value); loop(); }
  });
  addEventListener('resize', draw);
  document.addEventListener('pingah:theme', draw);
}

/* ---------- DNS ---------- */
export function initDNS() {
  const btn = $('dnsStart'); const list = $('dnsList');
  const render = (rows) => {
    const ok = rows.filter(r => r.ms != null).sort((a, b) => a.ms - b.ms);
    const bad = rows.filter(r => r.ms === null);
    const pend = rows.filter(r => r.ms === undefined);
    const max = Math.max(1, ...ok.map(r => r.ms));
    list.innerHTML = [...ok, ...pend, ...bad].map(r => `
      <li><div><b>${r.name}</b> <span class="ip">${r.ip}</span></div>
      <span class="ms">${r.ms === undefined ? '...' : r.ms === null ? '<span class="muted small">غير متاح من المتصفح</span>' : `${Math.round(r.ms)} ms`}</span>
      ${r.ms ? `<div class="track"><i class="${r === ok[0] ? 'acc' : ''}" style="width:${(r.ms / max) * 100}%"></i></div>` : ''}</li>`).join('');
  };
  btn.addEventListener('click', async () => {
    btn.disabled = true; const rows = DNS_PROVIDERS.map(p => ({ ...p, ms: undefined })); render(rows);
    for (let i = 0; i < rows.length; i++) { rows[i] = await dnsTest(DNS_PROVIDERS[i]); render(rows); }
    btn.disabled = false; btn.textContent = 'أعد المقارنة';
  });
}

/* ---------- مراكز البيانات ---------- */
export function initDataCenters() {
  let map = null; const markers = {};
  const box = $('dcMap'); const view = box.closest('.view');
  const color = (v) => (v == null ? '#777' : v < 50 ? '#9CCB9A' : v < 80 ? '#E8C77A' : '#E39A8F');
  const acc = () => getComputedStyle(document.documentElement).getPropertyValue('--acc').trim() || '#D8BD94';
  const waitLeaflet = async () => { for (let i = 0; i < 60 && !window.L; i++) await sleep(100); return !!window.L; };
  const visible = async () => { for (let i = 0; i < 40 && (view.hidden || !box.offsetWidth); i++) await sleep(50); };
  let building = null;
  const ensureMap = () => building ||= (async () => {
    if (!(await waitLeaflet())) { box.innerHTML = '<p class="muted small map-msg">ما قدرنا نحمّل الخريطة. حدّث الصفحة وجرّب مرة ثانية.</p>'; building = null; return; }
    await visible(); // الخريطة لازم تنبني وهي ظاهرة، وإلا تطلع فاضية
    map = L.map(box, { zoomControl: true, attributionControl: true, worldCopyJump: true }).setView([33, 35], 3);
    // خرائط OpenStreetMap (بدون مفتاح)، نلوّنها داكنة بالـ CSS. لو ما نزلت نحوّل لخرائط Esri الداكنة
    const osm = L.tileLayer('https://tile.openstreetmap.org/{z}/{x}/{y}.png', { minZoom: 2, maxZoom: 8, className: 'osm-dark', attribution: '&copy; OpenStreetMap' });
    let fails = 0, switched = false;
    osm.on('tileerror', () => {
      if (++fails < 4 || switched) return; switched = true; map.removeLayer(osm);
      L.tileLayer('https://server.arcgisonline.com/ArcGIS/rest/services/Canvas/World_Dark_Gray_Base/MapServer/tile/{z}/{y}/{x}', { minZoom: 2, maxZoom: 8, attribution: 'Tiles &copy; Esri' }).addTo(map);
    });
    osm.addTo(map);
    REGIONS.forEach(r => {
      markers[r.id] = L.circleMarker([r.lat, r.lng], { radius: 8, color: acc(), weight: 1.5, fillColor: '#777', fillOpacity: .9 })
        .addTo(map).bindTooltip(r.name, { direction: 'top' });
    });
    new ResizeObserver(() => map.invalidateSize()).observe(box);
    setTimeout(() => map.invalidateSize(), 400);
  })();
  const list = $('dcList'); const note = $('dcNote');
  let measured = false;
  const render = (res) => {
    const rows = REGIONS.map(r => ({ ...r, ms: res[r.id] }));
    // قبل القياس نعرض الكل، بعده نعرض بس اللي ≤ 100ms
    const show = measured ? rows.filter(r => r.ms === undefined || (r.ms != null && r.ms <= PING_LIMIT)) : rows;
    show.sort((a, b) => (a.ms ?? 1e9) - (b.ms ?? 1e9));
    list.innerHTML = show.map(r => `<li><span>${r.name} <span class="muted small" dir="ltr">${r.id}</span></span><span class="ms" style="color:${r.ms != null ? color(r.ms) : 'var(--muted)'}">${r.ms === undefined ? '...' : ms(r.ms)}</span></li>`).join('')
      || '<li><span class="muted">ما في سيرفر بنقه 100ms أو أقل الحين.</span></li>';
    rows.forEach(r => {
      const m = markers[r.id]; if (!m) return;
      const hide = measured && r.ms !== undefined && (r.ms == null || r.ms > PING_LIMIT);
      if (hide) { if (map?.hasLayer(m)) map.removeLayer(m); return; }
      if (map && !map.hasLayer(m)) m.addTo(map);
      m.setStyle({ fillColor: color(r.ms) }).setTooltipContent(`${r.name} · ${ms(r.ms)}`);
    });
    if (measured && !Object.values(res).includes(undefined)) {
      const far = rows.filter(r => r.ms != null && r.ms > PING_LIMIT).length;
      const dead = rows.filter(r => r.ms == null).map(r => r.name);
      note.textContent = [far ? `أخفينا ${far} سيرفر بنقها فوق ${PING_LIMIT}ms.` : '', dead.length ? `ما ردّ: ${dead.join('، ')}.` : '', dead.includes('البحرين') ? 'منطقة AWS البحرين متضررة ومتوقفة من مارس 2026، فما ترد على أحد.' : ''].filter(Boolean).join(' ');
    } else note.textContent = measured ? 'نقيس...' : `بعد القياس نعرض بس السيرفرات اللي بنقها ${PING_LIMIT}ms أو أقل.`;
  };
  document.addEventListener('pingah:view', (e) => { if (e.detail === 'map') ensureMap().then(() => render(last)); });
  const btn = $('mapStart');
  let last = Object.fromEntries(REGIONS.map(r => [r.id, null]));
  render(last);
  btn.addEventListener('click', async () => {
    ensureMap(); btn.disabled = true; measured = true; const res = {};
    REGIONS.forEach(r => (res[r.id] = undefined)); last = res; render(res);
    await Promise.all(REGIONS.map(async r => { res[r.id] = await regionPing(r.id); render(res); }));
    render(res); btn.disabled = false; btn.textContent = 'أعد القياس';
  });
}
