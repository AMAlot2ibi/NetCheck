import { PING_LIMIT, cfMeta, download, upload, median, jitterOf, sleep, CLOUDFLARE, fastServer, fastPool, fastTargetsViaSite, ooklaServer, speedtestServers } from './net.js';
import { ext } from './router.js';
import { SmoothNumber, fmtSpeed } from './motion.js';
import { saveResult, loadResults } from './store.js';

const $ = (id) => document.getElementById(id);
const DOWN_S = 10, UP_S = 8; // مدة التنزيل والرفع (الدائرة تكتمل مع نهايتها)

export function initSpeed() {
  const big = new SmoothNumber($('speedNum'), { tau: 0.5, format: fmtSpeed(true) });
  const sDown = new SmoothNumber($('sDown'), { tau: 0.5, format: fmtSpeed(true) });
  const sUp = new SmoothNumber($('sUp'), { tau: 0.5, format: fmtSpeed(true) });
  const arc = $('speedArc'); const orbit = $('speedOrbit');
  const gauge = document.querySelector('.gauge');
  const bars = $('speedBars');
  const N = 32;
  bars.innerHTML = '<i></i>'.repeat(N);
  let running = false, ctl = null, pings = [];
  let server = CLOUDFLARE;

  /* ---------- السيرفر: FAST (Netflix) واحد بس، وCloudflare احتياط صامت ---------- */
  const FAST_CITY = { Riyadh: 'الرياض', Jeddah: 'جدة', Jiddah: 'جدة', Dammam: 'الدمام', 'Al Khobar': 'الخبر', Khobar: 'الخبر', Dhahran: 'الظهران', Makkah: 'مكة', Mecca: 'مكة', Medina: 'المدينة', Manama: 'البحرين', Dubai: 'دبي', Fujairah: 'الفجيرة', 'Kuwait City': 'الكويت', Doha: 'الدوحة', Muscat: 'مسقط', Frankfurt: 'فرانكفورت', Marseille: 'مرسيليا', London: 'لندن', Vienna: 'فيينا' };
  const fcity = (c) => FAST_CITY[c] || c || '';
  let via = ''; // ext | site | cf
  const credit = () => {
    $('srvCredit').innerHTML = server.kind === 'fast'
      ? `الاختبار على سيرفرات <b>FAST.com</b> من Netflix (${fcity(server.city)}). FAST.com وNetflix علامات تجارية لشركة Netflix وجميع الحقوق لهم، وبِنقة موقع شخصي غير تابع لهم.`
      : server.kind === 'ookla'
        ? `الاختبار على سيرفر <b>Speedtest® by Ookla</b> · ${server.sponsor} (${fcity(server.name)}). Speedtest علامة تجارية لشركة Ookla وجميع الحقوق لهم.`
        : 'القياس عبر شبكة Cloudflare.';
    $('srvHint').hidden = !via || via === 'ext'; // الإضافة ما ساعدت: نقترح تثبيتها/تحديثها
    $('srvLabel').textContent = server.kind === 'fast' ? `FAST · Netflix · ${fcity(server.city)}`
      : server.kind === 'ookla' ? `Speedtest · ${server.sponsor.split(/[(-]/)[0].trim()} · ${fcity(server.name)}`
      : via ? 'Cloudflare' : 'FAST · Netflix';
  };
  credit();

  // نجيب القائمة من جهازك عن طريق الإضافة (تطلع نفس سيرفرات fast.com)، وإلا من الموقع
  const pickServer = async () => {
    let ts = [];
    try { const r = await ext.call('fastTargets'); ts = r?.targets || []; if (ts.length) via = 'ext'; } catch { /* الإضافة مو موجودة أو قديمة */ }
    if (!ts.length) { ts = await fastTargetsViaSite(); via = 'site'; }
    const seen = new Set();
    const objs = ts.map(fastServer).filter(o => !seen.has(o.host) && seen.add(o.host));
    const scored = await Promise.all(objs.map(async o => {
      await o.ping(); const v = [await o.ping(), await o.ping()].filter(n => n != null);
      return { o, ms: v.length ? Math.min(...v) : null };
    }));
    const ok = scored.filter(x => x.ms != null && x.ms <= PING_LIMIT).sort((a, b) => a.ms - b.ms);
    if (!ok.length) {
      // بدون الإضافة (مثلاً من الجوال): سيرفرات Speedtest في الرياض اللي تسمح للمتصفح، وإلا Cloudflare
      const sts = await speedtestServers('riyadh');
      const sc = await Promise.all(sts.slice(0, 12).map(async x => {
        const o = ooklaServer(x); await o.ping(); const v = [await o.ping(), await o.ping()].filter(n => n != null);
        return { o, ms: v.length ? Math.min(...v) : null };
      }));
      const best = sc.filter(x => x.ms != null && x.ms <= PING_LIMIT).sort((a, b) => a.ms - b.ms)[0];
      if (best) { via = 'ookla'; return best.o; }
      via = 'cf'; return CLOUDFLARE;
    }
    // التنزيل يتوزع على السيرفرات القريبة (ما تبعد عن الأقرب بأكثر من 25ms) زي fast.com
    return fastPool(ok.filter(x => x.ms <= ok[0].ms + 25).map(x => x.o));
  };

  /* ---------- دائرة التقدّم: خط يمشي حول الدائرة لين يكتمل = نهاية المرحلة ---------- */
  let prog = 0;
  const setProg = (p) => {
    arc.style.strokeDasharray = `${(p * 100).toFixed(2)} 100`;
    arc.style.opacity = p > 0 ? 1 : 0;
    orbit.style.transform = `rotate(${p * 360}deg)`;
  };
  const track = (seconds) => {
    const t0 = performance.now(); const id = ++prog; gauge.classList.add('tracking');
    const step = () => {
      if (id !== prog) return;
      const p = Math.min(1, (performance.now() - t0) / (seconds * 1000)); setProg(p);
      if (p < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
    return () => { if (id === prog) { prog++; setProg(1); } };
  };
  const clearProg = () => { prog++; setProg(0); gauge.classList.remove('tracking'); orbit.style.transform = ''; };

  const drawBars = () => {
    const pts = pings.slice(-N); const max = Math.max(1, ...pts);
    [...bars.children].forEach((b, i) => {
      const idx = i - (N - pts.length);
      if (idx < 0) { b.style.height = '6px'; b.style.background = ''; return; }
      b.style.height = `${Math.max(6, (pts[idx] / max) * 48)}px`;
      b.style.background = idx === pts.length - 1 ? 'var(--acc)' : `rgba(255,255,255,${0.25 + 0.55 * (idx + 1) / pts.length})`;
    });
    $('speedBarsLbl').textContent = pts.length ? `نبض البنق · ${pings.length} قراءة` : 'نبض البنق يظهر أثناء الفحص';
  };

  const setPhase = (t) => { $('speedPhase').textContent = t; };
  const btn = $('speedStart');
  const finish = () => { running = false; gauge.classList.remove('running'); btn.textContent = 'أعد الفحص'; };

  btn.addEventListener('click', async () => {
    if (running) { ctl?.abort(); clearProg(); finish(); setPhase('توقف الفحص'); return; }
    running = true; ctl = new AbortController(); pings = [];
    $('speedErr').hidden = true;
    gauge.classList.add('running'); btn.textContent = 'إيقاف';
    big.reset(); sDown.reset(); sUp.reset(); $('sPing').textContent = '—'; $('sJitter').textContent = '—';
    clearProg(); drawBars();

    try {
      setPhase('نجهّز السيرفر...');
      server = await pickServer(); credit();
      if (ctl.signal.aborted) return;

      setPhase('نقيس البنق...');
      for (let i = 0; i < 20 && !ctl.signal.aborted; i++) {
        const v = await server.ping(); if (v != null) { pings.push(v); drawBars(); }
        await sleep(120);
      }
      if (!pings.length) throw new Error('offline');
      const ping = median(pings), jit = jitterOf(pings);
      $('sPing').textContent = Math.round(ping); $('sJitter').textContent = jit.toFixed(jit < 10 ? 1 : 0);

      setPhase('ميقابت/ث تنزيل');
      let done = track(DOWN_S);
      const down = await download({ seconds: DOWN_S, server, signal: ctl.signal, onLive: v => { big.set(v); sDown.set(v); } });
      done();
      if (ctl.signal.aborted) return;
      if (down == null) throw new Error('refused');
      big.format = fmtSpeed(false); big.set(down); sDown.format = fmtSpeed(false); sDown.set(down);
      await sleep(700);

      setPhase('ميقابت/ث رفع');
      clearProg(); big.format = fmtSpeed(true); big.reset();
      done = track(UP_S);
      const up = await upload({ seconds: UP_S, server, signal: ctl.signal, onLive: v => { big.set(v); sUp.set(v); } });
      done();
      if (ctl.signal.aborted) return;
      if (up == null) throw new Error('refused');
      sUp.format = fmtSpeed(false); sUp.set(up);

      // النتيجة: التنزيل يرجع للدائرة الكبيرة بهدوء، والدائرة مكتملة
      setPhase('ميقابت/ث تنزيل · خلص الفحص');
      big.format = fmtSpeed(false); big.set(down);
      saveResult({ at: Date.now(), down, up, ping, jitter: jit, server: server.kind === 'fast' ? `FAST (Netflix) · ${fcity(server.city)}` : server.kind === 'ookla' ? `Speedtest · ${server.sponsor} · ${fcity(server.name)}` : 'Cloudflare' });
      renderHistory();
    } catch (e) {
      clearProg();
      $('speedErr').textContent = 'ما قدرنا نكمّل الفحص. تأكد من الاتصال وجرّب مرة ثانية.';
      $('speedErr').hidden = false; setPhase('—');
    } finally { finish(); }
  });

  const renderHistory = () => {
    const rows = loadResults();
    const box = $('speedHistory');
    if (!rows.length) { box.innerHTML = '<p class="muted" style="padding:16px;margin:0">ما فيه نتائج محفوظة للحين.</p>'; return; }
    const f = (v, d = 0) => (v == null ? '—' : v.toFixed(d));
    box.innerHTML = `<table><thead><tr><th>الوقت</th><th>تنزيل</th><th>رفع</th><th>بنق</th><th>تذبذب</th><th>السيرفر</th></tr></thead><tbody>${
      rows.map(r => `<tr><td>${new Date(r.at).toLocaleString('ar-SA', { dateStyle: 'short', timeStyle: 'short' })}</td><td dir="ltr">${f(r.down, r.down < 100 ? 1 : 0)}</td><td dir="ltr">${f(r.up, r.up < 100 ? 1 : 0)}</td><td dir="ltr">${f(r.ping)}</td><td dir="ltr">${f(r.jitter, 1)}</td><td>${(r.server || 'Cloudflare').replace(/[<>&]/g, '')}</td></tr>`).join('')
    }</tbody></table>`;
  };
  $('speedHistoryBtn').addEventListener('click', () => {
    const box = $('speedHistory'); box.hidden = !box.hidden; if (!box.hidden) renderHistory();
  });
}
