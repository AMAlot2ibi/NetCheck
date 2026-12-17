// حفظ النتائج: في المتصفح دائماً، وفي حساب Supabase إذا الجدول موجود
import { getClient } from './auth.js';

const KEY = 'pingah.results';
const safe = (fn, fb) => { try { return fn(); } catch { return fb; } };

export const loadResults = () => safe(() => JSON.parse(localStorage.getItem(KEY) || '[]'), []);

export function saveResult(r) {
  const rows = [r, ...loadResults()].slice(0, 50);
  safe(() => localStorage.setItem(KEY, JSON.stringify(rows)));
  const sb = getClient();
  if (sb) sb.from('speed_results').insert({ down_mbps: r.down, up_mbps: r.up, ping_ms: r.ping, jitter_ms: r.jitter }).then(() => {}, () => {});
}

// إعدادات الجلسة: في الذاكرة بس، تنمسح مع كل زيارة
const mem = new Map();
export const pref = {
  get: (k, d) => (mem.has(k) ? mem.get(k) : d),
  set: (k, v) => { mem.set(k, v); }
};
