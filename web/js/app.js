import { initAuth, signOut } from './auth.js';
import { reveal, swap } from './motion.js';
import { initSpeed } from './speed.js';
import { initLoad, initMonitor, initDNS, initDataCenters } from './tools.js';
import { initRouter } from './router.js';
import { initExtUpdate } from './ext-update.js';
import { warmTestServer } from './test-server.js';
import { initIdle } from './idle.js';
import { initAdmin, initPasswordDialog } from './admin.js';

try { performance.setResourceTimingBufferSize(2000); } catch {}
addEventListener('pingah:clear-timings', () => performance.clearResourceTimings());
setInterval(() => performance.clearResourceTimings(), 60000);

// كل زيارة تبدأ من جديد: نمسح أي حالة قديمة محفوظة (ما عدا سجل النتائج وملفات التثبيت وسجل الإشارة)
try { Object.keys(localStorage).filter(k => k.startsWith('pingah.') && k !== 'pingah.results' && !k.startsWith('pingah.keep.')).forEach(k => localStorage.removeItem(k)); } catch {}

const views = [...document.querySelectorAll('.view')];
const tabs = [...document.querySelectorAll('.tabs a')];
let current = null;

function show(name, first = false) {
  if (name === 'admin' && document.querySelector('[data-tab="admin"]').hidden) name = 'speed'; // اللوحة للمدير بس
  const next = views.find(v => v.dataset.view === name) || views[0];
  tabs.forEach(t => (t.dataset.tab === next.dataset.view ? t.setAttribute('aria-current', 'page') : t.removeAttribute('aria-current')));
  if (first) { views.forEach(v => (v.hidden = v !== next)); reveal(next, { delay: 0.15 }); }
  else swap(current, next);
  current = next;
  document.dispatchEvent(new CustomEvent('pingah:view', { detail: next.dataset.view }));
}

function startApp(user) {
  const auth = document.getElementById('auth'); const app = document.getElementById('app');
  document.getElementById('userEmail').textContent = user?.email || '';
  document.querySelector('.account').hidden = false; // زر الخروج يقفل الموقع من جديد
  const go = () => {
    auth.hidden = true; app.hidden = false;
    initSpeed(); initLoad(); initMonitor(); initDNS(); initDataCenters(); initRouter(); initExtUpdate(); warmTestServer(); initPasswordDialog(); initIdle();
    // مين داخل؟ المدير بس يشوف «لوحة التحكم»
    fetch('api/me', { cache: 'no-store' }).then(r => r.ok ? r.json() : null).then(meInfo => {
      if (!meInfo) return;
      document.getElementById('userEmail').textContent = meInfo.name;
      if (meInfo.admin) { document.querySelector('[data-tab="admin"]').hidden = false; initAdmin(meInfo.name); }
    }).catch(() => {});
    history.replaceState(null, '', location.pathname);
    show('speed', true);
    reveal(document.querySelector('.topbar'));
  };
  if (!auth.hidden && window.gsap && !matchMedia('(prefers-reduced-motion: reduce)').matches) {
    gsap.to(auth, { opacity: 0, duration: 0.35, ease: 'power1.in', onComplete: () => { gsap.set(auth, { clearProps: 'opacity' }); go(); } });
  } else go();
}

addEventListener('hashchange', () => show(location.hash.slice(1)));
document.getElementById('logout').addEventListener('click', signOut);
initAuth(startApp);
