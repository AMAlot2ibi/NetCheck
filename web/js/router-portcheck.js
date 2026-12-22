// فحص البورتات حسب IP الجهاز: من داخل الشبكة (الإضافة)، ومن الإنترنت (دالة الموقع)
import { ext } from './router.js';
const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const SETS = [['شائعة', '80, 443, 445, 3389, 5000, 8080, 8443, 32400'], ['PlayStation', '1935, 3074, 3478-3480, 9295'], ['كاميرات', '80, 554, 8000, 8080, 37777'], ['PC وألعاب', '445, 3074, 3389, 25565, 27015']];
export const parsePorts = (t) => {
  const out = new Set();
  for (const p of String(t).split(/[\s,،]+/).filter(Boolean)) { const m = /^(\d{1,5})(?:-(\d{1,5}))?$/.exec(p); if (!m) return { err: `«${p}» مو رقم بورت.` }; const a = +m[1], b = +(m[2] || m[1]); if (a < 1 || b > 65535 || b < a) return { err: `«${p}» خارج المدى 1 - 65535.` }; if (b - a > 40) return { err: 'المدى طويل. الحد 40 بورت بالمرة.' }; for (let i = a; i <= b; i++) out.add(i); }
  return !out.size ? { err: 'اكتب بورت واحد على الأقل.' } : out.size > 40 ? { err: 'الحد 40 بورت بالمرة.' } : { ports: [...out].sort((x, y) => x - y) };
};
const v4 = (ip) => /^\d+(\.\d+){3}$/.test(ip || '');
const isPriv = (ip) => { const [a, b] = ip.split('.').map(Number); return a === 10 || (a === 172 && b >= 16 && b < 32) || (a === 192 && b === 168) || (a === 100 && b >= 64 && b < 128); };
const LAN = { open: ['مفتوح', 'live'], closed: ['مقفول', ''], silent: ['ما رد', ''], offline: ['الجهاز ما يوصل', 'off'], blocked: ['المتصفح يمنعه', ''] };

export function mountPortCheck(card, { xget, obj }) {
  card.innerHTML = `<h2 class="ct">فحص البورتات حسب الجهاز</h2><p class="muted small" style="margin:0">اختر جهاز مربوط بالراوتر ونشوف: البورت شغال عليه؟ وموجّه له في الراوتر؟ وينفتح من الإنترنت؟</p>
    <div class="chips" id="pcDev"><span class="muted small">نقرأ الأجهزة...</span></div>
    <div class="mform"><label class="field">IP الجهاز<input class="input" id="pcIP" dir="ltr" inputmode="decimal" placeholder="192.168.8.20"></label><label class="field">البورتات<input class="input" id="pcPorts" dir="ltr" value="${SETS[0][1]}"></label></div>
    <div class="chips">${SETS.map(([t], i) => `<button type="button" class="chip" data-set="${i}">${t}</button>`).join('')}</div>
    <div class="actions" style="margin:0"><button type="button" class="btn primary" id="pcGo">افحص</button></div>
    <p class="small" id="pcMsg" role="status" style="margin:0"></p><div id="pcRes" style="overflow:auto"></div>
    <p class="muted small" style="margin:0">الفحص على TCP. بورتات UDP ما ترد على الفحص، فنعرض لك توجيهها في الراوتر بس. «مقفول» يعني ما فيه برنامج يسمع عليه الحين، فشغّل اللعبة أو البرنامج قبل الفحص. «ما رد» يعني جدار حماية يتجاهل الفحص، أو برنامج يستنى بدون رد.</p>`;
  const $ = (id) => card.querySelector('#' + id), msg = (t) => ($('pcMsg').textContent = t);
  const pick = (ip) => { $('pcIP').value = ip; card.querySelectorAll('[data-ip]').forEach(x => x.setAttribute('aria-pressed', x.dataset.ip === ip)); };
  card.querySelectorAll('[data-set]').forEach(b => b.onclick = () => ($('pcPorts').value = SETS[+b.dataset.set][1]));
  $('pcIP').oninput = (e) => card.querySelectorAll('[data-ip]').forEach(x => x.setAttribute('aria-pressed', x.dataset.ip === e.target.value.trim()));
  (async () => {
    const hosts = [];
    for (const p of ['/api/lan/HostInfo', '/api/wlan/host-list']) try { (await xget(p)).querySelectorAll('Host').forEach(x => { const o = obj(x), ip = (o.IpAddress || '').split(';')[0]; if (v4(ip) && !hosts.some(y => y.ip === ip)) hosts.push({ ip, name: o.ActualName || o.HostName || 'جهاز' }); }); } catch {}
    $('pcDev').innerHTML = hosts.length ? hosts.map(d => `<button type="button" class="chip" data-ip="${h(d.ip)}" aria-pressed="false">${h(d.name)} <span class="muted" dir="ltr">${h(d.ip)}</span></button>`).join('') : '<span class="muted small">الراوتر ما عطانا قائمة الأجهزة. اكتب الـ IP.</span>';
    card.querySelectorAll('[data-ip]').forEach(b => b.onclick = () => pick(b.dataset.ip));
  })();
  const rules = async (ip) => {
    let vs = null, dmz = {};
    try { vs = [...(await xget('/api/security/virtual-servers')).querySelectorAll('Server')].map(obj).filter(s => s.VirtualServerStatus !== '0' && s.VirtualServerIPAddress === ip); } catch {}
    try { dmz = obj((await xget('/api/security/dmz')).querySelector('response')); } catch {}
    const isDmz = dmz.DmzStatus === '1' && dmz.DmzIPAddress === ip;
    // wan: رقم البورت من برّا اللي يوصل لهالبورت على الجهاز
    return (port) => { const m = (vs || []).filter(s => { const a = +s.VirtualServerLanPort, w = +s.VirtualServerWanPort, n = +(s.VirtualServerWanEndPort || w) - w; return port >= a && port <= a + n; }); const has = (c) => m.some(s => s.VirtualServerProtocol === c || !['6', '17'].includes(s.VirtualServerProtocol)); const t = m.find(s => s.VirtualServerProtocol !== '17');
      return { text: isDmz ? 'DMZ' : vs == null ? 'ما انقرأ' : !m.length ? 'لا' : has('6') && has('17') ? 'TCP+UDP' : has('6') ? 'TCP' : 'UDP', wan: t ? +t.VirtualServerWanPort + port - +t.VirtualServerLanPort : port, tcp: !!t || isDmz }; };
  };
  const wanInfo = async () => {
    let wan = ''; for (const p of ['/api/device/information', '/api/monitoring/status']) try { const o = obj((await xget(p)).querySelector('response')); wan = [o.WanIPAddress, o.wanipaddress].find(v4) || wan; if (wan) break; } catch {}
    let pub = ''; try { pub = /^ip=(.+)$/m.exec(await (await fetch('https://1.1.1.1/cdn-cgi/trace', { cache: 'no-store' })).text())?.[1] || ''; } catch {}
    return { wan, pub: v4(pub) ? pub : '' };
  };
  $('pcGo').onclick = async () => {
    const ip = $('pcIP').value.trim(), { ports, err } = parsePorts($('pcPorts').value);
    if (!v4(ip) || !isPriv(ip)) return msg('اختر جهاز، أو اكتب IP من شبكتك (مثل 192.168.8.20).');
    if (err) return msg(err);
    const b = $('pcGo'); b.disabled = true; msg('نفحص من داخل الشبكة...'); $('pcRes').innerHTML = '';
    let lan = {}, lanErr = '', out = {}, outErr = '';
    const rule = await rules(ip);
    try { lan = await ext.call('portCheck', { ip, ports }); } catch (e) { lanErr = e.code === 'BAD_CMD' ? 'الفحص الداخلي يحتاج تحديث الإضافة إلى 1.0.6.' : 'الفحص الداخلي ما اشتغل. حدّث الصفحة وجرّب.'; }
    msg('نفحص من الإنترنت...');
    const { wan, pub } = await wanInfo(); const cgnat = wan && (isPriv(wan) || (pub && pub !== wan));
    // من برّا نفحص بس البورتات الموجّهة لهالجهاز، غيرها ما يوصله أصلاً
    const fw = ports.filter(p => rule(p).tcp);
    if (cgnat) outErr = 'الشركة حاطتك خلف عنوان مشترك (CGNAT)، فما ينفتح لك أي بورت من الإنترنت مهما سويت في الراوتر. الحل تطلب من شركتك IP عام أو ثابت.';
    else if (!fw.length) outErr = 'ما فيه بورت TCP من هذي موجّه للجهاز في الراوتر، فما فحصنا من الإنترنت.';
    else try { const r = await fetch('api/portcheck', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ ip: pub || wan, ports: [...new Set(fw.map(p => rule(p).wan))].slice(0, 20) }) }); const j = await r.json(); if (!r.ok) outErr = j.error || 'الفحص من الإنترنت ما اشتغل.'; else out = j.results; } catch { outErr = 'الفحص من الإنترنت ما اشتغل.'; }
    $('pcRes').innerHTML = `<table class="tbl"><thead><tr><th>البورت</th><th>على الجهاز</th><th>موجّه في الراوتر</th><th>من الإنترنت</th></tr></thead><tbody>${ports.map(p => { const l = LAN[lan[p]], r = rule(p), o = r.tcp ? out[r.wan] : undefined; return `<tr><td dir="ltr">${p}</td><td>${l ? `<span class="pill ${l[1]}">${l[0]}</span>` : '—'}</td><td>${r.text}</td><td>${o === undefined ? '—' : `<span class="pill ${o ? 'live' : ''}">${o ? 'مفتوح' : 'ما انفتح'}</span>`}</td></tr>`; }).join('')}</tbody></table>`;
    const vals = Object.values(lan), n = vals.filter(v => v === 'open').length;
    msg([lanErr || (vals.length && vals.every(v => v === 'offline' || v === 'silent') ? 'الجهاز ما رد على ولا بورت. يا إنه طافي، أو جدار حمايته يتجاهل الفحص.' : `المفتوح على الجهاز: ${n} من ${ports.length}.`), outErr].filter(Boolean).join(' '));
    b.disabled = false;
  };
  return { open: (ip) => { pick(ip); card.scrollIntoView({ behavior: 'smooth', block: 'start' }); } };
}
