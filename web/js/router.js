// قسم الراوتر: يشتغل عن طريق إضافة بِنقة (المتصفح يمنع المواقع من الوصول لصفحة الراوتر مباشرة)
import { EXTENSION_ID } from './config.js';

export const ext = {
  available: false,
  async call(cmd, args = {}) {
    if (!EXTENSION_ID || !window.chrome?.runtime?.sendMessage) throw new Error('NO_EXT');
    return new Promise((resolve, reject) => {
      try {
        chrome.runtime.sendMessage(EXTENSION_ID, { cmd, args }, (res) => {
          if (chrome.runtime.lastError) return reject(new Error('NO_EXT'));
          res?.error ? reject(Object.assign(new Error(res.error), { code: res.code })) : resolve(res?.data);
        });
      } catch { reject(new Error('NO_EXT')); }
    });
  }
};

export async function detectExtension() {
  try { const v = await ext.call('hello'); ext.available = true; return v; } catch { ext.available = false; return null; }
}

export async function initRouter() {
  const root = document.getElementById('routerRoot');
  const info = await detectExtension();
  if (!info) {
    root.innerHTML = `
      <div class="card">
        <h2 style="margin:0;font-weight:300;font-size:28px">ثبّت إضافة بِنقة مرة وحدة</h2>
        <p class="muted" style="margin:0">المتصفحات تمنع أي موقع من الدخول على صفحة الراوتر في بيتك، وهذي حماية للمستخدم.
        الإضافة تشتغل كجسر آمن: ما تتصل إلا براوترك، وما ترسل باسوردك لأي مكان.</p>
        <ol class="muted" style="margin:0;padding-inline-start:20px;line-height:2">
          <li>حمّل ملف الإضافة وفكّ الضغط.</li>
          <li>افتح <code dir="ltr">chrome://extensions</code> أو <code dir="ltr">edge://extensions</code> وفعّل "وضع المطوّر".</li>
          <li>اضغط "تحميل غير مضغوط" واختر المجلد، ثم حدّث هالصفحة.</li>
        </ol>
        <div class="actions"><a class="btn primary" id="extDl" href="pingah-extension.zip" download>حمّل الإضافة</a></div>
        <p class="muted small" style="margin:0">تشتغل على كروم وإيدج في الكمبيوتر. في الجوال استخدم تطبيق بِنقة للآيفون.</p>
      </div>`;
    return;
  }
  const { mountRouterTools } = await import('./router-tools.js');
  const upd = document.createElement('div'); upd.hidden = true; root.before(upd);
  const showUpd = (st) => {
    upd.hidden = !st.outdated;
    if (st.outdated) upd.innerHTML = `
      <div class="card" style="border-color:rgba(var(--acc-rgb),.45);margin-bottom:var(--s3)">
        <h2 style="margin:0;font-weight:300;font-size:24px">فيه تحديث للإضافة <span class="muted small" dir="ltr">${st.current} ← ${st.latest}</span></h2>
        <ol class="muted" style="margin:0;padding-inline-start:20px;line-height:2">
          <li>حمّل النسخة الجديدة وفكّ الضغط <b>فوق نفس مجلد الإضافة القديم</b> (استبدل الملفات).</li>
          <li>افتح <code dir="ltr">chrome://extensions</code> أو <code dir="ltr">edge://extensions</code> واضغط زر التحديث ↻ على بطاقة بِنقة.</li>
          <li>ارجع لهالصفحة، والتنبيه يختفي لحاله.</li>
        </ol>
        <div class="actions"><a class="btn primary" href="pingah-extension.zip" download>حمّل التحديث</a></div>
      </div>`;
  };
  document.addEventListener('pingah:ext', (e) => showUpd(e.detail));
  if (window.__pingahExt) showUpd(window.__pingahExt); // لو الفحص خلص قبل ما نوصل هنا
  mountRouterTools(root, info);
}
