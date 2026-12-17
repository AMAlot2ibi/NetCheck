import { initAuth, signOut } from './auth.js';
import { reveal, swap } from './motion.js';
import { initSpeed } from './speed.js';
import { initLoad, initMonitor, initDNS, initDataCenters } from './tools.js';
import { initRouter } from './router.js';

try { performance.setResourceTimingBufferSize(2000); } catch {}
addEventListener('pingah:clear-timings', () => performance.clearResourceTimings());
setInterval(() => performance.clearResourceTimings(), 60000);

// الألوان: نبض (أسود وبرتقالي) أو رمادي وبيج — هذا الاختيار الوحيد اللي ينحفظ
const setTheme = (t) => {
  if (t === 'sand') document.documentElement.dataset.theme = 'sand'; else delete document.documentElement.dataset.theme;
  try { localStorage.setItem('pingah.theme', t); } catch {}
  document.querySelectorAll('[data-theme-pick]').forEach(b => b.setAttribute('aria-pressed', b.dataset.themePick === t));
  document.dispatchEvent(new CustomEvent('pingah:theme'));
};
document.querySelectorAll('[data-theme-pick]').forEach(b => b.addEventListener('click', () => setTheme(b.dataset.themePick)));
setTheme(document.documentElement.dataset.theme === 'sand' ? 'sand' : 'pulse');

// كل زيارة تبدأ من جديد: نمسح أي حالة قديمة محفوظة (ما عدا الألوان وسجل النتائج)
try { Object.keys(localStorage).filter(k => k.startsWith('pingah.') && !['pingah.theme', 'pingah.results'].includes(k)).forEach(k => localStorage.removeItem(k)); } catch {}

const views = [...document.querySelectorAll('.view')];
const tabs = [...document.querySelectorAll('.tabs a')];
let current = null;

function show(name, first = false) {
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
    initSpeed(); initLoad(); initMonitor(); initDNS(); initDataCenters(); initRouter();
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
