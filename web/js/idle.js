// ١٥ دقيقة بدون تفاعل = خروج. التفاعل في أي تبويب يحسب للكل
const LIMIT = 15 * 60e3, WARN = 60e3, KEY = 'pingah.keep.seen';
export function initIdle() {
  if (/^(localhost|127\.)/.test(location.hostname) && !window.__idleTest) return; // البوابة مو موجودة محلياً
  let seen = Date.now(), sent = Date.now(), gone = false;
  const read = () => { try { return Math.max(seen, +localStorage.getItem(KEY) || 0); } catch { return seen; } };
  const out = () => { if (gone) return; gone = true; location.replace('/__logout?idle=1'); };
  const note = document.createElement('div'); note.className = 'idle-note'; note.setAttribute('role', 'alert'); note.hidden = true;
  note.innerHTML = '<span>بنطلعك بعد أقل من دقيقة لأنك ما تفاعلت.</span><button type="button" class="btn small">كمّل</button>'; document.body.append(note);
  const alive = () => { sent = Date.now(); fetch('/api/alive', { method: 'POST' }).then(r => { if (r.status === 401) out(); }).catch(() => { sent = 0; }); };
  const touch = () => {
    const now = Date.now(); if (gone) return; if (now - read() >= LIMIT) return out(); // رجع بعد ما خلص الوقت (جهاز كان نايم)
    if (now - seen < 1000) return; seen = now; note.hidden = true;
    try { localStorage.setItem(KEY, String(now)); } catch {}
    if (now - sent > 60e3) alive();
  };
  try { localStorage.setItem(KEY, String(seen)); } catch {}
  for (const e of ['pointerdown', 'pointermove', 'keydown', 'wheel', 'touchstart', 'scroll']) addEventListener(e, touch, { passive: true, capture: true });
  const check = () => {
    if (gone) return;
    // تجربة الأبراج ووضع الألعاب: الخروج وسطها يترك الراوتر على تثبيت مؤقت، فننتظرها
    if (window.__pingahBusy?.()) { seen = Date.now(); note.hidden = true; if (seen - sent > 5 * 60e3) alive(); return; }
    const left = LIMIT - (Date.now() - read()); if (left <= 0) out(); else note.hidden = left > WARN;
  };
  setInterval(check, 5000); document.addEventListener('visibilitychange', check); addEventListener('focus', check);
}
