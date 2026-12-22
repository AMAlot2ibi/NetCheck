// أدوات الراوتر (هواوي / ZOWEE HiLink) عن طريق إضافة بِنقة
import { ext } from './router.js';
import { pref } from './store.js';
import { SmoothNumber, reveal } from './motion.js';
import { mountSignal } from './router-signal.js';
import { mountBands } from './router-bands.js';
import { mountExtras } from './router-extras.js';
import { mountPortCheck } from './router-portcheck.js';

const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const parse = (t) => new DOMParser().parseFromString(t, 'text/xml');
const code = (doc) => doc.querySelector('error > code')?.textContent || '';
const obj = (el) => Object.fromEntries([...(el?.children || [])].map(c => [c.tagName, (c.textContent || '').trim()]));
const isOK = (t) => /<response>\s*OK\s*<\/response>/i.test(t);

let ip = pref.get('routerIP', '192.168.8.1');

async function xget(path) {
  const d = parse(await ext.call('get', { ip, path }));
  const c = code(d); if (c) throw Object.assign(new Error(c), { code: c });
  return d;
}
const xpost = (path, body, json = false) => ext.call('post', { ip, path, body, json });
async function xupdate(path, fields) {
  const d = await xget(path); const resp = d.querySelector('response');
  if (!resp) throw new Error('NOAPI');
  for (const [k, v] of Object.entries(fields)) {
    let el = resp.querySelector(k); if (!el) { el = d.createElement(k); resp.appendChild(el); }
    el.textContent = v;
  }
  const body = '<?xml version="1.0" encoding="UTF-8"?><request>' + [...resp.children].map(c => `<${c.tagName}>${h(c.textContent)}</${c.tagName}>`).join('') + '</request>';
  return xpost(path, body);
}
const say = (el, t, ok) => { el.textContent = t; el.style.color = ok == null ? '' : ok ? 'var(--good)' : 'var(--warn)'; };
const errText = (e) => e?.code === '100003' || e?.message === '100003' ? 'انتهت الجلسة. سجّل دخول للراوتر من جديد.' : e?.message === 'NO_EXT' ? 'الإضافة ما ترد. حدّث الصفحة.' : `الراوتر رفض الطلب (${h(e?.code || e?.message || '')}).`;

const MODES = { '00': 'تلقائي', '03': '4G فقط', '08': '5G فقط', '04': '5G NSA', '05': '5G SA', '06': 'NSA + SA', '0302': '4G + 3G' };
const LTE_COMMON = [1, 3, 7, 8, 20, 28, 38, 40, 41, 42];
const NR_COMMON = [1, 3, 28, 41, 77, 78, 79];
const ALL_MASK = '7FFFFFFFFFFFFFFF';
const GAMES = [
  { id: 'cod', t: 'Call of Duty', tcp: [[1935, 1935], [3478, 3480]], udp: [[3074, 3079], [3478, 3479]] },
  { id: 'fc', t: 'FC (FIFA)', tcp: [[3478, 3480]], udp: [[3074, 3074], [3478, 3479]] },
  { id: 'psn', t: 'PSN عام', tcp: [[3478, 3480]], udp: [[3478, 3479]] }
];
const DNS_PRESETS = [['Cloudflare', '1.1.1.1', '1.0.0.1'], ['Google', '8.8.8.8', '8.8.4.4'], ['Quad9', '9.9.9.9', '149.112.112.112'], ['AdGuard', '94.140.14.14', '94.140.15.15']];

export async function mountRouterTools(root) {
  root.innerHTML = `
    <div class="card" id="rConn">
      <div class="row-between" style="align-items:center;flex-wrap:wrap;gap:10px"><h2 style="margin:0;font-weight:300;font-size:26px">الاتصال بالراوتر</h2>
        <div class="conn-state"><span class="muted small" id="rState">غير متصل</span><button class="btn ghost small" id="rReboot" type="button" hidden>إعادة تشغيل الراوتر</button></div></div>
      <p class="small" id="rebootMsg" role="status" style="margin:0"></p>
      <div class="chips" id="rFound"><span class="muted small">نبحث عن راوترك...</span></div>
      <div class="grid2">
        <label class="field">عنوان الراوتر<input class="input" id="rIP" dir="ltr" value="${h(ip)}" inputmode="decimal"></label>
        <label class="field">اسم المستخدم<input class="input" id="rUser" dir="ltr" value="${h(pref.get('routerUser', 'admin'))}" autocomplete="username"></label>
        <label class="field">الباسورد<input class="input" id="rPass" dir="ltr" type="password" autocomplete="current-password" placeholder="باسورد صفحة الراوتر"></label>
        <label class="toggle"><span>احفظ الباسورد في الإضافة (على هذا الجهاز بس)</span><input type="checkbox" id="rRemember" checked></label>
      </div>
      <div class="actions"><button class="btn primary" id="rLogin" type="button">اتصل</button><button class="btn ghost small" id="rForget" type="button">انسَ الباسورد</button></div>
      <p class="small muted" id="rMsg" role="status"></p>
    </div>
    <div id="rTools" hidden></div>`;
  const $ = (id) => root.querySelector('#' + id);

  // البحث التلقائي
  ext.call('detect').then(list => {
    const box = $('rFound');
    if (!list?.length) { box.innerHTML = '<span class="muted small">ما لقينا راوتر تلقائياً. اكتب العنوان.</span>'; return; }
    const mine = list.find(r => r.ip === ip) || list[0]; routerName = mine?.name || '';
    if ($('rState').style.color) $('rState').innerHTML = `متصل · ${routerName ? h(routerName) + ' · ' : ''}<span dir="ltr">${h(ip)}</span>`;
    box.innerHTML = list.map(r => `<button type="button" class="chip" data-ip="${h(r.ip)}" aria-pressed="${r.ip === ip}">${h(r.name)} <span class="muted" dir="ltr">${h(r.ip)}</span></button>`).join('');
    box.querySelectorAll('.chip').forEach(b => b.onclick = () => { $('rIP').value = b.dataset.ip; box.querySelectorAll('.chip').forEach(x => x.setAttribute('aria-pressed', x === b)); });
    if (!list.some(r => r.ip === ip) && list[0]?.hilink) $('rIP').value = list[0].ip;
  }).catch(() => {});

  let routerName = '';
  const connected = async () => {
    $('rState').innerHTML = `متصل · ${routerName ? h(routerName) + ' · ' : ''}<span dir="ltr">${h(ip)}</span>`; $('rState').style.color = 'var(--good)';
    $('rReboot').hidden = false;
    await mountTools($('rTools'));
  };
  $('rReboot').onclick = async () => {
    if (!confirm('أكيد تبي تعيد تشغيل الراوتر؟ النت بينقطع حوالي دقيقتين.')) return;
    try { const t = await xpost('/api/device/control', '<?xml version="1.0" encoding="UTF-8"?><request><Control>1</Control></request>'); say($('rebootMsg'), isOK(t) ? 'الراوتر يعيد التشغيل الحين. ارجع بعد دقيقتين وسجّل دخول.' : 'ما تم.', isOK(t)); }
    catch (e) { say($('rebootMsg'), errText(e), false); }
  };

  // دخول تلقائي بالباسورد المحفوظ
  if (await ext.call('hasSaved', { ip }).catch(() => false)) {
    say($('rMsg'), 'ندخل بالباسورد المحفوظ...');
    if (await ext.call('autoLogin', { ip }).catch(() => false)) { say($('rMsg'), ''); await connected(); }
    else say($('rMsg'), 'الباسورد المحفوظ ما اشتغل. اكتبه من جديد.', false);
  }

  $('rLogin').onclick = async () => {
    ip = $('rIP').value.trim(); pref.set('routerIP', ip); pref.set('routerUser', $('rUser').value.trim() || 'admin');
    const btn = $('rLogin'); btn.disabled = true; say($('rMsg'), 'نتصل...');
    try {
      const r = await ext.call('login', { ip, user: $('rUser').value.trim() || 'admin', password: $('rPass').value, remember: $('rRemember').checked });
      $('rPass').value = '';
      if (r.ok) { say($('rMsg'), r.stage === 'tab' ? 'تم الدخول عن طريق صفحة الراوتر. خلّ تبويب الراوتر مفتوح بالخلفية.' : 'تم الدخول.', true); await connected(); }
      else say($('rMsg'), ['108006', '108007', '108010'].includes(r.code) ? `الراوتر يقول الباسورد غلط (${h(r.code)}). تأكد منه، ولا تكرر كثير عشان ما ينقفل الحساب.` : r.code === '108003' ? 'الحساب مقفول مؤقتاً من محاولات كثيرة. انتظر دقيقة.' : r.code === 'NET' ? 'ما وصلنا للراوتر. تأكد إنك متصل بشبكته والعنوان صحيح.' : `الراوتر رفض الدخول (${h(r.code)}${r.direct && r.direct !== r.code ? ' / ' + h(r.direct) : ''}). أرسل لي الرمز.`, false);
    } catch (e) { say($('rMsg'), errText(e), false); }
    btn.disabled = false;
  };
  $('rForget').onclick = async () => { await ext.call('forget', { ip }).catch(() => {}); say($('rMsg'), 'انحذف الباسورد المحفوظ.', true); };
}

async function mountTools(box) {
  box.hidden = false;
  box.innerHTML = `
    <section class="card rv sig-card" id="cSig" style="margin-top:16px"></section>
    <section class="card rv sig-card" id="cBands" style="margin-top:16px"></section>
    <div id="cExtras" class="xgrid"></div>
    <section class="card" id="cPortChk" style="margin-top:16px"></section>
    <div class="grid2" style="margin-top:16px">
      <section class="card rv" id="cMode"><h2 class="ct">وضع الشبكة</h2><div id="modeBody" class="muted small">نقرأ...</div><p class="small" id="modeMsg" role="status"></p></section>
      <section class="card rv" id="cPorts"><h2 class="ct">البورتات والبلايستيشن</h2><div id="portBody"></div><p class="small" id="portMsg" role="status"></p></section>
      <section class="card rv" id="cDNS"><h2 class="ct">DNS الراوتر</h2><div id="dnsBody"></div><p class="small" id="dnsMsg" role="status"></p></section>
      <section class="card rv" id="cDev"><h2 class="ct">الأجهزة و IP ثابت</h2><div id="devBody" class="muted small">نقرأ...</div><p class="small" id="devMsg" role="status"></p></section>
      <section class="card rv" id="cWifi"><h2 class="ct">الواي فاي</h2><div id="wifiBody" class="muted small">نقرأ...</div><p class="small" id="wifiMsg" role="status"></p></section>
    </div>
    <style>.ct{margin:0;font-weight:300;font-size:24px}</style>`;
  reveal(box);
  const q = (id) => box.querySelector('#' + id);
  // الإشارة تغذي «دمج الترددات» بنفس القراءات (بدون طلبات زيادة على الراوتر)
  const subs = []; mountSignal(q('cSig'), { xget, obj, onData: (s, x) => subs.forEach(f => f(s, x)) });
  const bands = mountBands(q('cBands'), { xget, xpost, isOK, onSignal: (f) => subs.push(f) });
  mountExtras(q('cExtras'), { bands, onSignal: (f) => subs.push(f) });
  const pc = mountPortCheck(q('cPortChk'), { xget, obj }); q('devBody').addEventListener('port:check', (e) => pc.open(e.detail));
  // لو الراوتر ما يدعم قفل الترددات نعرض نطاقات الشبكة (الطريقة العامة) في بطاقة الشبكة
  let bandsFallback = false; q('cBands').addEventListener('bands:unsupported', () => { bandsFallback = true; modes(q, true); });
  modes(q, false); ports(q); dns(q); devices(q); wifi(q);
}

/* ---------- وضع الشبكة والنطاقات ---------- */
async function modes(q, showBands = false) {
  const body = q('modeBody'), msg = q('modeMsg');
  if (showBands) body.dataset.bands = '1'; // النطاقات هنا بس لو الراوتر ما يدعم «دمج الترددات»
  const bits = (hex) => { const out = []; try { let m = BigInt('0x' + (hex || '0')); for (let b = 0; b < 64; b++) if (m & (1n << BigInt(b))) out.push(b + 1); } catch {} return out; };
  const mask = (bands) => bands.reduce((m, b) => m | (1n << BigInt(b - 1)), 0n).toString(16).toUpperCase();
  const load = async () => {
    try {
      const nm = obj((await xget('/api/net/net-mode')).querySelector('response'));
      let access = [], lteList = [], nrList = [];
      try {
        const d = await xget('/api/net/net-mode-list');
        access = [...d.querySelectorAll('AccessList > Access')].map(e => e.textContent.trim());
        d.querySelectorAll('*').forEach(el => {
          if (/BandList$/i.test(el.tagName)) {
            const vals = [...el.children].map(c => c.querySelector('Value')?.textContent?.trim()).filter(v => v && !/^(7|3)FFFFFFF/i.test(v));
            const set = new Set(vals.flatMap(bits));
            if (/nr/i.test(el.tagName)) nrList = [...set]; else if (/lte/i.test(el.tagName)) lteList = [...set];
          }
        });
      } catch {}
      const nrKey = Object.keys(nm).find(k => /^nr.?band/i.test(k));
      const modesAvail = (access.length ? access : Object.keys(MODES)).filter(m => MODES[m]);
      const lteSel = /^(7|3)FFFFFFF/i.test(nm.LTEBand || '') ? [] : bits(nm.LTEBand);
      const lteOpts = (lteList.length ? lteList : LTE_COMMON).sort((a, b) => a - b);
      const nrRaw = nrKey ? nm[nrKey] : '';
      const nrIsList = /,|^n/i.test(nrRaw);
      const nrSel = !nrRaw || /^(7|3)FFFFFFF/i.test(nrRaw) ? [] : nrIsList ? nrRaw.split(',').map(x => +x.replace(/\D/g, '')).filter(Boolean) : bits(nrRaw);
      const nrOpts = [...new Set([...(nrList.length ? nrList : NR_COMMON), ...nrSel])].sort((a, b) => a - b);
      body.className = '';
      body.innerHTML = `
        <div><h3 style="margin-bottom:8px">الوضع</h3><div class="chips">${modesAvail.map(m => `<button type="button" class="chip" data-mode="${m}" aria-pressed="${nm.NetworkMode === m}">${MODES[m]}</button>`).join('')}</div></div>
        ${body.dataset.bands ? `<div><h3 style="margin:12px 0 8px">نطاقات 4G <span class="small">(${lteSel.length ? 'مثبّتة' : 'الكل'})</span></h3><div class="chips" id="lteC">${lteOpts.map(b => `<button type="button" class="chip" data-b="${b}" aria-pressed="${lteSel.includes(b)}">B${b}</button>`).join('')}</div></div>
        <div class="actions"><button class="btn primary small" id="lteApply" type="button">ثبّت المختار</button><button class="btn ghost small" id="lteAll" type="button">الكل</button></div>
        ${nrKey ? `<div><h3 style="margin:12px 0 8px">نطاقات 5G <span class="small">(${nrSel.length ? 'مثبّتة' : 'الكل'})</span></h3><div class="chips" id="nrC">${nrOpts.map(b => `<button type="button" class="chip" data-b="${b}" aria-pressed="${nrSel.includes(b)}">n${b}</button>`).join('')}</div></div>
        <div class="actions"><button class="btn primary small" id="nrApply" type="button">ثبّت المختار</button><button class="btn ghost small" id="nrAll" type="button">الكل</button></div>` : ''}` : ''}`;
      body.querySelectorAll('[data-mode]').forEach(b => b.onclick = () => run(xupdate('/api/net/net-mode', { NetworkMode: b.dataset.mode }), 'تغيّر الوضع. ممكن ينقطع النت ثواني.'));
      body.querySelectorAll('#lteC .chip, #nrC .chip').forEach(b => b.onclick = () => b.setAttribute('aria-pressed', b.getAttribute('aria-pressed') !== 'true'));
      const picked = (id) => [...body.querySelectorAll(`#${id} .chip[aria-pressed="true"]`)].map(b => +b.dataset.b);
      if (body.dataset.bands) {
      body.querySelector('#lteApply').onclick = () => { const p = picked('lteC'); run(xupdate('/api/net/net-mode', { LTEBand: p.length ? mask(p) : ALL_MASK }), 'ثبّتنا نطاقات 4G. إذا انقطع النت اضغط "الكل".'); };
      body.querySelector('#lteAll').onclick = () => run(xupdate('/api/net/net-mode', { LTEBand: ALL_MASK }), 'رجعت كل نطاقات 4G.');
      if (nrKey) {
        const nrVal = (p) => !p.length ? (nrIsList ? nrOpts.map(b => (nrRaw.toLowerCase().startsWith('n') ? 'n' : '') + b).join(',') : ALL_MASK) : nrIsList ? p.map(b => (nrRaw.toLowerCase().startsWith('n') ? 'n' : '') + b).join(',') : mask(p);
        body.querySelector('#nrApply').onclick = () => run(xupdate('/api/net/net-mode', { [nrKey]: nrVal(picked('nrC')) }), 'ثبّتنا نطاقات 5G. إذا انقطع النت اضغط "الكل".');
        body.querySelector('#nrAll').onclick = () => run(xupdate('/api/net/net-mode', { [nrKey]: nrVal([]) }), 'رجعت كل نطاقات 5G.');
      }
      }
    } catch (e) { body.textContent = errText(e); }
  };
  const run = async (p, ok) => { say(msg, 'نطبّق...'); try { const t = await p; say(msg, isOK(t) ? ok : 'الراوتر ما قبل التغيير.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load(); };
  load();
}

/* ---------- البورتات + DMZ + UPnP ---------- */
async function ports(q) {
  const body = q('portBody'), msg = q('portMsg');
  const merge = (rs) => { const s = [...rs].sort((a, b) => a[0] - b[0]); const out = []; for (const r of s) { const l = out[out.length - 1]; if (l && r[0] <= l[1] + 1) l[1] = Math.max(l[1], r[1]); else out.push([...r]); } return out; };
  const load = async () => {
    let vs = [], dmz = {}, upnp = {};
    try { vs = [...(await xget('/api/security/virtual-servers')).querySelectorAll('Server')].map(obj); } catch (e) { if (e.code === '100003') { body.textContent = errText(e); return; } }
    try { dmz = obj((await xget('/api/security/dmz')).querySelector('response')); } catch {}
    try { upnp = obj((await xget('/api/security/upnp')).querySelector('response')); } catch {}
    const proto = (p) => (p === '6' ? 'TCP' : p === '17' ? 'UDP' : 'TCP+UDP');
    const psIP = pref.get('psIP', '');
    body.innerHTML = `
      <label class="field">IP البلايستيشن<input class="input" id="psIP" dir="ltr" value="${h(psIP)}" placeholder="192.168.8.20"></label>
      <div class="chips">${GAMES.map(g => `<button type="button" class="chip" data-g="${g.id}" aria-pressed="false">${g.t}</button>`).join('')}</div>
      <div class="actions"><button class="btn primary small" id="pApply" type="button">افتح بورتات المختار</button><button class="btn ghost small" id="pClear" type="button">احذف بورتات بِنقة</button></div>
      <div style="overflow:auto"><table class="tbl"><thead><tr><th>الاسم</th><th>البروتوكول</th><th>المنافذ</th><th>الجهاز</th><th></th></tr></thead><tbody>
      ${vs.length ? vs.map((s, i) => `<tr><td>${h(s.VirtualServerIPName)}</td><td>${proto(s.VirtualServerProtocol)}</td><td dir="ltr">${h(s.VirtualServerWanPort)}${s.VirtualServerWanEndPort && s.VirtualServerWanEndPort !== s.VirtualServerWanPort ? '-' + h(s.VirtualServerWanEndPort) : ''}</td><td dir="ltr">${h(s.VirtualServerIPAddress)}</td><td><button type="button" class="link" data-del="${i}" aria-label="احذف ${h(s.VirtualServerIPName)}">حذف</button></td></tr>`).join('') : '<tr><td colspan="5" class="muted">ما فيه بورتات مفتوحة.</td></tr>'}
      </tbody></table></div>
      <label class="toggle"><span>UPnP (يخلي البلايستيشن يفتح بورتاته بنفسه)</span><input type="checkbox" id="upnp" ${upnp.UpnpStatus === '1' ? 'checked' : ''} ${upnp.UpnpStatus == null ? 'disabled' : ''}></label>
      <label class="toggle"><span>DMZ للبلايستيشن</span><input type="checkbox" id="dmz" ${dmz.DmzStatus === '1' ? 'checked' : ''} ${dmz.DmzStatus == null ? 'disabled' : ''}></label>`;
    body.querySelectorAll('[data-g]').forEach(b => b.onclick = () => b.setAttribute('aria-pressed', b.getAttribute('aria-pressed') !== 'true'));
    const writeServers = async (list) => {
      const fields = vs.length ? Object.keys(vs[0]) : ['VirtualServerIPName', 'VirtualServerStatus', 'VirtualServerRemoteIP', 'VirtualServerWanPort', 'VirtualServerWanEndPort', 'VirtualServerLanPort', 'VirtualServerLanEndPort', 'VirtualServerIPAddress', 'VirtualServerProtocol'];
      const xml = '<?xml version="1.0" encoding="UTF-8"?><request><Servers>' + list.map(s => '<Server>' + fields.map(f => `<${f}>${h(s[f] ?? '')}</${f}>`).join('') + '</Server>').join('') + '</Servers></request>';
      return xpost('/api/security/virtual-servers', xml);
    };
    body.querySelector('#pApply').onclick = async () => {
      const ipv = body.querySelector('#psIP').value.trim(); pref.set('psIP', ipv);
      const games = GAMES.filter(g => body.querySelector(`[data-g="${g.id}"]`).getAttribute('aria-pressed') === 'true');
      if (!/^\d+\.\d+\.\d+\.\d+$/.test(ipv)) return say(msg, 'اكتب IP البلايستيشن أول.', false);
      if (!games.length) return say(msg, 'اختر لعبة وحدة على الأقل.', false);
      const add = [];
      for (const [p, codeP] of [['tcp', '6'], ['udp', '17']]) merge(games.flatMap(g => g[p])).forEach(([a, b], n) => add.push({ VirtualServerIPName: `NC_${p.toUpperCase()}_${n + 1}`, VirtualServerStatus: '1', VirtualServerRemoteIP: '', VirtualServerWanPort: a, VirtualServerWanEndPort: b, VirtualServerLanPort: a, VirtualServerLanEndPort: b, VirtualServerIPAddress: ipv, VirtualServerProtocol: codeP }));
      say(msg, 'نفتح البورتات...');
      try { const t = await writeServers([...vs.filter(s => !s.VirtualServerIPName.startsWith('NC_')), ...add]); say(msg, isOK(t) ? `فتحنا بورتات: ${games.map(g => g.t).join('، ')}. أعد اختبار الاتصال في البلايستيشن.` : 'الراوتر ما قبل.', isOK(t)); } catch (e) { say(msg, errText(e), false); }
      load();
    };
    body.querySelector('#pClear').onclick = async () => { try { const t = await writeServers(vs.filter(s => !s.VirtualServerIPName.startsWith('NC_'))); say(msg, isOK(t) ? 'حذفنا بورتات بِنقة.' : 'ما تم.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load(); };
    body.querySelectorAll('[data-del]').forEach(b => b.onclick = async () => {
      const i = +b.dataset.del; if (!confirm(`نحذف ${vs[i].VirtualServerIPName}؟`)) return;
      try { const t = await writeServers(vs.filter((_, j) => j !== i)); say(msg, isOK(t) ? 'انحذف.' : 'ما تم.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load();
    });
    body.querySelector('#upnp').onchange = async (e) => { try { const t = await xupdate('/api/security/upnp', { UpnpStatus: e.target.checked ? '1' : '0' }); say(msg, isOK(t) ? `UPnP ${e.target.checked ? 'مفعّل' : 'مقفل'}.` : 'ما تم.', isOK(t)); } catch (er) { say(msg, errText(er), false); } };
    body.querySelector('#dmz').onchange = async (e) => {
      const ipv = body.querySelector('#psIP').value.trim();
      if (e.target.checked && !ipv) { e.target.checked = false; return say(msg, 'اكتب IP البلايستيشن أول.', false); }
      try { const t = await xupdate('/api/security/dmz', e.target.checked ? { DmzStatus: '1', DmzIPAddress: ipv } : { DmzStatus: '0' }); say(msg, isOK(t) ? (e.target.checked ? `DMZ على ${ipv}.` : 'DMZ مقفل.') : 'ما تم.', isOK(t)); } catch (er) { say(msg, errText(er), false); }
    };
  };
  load();
}

/* ---------- DNS ---------- */
async function dns(q) {
  const body = q('dnsBody'), msg = q('dnsMsg');
  const load = async () => {
    let cur = {};
    try { cur = obj((await xget('/api/dhcp/settings')).querySelector('response')); } catch (e) { body.textContent = errText(e); return; }
    const auto = cur.DnsStatus === '1';
    body.innerHTML = `
      <p class="small" style="margin:0">الحالي: <b dir="ltr">${auto ? 'تلقائي من المشغّل' : `${h(cur.PrimaryDns)} · ${h(cur.SecondaryDns)}`}</b></p>
      <div class="chips">${DNS_PRESETS.map(([n, a, b]) => `<button type="button" class="chip" data-a="${a}" data-b="${b}" aria-pressed="${cur.PrimaryDns === a && !auto}">${n}</button>`).join('')}<button type="button" class="chip" id="dAuto" aria-pressed="${auto}">تلقائي</button></div>
      <div class="grid2"><label class="field">أساسي<input class="input" id="d1" dir="ltr" value="${auto ? '' : h(cur.PrimaryDns)}"></label><label class="field">ثانوي<input class="input" id="d2" dir="ltr" value="${auto ? '' : h(cur.SecondaryDns)}"></label></div>
      <div class="actions"><button class="btn primary small" id="dApply" type="button">ثبّت في الراوتر</button></div>`;
    body.querySelectorAll('[data-a]').forEach(b => b.onclick = () => { body.querySelector('#d1').value = b.dataset.a; body.querySelector('#d2').value = b.dataset.b; });
    body.querySelector('#dAuto').onclick = () => apply(xupdate('/api/dhcp/settings', { DnsStatus: '1' }), 'رجع الـ DNS تلقائي.');
    body.querySelector('#dApply').onclick = () => {
      const a = body.querySelector('#d1').value.trim(), b = body.querySelector('#d2').value.trim() || a;
      if (!/^\d+\.\d+\.\d+\.\d+$/.test(a)) return say(msg, 'اكتب عنوان DNS صحيح.', false);
      apply(xupdate('/api/dhcp/settings', { DnsStatus: '0', PrimaryDns: a, SecondaryDns: b }), 'ثبّتنا الـ DNS. أعد اتصال أجهزتك بالشبكة عشان تاخذه.');
    };
  };
  const apply = async (p, ok) => { say(msg, 'نطبّق...'); try { const t = await p; say(msg, isOK(t) ? ok : 'الراوتر ما قبل.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load(); };
  load();
}

/* ---------- الأجهزة + IP ثابت ---------- */
async function devices(q) {
  const body = q('devBody'), msg = q('devMsg');
  const load = async () => {
    let hosts = [], statics = [];
    for (const p of ['/api/lan/HostInfo', '/api/wlan/host-list']) {
      try { (await xget(p)).querySelectorAll('Host').forEach(x => { const o = obj(x); const ipv = (o.IpAddress || '').split(';')[0]; if (ipv && !hosts.some(y => y.ip === ipv)) hosts.push({ ip: ipv, mac: o.MacAddress, name: o.ActualName || o.HostName || '' }); }); } catch {}
    }
    try { statics = [...(await xget('/api/dhcp/static-addr-info')).querySelectorAll('Hosts > Host')].map(obj); } catch {}
    body.className = '';
    if (!hosts.length) { body.innerHTML = '<p class="muted small" style="margin:0">ما قدرنا نقرأ الأجهزة من هالراوتر.</p>'; return; }
    const isStatic = (mac) => statics.some(s => (s.HostHw || '').toLowerCase() === (mac || '').toLowerCase());
    body.innerHTML = `<div style="overflow:auto"><table class="tbl"><thead><tr><th>الجهاز</th><th>IP</th><th></th></tr></thead><tbody>${hosts.map((d, i) => `
      <tr><td>${h(d.name || 'جهاز')}${/ps5|playstation/i.test(d.name) ? ' <span style="color:var(--acc)">●</span>' : ''}</td><td dir="ltr">${h(d.ip)}</td>
      <td>${isStatic(d.mac) ? `<button type="button" class="link" data-un="${i}">إلغاء الثبات</button>` : `<button type="button" class="link" data-fix="${i}">ثبّت IP</button>`} · <button type="button" class="link" data-ps="${i}">هذا البلايستيشن</button> · <button type="button" class="link" data-chk="${i}">افحص بورتاته</button></td></tr>`).join('')}</tbody></table></div>`;
    const write = async (mac, ipv, add) => {
      const list = statics.filter(s => (s.HostHw || '').toLowerCase() !== mac.toLowerCase() && s.HostIp !== ipv).map(s => ({ mac: s.HostHw, ip: s.HostIp, en: s.HostEnabled || '1' }));
      if (add) list.push({ mac, ip: ipv, en: '1' });
      const xml = '<?xml version="1.0" encoding="UTF-8"?><request><Hosts>' + list.map((s, i) => `<Host><HostIndex>${i + 1}</HostIndex><HostHw>${h(s.mac)}</HostHw><HostIp>${h(s.ip)}</HostIp><HostEnabled>${s.en}</HostEnabled></Host>`).join('') + '</Hosts></request>';
      return xpost('/api/dhcp/static-addr-info', xml);
    };
    body.querySelectorAll('[data-fix]').forEach(b => b.onclick = async () => { const d = hosts[+b.dataset.fix]; try { const t = await write(d.mac, d.ip, true); say(msg, isOK(t) ? `${d.name || d.ip} صار IP ثابت ${d.ip}.` : 'ما تم.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load(); });
    body.querySelectorAll('[data-un]').forEach(b => b.onclick = async () => { const d = hosts[+b.dataset.un]; try { const t = await write(d.mac, d.ip, false); say(msg, isOK(t) ? 'ألغينا الثبات.' : 'ما تم.', isOK(t)); } catch (e) { say(msg, errText(e), false); } load(); });
    body.querySelectorAll('[data-chk]').forEach(b => b.onclick = () => body.dispatchEvent(new CustomEvent('port:check', { detail: hosts[+b.dataset.chk].ip })));
    body.querySelectorAll('[data-ps]').forEach(b => b.onclick = () => { const d = hosts[+b.dataset.ps]; pref.set('psIP', d.ip); const f = q('psIP'); if (f) f.value = d.ip; say(msg, `حفظنا ${d.ip} كـ IP البلايستيشن في قسم البورتات.`, true); });
  };
  load();
}

/* ---------- الواي فاي ---------- */
async function wifi(q) {
  const body = q('wifiBody'), msg = q('wifiMsg');
  const load = async () => {
    try {
      const b = await xget('/api/wlan/multi-basic-settings');
      const ssids = [...b.querySelectorAll('Ssids > Ssid')].map(obj);
      const dbho = b.querySelector('DbhoEnable')?.textContent;
      body.className = '';
      body.innerHTML = `${ssids.map(s => `<p style="margin:0">${h(s.WifiSsid)} <span class="small muted">${s.WifiEnable === '1' ? 'شغال' : 'مقفل'}${s.wifiisguestnetwork === '1' ? ' · ضيوف' : ''}</span></p>`).join('')}
        ${dbho != null ? `<label class="toggle"><span>دمج 2.4 و 5GHz باسم واحد</span><input type="checkbox" id="dbho" ${dbho === '1' ? 'checked' : ''}></label><p class="small muted" style="margin:0">للبلايستيشن الأفضل تفصلهم وتربطه على 5GHz.</p>` : ''}`;
      const t = body.querySelector('#dbho');
      if (t) t.onchange = async () => { say(msg, 'نطبّق... الواي فاي بيفصل ثواني.'); try { const r = await xpost('/api/wlan/wlandbho', JSON.stringify({ DbhoEnable: t.checked ? 1 : 0 }), true); say(msg, /OK|"errcode"\s*:\s*0/i.test(r) ? 'تم.' : 'ما تم.', /OK|"errcode"\s*:\s*0/i.test(r)); } catch (e) { say(msg, errText(e), false); } };
    } catch (e) { body.textContent = e.code ? 'هالراوتر ما يعرض إعدادات الواي فاي.' : errText(e); }
  };
  load();
}
