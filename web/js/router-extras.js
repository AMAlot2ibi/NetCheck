// أدوات ذكية فوق «دمج الترددات»: ملفات تثبيت، مقارنة الأبراج، وضع الألعاب، سجل الإشارة، إنذار الانقطاع
import { sideText } from './router-bands.js';
import { sleep, median, jitterOf, download, upload, REGIONS, regionPing, awsPing } from './net.js';
import { getTestServer } from './test-server.js';

const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const num = (v) => { const m = /-?\d+(\.\d+)?/.exec(String(v ?? '')); return m ? +m[0] : null; };
const keep = {
  get: (k, d) => { try { return JSON.parse(localStorage.getItem('pingah.keep.' + k)) ?? d; } catch { return d; } },
  set: (k, v) => { try { v == null ? localStorage.removeItem('pingah.keep.' + k) : localStorage.setItem('pingah.keep.' + k, JSON.stringify(v)); return true; } catch { return false; } }
};
const r0 = (v) => (v == null ? '—' : Math.round(v));
const lockText = (l) => `4G: ${sideText(l.lte)} • 5G: ${sideText(l.nr, true)}`;
const copyLock = (l) => JSON.parse(JSON.stringify({ lte: l.lte, nr: l.nr }));

// المتصفح يبطّئ مؤقتات التبويب المخفي، والـ Worker ما يتأثر
let ticker = null; const tickFns = new Set();
const everySecond = (fn) => {
  if (!ticker) {
    try { ticker = new Worker(URL.createObjectURL(new Blob(['setInterval(()=>postMessage(0),1000)'], { type: 'text/javascript' }))); ticker.onmessage = () => tickFns.forEach(f => f()); }
    catch { ticker = setInterval(() => tickFns.forEach(f => f()), 1000); }
  }
  tickFns.add(fn); return () => tickFns.delete(fn);
};
let stopOld = []; // لو انرسمت الصفحة من جديد (دخول ثاني) نوقف القديم

export function mountExtras(root, { bands, onSignal }) {
  stopOld.forEach(f => f()); stopOld = [];
  root.innerHTML = `
    <section class="card" id="xRestore" hidden></section>
    <section class="card" id="xProf"><h2 class="ct">ملفات التثبيت</h2><p class="muted small" style="margin:0">احفظ التثبيت الحالي باسم، وبدّل بينها بضغطة.</p>
      <div class="pw-row"><input class="input" id="pfName" maxlength="24" aria-label="اسم الملف" placeholder="مثال: ألعاب"><button type="button" class="btn ghost" id="pfSave">احفظ الحالي</button></div>
      <div id="pfList"></div><p class="small" id="pfMsg" role="status" style="margin:0"></p></section>
    <section class="card" id="xGame"><h2 class="ct">وضع الألعاب</h2><p class="muted small" style="margin:0">يجرّب خلايا 4G القريبة بالبنق بس، يثبّت الأقل والأثبت، ويراقب بنق منطقة السيرفرات. الإيقاف يرجّع تثبيتك السابق.</p>
      <label class="field">منطقة سيرفرات لعبتك<select class="input" id="gmReg">${REGIONS.map(r => `<option value="${r.id}">${r.name}</option>`).join('')}</select></label>
      <div class="stats3" id="gmStats" hidden><div><small>البنق</small><b id="gmNow">—</b></div><div><small>التذبذب</small><b id="gmJit">—</b></div><div><small>الفقد</small><b id="gmLoss">—</b></div></div>
      <div class="actions" style="margin:0"><button type="button" class="btn primary" id="gmGo">شغّل وضع الألعاب</button></div><p class="small" id="gmMsg" role="status" style="margin:0"></p></section>
    <section class="card" id="xAl"><h2 class="ct">إنذار الانقطاع</h2><p class="muted small" style="margin:0">إشعار على هالجهاز إذا قطع النت أو ارتفع البنق. يشتغل طول ما الصفحة مفتوحة، حتى لو بالخلفية.</p>
      <label class="toggle"><span>شغّل الإنذار</span><input type="checkbox" id="alOn"></label>
      <label class="field">نبهني إذا البنق فوق (ms)<input class="input" id="alMs" dir="ltr" inputmode="numeric" value="${h(keep.get('alertMs', 120))}"></label>
      <p class="small" id="alMsg" role="status" style="margin:0"></p><ul class="ad-log" id="alLog"></ul></section>
    <section class="card wide" id="xCmp"><h2 class="ct">مقارنة الأبراج</h2><p class="muted small" style="margin:0">يثبّت على كل خلية تختارها، يقيس سرعتها وبنقها، ثم يرجّع تثبيتك. كل خلية حوالي دقيقة والنت يقطع بينها، والقياس يستهلك من باقتك (على 5G ممكن يوصل مئات الميقابايت للخلية).</p>
      <div id="cmList"></div><div class="actions" style="margin:0"><button type="button" class="btn primary" id="cmGo">ابدأ المقارنة</button><button type="button" class="btn ghost" id="cmStop" hidden>وقّف وارجع لتثبيتي</button><button type="button" class="btn ghost small" id="cmRef">↻ حدّث الخلايا</button></div>
      <p class="small" id="cmMsg" role="status" style="margin:0"></p><div id="cmRes" style="overflow:auto"></div></section>
    <section class="card wide" id="xLog"><div class="row-between" style="align-items:center;flex-wrap:wrap;gap:10px"><h2 class="ct">سجل الإشارة</h2><div class="chips"><button type="button" class="chip" data-m="rsrp" aria-pressed="true">القوة RSRP</button><button type="button" class="chip" data-m="sinr" aria-pressed="false">النقاوة SINR</button></div></div>
      <p class="muted small" style="margin:0">قراءة كل دقيقة لآخر 24 ساعة، محفوظة في هالمتصفح. تتسجل طول ما الصفحة مفتوحة ومتصلة بالراوتر.</p>
      <div class="lg-key small"><span><i class="k4"></i>4G</span><span><i class="k5"></i>5G</span><span class="muted" id="lgTip"></span></div>
      <div id="lgPlot"></div><p class="small" id="lgSum" style="margin:0"></p>
      <details class="small"><summary>جدول بالساعة</summary><div id="lgTbl" style="overflow:auto"></div></details>
      <div class="actions" style="margin:0"><button type="button" class="btn ghost small" id="lgClr">امسح السجل</button></div></section>`;
  const $ = (id) => root.querySelector('#' + id);
  const alive = () => root.isConnected;
  let working = false, gaming = false, abort = null;
  window.__pingahBusy = () => alive() && (working || gaming);

  /* ---------- ملفات التثبيت ---------- */
  const profMsg = (t) => ($('pfMsg').textContent = t);
  const drawProf = () => {
    const l = keep.get('profiles', []);
    $('pfList').innerHTML = l.length ? `<ul class="mlist">${l.map((p, i) => `<li><span class="mi"><b>${h(p.name)}</b><span class="muted small">${h(lockText(p.lock))}</span></span><span class="cbtns"><button type="button" class="btn ghost small" data-use="${i}">طبّق</button><button type="button" class="btn ghost small" data-rm="${i}" aria-label="احذف ${h(p.name)}">حذف</button></span></li>`).join('')}</ul>` : '<p class="muted small" style="margin:0">ما فيه ملفات محفوظة.</p>';
    $('pfList').querySelectorAll('[data-use]').forEach(b => b.onclick = async () => {
      if (working || gaming) return profMsg('وقّف المقارنة أو وضع الألعاب أول.');
      const p = l[+b.dataset.use]; if (!confirm(`تطبّق «${p.name}»؟ النت ينقطع ثواني.\n${lockText(p.lock)}`)) return;
      profMsg('نطبّق...'); profMsg((await bands.apply(p.lock.lte, p.lock.nr)).text);
    });
    $('pfList').querySelectorAll('[data-rm]').forEach(b => b.onclick = () => { l.splice(+b.dataset.rm, 1); keep.set('profiles', l); drawProf(); });
  };
  $('pfSave').onclick = () => {
    const lock = bands.getLock(), name = $('pfName').value.trim();
    if (!lock) return profMsg('ما قرينا التثبيت من الراوتر.');
    if (working || gaming) return profMsg('وقّف المقارنة أو وضع الألعاب أول.');
    if (!name) return profMsg('اكتب اسم للملف.');
    const l = keep.get('profiles', []).filter(p => p.name !== name); l.push({ name, lock: copyLock(lock) });
    profMsg(keep.set('profiles', l) ? `انحفظ «${name}».` : 'المتصفح ما سمح بالحفظ.'); $('pfName').value = ''; drawProf();
  };
  drawProf();

  /* ---------- استرجاع التثبيت لو انقفلت الصفحة وسط التجربة ---------- */
  const drawRestore = () => {
    const s = keep.get('restore', null), el = $('xRestore'); el.hidden = !s || working || gaming; if (el.hidden) return;
    el.innerHTML = `<h2 class="ct">تثبيتك السابق ما رجع</h2><p class="small" style="margin:0">الصفحة انقفلت قبل ما تنتهي التجربة. تثبيتك كان: ${h(lockText(s))}</p><div class="actions" style="margin:0"><button type="button" class="btn primary" id="rsGo">رجّعه</button><button type="button" class="btn ghost" id="rsNo">خلّه على الحالي</button></div><p class="small" id="rsMsg" role="status" style="margin:0"></p>`;
    $('rsGo').onclick = async () => { $('rsMsg').textContent = 'نرجّعه...'; const r = await bands.apply(s.lte, s.nr); if (r.ok) { keep.set('restore', null); drawRestore(); } else $('rsMsg').textContent = r.text; };
    $('rsNo').onclick = () => { keep.set('restore', null); drawRestore(); };
  };
  drawRestore();
  const restore = async (orig) => { let r; for (let i = 0; i < 3; i++) { r = await bands.apply(orig.lte, orig.nr); if (r.ok) { keep.set('restore', null); return r; } await sleep(4000); } return r; };

  /* ---------- قياس الخلايا ---------- */
  const candidates = () => bands.channels().flatMap(c => c.cells.map(x => ({ nr: c.nr, band: String(c.band), freq: String(c.channel), pci: String(x.pci ?? ''), rsrp: num(x.rsrp), serving: x.serving === '1' })))
    .filter(c => /^\d+$/.test(c.pci) && /^\d+$/.test(c.band) && c.band !== '0' && /^\d+$/.test(c.freq));
  const cName = (c) => `${c.nr ? 'n' : 'B'}${c.band} • PCI ${c.pci}`;
  const onCell = (c) => { const { sig } = bands.signal(); const { extra } = bands.signal(); return c.nr ? [sig.nrpci, extra.nrpci, extra.scc_pci].some(p => String(p ?? '') === c.pci) || String(extra.nrseccell_list || '').split(';').some(p => { const f = p.split(',').map(z => z.trim()); return f[0] === c.freq && f[3] === c.pci; }) : String(sig.pci ?? '') === c.pci; };
  /** يثبّت، ينتظر النت يرجع، يتأكد إنه على نفس الخلية، ويقيس */
  const testCell = async (c, orig, { quick, signal, say }) => {
    const k = c.nr ? 'nr' : 'lte', side = bands.cellSide(k, [{ band: c.band, freq: c.freq, pci: c.pci }]);
    say('نثبّت...'); const a = await bands.apply(c.nr ? orig.lte : side, c.nr ? side : orig.nr);
    if (!a.ok || a.partial) return { c, err: a.ok ? 'الراوتر ما ثبّت على هالخلية' : a.text };
    say('ننتظر النت يرجع...'); const { server } = await getTestServer();
    const end = Date.now() + 45000; let good = 0;
    while (Date.now() < end && !signal.aborted) { const v = await server.ping(); good = v != null && onCell(c) ? good + 1 : 0; if (good >= 3) break; await sleep(1000); }
    if (signal.aborted) return null;
    if (good < 3) return { c, err: 'ما اتصل عليها خلال 45 ثانية' };
    say('نقيس البنق...'); const ps = []; const n = quick ? 15 : 12;
    for (let i = 0; i < n && !signal.aborted; i++) { ps.push(await server.ping()); await sleep(200); }
    const ok = ps.filter(v => v != null), { sig } = bands.signal();
    const res = { c, ping: median(ok), jit: jitterOf(ok), loss: ps.length ? (ps.length - ok.length) / ps.length * 100 : null, rsrp: num(c.nr ? sig.nrrsrp : sig.rsrp), sinr: num(c.nr ? sig.nrsinr : sig.sinr) };
    if (!quick && !signal.aborted) { say('نقيس التنزيل...'); res.down = await download({ seconds: 6, server, signal }); }
    if (!quick && !signal.aborted) { say('نقيس الرفع...'); res.up = await upload({ seconds: 4, server, signal }); }
    return signal.aborted ? null : res;
  };
  const runCells = async (list, opt, onRes) => {
    const orig = copyLock(bands.getLock()); keep.set('restore', orig); working = true; bands.hold(true);
    const ctl = (abort = new AbortController()); const out = []; let err = '';
    try { for (let i = 0; i < list.length && !ctl.signal.aborted && alive(); i++) { const r = await testCell(list[i], orig, { ...opt, signal: ctl.signal, say: (t) => opt.say(`${i + 1} من ${list.length} (${cName(list[i])}): ${t}`) }); if (r) { out.push(r); onRes?.(out); } } }
    catch (e) { err = `وقفت التجربة بخطأ (${e.message}). `; }
    return { orig, out, err, stopped: ctl.signal.aborted, end: () => { working = false; abort = null; bands.hold(false); } };
  };

  /* ---------- مقارنة الأبراج ---------- */
  const cmMsg = (t) => ($('cmMsg').textContent = t);
  let cand = [];
  const drawCand = () => { if (working) return; cand = candidates().slice(0, 12);
    $('cmList').innerHTML = cand.length ? cand.map((c, i) => `<label class="cm-i"><input type="checkbox" data-c="${i}" ${i < 4 ? 'checked' : ''}><span class="pill ${c.nr ? 'cap' : 'bal'}">${c.nr ? '5G' : '4G'}</span><b dir="ltr">${cName(c)}</b><span class="muted small">قناة ${c.freq}${c.rsrp != null ? ` • <bdi dir="ltr">${c.rsrp} dBm</bdi>` : ''}</span>${c.serving ? '<span class="pill near">عليها الحين</span>' : ''}</label>`).join('') : '<p class="muted small" style="margin:0">ننتظر قراءة الخلايا من المودم...</p>'; };
  $('cmRef').onclick = drawCand;
  const drawRes = (rs, fin) => {
    const ok = rs.filter(r => !r.err), fast = ok.filter(r => r.down != null).sort((a, b) => b.down - a.down)[0], low = ok.filter(r => r.ping != null).sort((a, b) => a.ping + (a.jit || 0) - b.ping - (b.jit || 0))[0];
    $('cmRes').innerHTML = `<table class="tbl"><thead><tr><th>الخلية</th><th>تنزيل</th><th>رفع</th><th>بنق</th><th>تذبذب</th><th>RSRP</th><th></th></tr></thead><tbody>${rs.map((r, i) => r.err ? `<tr><td dir="ltr">${cName(r.c)}</td><td colspan="6" class="muted">${h(r.err)}</td></tr>` : `<tr><td><b dir="ltr">${cName(r.c)}</b> ${fin && r === fast ? '<span class="pill live">الأسرع</span>' : ''} ${fin && r === low ? '<span class="pill near">أقل بنق</span>' : ''}</td><td dir="ltr">${r.down == null ? '—' : r0(r.down) + ' Mbps'}</td><td dir="ltr">${r.up == null ? '—' : r0(r.up) + ' Mbps'}</td><td dir="ltr">${r0(r.ping)} ms</td><td dir="ltr">${r0(r.jit)} ms</td><td dir="ltr">${r0(r.rsrp)}</td><td>${fin ? `<button type="button" class="btn ghost small" data-pick="${i}">ثبّت عليها</button>` : ''}</td></tr>`).join('')}</tbody></table>`;
    $('cmRes').querySelectorAll('[data-pick]').forEach(b => b.onclick = async () => {
      if (working || gaming) return cmMsg('وقّف وضع الألعاب أول.');
      const c = rs[+b.dataset.pick].c, l = bands.getLock(), side = bands.cellSide(c.nr ? 'nr' : 'lte', [c]);
      if (!confirm(`تثبّت على ${cName(c)}؟`)) return; cmMsg('نثبّت...'); cmMsg((await bands.apply(c.nr ? l.lte : side, c.nr ? side : l.nr)).text);
    });
  };
  $('cmGo').onclick = async () => {
    if (working || gaming) return cmMsg(gaming ? 'وقّف وضع الألعاب أول.' : 'فيه تجربة شغالة.');
    const list = [...$('cmList').querySelectorAll('input:checked')].map(x => cand[+x.dataset.c]);
    if (!bands.getLock() || !list.length) return cmMsg('اختر خلية وحدة على الأقل.');
    if (!confirm(`نجرّب ${list.length} من الخلايا؟ حوالي ${list.length} دقايق، والنت يقطع بينها. لا تقفل الصفحة.`)) return;
    $('cmGo').disabled = true; $('cmStop').hidden = false; $('cmRes').innerHTML = '';
    const r = await runCells(list, { say: cmMsg }, (o) => drawRes(o, false));
    cmMsg('نرجّع تثبيتك...'); const b = await restore(r.orig); r.end();
    drawRes(r.out, true); $('cmGo').disabled = false; $('cmStop').hidden = true;
    cmMsg(b.ok ? `${r.err || (r.stopped ? 'وقفنا، ' : 'خلصنا، ')}ورجّعنا تثبيتك السابق.` : `ما قدرنا نرجّع تثبيتك (${b.text}). استخدم زر «رجّعه» فوق.`); drawRestore();
  };
  $('cmStop').onclick = () => { abort?.abort(); cmMsg('نوقف...'); };

  /* ---------- وضع الألعاب ---------- */
  const gmMsg = (t) => ($('gmMsg').textContent = t); let gmOrig = null;
  $('gmReg').value = keep.get('gameRegion', 'me-central-1'); $('gmReg').onchange = () => keep.set('gameRegion', $('gmReg').value);
  const gameLoop = async () => {
    let data = [];
    let reg = ''; $('gmStats').hidden = false;
    while (gaming && alive()) {
      if ($('gmReg').value !== reg) { reg = $('gmReg').value; data = []; await regionPing(reg, 1); }
      data.push(await awsPing(reg)); if (data.length > 120) data.shift();
      const ok = data.filter(v => v != null), u = (v, x) => (v == null ? '—' : `${Math.round(v)} ${x}`);
      $('gmNow').textContent = u(data[data.length - 1], 'ms'); $('gmJit').textContent = u(jitterOf(ok), 'ms'); $('gmLoss').textContent = u((1 - ok.length / data.length) * 100, '%');
      await sleep(1000);
    }
  };
  $('gmGo').onclick = async () => {
    const b = $('gmGo');
    if (gaming) { b.disabled = true; gaming = false; gmMsg('نرجّع تثبيتك...'); const r = await restore(gmOrig); b.disabled = false; b.textContent = 'شغّل وضع الألعاب'; $('gmStats').hidden = true; gmMsg(r.ok ? 'وقف، ورجّعنا تثبيتك السابق.' : r.text); drawRestore(); return; }
    if (working) { if (b.dataset.run) abort?.abort(); else gmMsg('فيه مقارنة شغالة. انتظرها تخلص.'); return; }
    if (!bands.getLock()) return gmMsg('ما قرينا التثبيت من الراوتر.');
    const list = candidates().filter(c => !c.nr).sort((x, y) => (y.serving - x.serving) || (y.rsrp ?? -200) - (x.rsrp ?? -200)).slice(0, 4);
    if (!list.length) return gmMsg('المودم ما عطانا خلايا 4G نجرّبها.');
    if (!confirm(`نجرّب ${list.length} من خلايا 4G ونثبّت الأفضل؟ لا تشغّله وإنت داخل مباراة: النت يقطع لين يخلص (دقيقة إلى ${list.length} دقايق).`)) return;
    b.dataset.run = '1'; b.textContent = 'وقّف التجربة';
    const r = await runCells(list, { quick: true, say: gmMsg }); delete b.dataset.run;
    const best = r.out.filter(x => !x.err && x.ping != null).sort((x, y) => (x.ping + (x.jit || 0) * 2 + x.loss * 5) - (y.ping + (y.jit || 0) * 2 + y.loss * 5))[0];
    let ok = null;
    if (best && !r.stopped && alive()) { gmMsg('نثبّت الأفضل...'); ok = await bands.apply(bands.cellSide('lte', [best.c]), r.orig.nr); }
    if (!ok?.ok) { gmMsg('نرجّع تثبيتك...'); const x = await restore(r.orig); r.end(); b.textContent = 'شغّل وضع الألعاب'; gmMsg(`${r.err || r.stopped ? r.err || 'وقفنا.' : 'ما لقينا خلية نثبّت عليها.'} ${x.ok ? 'رجّعنا تثبيتك السابق.' : x.text}`); return drawRestore(); }
    gmOrig = r.orig; gaming = true; r.end(); b.textContent = 'أوقف وضع الألعاب'; gmMsg(`مثبّت على ${cName(best.c)}: بنق ${r0(best.ping)} وتذبذب ${r0(best.jit)} ms وقت التجربة.`); gameLoop();
  };

  /* ---------- سجل الإشارة ---------- */
  let log = keep.get('log', []), metric = 'rsrp', acc = [], lastMin = Math.floor(Date.now() / 60000);
  // صف واحد: [الدقيقة, rsrp4, sinr4, rsrp5, sinr5, الباند]
  const push = (m) => { if (!acc.length) return; const avg = (i) => { const v = acc.map(a => a[i]).filter(x => x != null); return v.length ? +(v.reduce((a, b) => a + b, 0) / v.length).toFixed(1) : null; };
    log = log.filter(r => r[0] > m - 1440); log.push([m, avg(0), avg(1), avg(2), avg(3), acc[acc.length - 1][4]]); acc = []; keep.set('log', log); drawLog(); };
  onSignal((s) => { const m = Math.floor(Date.now() / 60000); if (m !== lastMin) { push(lastMin); lastMin = m; }
    acc.push([num(s.rsrp), num(s.sinr), num(s.nrrsrp), num(s.nrsinr), String(s.band || '').slice(0, 80)]); if (!cand.length) drawCand(); });
  const hm = (m) => new Date(m * 60000).toLocaleTimeString('en-GB', { hour: '2-digit', minute: '2-digit' });
  const drawLog = () => {
    const box = $('lgPlot'), i4 = metric === 'rsrp' ? 1 : 2, i5 = i4 + 2, unit = metric === 'rsrp' ? 'dBm' : 'dB';
    const vals = log.flatMap(r => [r[i4], r[i5]]).filter(v => v != null);
    if (vals.length < 1 || log.length < 2) { box.innerHTML = '<p class="muted small" style="margin:0;padding:24px 0;text-align:center">يبدأ الرسم بعد دقيقتين من التسجيل.</p>'; $('lgSum').textContent = ''; $('lgTbl').innerHTML = ''; return; }
    const W = Math.max(280, box.clientWidth || 600), H = 200, L = 38, B = 22, T = 8, x0 = log[0][0], x1 = log[log.length - 1][0];
    const lo = Math.floor((Math.min(...vals) - 2) / 10) * 10, hi = Math.ceil((Math.max(...vals) + 2) / 10) * 10;
    const X = (m) => L + (m - x0) / Math.max(1, x1 - x0) * (W - L - 8), Y = (v) => T + (hi - v) / (hi - lo) * (H - T - B);
    const path = (i) => { let d = '', p = null; for (const r of log) { if (r[i] == null) { p = null; continue; } d += `${p != null && r[0] - p <= 3 ? 'L' : 'M'}${X(r[0]).toFixed(1)} ${Y(r[i]).toFixed(1)}`; p = r[0]; } return d; };
    const step = hi - lo > 40 ? 20 : 10; let g = ''; for (let v = lo; v <= hi; v += step) g += `<line x1="${L}" x2="${W - 8}" y1="${Y(v)}" y2="${Y(v)}" class="gr"/><text x="${L - 6}" y="${Y(v) + 4}" text-anchor="end">${v}</text>`;
    const nT = Math.min(W < 480 ? 3 : 5, x1 - x0 + 1); for (let i = 0; i < nT; i++) { const m = Math.round(x0 + (x1 - x0) * i / (nT - 1)); g += `<text x="${X(m)}" y="${H - 4}" text-anchor="${i === 0 ? 'start' : i === nT - 1 ? 'end' : 'middle'}">${hm(m)}</text>`; }
    box.innerHTML = `<svg class="lg" direction="ltr" width="${W}" height="${H}" role="img" aria-label="${metric.toUpperCase()} من ${hm(x0)} إلى ${hm(x1)}">${g}<path class="s4" d="${path(i4)}"/><path class="s5" d="${path(i5)}"/><line id="lgX" class="cx" y1="${T}" y2="${H - B}" x1="-9" x2="-9"/></svg>`;
    const svg = box.firstChild, tip = $('lgTip');
    svg.onpointermove = (e) => { const m = x0 + (e.clientX - svg.getBoundingClientRect().left - L) / (W - L - 8) * (x1 - x0); const r = log.reduce((a, b) => (Math.abs(b[0] - m) < Math.abs(a[0] - m) ? b : a)); const l = svg.querySelector('#lgX'); l.setAttribute('x1', X(r[0])); l.setAttribute('x2', X(r[0])); tip.innerHTML = `<bdi>${hm(r[0])}</bdi> • 4G <bdi dir="ltr">${r[i4] ?? '—'}</bdi> • 5G <bdi dir="ltr">${r[i5] ?? '—'}</bdi> ${unit} • <bdi>${h(r[5])}</bdi>`; };
    svg.onpointerleave = () => { tip.textContent = ''; svg.querySelector('#lgX').setAttribute('x1', -9); svg.querySelector('#lgX').setAttribute('x2', -9); };
    const hrs = new Map(); log.forEach(r => { const d = new Date(r[0] * 60000); d.setMinutes(0, 0, 0); const k = +d; hrs.has(k) || hrs.set(k, []); hrs.get(k).push(r); });
    const mean = (rs, i) => { const v = rs.map(r => r[i]).filter(z => z != null); return v.length ? v.reduce((a, b) => a + b, 0) / v.length : null; };
    const rows = [...hrs].map(([k, rs]) => ({ t: hm(k / 60000), a: mean(rs, i4), b: mean(rs, i5), n: rs.length }));
    $('lgTbl').innerHTML = `<table class="tbl"><thead><tr><th>الساعة</th><th>4G (${unit})</th><th>5G (${unit})</th><th>قراءات</th></tr></thead><tbody>${rows.map(r => `<tr><td dir="ltr">${r.t}</td><td dir="ltr">${r0(r.a)}</td><td dir="ltr">${r0(r.b)}</td><td>${r.n}</td></tr>`).join('')}</tbody></table>`;
    const full = rows.filter(r => r.n >= 20 && r.a != null).sort((a, b) => a.a - b.a);
    $('lgSum').innerHTML = full.length >= 2 ? `أضعف ساعة لـ 4G: <bdi>${full[0].t}</bdi> (<bdi dir="ltr">${r0(full[0].a)} ${unit}</bdi>)، وأفضلها <bdi>${full[full.length - 1].t}</bdi> (<bdi dir="ltr">${r0(full[full.length - 1].a)} ${unit}</bdi>).` : '';
  };
  root.querySelectorAll('[data-m]').forEach(b => b.onclick = () => { metric = b.dataset.m; root.querySelectorAll('[data-m]').forEach(x => x.setAttribute('aria-pressed', x === b)); drawLog(); });
  $('lgClr').onclick = () => { if (!confirm('تمسح سجل الإشارة؟')) return; log = []; keep.set('log', null); drawLog(); };
  const ro = new ResizeObserver(() => { if (root.clientWidth !== ro.w) { ro.w = root.clientWidth; drawLog(); } }); ro.observe(root); stopOld.push(() => ro.disconnect());

  /* ---------- إنذار الانقطاع ---------- */
  const evs = keep.get('events', []); const alMsg = (t) => ($('alMsg').textContent = t);
  const drawEv = () => ($('alLog').innerHTML = evs.slice(0, 6).map(e => `<li><span class="ev ${e.k === 'up' ? 'in' : 'fail'}"></span><span class="what">${h(e.t)}</span><time dir="ltr">${new Date(e.at).toLocaleString('en-GB', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })}</time></li>`).join(''));
  const alert2 = (k, t) => { evs.unshift({ k, t, at: Date.now() }); evs.length = Math.min(evs.length, 50); keep.set('events', evs); drawEv(); try { if (window.Notification?.permission === 'granted') new Notification('بِنقة', { body: t, tag: 'pingah-' + k }); } catch {} };
  let sec = 0, inFlight = false, fails = 0, downAt = 0, recent = [], hiAt = 0;
  const check = async () => {
    if (!$('alOn')?.checked || working || inFlight) { if (working) { fails = 0; downAt = 0; recent = []; } return; }
    inFlight = true;
    try {
      const { server } = await getTestServer(); let v = await server.ping(); if (v == null) v = await awsPing('eu-central-1'); // نتأكد من سيرفر ثاني قبل ما نحسبه انقطاع
      if (working) return;
      if (v == null) { if (++fails === 1) downAt = Date.now(); if (fails === 3) alert2('down', 'النت مقطوع.'); alMsg(fails >= 3 ? 'النت مقطوع.' : 'ما وصل رد، نتأكد...'); return; }
      if (fails >= 3) { alert2('up', `رجع النت بعد ${Math.max(1, Math.round((Date.now() - downAt) / 1000))} ثانية.`); recent = []; } fails = 0;
      recent.push(v); if (recent.length > 6) recent.shift(); const md = median(recent), lim = keep.get('alertMs', 120);
      alMsg(`شغال • البنق ${Math.round(v)} ms`);
      if (recent.length === 6 && md > lim && Date.now() - hiAt > 10 * 60e3) { hiAt = Date.now(); alert2('high', `البنق مرتفع: ${Math.round(md)} ms.`); }
    } catch { /* نحاول المرة الجاية */ } finally { inFlight = false; }
  };
  stopOld.push(everySecond(() => { if (alive() && ++sec % 5 === 0) check(); }));
  $('alMs').onchange = (e) => { const v = +e.target.value; if (v >= 10 && v <= 2000) { keep.set('alertMs', v); alMsg('انحفظ الحد.'); } else { e.target.value = keep.get('alertMs', 120); alMsg('اكتب رقم بين 10 و 2000.'); } };
  $('alOn').checked = keep.get('alertOn', false);
  $('alOn').onchange = async (e) => { const on = e.target.checked; keep.set('alertOn', on); fails = 0; recent = []; if (!on) return alMsg('الإنذار مقفل.');
    const p = window.Notification ? await Notification.requestPermission().catch(() => 'denied') : 'denied'; alMsg(p === 'granted' ? 'الإنذار شغال.' : 'المتصفح مانع الإشعارات لهالموقع. الإنذار بيتسجل هنا بس، لين تسمح بها من إعدادات الموقع.'); };
  drawEv(); drawCand();
  addEventListener('beforeunload', (e) => { if (working && alive()) e.preventDefault(); });
}
