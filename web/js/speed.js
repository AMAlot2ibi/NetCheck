import { download, upload, median, jitterOf, sleep, CLOUDFLARE } from './net.js';
import { getTestServer, serverName, serverCredit, cityAr } from './test-server.js';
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

  /* ---------- السيرفر: واحد بس (FAST ← Speedtest الرياض ← Cloudflare) من test-server.js ---------- */
  let via = '';
  const credit = () => {
    $('srvCredit').innerHTML = serverCredit(server);
    $('srvHint').hidden = !via || via === 'ext'; // الإضافة ما ساعدت: نقترح تثبيتها/تحديثها
    $('srvLabel').textContent = via ? serverName(server) : 'FAST · Netflix';
  };
  credit();
  // السيرفر يتحدد من مكان واحد (test-server.js)؛ أي تغيير يوصل هنا وللصفحات الثانية
  document.addEventListener('pingah:server', (e) => { if (!running) { server = e.detail.server; via = e.detail.via; credit(); } });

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
      ({ server, via } = await getTestServer({ fresh: true })); credit();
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
      saveResult({ at: Date.now(), down, up, ping, jitter: jit, server: serverName(server) });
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
