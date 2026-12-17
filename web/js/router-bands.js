// «دمج الترددات» — نفس تبويب تطبيق الآيفون: تثبيت باندات 4G/5G عن طريق /api/net/lock-freq،
// القنوات اللي يسمعها المودم، والتثبيت على خلية (برج) معيّنة
const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const num = (v) => { const m = /-?\d+(\.\d+)?/.exec(String(v ?? '')); return m ? +m[0] : null; };

const NR_LIST = [
  [78, '3,500', 'TDD', 'سعة', 'أساس الـ 5G في السعودية: قناة عريضة ومدى متوسط'],
  [41, '2,500', 'TDD', 'سعة', 'عند زين وموبايلي: قناة عريضة داخل المدن'],
  [1, '2,100', 'FDD', 'توازن', 'طيف 4G يشتغل 5G: مدى أوسع وعرض أقل'],
  [28, '700', 'FDD', 'تغطية', 'أبعد مدى وأقوى اختراق للجدران، وقناته ضيقة'],
  [77, '3,700', 'TDD', 'سعة', 'C-Band عريض ويشمل مدى n78'],
  [3, '1,800', 'FDD', 'توازن', 'طيف 4G يوسّع تغطية الـ 5G'],
  [20, '800', 'FDD', 'تغطية', 'تغطية بعيدة على طيف 4G']
];
const LTE_LIST = [
  [1, '2,100', 'FDD', 'توازن', 'تردد أساسي عند الشركات الثلاث'],
  [3, '1,800', 'FDD', 'توازن', 'الأكثر انتشاراً وثباتاً عند الكل'],
  [8, '900', 'FDD', 'تغطية', 'تغطية واسعة وداخل المباني'],
  [20, '800', 'FDD', 'تغطية', 'مدى بعيد'],
  [28, '700', 'FDD', 'تغطية', 'أقوى اختراق للجدران، وقناته ضيقة'],
  [38, '2,600', 'TDD', 'سعة', 'عند موبايلي وزين: سعة عالية في المدن'],
  [41, '2,500', 'TDD', 'سعة', 'عند زين وموبايلي، ويشمل مدى B38']
];
const LTE_COMMON = [1, 3, 7, 8, 20, 28, 38, 40, 41, 42], NR_COMMON = [1, 3, 28, 41, 77, 78, 79];
const TH = [-80, -90, -100];
const Q = (r) => r == null ? null : r >= TH[0] ? ['ممتاز', 'var(--good)'] : r >= TH[1] ? ['جيد', 'var(--acc)'] : r >= TH[2] ? ['مقبول', 'var(--warn)'] : ['ضعيف', 'var(--bad)'];
const LTE_F = { 1: [2110, 0], 3: [1805, 1200], 7: [2620, 2750], 8: [925, 3450], 20: [791, 6150], 28: [758, 9210], 38: [2570, 37750], 40: [2300, 38650], 41: [2496, 39650], 42: [3400, 41590] };
const mhz = (band, nr, ch) => { ch = +ch; if (!ch) return null; if (nr) return ch >= 600000 && ch < 2016667 ? 3000 + 0.015 * (ch - 600000) : ch < 600000 ? 0.005 * ch : null; const t = LTE_F[+band]; return t ? t[0] + 0.1 * (ch - t[1]) : null; };
const mhzTxt = (f) => (f == null ? '' : `${f.toLocaleString('en-US', { maximumFractionDigits: 1 })} MHz`);
const bandEntries = (s) => [...String(s || '').matchAll(/([0-9.]+\s*MHz)?@([0-9]+)\(([BbNn]?[0-9]+)\)/g)].map(m => { const b = m[3].toUpperCase(); return { freq: m[2], nr: b.startsWith('N'), num: b.replace(/\D/g, '') }; });
const secCells = (raw) => String(raw || '').split(';').map(p => p.split(',').map(x => x.trim())).filter(f => f.length >= 4 && f[0]).map(f => ({ arfcn: f[0], num: (f[1] || '').replace(/\D/g, ''), pci: f[3], rsrp: f[4], rsrq: f[5], sinr: f[7] }));
const cellsTxt = (n) => n === 1 ? 'خلية وحدة' : n === 2 ? 'خليتين' : n <= 10 ? `${n} خلايا` : `${n} خلية`;
const chTxt = (n) => ['ما فيه قنوات', 'قناة وحدة', 'قناتين', 'ثلاث قنوات', 'أربع قنوات'][n] || `${n} قنوات`;

export function mountBands(card, { xget, xpost, isOK, onSignal }) {
  let lock = null, supported = [], sig = {}, extra = {}, neighbors = [];
  let lastKey = '';
  let selLTE = new Set(), selNR = new Set(), loaded = false, auto = true, pending = null, lastRead = Date.now(), open = null;

  card.innerHTML = `
    <div class="sig-head"><div><h2 class="ct">دمج الترددات</h2><p class="muted small">ثبّت الراوتر على ترددات معيّنة أو برج معيّن.</p></div>
      <label class="toggle small" style="max-width:360px"><span>طبّق على الراوتر مباشرة<br><span class="muted">بعد ثانيتين من آخر اختيار، ويقطع النت ثواني وهو يتصل</span></span><input type="checkbox" id="bAuto" checked></label></div>
    <p class="small" id="bAutoNote" style="color:var(--acc)" hidden>الراوتر الحين على الاختيار التلقائي. الصح على الترددات اللي متصل عليها.</p>
    <div id="bBody" class="muted small">نقرأ إعدادات التثبيت من الراوتر...</div>`;
  const $ = (id) => card.querySelector('#' + id);
  $('bAuto').onchange = (e) => { auto = e.target.checked; if (!auto) { clearTimeout(pending); pending = null; renderButtons(); } };

  // ---- القراءة
  const readLock = async () => {
    const d = await xget('/api/net/lock-freq');
    const side = (tag) => {
      const el = d.querySelector(tag); if (!el) return null;
      const items = [...el.querySelectorAll('freq_info')].map(f => ({ band: f.querySelector('band')?.textContent?.trim() || '', freq: f.querySelector('freq')?.textContent?.trim() || '', pci: f.querySelector('pci')?.textContent?.trim() || '' }));
      const all = (el.querySelector('all_bands')?.textContent || '').split(',').map(x => +x.trim()).filter(Boolean);
      return { mode: el.querySelector('lock_mode')?.textContent?.trim() || '', bands: all.length ? all : items.map(i => +i.band).filter(Boolean), freq: items[0]?.freq || '', pci: items[0]?.pci || '' };
    };
    lock = { lte: side('lte_info'), nr: side('nr_info') };
    try { const b = await xget('/api/net/lte-band-info'); const hex = b.querySelector('supported_lte_band_list')?.textContent || ''; const v = BigInt('0x' + (hex || '0')); supported = []; for (let i = 1; i <= 64; i++) if (v & (1n << BigInt(i - 1))) supported.push(i); } catch {}
  };
  const readNeighbors = async () => {
    for (const path of ['/api/net/neighbor-cell-info', '/api/device/neighbor-cell', '/api/net/ncell-info', '/api/net/cell-info']) {
      try {
        const d = await xget(path); const out = [];
        d.querySelectorAll('response *').forEach(el => { const k = [...el.children]; if (k.length >= 2 && k.every(c => !c.children.length) && k.some(c => /pci/i.test(c.tagName))) { const o = {}; k.forEach(c => (o[c.tagName.toLowerCase()] = (c.textContent || '').trim())); out.push(o); } });
        if (out.length) { neighbors = out; return; }
      } catch {}
    }
  };

  // ---- الحالة المشتقة (نفس منطق التطبيق)
  const locked = (s) => (s?.mode === '3' ? new Set(s.bands) : new Set());
  const superset = (a, b) => [...b].every(x => a.has(x));
  const lteAuto = () => { const l = locked(lock?.lte); return !l.size || superset(l, new Set(supported.length ? supported : LTE_COMMON)) || l.size >= 8; };
  const nrAuto = () => { const l = locked(lock?.nr); return !l.size || superset(l, new Set(NR_COMMON)) || l.size >= 6; };
  const activeLTE = () => { const s = new Set(bandEntries(sig.band).filter(e => !e.nr).map(e => +e.num)); if (!s.size && sig.band && +String(sig.band).replace(/\D/g, '') < 100) s.add(+String(sig.band).replace(/\D/g, '')); return s; };
  const activeNR = () => new Set([...bandEntries(sig.band).filter(e => e.nr).map(e => +e.num), ...secCells(extra.nrseccell_list).map(c => +c.num)]);
  const eq = (a, b) => a.size === b.size && [...a].every(x => b.has(x));
  const applied = () => selLTE.size && !lteAuto() && eq(selLTE, locked(lock.lte)) && (nrAuto() ? (!selNR.size || eq(selNR, activeNR())) : eq(selNR, locked(lock.nr)));
  const sync = () => { if (!lock) return; loaded = true; selLTE = lteAuto() ? activeLTE() : locked(lock.lte); selNR = nrAuto() ? activeNR() : locked(lock.nr); };

  const channels = () => {
    const list = []; const ent = bandEntries(sig.band); const sec = secCells(extra.nrseccell_list);
    const entries = sec.length ? ent.filter(e => !e.nr) : ent; let nri = 0;
    const neiPCIs = [...String(sig.nei_cellid ?? extra.nei_cellid ?? '').matchAll(/No\d+:(\d+)/g)].map(m => m[1]);
    for (const e of entries) {
      let rsrp = null, pci = null;
      if (!e.nr) { rsrp = num(sig.rsrp); pci = sig.pci; } else if (nri++ === 0) { rsrp = num(sig.nrrsrp); pci = sig.nrpci; }
      let cells = [{ pci: pci || '—', rsrp: rsrp != null ? String(rsrp) : '', serving: '1' }];
      if (!e.nr) cells = cells.concat(neiPCIs.filter(p => p !== pci).map(p => ({ pci: p })));
      if (!list.some(c => c.channel === e.freq && c.nr === e.nr)) list.push({ nr: e.nr, band: e.num, channel: e.freq, rsrp, cells, serving: true });
    }
    for (const c of sec) {
      const cell = { pci: c.pci, rsrp: c.rsrp, sinr: c.sinr, rsrq: c.rsrq };
      const i = list.findIndex(x => x.nr && x.channel === c.arfcn);
      if (i >= 0) { if (!list[i].cells.some(x => x.pci === c.pci)) list[i].cells.push(cell); }
      else list.push({ nr: true, band: c.num, channel: c.arfcn, rsrp: num(c.rsrp), cells: [cell], serving: false });
    }
    if (!entries.length && sig.band && sig.earfcn) list.push({ nr: false, band: String(sig.band).replace(/\D/g, ''), channel: String(sig.earfcn).replace(/\D/g, ''), rsrp: num(sig.rsrp), cells: [{ pci: sig.pci || '—', rsrp: sig.rsrp || '', serving: '1' }], serving: true });
    for (const c of neighbors) {
      const ch = String(c.earfcn ?? c.arfcn ?? c.nrarfcn ?? c.freq ?? c.dl_earfcn ?? '').replace(/\D/g, ''); if (!ch) continue;
      const nr = +ch >= 100000 || String(c.band || '').toLowerCase().startsWith('n') || Object.keys(c).some(k => k.startsWith('nr'));
      const r = num(c.rsrp ?? c.nrrsrp);
      const i = list.findIndex(x => x.channel === ch && x.nr === nr);
      if (i >= 0) { if (!list[i].cells.some(x => x.pci === c.pci)) list[i].cells.push(c); if (r != null && r > (list[i].rsrp ?? -200) && !list[i].serving) list[i].rsrp = r; }
      else list.push({ nr, band: String(c.band || '').replace(/\D/g, ''), channel: ch, rsrp: r, cells: [c], serving: false });
    }
    return list;
  };

  // ---- العرض
  const pill = (t, cls = '') => `<span class="pill ${cls}">${t}</span>`;
  const bandList = (rows, nr) => {
    const sel = nr ? selNR : selLTE, act = nr ? activeNR() : activeLTE(), chs = channels();
    return rows.map(([n, f, dup, tag, note]) => {
      const on = sel.has(n), near = chs.filter(c => c.nr === nr && c.band === String(n)).length;
      return `<button type="button" class="band-row" data-nr="${nr ? 1 : 0}" data-b="${n}" aria-pressed="${on}">
        <span class="bcheck" aria-hidden="true"></span>
        <span class="bmain"><span class="btop" dir="ltr"><b>${nr ? 'N' : 'B'}${n}</b><span class="muted">• ${f} MHz</span>${pill(dup)}${pill(tag, tag === 'سعة' ? 'cap' : tag === 'توازن' ? 'bal' : '')}${act.has(n) ? pill('● شغال', 'live') : ''}${near ? pill(near === 1 ? 'قناة قربك' : near === 2 ? 'قناتان قربك' : `${near} قنوات قربك`, 'near') : ''}</span>
        <span class="muted small">${note}</span></span></button>`;
    }).join('');
  };
  const chRow = (c, i) => {
    const q = Q(c.rsrp); const f = c.rsrp == null ? 0 : Math.min(1, Math.max(0, (c.rsrp + 125) / 60)); const mark = Math.round(f * 39);
    const ticks = Array.from({ length: 40 }, (_, k) => `<i class="${k === mark ? 'm' : k % 4 === 0 ? 'M' : ''}" style="${k >= mark ? `background:${q?.[1] || 'var(--good)'};opacity:${k === mark ? 1 : .7}` : ''}"></i>`).join('');
    const cells = open === i ? `<div class="cells">${c.cells.map(x => { const pci = x.pci ?? x.nrpci ?? '—'; const ok = /^\d+$/.test(pci) && /^\d+$/.test(c.band);
      return `<div class="cell"><div><b dir="ltr">PCI ${h(pci)}</b> ${x.serving === '1' ? pill('متصل عليها', 'near') : ''}<div class="muted small" dir="ltr">${[x.rsrp && `RSRP ${h(x.rsrp)}`, x.sinr && `SINR ${h(x.sinr)}`, x.rsrq && `RSRQ ${h(x.rsrq)}`].filter(Boolean).join(' • ')}</div></div>
        <button type="button" class="btn ghost small" data-lockpci="${h(pci)}" ${ok ? '' : 'disabled'}>ثبّت عليها</button></div>`; }).join('')}
      <p class="muted small" style="margin:6px 0 0">التثبيت على خلية يخلي الراوتر يتصل عليها بس. إذا ضعفت بينقطع النت، فكّه من "إلغاء التثبيت".</p></div>` : '';
    return `<div class="ch" data-i="${i}"><button type="button" class="ch-head" aria-expanded="${open === i}">
      <span><span class="ch-t" dir="ltr">${pill(c.nr ? '5G' : '4G', c.nr ? 'cap' : 'bal')}<b>${c.nr ? 'N' : 'B'}${h(c.band)}</b><span class="muted">${mhzTxt(mhz(c.band, c.nr, c.channel))}</span></span>
      <span class="small muted">${c.serving ? pill('● خليتك عليها', 'near') : ''} قناة ${h(c.channel)} • ${cellsTxt(c.cells.length)}</span></span>
      <span class="ch-v"><span dir="ltr"><b>${c.rsrp == null ? '--' : Math.round(c.rsrp)}</b> <small style="color:${q?.[1] || 'var(--muted)'}">dBm</small></span><span class="small" style="color:${q?.[1] || 'var(--muted)'}">${q?.[0] || '—'} ▾</span></span></button>
      <div class="ticks" dir="ltr">${ticks}</div>${cells}</div>`;
  };
  let status = '';
  const renderButtons = () => {
    const a = $('bApply'); if (!a) return;
    const ap = applied(); a.disabled = !selLTE.size || ap;
    a.textContent = pending ? 'يتطبق بعد ثواني...' : ap ? 'مثبّت في الراوتر ✓' : 'ثبّت في الراوتر';
    a.classList.toggle('primary', !ap);
  };
  const render = () => {
    if (!lock) return;
    $('bAutoNote').hidden = !(lteAuto() && nrAuto());
    const chs = channels();
    $('bBody').className = '';
    $('bBody').innerHTML = `
      <h3 class="sig-t nr">ترددات الجيل الخامس (5G NR)</h3><p class="muted small" style="margin:0 0 6px">اختر ترددات 5G تندمج مع شبكة 4G (وضع NSA)</p>
      <div class="bands">${bandList(NR_LIST, true)}</div>
      <h3 class="sig-t" style="margin-top:16px">ترددات الجيل الرابع (4G LTE)</h3><p class="muted small" style="margin:0 0 6px">اختر تردد أو أكثر لدمج الترددات (2CA / 3CA / 4CA)</p>
      <div class="bands">${bandList(LTE_LIST, false)}</div>
      <div class="row-between" style="margin-top:16px;align-items:flex-end"><div><h3 class="sig-t" style="margin:0">قنوات يسمعها المودم الآن</h3><p class="muted small" style="margin:2px 0 0">قراءة ما تقطع النت. اضغط على قناة تشوف خلاياها وتثبّت على وحدة منها (تثبيت البرج).</p></div><button type="button" class="btn ghost small" id="bRefresh">↻ حدّث</button></div>
      <div class="chs"><p class="muted small" style="margin:0 0 4px">${chTxt(chs.length)}</p>${chs.map(chRow).join('')}<p class="muted small" id="bLast" style="text-align:center;margin:8px 0 0"></p></div>
      <div class="actions" style="margin-top:12px"><button type="button" class="btn primary" id="bApply">ثبّت في الراوتر</button><button type="button" class="btn ghost" id="bUnlock" style="color:var(--bad)">إلغاء التثبيت والعودة للتلقائي</button></div>
      <p class="small" id="bStatus" role="status">${h(status)}</p>
      <p class="muted small" style="margin:0">التثبيت يحصر الراوتر في الترددات المختارة، والإلغاء يرجّعه للتلقائي.</p>`;
    renderButtons(); tickLast();
    card.querySelectorAll('.band-row').forEach(b => b.onclick = () => {
      const s = b.dataset.nr === '1' ? selNR : selLTE, n = +b.dataset.b;
      s.has(n) ? s.delete(n) : s.add(n); b.setAttribute('aria-pressed', s.has(n)); schedule();
    });
    card.querySelectorAll('.ch-head').forEach(b => b.onclick = () => { const i = +b.parentElement.dataset.i; open = open === i ? null : i; render(); });
    card.querySelectorAll('[data-lockpci]').forEach(b => b.onclick = () => {
      const c = chs[open]; const pci = b.dataset.lockpci;
      if (!confirm(`تثبّت الراوتر على PCI ${pci}؟ (${c.nr ? 'N' : 'B'}${c.band} • قناة ${c.channel})`)) return;
      const side = { mode: '2', bands: [+c.band], freq: c.channel, pci };
      apply(c.nr ? lock.lte : side, c.nr ? side : lock.nr);
    });
    $('bRefresh').onclick = async () => { await readNeighbors(); lastRead = Date.now(); render(); };
    $('bApply').onclick = () => { if (applied()) return; if (confirm(confirmText())) applyNow(); };
    $('bUnlock').onclick = () => {
      if (!confirm('ترجع الراوتر للاختيار التلقائي؟')) return;
      apply({ mode: '3', bands: supported.length ? supported : LTE_COMMON }, { mode: '3', bands: NR_COMMON }).then(() => { sync(); render(); });
    };
  };
  const tickLast = () => { const el = $('bLast'); if (el) el.textContent = `آخر قراءة: قبل ${Math.round((Date.now() - lastRead) / 1000)} ثانية`; };
  setInterval(tickLast, 5000);
  const confirmText = () => `تثبّت الراوتر على الترددات المختارة؟\n4G: ${[...selLTE].sort((a, b) => a - b).map(b => 'B' + b).join(' + ')}\n5G: ${selNR.size ? [...selNR].sort((a, b) => a - b).map(b => 'n' + b).join(' + ') : 'بدون تغيير'}`;
  const applyNow = () => apply({ mode: '3', bands: [...selLTE].sort((a, b) => a - b) }, selNR.size ? { mode: '3', bands: [...selNR].sort((a, b) => a - b) } : lock.nr);
  const schedule = () => {
    clearTimeout(pending); pending = null;
    if (auto && selLTE.size) pending = setTimeout(async () => { pending = null; renderButtons(); await applyNow(); }, 2000);
    renderButtons();
  };

  // ---- الكتابة: نفس XML التطبيق، وبعدها نقرأ القفل من جديد نتأكد إنه انحفظ
  const sideXML = (tag, s) => {
    let x = `<${tag}><lock_mode>${s.mode}</lock_mode><freq_infos>`;
    if (s.mode === '3') s.bands.forEach(b => (x += `<freq_info><band>${b}</band></freq_info>`));
    else if (s.mode !== '0') x += `<freq_info><band>${s.bands[0] || 0}</band><freq>${h(s.freq)}</freq>${s.pci ? `<pci>${h(s.pci)}</pci>` : ''}</freq_info>`;
    return x + `</freq_infos><all_bands>${s.bands.join(',')}</all_bands></${tag}>`;
  };
  const setStatus = (t) => { status = t; const el = $('bStatus'); if (el) el.textContent = t; };
  async function apply(lte, nr) {
    setStatus('جاري التطبيق...');
    const body = '<?xml version="1.0" encoding="UTF-8"?><request>' + (lte ? sideXML('lte_info', lte) : '') + (nr ? sideXML('nr_info', nr) : '') + '</request>';
    try {
      const t = await xpost('/api/net/lock-freq', body);
      if (isOK(t)) { await new Promise(r => setTimeout(r, 1500)); await readLock(); status = 'انحفظ في الراوتر. ممكن ينقطع النت ثواني وهو يتصل بالبرج.'; render(); }
      else setStatus(`الراوتر رفض (${(/<code>(\d+)<\/code>/.exec(t) || [])[1] || 'خطأ'}).`);
    } catch (e) { setStatus(`ما وصل الطلب (${e.code || e.message}).`); }
  }

  // ---- التشغيل
  (async () => {
    try { await readLock(); } catch (e) {
      $('bBody').textContent = e.code === '100003' ? 'انتهت الجلسة. سجّل دخول للراوتر من جديد.' : `راوترك ما يدعم قفل الترددات من هنا (${h(e.code || e.message)}). استخدم نطاقات الشبكة تحت.`;
      card.dispatchEvent(new CustomEvent('bands:unsupported', { bubbles: true })); return;
    }
    await readNeighbors(); lastRead = Date.now();
    onSignal((s, x) => {
      sig = s; extra = x; lastRead = Date.now();
      if (!loaded || (lteAuto() && nrAuto() && !pending && !selLTE.size)) sync();
      // نعيد الرسم بس لما تتغير القنوات أو الباندات الشغالة، عشان ما يتحرك شي تحت يدك
      const key = JSON.stringify([channels().map(c => [c.channel, c.nr, c.rsrp, c.cells.length]), [...activeLTE()], [...activeNR()]]);
      if (key !== lastKey && !pending) { lastKey = key; render(); } else tickLast();
    });
    sync(); render();
  })();
}
