import { cfPing, cfMeta, download, upload, median, jitterOf, sleep } from './net.js';
import { SmoothNumber, fmtSpeed } from './motion.js';
import { saveResult, loadResults } from './store.js';

const $ = (id) => document.getElementById(id);

export function initSpeed() {
  const big = new SmoothNumber($('speedNum'), { tau: 0.5, format: fmtSpeed(true) });
  const sDown = new SmoothNumber($('sDown'), { tau: 0.5, format: fmtSpeed(true) });
  const sUp = new SmoothNumber($('sUp'), { tau: 0.5, format: fmtSpeed(true) });
  const arc = $('speedArc');
  const gauge = document.querySelector('.gauge');
  const bars = $('speedBars');
  const N = 32;
  bars.innerHTML = '<i></i>'.repeat(N);
  let running = false, ctl = null, pings = [];

  // مراكز Cloudflare (رمز المطار): الاسم يوضح أي مدينة يقيس منها الفحص
  const COLO = { RUH: 'الرياض', JED: 'جدة', DMM: 'الدمام', BAH: 'البحرين', DXB: 'دبي', FJR: 'الفجيرة', KWI: 'الكويت', DOH: 'الدوحة', MCT: 'مسقط', AMM: 'عمّان', CAI: 'القاهرة', FRA: 'فرانكفورت', MRS: 'مرسيليا', LHR: 'لندن' };
  const ISP = (o) => (/saudi telecom|stc/i.test(o) ? 'STC' : /etihad etisalat|mobily/i.test(o) ? 'موبايلي' : /zain/i.test(o) ? 'زين' : o);
  cfMeta().then(m => {
    if (!m || !m.colo) return;
    const city = COLO[m.colo] || m.colo;
    $('srvLabel').textContent = `سيرفر Cloudflare · ${city}${m.asOrganization ? ' · شبكتك: ' + ISP(m.asOrganization) : ''}`;
  });

  // القوس يتبع الرقم المعروض (الهادئ) مو القراءة الخام
  const scaleTop = (v) => (v <= 500 ? 500 : v <= 1000 ? 1000 : 2000);
  const drawArc = () => {
    const v = big.target == null ? 0 : big.shown;
    arc.style.strokeDasharray = `${Math.min(100, (v / scaleTop(v)) * 100).toFixed(2)} 100`;
    arc.style.opacity = v > 0.5 ? 1 : 0;
    if (running) requestAnimationFrame(drawArc);
  };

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
    if (running) { ctl?.abort(); finish(); setPhase('توقف الفحص'); return; }
    running = true; ctl = new AbortController(); pings = [];
    $('speedErr').hidden = true;
    gauge.classList.add('running'); btn.textContent = 'إيقاف';
    big.reset(); sDown.reset(); sUp.reset(); $('sPing').textContent = '—'; $('sJitter').textContent = '—';
    drawBars(); requestAnimationFrame(drawArc);

    try {
      setPhase('نقيس البنق...');
      for (let i = 0; i < 20 && !ctl.signal.aborted; i++) {
        const v = await cfPing(); if (v != null) { pings.push(v); drawBars(); }
        await sleep(120);
      }
      if (!pings.length) throw new Error('offline');
      const ping = median(pings), jit = jitterOf(pings);
      $('sPing').textContent = Math.round(ping); $('sJitter').textContent = jit.toFixed(jit < 10 ? 1 : 0);

      setPhase('ميقابت/ث تنزيل');
      const down = await download({ signal: ctl.signal, onLive: v => { big.set(v); sDown.set(v); } });
      if (ctl.signal.aborted) return;
      big.format = fmtSpeed(false); big.set(down); sDown.format = fmtSpeed(false); sDown.set(down);
      await sleep(600);

      setPhase('ميقابت/ث رفع');
      big.format = fmtSpeed(true); big.reset();
      const up = await upload({ signal: ctl.signal, onLive: v => { big.set(v); sUp.set(v); } });
      if (ctl.signal.aborted) return;
      sUp.format = fmtSpeed(false); sUp.set(up);

      // النتيجة: التنزيل يرجع للدائرة الكبيرة بهدوء
      setPhase('ميقابت/ث تنزيل');
      big.format = fmtSpeed(false); big.set(down);
      saveResult({ at: Date.now(), down, up, ping, jitter: jit });
      renderHistory();
    } catch (e) {
      $('speedErr').textContent = 'ما قدرنا نوصل لسيرفر الفحص. تأكد من الاتصال وجرّب مرة ثانية.';
      $('speedErr').hidden = false; setPhase('—');
    } finally { finish(); }
  });

  const renderHistory = () => {
    const rows = loadResults();
    const box = $('speedHistory');
    if (!rows.length) { box.innerHTML = '<p class="muted" style="padding:16px;margin:0">ما فيه نتائج محفوظة للحين.</p>'; return; }
    const f = (v, d = 0) => (v == null ? '—' : v.toFixed(d));
    box.innerHTML = `<table><thead><tr><th>الوقت</th><th>تنزيل</th><th>رفع</th><th>بنق</th><th>تذبذب</th></tr></thead><tbody>${
      rows.map(r => `<tr><td>${new Date(r.at).toLocaleString('ar-SA', { dateStyle: 'short', timeStyle: 'short' })}</td><td dir="ltr">${f(r.down, r.down < 100 ? 1 : 0)}</td><td dir="ltr">${f(r.up, r.up < 100 ? 1 : 0)}</td><td dir="ltr">${f(r.ping)}</td><td dir="ltr">${f(r.jitter, 1)}</td></tr>`).join('')
    }</tbody></table>`;
  };
  $('speedHistoryBtn').addEventListener('click', () => {
    const box = $('speedHistory'); box.hidden = !box.hidden; if (!box.hidden) renderHistory();
  });
}
