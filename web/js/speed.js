import { cfMeta, download, upload, median, jitterOf, sleep, CLOUDFLARE, ooklaServer, speedtestServers } from './net.js';
import { pref } from './store.js';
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
  let server = CLOUDFLARE;
  let cfLabel = 'سيرفر Cloudflare · الأقرب لك';

  /* ---------- اختيار السيرفر: تلقائي (Cloudflare) أو Speedtest في الرياض/الشرقية/جدة ---------- */
  const CITY = { riyadh: 'الرياض', dammam: 'الشرقية', jeddah: 'جدة' };
  const AR_CITY = { Riyadh: 'الرياض', Dammam: 'الدمام', Khobar: 'الخبر', Dhahran: 'الظهران', Jeddah: 'جدة', Jiddah: 'جدة', Makkah: 'مكة' };
  const short = (sp) => (/stc|saudi telecom/i.test(sp) ? 'STC' : /mobily/i.test(sp) ? 'موبايلي' : /zain/i.test(sp) ? 'زين' : /go telecom|atheeb/i.test(sp) ? 'GO' : sp.split(/[(-]/)[0].trim());
  const cityChips = [...document.querySelectorAll('#srvPick [data-city]')];
  const list = $('srvList');
  const credit = () => {
    $('srvCredit').innerHTML = server.kind === 'ookla'
      ? `القياس عبر سيرفرات <b>Speedtest® by Ookla</b> · ${server.sponsor} (${server.name})`
      : 'القياس عبر شبكة Cloudflare';
    $('srvLabel').textContent = server.kind === 'ookla' ? `سيرفر Speedtest · ${short(server.sponsor)} · ${AR_CITY[server.name] || server.name}` : cfLabel;
  };
  const pickServer = (s, save = true) => {
    server = s ? ooklaServer(s) : CLOUDFLARE;
    [...list.children].forEach(c => c.setAttribute('aria-pressed', c.dataset.host === s?.host));
    if (save) pref.set('speedServer', s || null);
    credit();
  };
  const showCity = async (city, keep) => {
    cityChips.forEach(c => c.setAttribute('aria-pressed', c.dataset.city === city));
    pref.set('speedCity', city);
    if (city === 'auto') { list.innerHTML = ''; pickServer(null); return; }
    list.innerHTML = '<span class="muted small">نجيب سيرفرات Speedtest...</span>';
    const servers = await speedtestServers(city);
    if (!servers.length) { list.innerHTML = '<span class="muted small">ما لقينا سيرفرات في هالمدينة الحين. جرّب مدينة ثانية.</span>'; pickServer(null, false); return; }
    // نقيس بنق كل سيرفر بسرعة ونرتبهم: الأسرع أول
    list.innerHTML = '<span class="muted small">نختار الأسرع...</span>';
    const scored = await Promise.all(servers.slice(0, 12).map(async x => {
      const o = ooklaServer(x); await o.ping(); const a = await o.ping(); const b2 = await o.ping();
      const v = [a, b2].filter(n => n != null); return { ...x, ms: v.length ? Math.min(...v) : null };
    }));
    const ok = scored.filter(x => x.ms != null).sort((a, b) => a.ms - b.ms);
    if (!ok.length) { list.innerHTML = '<span class="muted small">سيرفرات هالمدينة ما ردّت من المتصفح. جرّب مدينة ثانية أو "تلقائي".</span>'; pickServer(null, false); return; }
    list.innerHTML = ok.map(x => `<button type="button" class="chip" data-host="${x.host}" aria-pressed="false">${short(x.sponsor)} · ${AR_CITY[x.name] || x.name} <small>${Math.round(x.ms)} ms</small></button>`).join('');
    [...list.children].forEach(c => c.onclick = () => pickServer(ok.find(x => x.host === c.dataset.host)));
    const saved = keep && pref.get('speedServer', null);
    pickServer(ok.find(x => x.host === saved?.host) || ok[0]);
  };
  cityChips.forEach(c => c.onclick = () => { if (!running) showCity(c.dataset.city); });
  showCity(pref.get('speedCity', 'auto'), true);

  // مراكز Cloudflare (رمز المطار): الاسم يوضح أي مدينة يقيس منها الفحص
  const COLO = { RUH: 'الرياض', JED: 'جدة', DMM: 'الدمام', BAH: 'البحرين', DXB: 'دبي', FJR: 'الفجيرة', KWI: 'الكويت', DOH: 'الدوحة', MCT: 'مسقط', AMM: 'عمّان', CAI: 'القاهرة', FRA: 'فرانكفورت', MRS: 'مرسيليا', LHR: 'لندن' };
  const ISP = (o) => (/saudi telecom|stc/i.test(o) ? 'STC' : /etihad etisalat|mobily/i.test(o) ? 'موبايلي' : /zain/i.test(o) ? 'زين' : o);
  cfMeta().then(m => {
    if (!m || !m.colo) return;
    const city = COLO[m.colo] || m.colo;
    cfLabel = `سيرفر Cloudflare · ${city}${m.asOrganization ? ' · شبكتك: ' + ISP(m.asOrganization) : ''}`;
    credit();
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
        const v = await server.ping(); if (v != null) { pings.push(v); drawBars(); }
        await sleep(120);
      }
      if (!pings.length) throw new Error('offline');
      const ping = median(pings), jit = jitterOf(pings);
      $('sPing').textContent = Math.round(ping); $('sJitter').textContent = jit.toFixed(jit < 10 ? 1 : 0);

      setPhase('ميقابت/ث تنزيل');
      const down = await download({ server, signal: ctl.signal, onLive: v => { big.set(v); sDown.set(v); } });
      if (ctl.signal.aborted) return;
      if (down == null) throw new Error('refused');
      big.format = fmtSpeed(false); big.set(down); sDown.format = fmtSpeed(false); sDown.set(down);
      await sleep(600);

      setPhase('ميقابت/ث رفع');
      big.format = fmtSpeed(true); big.reset();
      const up = await upload({ server, signal: ctl.signal, onLive: v => { big.set(v); sUp.set(v); } });
      if (ctl.signal.aborted) return;
      if (up == null) throw new Error('refused');
      sUp.format = fmtSpeed(false); sUp.set(up);

      // النتيجة: التنزيل يرجع للدائرة الكبيرة بهدوء
      setPhase('ميقابت/ث تنزيل');
      big.format = fmtSpeed(false); big.set(down);
      saveResult({ at: Date.now(), down, up, ping, jitter: jit, server: server.kind === 'ookla' ? `Speedtest · ${server.sponsor} · ${server.name}` : 'Cloudflare' });
      renderHistory();
    } catch (e) {
      $('speedErr').textContent = server.kind === 'ookla'
        ? `سيرفر ${server.sponsor} ما سمح بالفحص من المتصفح. اختر سيرفر ثاني أو "تلقائي".`
        : 'ما قدرنا نوصل لسيرفر الفحص. تأكد من الاتصال وجرّب مرة ثانية.';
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
