// «إشارة الراوتر» — نفس شاشة تطبيق الآيفون: الباندات، مرساة 4G، قنوات 5G، البرج والخلية، وتقرير الإشارة
import { SmoothNumber } from './motion.js';

const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const num = (v) => { const m = /-?\d+(\.\d+)?/.exec(String(v ?? '')); return m ? +m[0] : null; };

const PROBE = ['/api/device/signal', '/api/net/signal-para', '/api/net/cell-info', '/api/net/serving-cell', '/api/net/nr-cell-info', '/api/net/ca-info',
  '/api/device/seccellinfo', '/api/monitoring/status', '/api/net/current-plmn', '/api/net/net-mode', '/api/net/neighbor-cell-info', '/api/net/ncell-info',
  '/api/net/cell-scan', '/api/net/lock-freq', '/api/net/nr-signal', '/api/device/nr-signal'];

// المقاييس: المدى للشريط، والحدود (ممتاز/جيد/مقبول) — نفس التطبيق
const METRICS = {
  rsrp: { t: 'قوة الإشارة (RSRP)', r: [-125, -65], th: [-80, -90, -100], u: 'dBm' },
  sinr: { t: 'نقاوة الإشارة (SINR)', r: [-5, 30], th: [20, 13, 0], u: 'dB', d: 1 },
  rsrq: { t: 'جودة الإشارة (RSRQ)', r: [-25, -3], th: [-10, -15, -20], u: 'dB' },
  rssi: { t: 'الإشارة الكلية (RSSI)', r: [-110, -40], th: [-65, -75, -85], u: 'dBm' },
  cqi: { t: 'كفاءة القناة (CQI)', r: [0, 15], th: [12, 9, 6], u: '/ 15' },
  mcs: { t: 'تعديل التنزيل (MCS)', r: [0, 28], th: [20, 15, 10], u: '' }
};
const GRADE = [['ممتاز', 'var(--good)'], ['جيد', 'var(--acc)'], ['مقبول', 'var(--warn)'], ['ضعيف', 'var(--bad)']];
const grade = (m, v) => { const [a, b, c] = METRICS[m].th; return v >= a ? 0 : v >= b ? 1 : v >= c ? 2 : 3; };

const NETTYPE = { '1011': '4G+', '101': '4G / 5G NSA', '111': '5G NSA', '112': '5G SA', '19': '4G', '41': '3G' };
const mcsOf = (raw) => { if (!raw) return null; const m = /(Code0|Carrier1):(\d+)/.exec(raw); return m ? m[2] : (/^\d+$/.test(raw) ? raw : null); };
const decimal = (raw) => (/^\d+$/.test(raw) ? raw : (parseInt(String(raw).replace(/^0x/i, ''), 16) || raw) + '');

// "20MHz@1650(B3) 100MHz@636666(N78)" → باندات
const bandEntries = (s) => [...String(s || '').matchAll(/([0-9.]+\s*MHz)?@([0-9]+)\(([BbNn]?[0-9]+)\)/g)].map(m => {
  let b = m[3].toUpperCase(); if (/^\d/.test(b)) b = 'B' + b;
  const nr = b.startsWith('N'); return { bw: (m[1] || '').replace(/\s/g, ''), freq: m[2], band: b, nr, label: (nr ? 'n' : 'B') + b.replace(/\D/g, '') };
});
const LTE_F = { 1: [2110, 0], 3: [1805, 1200], 7: [2620, 2750], 8: [925, 3450], 20: [791, 6150], 28: [758, 9210], 38: [2570, 37750], 40: [2300, 38650], 41: [2496, 39650], 42: [3400, 41590] };
const mhz = (band, nr, ch) => {
  ch = +ch; if (!ch) return null;
  if (nr) return ch >= 600000 && ch < 2016667 ? 3000 + 0.015 * (ch - 600000) : ch < 600000 ? 0.005 * ch : null;
  const t = LTE_F[+String(band).replace(/\D/g, '')]; return t ? t[0] + 0.1 * (ch - t[1]) : null;
};
const mhzTxt = (f) => (f == null ? '' : `${f.toLocaleString('en-US', { maximumFractionDigits: 1 })} MHz`);
// nrseccell_list: arfcn,band,bw,pci,rsrp,rsrq,rssi,sinr;...
const secCells = (raw) => String(raw || '').split(';').map(p => p.split(',').map(x => x.trim())).filter(f => f.length >= 4 && f[0])
  .map(f => ({ arfcn: f[0], band: f[1] || '', bw: f[2] || '', pci: f[3] || '', rsrp: f[4], rsrq: f[5], rssi: f[6], sinr: f[7] }));

export function mountSignal(card, { xget, obj, onData }) {
  let signal = {}, extra = {}, plmn = {}, status = {}, report = '';
  const val = (keys) => { for (const k of keys) { const v = signal[k] ?? extra[k.toLowerCase()]; if (v != null && v !== '') return v; } return null; };

  card.innerHTML = `
    <div class="sig-head"><div><h2 class="ct">إشارة الراوتر</h2><p class="muted small" id="sgSub">نقرأ من الراوتر...</p></div><span class="small muted" id="sgLive"></span></div>
    <div class="sig-bands"><span class="muted small">الباندات الملتقطة</span><b id="sgBands" dir="ltr">—</b></div>
    <div class="sig-grid">
      <div class="sig-block"><h3 class="sig-t" id="sgLteT">مرساة الجيل الرابع</h3><div id="sgLte"></div></div>
      <div class="sig-block" id="sgNrWrap" hidden><div id="sgNr"></div></div>
    </div>
    <div class="sig-block"><h3 class="sig-t">البرج والخلية المتصل بها</h3><dl class="kv" id="sgTower"></dl></div>
    <div class="actions"><button class="btn ghost small" type="button" id="sgCopy">انسخ تقرير الإشارة</button><span class="small muted">إذا أي قراءة طالعة "—"، انسخ التقرير وأرسله لي عشان أربطها.</span></div>`;
  const $ = (id) => card.querySelector('#' + id);

  // صف مقياس: عنوان + شريط نقاط ملوّن + رقم هادئ
  const rows = new Map();
  const metricRow = (box, key, m) => {
    let r = rows.get(key);
    if (!r) {
      const el = document.createElement('div'); el.className = 'mrow';
      el.innerHTML = `<span class="ml">${METRICS[m].t}</span><span class="dots">${'<i></i>'.repeat(10)}</span><span class="mv"><b>—</b> <small>${METRICS[m].u}</small></span><span class="mg small"></span>`;
      box.appendChild(el);
      r = { el, n: new SmoothNumber(el.querySelector('b'), { tau: 0.6, format: v => (METRICS[m].d ? v.toFixed(1) : String(Math.round(v))) }) };
      rows.set(key, r);
    }
    return r;
  };
  const setMetric = (box, key, m, raw) => {
    const r = metricRow(box, key, m); const v = num(raw);
    if (v == null) { r.n.set(null); r.el.querySelectorAll('.dots i').forEach(d => (d.style.background = '')); r.el.querySelector('.mg').textContent = ''; return; }
    r.n.set(v);
    const [lo, hi] = METRICS[m].r; const f = Math.max(0, Math.min(1, (v - lo) / (hi - lo))); const g = grade(m, v);
    r.el.querySelectorAll('.dots i').forEach((d, i) => (d.style.background = i < Math.round(f * 10) ? GRADE[g][1] : ''));
    const lab = r.el.querySelector('.mg'); lab.textContent = GRADE[g][0]; lab.style.color = GRADE[g][1];
  };
  const blerRow = (box, key, raw) => {
    let el = box.querySelector(`[data-bler="${key}"]`);
    if (!el) { el = document.createElement('div'); el.className = 'mrow'; el.dataset.bler = key; el.innerHTML = '<span class="ml">الكتل التالفة (BLER)</span><span></span><span class="mv"><b>—</b></span><span></span>'; box.appendChild(el); }
    const v = num(raw); el.querySelector('b').textContent = v == null ? '—' : `${Math.round(v)}%`;
  };

  const render = () => {
    const entries = bandEntries(signal.band);
    const lte = entries.filter(e => !e.nr), nrE = entries.filter(e => e.nr);
    const hasNR = val(['nrrsrp', 'nr_rsrp', 'nrsinr']) != null;
    const nt = status.CurrentNetworkTypeEx || status.CurrentNetworkType;
    $('sgSub').textContent = [plmn.FullName || plmn.ShortName, nt && (NETTYPE[nt] || nt)].filter(Boolean).join(' • ') || 'متصل بالراوتر';
    $('sgBands').textContent = entries.length ? entries.map(e => e.label).join(' + ')
      : [signal.band && 'B' + String(signal.band).replace(/\D/g, ''), hasNR && '5G'].filter(Boolean).join(' + ') || '—';

    $('sgLteT').textContent = 'مرساة الجيل الرابع' + (lte[0] ? ` · ${lte[0].label}` : '');
    const L = $('sgLte');
    setMetric(L, 'l-rsrp', 'rsrp', val(['rsrp', 'lte_rsrp']));
    setMetric(L, 'l-sinr', 'sinr', val(['sinr', 'lte_sinr']));
    setMetric(L, 'l-rsrq', 'rsrq', val(['rsrq', 'lte_rsrq']));
    setMetric(L, 'l-rssi', 'rssi', val(['rssi', 'lte_rssi']));
    setMetric(L, 'l-cqi', 'cqi', val(['cqi0', 'cqi', 'lte_cqi', 'dl_cqi', 'lte_cqi0']));
    setMetric(L, 'l-mcs', 'mcs', mcsOf(val(['dl_mcs', 'mcs', 'lte_mcs', 'dlmcs', 'lte_dl_mcs'])));
    if (lte[0]) {
      let ln = L.querySelector('.sig-line'); if (!ln) { ln = document.createElement('p'); ln.className = 'sig-line small muted'; L.appendChild(ln); }
      ln.textContent = `التردد ${lte[0].freq} • ${mhzTxt(mhz(lte[0].band, false, lte[0].freq))} • عرض ${lte[0].bw}`;
    }

    // 5G: كل ناقل بقراءاته (من nrseccell_list)، وإلا قراءات الـ 5G العامة
    const N = $('sgNr'); const cells = secCells(extra.nrseccell_list);
    const layersV = num(val(['nrrank', 'nr_rank', 'nrdlrank', 'nrlayers', 'nr_layers', 'nrmimo', 'nr_mimo', 'dl_mimo_layers']));
    const layers = layersV ? ` · ${layersV} طبقات` : '';
    $('sgNrWrap').hidden = !(cells.length || hasNR || nrE.length);
    const want = cells.length ? cells.map((c, i) => 'c' + i) : (hasNR || nrE.length ? ['one'] : []);
    if (N.dataset.k !== want.join()) { N.innerHTML = ''; rows.forEach((_, k) => k.startsWith('n') && rows.delete(k)); N.dataset.k = want.join(); }
    if (cells.length) {
      const count = {}; cells.forEach(c => (count[c.band.toUpperCase()] = (count[c.band.toUpperCase()] || 0) + 1));
      const seen = {};
      cells.forEach((c, i) => {
        let sec = N.querySelector(`[data-c="${i}"]`);
        if (!sec) { sec = document.createElement('div'); sec.dataset.c = i; sec.innerHTML = '<h3 class="sig-t nr"></h3><div class="m"></div><p class="sig-line small muted"></p>'; N.appendChild(sec); }
        const B = c.band.toUpperCase(); seen[B] = (seen[B] || 0) + 1;
        const ord = count[B] > 1 ? ' ' + ['الأول', 'الثاني', 'الثالث', 'الرابع', 'الخامس'][Math.min(seen[B] - 1, 4)] : '';
        sec.querySelector('h3').textContent = `قناة الجيل الخامس · ${B}${ord}${i === 0 ? layers : ''}`;
        const m = sec.querySelector('.m');
        setMetric(m, `n${i}-rsrp`, 'rsrp', c.rsrp); setMetric(m, `n${i}-sinr`, 'sinr', c.sinr);
        setMetric(m, `n${i}-rsrq`, 'rsrq', c.rsrq); setMetric(m, `n${i}-rssi`, 'rssi', c.rssi);
        if (i === 0) {
          setMetric(m, 'n0-cqi', 'cqi', val(['nrcqi0', 'nrcqi', 'nr_cqi']));
          setMetric(m, 'n0-mcs', 'mcs', mcsOf(val(['nrdlmcs', 'nr_dl_mcs', 'nrmcs'])));
          blerRow(m, 'n0', val(['nrbler', 'nr_bler']));
        }
        sec.querySelector('.sig-line').textContent = `التردد ${c.arfcn} • ${mhzTxt(mhz(c.band, true, c.arfcn))} • عرض ${c.bw} • PCI ${c.pci}`;
      });
    } else if (hasNR || nrE.length) {
      let sec = N.querySelector('[data-c="one"]');
      if (!sec) { sec = document.createElement('div'); sec.dataset.c = 'one'; sec.innerHTML = '<h3 class="sig-t nr"></h3><div class="m"></div><p class="sig-line small muted"></p>'; N.appendChild(sec); }
      const e = nrE[0];
      sec.querySelector('h3').textContent = 'قناة الجيل الخامس' + (e ? ` · ${e.label.toUpperCase()}` : '') + layers;
      const m = sec.querySelector('.m');
      setMetric(m, 'n-rsrp', 'rsrp', val(['nrrsrp', 'nr_rsrp'])); setMetric(m, 'n-sinr', 'sinr', val(['nrsinr', 'nr_sinr']));
      setMetric(m, 'n-rsrq', 'rsrq', val(['nrrsrq', 'nr_rsrq'])); setMetric(m, 'n-cqi', 'cqi', val(['nrcqi0', 'nrcqi', 'nr_cqi', 'nrdlcqi', 'nr_cqi0']));
      setMetric(m, 'n-mcs', 'mcs', mcsOf(val(['nrdlmcs', 'nr_dl_mcs', 'nrmcs', 'nr_mcs'])));
      blerRow(m, 'n', val(['nrbler', 'nr_bler', 'nrdlbler', 'nr_dl_bler', 'bler']));
      sec.querySelector('.sig-line').textContent = e ? `التردد ${e.freq} • ${mhzTxt(mhz(e.band, true, e.freq))} • عرض ${e.bw}` : '';
    }

    const cellRaw = val(['cell_id', 'cellid', 'cell_id_lte']);
    const eci = cellRaw == null ? null : (/^\d+$/.test(cellRaw) ? +cellRaw : parseInt(cellRaw, 16));
    const npci = val(['nrpci', 'nr_pci']) ?? cells[0]?.pci ?? val(['scc_pci']);
    const tac = val(['tac', 'lac', 'lte_tac']);
    $('sgTower').innerHTML = [
      ['معرف الخلية (Cell ID)', cellRaw], ['معرف برج الإرسال (eNB / gNB)', Number.isFinite(eci) ? String(Math.floor(eci / 256)) : null],
      ['معرف الخلية الفيزيائي (PCI)', val(['pci', 'lte_pci'])], ...(npci ? [['PCI الـ 5G', npci]] : []),
      ['كود المنطقة (TAC)', tac && decimal(tac)], ['رمز الشبكة والمشغل (PLMN)', plmn.Numeric]
    ].map(([l, v]) => `<dt>${l}</dt><dd dir="ltr">${h(v ?? '—')}</dd>`).join('');
  };

  // التحديث: الإشارة كل ثانيتين، والقراءات الإضافية كل ٦ ثواني (نفس التطبيق)
  const probe = async () => {
    const merged = {}; let rep = '';
    for (const path of PROBE) {
      try {
        const d = await xget(path); const resp = d.querySelector('response'); if (!resp) continue;
        rep += `[${path}]\n`;
        const o = {};
        resp.querySelectorAll('*').forEach(el => { if (!el.children.length) { let k = el.tagName.toLowerCase(), i = 2; while (o[k] !== undefined) k = el.tagName.toLowerCase() + '#' + i++; o[k] = (el.textContent || '').trim(); } });
        Object.keys(o).sort().forEach(k => { rep += `${k}=${o[k]}\n`; if (merged[k] == null && o[k] !== '') merged[k] = o[k]; });
        rep += '\n';
        if (path === '/api/net/current-plmn') plmn = obj(resp);
        if (path === '/api/monitoring/status') status = obj(resp);
      } catch { /* مسار ما يدعمه الراوتر */ }
    }
    extra = merged; report = rep;
  };
  let n = 0, stopped = false;
  const tick = async () => {
    if (!card.isConnected || stopped) return;
    try {
      signal = obj((await xget('/api/device/signal')).querySelector('response'));
      if (n % 3 === 0) await probe();
      render(); $('sgLive').textContent = 'تتحدث كل ثانيتين';
      onData?.(signal, extra);
    } catch (e) {
      $('sgLive').textContent = e.code === '100003' ? 'انتهت الجلسة. سجّل دخول من جديد.' : `ما قدرنا نقرأ الإشارة (${h(e.code || e.message || '')})`;
      if (e.code === '100003') { stopped = true; return; }
    }
    n++; setTimeout(tick, 2000);
  };
  tick();

  $('sgCopy').onclick = async () => {
    let t = 'Pingah signal report\n\n[signal]\n' + Object.keys(signal).sort().map(k => `${k}=${signal[k]}`).join('\n') + `\n\nplmn=${plmn.Numeric || ''}\n\n` + report;
    try { await navigator.clipboard.writeText(t); $('sgCopy').textContent = 'انتسخ ✓ أرسله لي'; } catch { $('sgCopy').textContent = 'ما قدرنا ننسخ'; }
  };
}
