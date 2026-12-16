// الحركة: أسلوب "تنفّس" — ظهور متتابع ناعم (Pro Max: Scroll Reveal / Stagger List)،
// والأرقام تنزلق بهدوء بدل ما تقفز.

export const reduced = () => window.matchMedia('(prefers-reduced-motion: reduce)').matches;
const g = () => window.gsap;

/** ظهور متتابع لعناصر .rv داخل حاوية */
export function reveal(root, { delay = 0 } = {}) {
  const els = [...root.querySelectorAll('.rv')].filter(e => e.offsetParent !== null || e === root);
  if (!g() || reduced() || !els.length) return;
  g().fromTo(els, { opacity: 0, y: 24 }, {
    opacity: 1, y: 0, duration: 0.6, ease: 'power2.out', delay,
    stagger: { each: Math.min(0.08, 0.6 / els.length) }, clearProps: 'transform'
  });
}

/** تبديل الأقسام: خروج أسرع من الدخول */
export async function swap(from, to) {
  if (from === to) return;
  if (!g() || reduced()) { if (from) from.hidden = true; to.hidden = false; return; }
  if (from) {
    await g().to(from, { opacity: 0, y: -8, duration: 0.2, ease: 'power1.in' });
    from.hidden = true; g().set(from, { clearProps: 'opacity,transform' });
  }
  to.hidden = false;
  g().fromTo(to, { opacity: 0 }, { opacity: 1, duration: 0.3, ease: 'power1.out' });
  reveal(to, { delay: 0.05 });
}

/**
 * رقم هادئ: يقترب من القيمة الجديدة بانتقال أُسّي (ثابت زمني tau بالثواني).
 * يغيّر النص فقط لما يتغيّر الرقم المعروض، فالعين تلحق تقرأه.
 */
export class SmoothNumber {
  constructor(el, { tau = 0.45, format = v => String(Math.round(v)) } = {}) {
    this.el = el; this.tau = tau; this.format = format;
    this.shown = 0; this.target = null; this.last = 0; this.raf = 0; this.text = '';
  }
  set(v, { instant = false } = {}) {
    if (v == null || !isFinite(v)) { this.target = null; this.render('—'); return; }
    this.target = v;
    if (instant || reduced()) { this.shown = v; this.render(this.format(v)); }
    if (!this.raf) { this.last = performance.now(); this.raf = requestAnimationFrame(t => this.tick(t)); }
  }
  tick(now) {
    const dt = Math.min(0.1, Math.max(0, (now - this.last) / 1000)); this.last = now;
    if (this.target == null) { this.raf = 0; return; }
    const k = 1 - Math.exp(-dt / this.tau);
    this.shown += (this.target - this.shown) * k;
    if (Math.abs(this.target - this.shown) < 0.05) this.shown = this.target;
    this.render(this.format(this.shown));
    this.raf = this.shown === this.target ? 0 : requestAnimationFrame(t => this.tick(t));
  }
  render(t) { if (t !== this.text) { this.text = t; this.el.textContent = t; } }
  reset() { cancelAnimationFrame(this.raf); this.raf = 0; this.shown = 0; this.target = null; this.render('—'); }
}

/** صيغة السرعة: أثناء الفحص أرقام صحيحة، والنتيجة النهائية بدقة أعلى */
export const fmtSpeed = (live) => (v) => {
  if (v >= 100 || (live && v >= 10)) return String(Math.round(v));
  if (v >= 10) return v.toFixed(1);
  return v.toFixed(live ? 1 : 2);
};
