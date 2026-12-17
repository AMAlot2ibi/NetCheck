// تنبيه تحديث الإضافة: نقارن إصدار الإضافة المركّبة بآخر إصدار منشور مع الموقع
import { ext, detectExtension } from './router.js';

const newer = (a, b) => { // هل a أحدث من b؟
  const x = String(a).split('.').map(Number), y = String(b).split('.').map(Number);
  for (let i = 0; i < Math.max(x.length, y.length); i++) { const d = (x[i] || 0) - (y[i] || 0); if (d) return d > 0; }
  return false;
};

export async function extStatus() {
  let latest = null;
  try { const r = await fetch('ext-version.json', { cache: 'no-store' }); if (r.ok) latest = (await r.json()).version; } catch {}
  const info = await detectExtension();
  const current = info?.version || null;
  return { installed: !!current, current, latest, outdated: !!(current && latest && newer(latest, current)) };
}

export function initExtUpdate() {
  const el = document.getElementById('extUpdate');
  const check = async () => {
    const st = await extStatus();
    el.hidden = !st.outdated;
    if (st.outdated) el.querySelector('small').textContent = `${st.current} → ${st.latest}`;
    window.__pingahExt = st; document.dispatchEvent(new CustomEvent('pingah:ext', { detail: st }));
  };
  check();
  // لو حدّث الإضافة ورجع للصفحة نتحقق من جديد
  document.addEventListener('visibilitychange', () => { if (!document.hidden) check(); });
  addEventListener('focus', check);
}
