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
// رقم القناة ← الباند (نطاقات bandfreqlist.xml في الراوتر، ومدى n78/n77 متداخل فنقترح n78 تحت 653334)
const LTE_R = [[1, 0, 599], [3, 1200, 1949], [7, 2750, 3449], [8, 3450, 3799], [20, 6150, 6449], [28, 9210, 9659], [38, 37750, 38249], [40, 38650, 39649], [41, 39650, 41589], [42, 41590, 43589]];
const NR_R = [[28, 151600, 160600], [3, 361000, 376000], [1, 422000, 434000], [41, 499200, 537999], [78, 620000, 653333], [77, 653334, 680000], [79, 693334, 733333]];
export const guessBand = (nr, ch) => /^\d+$/.test(ch) ? (nr ? NR_R : LTE_R).find(([, a, b]) => +ch >= a && +ch <= b)?.[0] || '' : '';
/** وصف مختصر للتثبيت المخزّن في جهة وحدة (4G أو 5G) */
export const sideText = (s, nr) => {
  if (!s) return '—'; const n = nr ? 'n' : 'B';
  if (s.mode === '1' || s.mode === '2') return s.items.map(i => `${n}${i.band} قناة ${i.freq}${i.pci ? ` خلية ${i.pci}` : ' (خلية تلقائي)'}`).join(' + ') || '—';
  if (s.mode !== '3' || s.bands.length >= (nr ? 6 : 8)) return 'تلقائي';
  return s.bands.map(b => n + b).join(' + ');
};
const chTxt = (n) => ['ما فيه قنوات', 'قناة وحدة', 'قناتين', 'ثلاث قنوات', 'أربع قنوات'][n] || `${n} قنوات`;

export function mountBands(card, { xget, xpost, isOK, onSignal }) {
  let lock = null, supported = [], sig = {}, extra = {}, neighbors = [];
  let lastKey = '';
  let selLTE = new Set(), selNR = new Set(), loaded = false, auto = true, pending = null, lastRead = Date.now(), open = null;
  const prim = { lte: null, nr: null }; let primDirty = false, busy = false;       // الأساسي بين الباندات المختارة
  const man = { lte: [], nr: [] }; let manInit = false, manMsg = '';                // قائمة التثبيت اليدوي
  const form = { net: 'nr', freq: '', band: '', bandTouched: false, pci: '', auto: false };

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
      return { mode: el.querySelector('lock_mode')?.textContent?.trim() || '', items, all, bands: (el.querySelector('lock_mode')?.textContent?.trim() === '3' && items.length) ? items.map(i => +i.band).filter(Boolean) : all.length ? all : items.map(i => +i.band).filter(Boolean) };
    };
    lock = { lte: side('lte_info'), nr: side('nr_info') };
    if (!manInit) { manInit = true; fillMan(); }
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
  const isCell = (s) => s?.mode === '1' || s?.mode === '2';
  function fillMan() { for (const k of ['lte', 'nr']) man[k] = isCell(lock[k]) ? lock[k].items.map(i => ({ ...i })) : []; }
  const uniq = (a) => [...new Set(a.map(Number).filter(Boolean))];
  /** تثبيت على ترددات/خلايا: الأول أساسي، وقائمة الباندات المسموحة تبقى زي ما يسويها الراوتر نفسه */
  const cellSide = (k, items) => ({ mode: items.every(i => i.pci) ? '2' : '1', items, bands: uniq([...items.map(i => i.band), ...(lock[k]?.all || [])]) });
  const autoSide = (k) => ({ mode: '3', bands: k === 'nr' ? NR_COMMON : supported.length ? supported : LTE_COMMON });
  const ordered = (sel, k) => { const a = [...sel].sort((x, y) => x - y); const p = prim[k]; return a.includes(p) ? [p, ...a.filter(x => x !== p)] : a; };
  const eq = (a, b) => a.size === b.size && [...a].every(x => b.has(x));
  const applied = () => !primDirty && selLTE.size && !lteAuto() && eq(selLTE, locked(lock.lte)) && (nrAuto() ? (!selNR.size || eq(selNR, activeNR())) : eq(selNR, locked(lock.nr)));
  const sync = () => { if (!lock) return; loaded = true; selLTE = lteAuto() ? activeLTE() : locked(lock.lte); selNR = nrAuto() ? activeNR() : locked(lock.nr);
    prim.lte = lteAuto() ? null : lock.lte.bands[0]; prim.nr = nrAuto() ? null : lock.nr.bands[0]; };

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
        <div class="cbtns"><button type="button" class="btn ghost small" data-lockpci="${h(pci)}" ${ok ? '' : 'disabled'}>ثبّت عليها</button><button type="button" class="btn ghost small" data-addpci="${h(pci)}" ${ok ? '' : 'disabled'}>+ أضف للقائمة</button></div></div>`; }).join('')}
      <p class="muted small" style="margin:6px 0 0">التثبيت على خلية يخلي الراوتر يتصل عليها بس. إذا ضعفت بينقطع النت، فكّه من "إلغاء التثبيت".</p></div>` : '';
    return `<div class="ch" data-i="${i}"><button type="button" class="ch-head" aria-expanded="${open === i}">
      <span><span class="ch-t" dir="ltr">${pill(c.nr ? '5G' : '4G', c.nr ? 'cap' : 'bal')}<b>${c.nr ? 'N' : 'B'}${h(c.band)}</b><span class="muted">${mhzTxt(mhz(c.band, c.nr, c.channel))}</span></span>
      <span class="small muted">${c.serving ? pill('● خليتك عليها', 'near') : ''} قناة ${h(c.channel)} • ${cellsTxt(c.cells.length)}</span></span>
      <span class="ch-v"><span dir="ltr"><b>${c.rsrp == null ? '--' : Math.round(c.rsrp)}</b> <small style="color:${q?.[1] || 'var(--muted)'}">dBm</small></span><span class="small" style="color:${q?.[1] || 'var(--muted)'}">${q?.[0] || '—'} ▾</span></span></button>
      <div class="ticks" dir="ltr">${ticks}</div>${cells}</div>`;
  };
  const primRow = (k) => { const nr = k === 'nr', a = ordered(nr ? selNR : selLTE, k); if (a.length < 2) return '';
    return `<div class="prim"><span class="small">الأساسي:</span>${a.slice().sort((x, y) => x - y).map(b => `<button type="button" class="chip" dir="rtl" data-prim="${k}" data-b="${b}" aria-pressed="${prim[k] === b}"><b dir="ltr">${nr ? 'N' : 'B'}${b}</b> ${prim[k] === b ? 'أساسي' : 'ثانوي'}</button>`).join('')}
      <span class="muted small">هذا يحط الباند أول في الأمر، والبرج له القرار الأخير. للتحكم الأدق ثبّت التردد من «تثبيت يدوي» تحت.</span></div>`; };
  const manList = (k) => { const nr = k === 'nr'; return `<h4 class="sig-t ${nr ? 'nr' : ''}">قائمة ${nr ? '5G' : '4G'}</h4>${man[k].length ? `<ul class="mlist">${man[k].map((x, i) => `<li><span class="mi">${pill(i ? 'ثانوي' : 'أساسي', i ? '' : 'bal')}<b dir="ltr">${nr ? 'N' : 'B'}${h(x.band)}</b><span class="muted small">قناة ${h(x.freq)} • ${x.pci ? `PCI ${h(x.pci)}` : 'PCI تلقائي'}</span></span>
      <span class="cbtns">${i ? `<button type="button" class="btn ghost small" data-mtop="${k}" data-i="${i}">اجعله أساسي</button>` : ''}<button type="button" class="btn ghost small" data-mdel="${k}" data-i="${i}" aria-label="احذف قناة ${h(x.freq)}">حذف</button></span></li>`).join('')}</ul>`
      : `<p class="muted small" style="margin:0">${isCell(lock[k]) ? 'فاضية. الحفظ يفك تثبيت التردد الموجود في هالشبكة.' : 'فاضية. الحفظ ما يغيّر هالشبكة.'}</p>`}`; };
  const manPanel = () => `<div class="man" id="bMan"><h3 class="sig-t" style="margin:0">تثبيت يدوي</h3>
      <p class="muted small" style="margin:0">أضف التردد والخلية. الأول أساسي، والباقي ثانوي للدمج.</p>
      <p class="small" style="margin:0">المثبّت في الراوتر: 4G <b>${h(sideText(lock.lte))}</b> • 5G <b>${h(sideText(lock.nr, true))}</b></p>
      <div class="chips" role="group" aria-label="نوع الشبكة">${[['nr', '5G'], ['lte', '4G']].map(([k, t]) => `<button type="button" class="chip" data-mnet="${k}" aria-pressed="${form.net === k}">${t}</button>`).join('')}</div>
      <div class="mform"><label class="field">التردد (القناة)<input class="input" id="mFreq" dir="ltr" inputmode="numeric" value="${h(form.freq)}" placeholder="${form.net === 'nr' ? '650000' : '300'}"></label>
        <label class="field">الباند<input class="input" id="mBand" dir="ltr" inputmode="numeric" value="${h(form.band)}" placeholder="يتعبى من التردد"></label>
        <label class="field">الخلية (PCI)<input class="input" id="mPci" dir="ltr" inputmode="numeric" value="${form.auto ? '' : h(form.pci)}" ${form.auto ? 'disabled' : ''} placeholder="${form.auto ? 'تلقائي' : '0 - 1007'}"></label>
        <label class="toggle small"><span>PCI تلقائي</span><input type="checkbox" id="mAuto" ${form.auto ? 'checked' : ''}></label></div>
      <div class="actions" style="margin:0"><button type="button" class="btn ghost" id="mAdd">+ أضف</button></div>
      <p class="small" id="mMsg" role="status" style="margin:0;color:var(--warn)">${h(manMsg)}</p>
      ${manList('nr')}${manList('lte')}
      <div class="actions"><button type="button" class="btn primary" id="mSave">احفظ في الراوتر</button><button type="button" class="btn ghost" id="mClear">امسح القائمة</button></div></div>`;
  const addMan = (k, x) => {
    if (man[k].some(i => i.freq === x.freq && i.pci === x.pci)) return 'موجود في القائمة.';
    if (man[k].length >= 4) return 'القائمة تاخذ ٤ كحد أقصى لكل شبكة.';
    man[k].push(x); return '';
  };
  const wireMan = () => {
    const f = $('mFreq'), b = $('mBand');
    f.oninput = () => { form.freq = f.value.trim(); if (!form.bandTouched) { form.band = String(guessBand(form.net === 'nr', form.freq)); b.value = form.band; } };
    b.oninput = () => { form.band = b.value.replace(/\D/g, ''); form.bandTouched = !!form.band; };
    $('mPci').oninput = (e) => (form.pci = e.target.value.trim());
    $('mAuto').onchange = (e) => { form.auto = e.target.checked; render(); };
    card.querySelectorAll('[data-mnet]').forEach(x => x.onclick = () => { if (form.net === x.dataset.mnet) return; Object.assign(form, { net: x.dataset.mnet, freq: '', band: '', bandTouched: false, pci: '' }); manMsg = ''; render(); });
    $('mAdd').onclick = () => {
      const nr = form.net === 'nr', say = (t) => { manMsg = t; $('mMsg').textContent = t; };
      if (!/^\d+$/.test(form.freq)) return say('اكتب رقم القناة، أرقام بس.');
      if (!form.band) return say('ما عرفنا الباند من هالقناة. اكتبه يدوي.');
      const r = (nr ? NR_R : LTE_R).find(x => x[0] === +form.band);
      const lo = nr && +form.band === 77 ? 620000 : r?.[1];
      if (r && (+form.freq < lo || +form.freq > r[2])) return say(`القناة ${form.freq} مو من مدى ${nr ? 'n' : 'B'}${form.band}. تأكد من الرقم أو الشبكة.`);
      if (!form.auto && !(/^\d+$/.test(form.pci) && +form.pci <= (nr ? 1007 : 503))) return say(`اكتب PCI من 0 إلى ${nr ? 1007 : 503}، أو فعّل «PCI تلقائي».`);
      const e = addMan(form.net, { band: form.band, freq: form.freq, pci: form.auto ? '' : form.pci });
      if (e) return say(e);
      Object.assign(form, { freq: '', band: '', bandTouched: false, pci: '' }); manMsg = ''; render();
    };
    card.querySelectorAll('[data-mdel]').forEach(x => x.onclick = () => { man[x.dataset.mdel].splice(+x.dataset.i, 1); render(); });
    card.querySelectorAll('[data-mtop]').forEach(x => x.onclick = () => { const l = man[x.dataset.mtop]; l.unshift(l.splice(+x.dataset.i, 1)[0]); render(); });
    $('mClear').onclick = () => { man.lte = []; man.nr = []; manMsg = ''; render(); };
    $('mSave').onclick = saveMan;
  };
  const saveMan = async () => {
    const say = (t) => { manMsg = t; const el = $('mMsg'); if (el) el.textContent = t; };
    const next = {}, lines = [];
    for (const k of ['lte', 'nr']) {
      const l = man[k], t = k === 'nr' ? '5G' : '4G';
      if (l.length && l.some(i => i.pci) && l.some(i => !i.pci)) return say(`قائمة ${t}: خلّ الخلية محددة للكل أو تلقائي للكل. الراوتر ما يخلط بينهم.`);
      if (l.length) next[k] = cellSide(k, l);
      else if (isCell(lock[k])) next[k] = lock[k].all.length ? { mode: '3', bands: lock[k].all } : autoSide(k);
      else next[k] = lock[k];
      lines.push(`${t}: ${l.length || isCell(lock[k]) ? sideText(next[k], k === 'nr') : 'بدون تغيير'}`);
    }
    if (!man.lte.length && !man.nr.length && !isCell(lock.lte) && !isCell(lock.nr)) return say('القائمة فاضية. أضف تردد أول.');
    if (!confirm(`تحفظ في الراوتر؟ النت ينقطع ثواني.\n${lines.join('\n')}`)) return;
    clearTimeout(pending); pending = null; say('نحفظ...');
    const r = await apply(next.lte, next.nr);
    if (r.ok) fillMan();
    manMsg = r.text; render();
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
    $('bAutoNote').hidden = !(lteAuto() && nrAuto()) || isCell(lock.lte) || isCell(lock.nr);
    const chs = channels();
    $('bBody').className = '';
    $('bBody').innerHTML = `
      <h3 class="sig-t nr">ترددات الجيل الخامس (5G NR)</h3><p class="muted small" style="margin:0 0 6px">اختر ترددات 5G تندمج مع شبكة 4G (وضع NSA)</p>
      <div class="bands">${bandList(NR_LIST, true)}</div><div id="primNr">${primRow('nr')}</div>
      <h3 class="sig-t" style="margin-top:16px">ترددات الجيل الرابع (4G LTE)</h3><p class="muted small" style="margin:0 0 6px">اختر تردد أو أكثر لدمج الترددات (2CA / 3CA / 4CA)</p>
      <div class="bands">${bandList(LTE_LIST, false)}</div><div id="primLte">${primRow('lte')}</div>
      <div class="row-between" style="margin-top:16px;align-items:flex-end"><div><h3 class="sig-t" style="margin:0">قنوات يسمعها المودم الآن</h3><p class="muted small" style="margin:2px 0 0">قراءة ما تقطع النت. اضغط على قناة تشوف خلاياها وتثبّت على وحدة منها (تثبيت البرج).</p></div><button type="button" class="btn ghost small" id="bRefresh">↻ حدّث</button></div>
      <div class="chs"><p class="muted small" style="margin:0 0 4px">${chTxt(chs.length)}</p>${chs.map(chRow).join('')}<p class="muted small" id="bLast" style="text-align:center;margin:8px 0 0"></p></div>
      ${manPanel()}
      <div class="actions" style="margin-top:12px"><button type="button" class="btn primary" id="bApply">ثبّت في الراوتر</button><button type="button" class="btn ghost" id="bUnlock" style="color:var(--bad)">إلغاء التثبيت والعودة للتلقائي</button></div>
      <p class="small" id="bStatus" role="status">${h(status)}</p>
      <p class="muted small" style="margin:0">التثبيت يحصر الراوتر في الترددات المختارة، والإلغاء يرجّعه للتلقائي.</p>`;
    renderButtons(); tickLast(); wireMan(); wirePrim();
    card.querySelectorAll('.band-row').forEach(b => b.onclick = () => {
      const s = b.dataset.nr === '1' ? selNR : selLTE, n = +b.dataset.b;
      s.has(n) ? s.delete(n) : s.add(n); b.setAttribute('aria-pressed', s.has(n)); const k = b.dataset.nr === '1' ? 'nr' : 'lte'; if (!s.has(prim[k])) prim[k] = null; drawPrim(); schedule();
    });
    card.querySelectorAll('.ch-head').forEach(b => b.onclick = () => { const i = +b.parentElement.dataset.i; open = open === i ? null : i; render(); });
    card.querySelectorAll('[data-lockpci]').forEach(b => b.onclick = () => {
      const c = chs[open]; const pci = b.dataset.lockpci;
      if (!confirm(`تثبّت الراوتر على PCI ${pci}؟ (${c.nr ? 'N' : 'B'}${c.band} • قناة ${c.channel})`)) return;
      const side = cellSide(c.nr ? 'nr' : 'lte', [{ band: c.band, freq: c.channel, pci }]);
      apply(c.nr ? lock.lte : side, c.nr ? side : lock.nr).then(r => { if (r.ok) { fillMan(); render(); } });
    });
    card.querySelectorAll('[data-addpci]').forEach(b => b.onclick = () => { const c = chs[open]; manMsg = addMan(c.nr ? 'nr' : 'lte', { band: c.band, freq: c.channel, pci: b.dataset.addpci }) || 'انضافت للقائمة تحت. اضغط «احفظ في الراوتر» لما تخلص.'; render(); });
    $('bRefresh').onclick = async () => { await readNeighbors(); lastRead = Date.now(); render(); };
    $('bApply').onclick = () => { if (applied()) return; if (confirm(confirmText())) applyNow(); };
    $('bUnlock').onclick = () => {
      if (!confirm('ترجع الراوتر للاختيار التلقائي؟')) return;
      apply({ mode: '3', bands: supported.length ? supported : LTE_COMMON }, { mode: '3', bands: NR_COMMON }).then((r) => { if (r.ok) { fillMan(); sync(); } render(); });
    };
  };
  const wirePrim = () => card.querySelectorAll('[data-prim]').forEach(b => b.onclick = () => { prim[b.dataset.prim] = +b.dataset.b; primDirty = true; drawPrim(); schedule(); });
  const drawPrim = () => { $('primNr').innerHTML = primRow('nr'); $('primLte').innerHTML = primRow('lte'); wirePrim(); };
  const tickLast = () => { const el = $('bLast'); if (el) el.textContent = `آخر قراءة: قبل ${Math.round((Date.now() - lastRead) / 1000)} ثانية`; };
  setInterval(tickLast, 5000);
  const confirmText = () => `تثبّت الراوتر على الترددات المختارة؟\n4G: ${ordered(selLTE, 'lte').map(b => 'B' + b).join(' + ')}\n5G: ${selNR.size ? ordered(selNR, 'nr').map(b => 'n' + b).join(' + ') : 'بدون تغيير'}`;
  const applyNow = async () => { const r = await apply({ mode: '3', bands: ordered(selLTE, 'lte') }, selNR.size ? { mode: '3', bands: ordered(selNR, 'nr') } : lock.nr); if (r.ok) { primDirty = false; manMsg = ''; fillMan(); render(); } };
  const schedule = () => {
    clearTimeout(pending); pending = null;
    if (auto && selLTE.size && !busy) pending = setTimeout(async () => { pending = null; renderButtons(); await applyNow(); }, 2000);
    renderButtons();
  };

  // ---- الكتابة: نفس XML التطبيق، وبعدها نقرأ القفل من جديد نتأكد إنه انحفظ
  const sideXML = (tag, s) => {
    let x = `<${tag}><lock_mode>${s.mode}</lock_mode><freq_infos>`;
    if (s.mode === '3') s.bands.forEach(b => (x += `<freq_info><band>${b}</band></freq_info>`));
    else if (s.mode !== '0') (s.items || []).forEach(f => (x += `<freq_info><band>${h(f.band)}</band><freq>${h(f.freq)}</freq>${s.mode === '2' && f.pci ? `<pci>${h(f.pci)}</pci>` : ''}</freq_info>`));
    return x + `</freq_infos><all_bands>${(s.all?.length ? s.all : s.bands).join(',')}</all_bands></${tag}>`;
  };
  const setStatus = (t) => { status = t; const el = $('bStatus'); if (el) el.textContent = t; };
  /** نقارن اللي أرسلناه باللي خزّنه الراوتر فعلاً */
  const mismatch = (sent, got, nr) => {
    if (!sent) return ''; const t = nr ? '5G' : '4G';
    if (!got || got.mode !== sent.mode) return `${t}: الراوتر ما غيّر نوع التثبيت.`;
    if (!isCell(sent)) { const miss = sent.bands.filter(b => !got.bands.includes(b)); return miss.length && sent.bands.length < 6 ? `${t}: الراوتر ما خزّن ${miss.map(b => (nr ? 'n' : 'B') + b).join('، ')}.` : ''; }
    const miss = sent.items.filter(i => !got.items.some(g => g.freq === i.freq && (sent.mode !== '2' || g.pci === i.pci)));
    if (miss.length) return `${t}: الراوتر خزّن ${got.items.length} من ${sent.items.length}. ما قبل: ${miss.map(i => `${nr ? 'n' : 'B'}${i.band} قناة ${i.freq}`).join('، ')}.`;
    return got.items[0]?.freq !== sent.items[0].freq ? `${t}: الراوتر غيّر الترتيب، والأساسي عنده قناة ${got.items[0].freq}.` : '';
  };
  async function apply(lte, nr) {
    const done = (ok, text) => { setStatus(text); return { ok, text }; };
    setStatus('جاري التطبيق...');
    const body = '<?xml version="1.0" encoding="UTF-8"?><request>' + (lte ? sideXML('lte_info', lte) : '') + (nr ? sideXML('nr_info', nr) : '') + '</request>';
    let t;
    try { t = await xpost('/api/net/lock-freq', body); } catch (e) { return done(false, `ما وصل الطلب (${e.code || e.message}).`); }
    if (!isOK(t)) return done(false, `الراوتر رفض (${(/<code>(\d+)<\/code>/.exec(t) || [])[1] || 'خطأ'}).`);
    await new Promise(r => setTimeout(r, 1500));
    try { await readLock(); } catch { return done(true, 'الراوتر استلم الأمر، بس ما قدرنا نقراه بعد الحفظ عشان نتأكد.'); }
    const bad = [mismatch(lte, lock.lte, false), mismatch(nr, lock.nr, true)].filter(Boolean).join(' ');
    status = bad ? `انحفظ بس مو كامل. ${bad}` : 'انحفظ في الراوتر وتأكدنا منه. ممكن ينقطع النت ثواني وهو يتصل بالبرج.';
    render(); document.dispatchEvent(new CustomEvent('pingah:lock', { detail: lock }));
    return { ok: true, partial: !!bad, text: status };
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
      if (key !== lastKey && !pending && !card.querySelector('.man input:focus')) { lastKey = key; render(); } else tickLast();
    });
    sync(); render();
    document.dispatchEvent(new CustomEvent('pingah:lock', { detail: lock }));
  })();
  // للأدوات الذكية (router-extras.js): نفس القراءة والكتابة
  return {
    getLock: () => lock, channels, cellSide,
    signal: () => ({ sig, extra }),
    hold: (v) => { busy = v; if (v) { clearTimeout(pending); pending = null; } card.inert = v; },
    apply: async (lte, nr) => { const r = await apply(lte, nr); if (r.ok) { fillMan(); sync(); render(); } return r; }
  };
}
