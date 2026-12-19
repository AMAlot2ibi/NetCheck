// لوحة التحكم (للمدير): إنشاء المستخدمين وإدارتهم، وسجل الدخول والخروج
// + نافذة تغيير الرقم السري (لكل من يدخل)
const $ = (id) => document.getElementById(id);
const h = (s) => String(s ?? '').replace(/[&<>"']/g, c => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
const api = async (path, body) => {
  const r = await fetch(path, body ? { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) } : { cache: 'no-store' });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(j.error || `خطأ ${r.status}`);
  return j;
};
const say = (el, t, ok) => { el.textContent = t; el.style.color = ok ? 'var(--good)' : 'var(--bad)'; };
const fmt = (t) => new Date(t).toLocaleString('ar-SA-u-nu-latn', { dateStyle: 'medium', timeStyle: 'short' });
const ago = (t) => { const m = Math.round((Date.now() - t) / 60000); return m < 1 ? 'الحين' : m < 60 ? `قبل ${m} د` : m < 1440 ? `قبل ${Math.round(m / 60)} س` : `قبل ${Math.round(m / 1440)} يوم`; };

const TYPES = {
  login: ['in', 'دخل الموقع'], logout: ['out', 'طلع من الموقع'], fail: ['fail', 'محاولة دخول غلط'], locked: ['fail', 'انقفل ١٥ دقيقة (٣ محاولات غلط)'],
  user_create: ['admin', 'انضاف حسابه'], user_delete: ['admin', 'انحذف حسابه'], user_disable: ['admin', 'انوقف حسابه'], user_enable: ['admin', 'رجع حسابه شغال'],
  user_reset: ['admin', 'تغيّر رقمه السري من المدير'], password_self: ['admin', 'غيّر رقمه السري بنفسه']
};

/* ---------- نافذة تغيير الرقم السري (للجميع) ---------- */
export function initPasswordDialog() {
  const dlg = $('pwDlg'); if (!dlg) return;
  $('pwOpen').onclick = () => { $('pwForm').reset(); $('pwMsg').textContent = ''; dlg.showModal(); $('pwCur').focus(); };
  $('pwCancel').onclick = () => dlg.close();
  $('pwForm').onsubmit = async (e) => {
    e.preventDefault();
    if ($('pwNew').value !== $('pwNew2').value) return say($('pwMsg'), 'الرقمين الجديدين مو متطابقين.', false);
    $('pwSave').disabled = true;
    try { await api('api/password', { current: $('pwCur').value, password: $('pwNew').value }); say($('pwMsg'), 'تم. الرقم السري الجديد صار هو المعتمد.', true); setTimeout(() => dlg.close(), 1400); }
    catch (err) { say($('pwMsg'), err.message, false); }
    finally { $('pwSave').disabled = false; }
  };
}

/* ---------- لوحة التحكم ---------- */
export function initAdmin(adminName) {
  let days = 7, users = [], events = [];

  const genPass = () => {
    const a = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789', r = crypto.getRandomValues(new Uint32Array(12));
    return [...r].map((n, i) => (i === 4 || i === 8 ? '-' : '') + a[n % a.length]).join('');
  };
  $('adGen').onclick = () => { $('adPass').value = genPass(); };

  const lastLogin = (u) => events.find(e => e.type === 'login' && e.u.toLowerCase() === u.toLowerCase());

  const renderStats = () => {
    const logins = events.filter(e => e.type === 'login');
    const who = new Set(logins.map(e => e.u.toLowerCase()));
    const fails = events.filter(e => e.type === 'fail' || e.type === 'locked').length;
    const devs = new Set(logins.map(e => e.dev + e.ip)).size;
    const S = [['المستخدمين', users.length + 1], ['مرات الدخول', logins.length], ['دخلوا خلال الفترة', who.size], ['محاولات غلط', fails], ['أجهزة مختلفة', devs]];
    $('adStats').innerHTML = S.map(([t, v]) => `<article class="stat"><h3>${t}</h3><p class="v"><b>${v}</b></p></article>`).join('');
  };

  const renderUsers = () => {
    const ll = (u) => { const e = lastLogin(u); return e ? `آخر دخول ${ago(e.t)} · ${h(e.dev)}` : 'ما دخل خلال الفترة'; };
    $('adUsers').innerHTML = `<li><span class="who"><b>${h(adminName)}</b><span class="muted small">${ll(adminName)}</span></span><span class="badge adm">المدير</span></li>`
      + users.map(u => `<li data-u="${h(u.u)}">
        <span class="who"><b>${h(u.u)}</b><span class="muted small">انضاف ${fmt(u.created)} بواسطة ${h(u.by)}</span><span class="muted small">${ll(u.u)}</span></span>
        <span class="acts">${u.disabled ? '<span class="badge off">موقوف</span>' : ''}
          <button type="button" class="btn ghost small" data-a="pw">رقم سري جديد</button>
          <button type="button" class="btn ghost small" data-a="${u.disabled ? 'enable' : 'disable'}">${u.disabled ? 'فعّل' : 'أوقف'}</button>
          <button type="button" class="btn ghost small" data-a="delete" style="color:var(--bad)">احذف</button></span></li>`).join('')
      + (users.length ? '' : '<li class="muted small">ما فيه مستخدمين غيرك للحين. أضف واحد من «إضافة مستخدم».</li>');
    $('adUsers').querySelectorAll('[data-a]').forEach(b => b.onclick = () => act(b.closest('li').dataset.u, b.dataset.a, b));
  };

  const act = async (u, a, btn) => {
    const li = btn.closest('li');
    if (a === 'pw') {
      if (li.querySelector('.reset')) return li.querySelector('.reset').remove();
      const f = document.createElement('form'); f.className = 'reset';
      f.innerHTML = `<input class="input" dir="ltr" minlength="8" required value="${genPass()}" aria-label="الرقم السري الجديد لـ ${h(u)}"><button class="btn primary small">احفظ</button>`;
      li.appendChild(f); f.querySelector('input').select();
      f.onsubmit = async (e) => {
        e.preventDefault(); const pw = f.querySelector('input').value;
        try { await api('api/admin/users/password', { username: u, password: pw }); f.outerHTML = `<p class="small" style="color:var(--good);width:100%;margin:0">تغيّر. الرقم الجديد: <b dir="ltr">${h(pw)}</b> (أرسله له، وأي جهاز داخل بحسابه يطلع).</p>`; load(); }
        catch (err) { alertIn(li, err.message); }
      };
      return;
    }
    if (a === 'delete' && !confirm(`تحذف حساب ${u}؟ ما يقدر يدخل بعدها، وما يرجع الحساب.`)) return;
    if (a === 'disable' && !confirm(`توقف حساب ${u}؟ يطلع من الموقع على طول وما يقدر يدخل لين تفعّله.`)) return;
    btn.disabled = true;
    try { await api(`api/admin/users/${a}`, { username: u }); await load(); } catch (err) { btn.disabled = false; alertIn(li, err.message); }
  };
  const alertIn = (li, t) => { let p = li.querySelector('.err'); if (!p) { p = document.createElement('p'); p.className = 'err'; p.style.width = '100%'; li.appendChild(p); } p.textContent = t; };

  const renderLog = () => {
    const fu = $('adFUser').value.toLowerCase(), ft = $('adFType').value;
    const list = events.filter(e => (!fu || e.u.toLowerCase() === fu) && (!ft || (TYPES[e.type] || [])[0] === ft));
    $('adLog').innerHTML = list.length ? list.slice(0, 500).map(e => {
      const [cls, label] = TYPES[e.type] || ['out', e.type];
      const place = [e.city, e.cc].filter(Boolean).join('، ');
      return `<li><i class="ev ${cls}" aria-hidden="true"></i><span class="what"><b dir="ltr">${h(e.u || '—')}</b> ${label}${e.by ? ` <span class="muted">(بواسطة ${h(e.by)})</span>` : ''}</span><time datetime="${new Date(e.t).toISOString()}" title="${fmt(e.t)}">${ago(e.t)}</time>
        <span class="meta"><span>${fmt(e.t)}</span>${e.dev ? `<span>${h(e.dev)}</span>` : ''}${place ? `<span>${h(place)}</span>` : ''}${e.ip ? `<span dir="ltr">${h(e.ip)}</span>` : ''}</span></li>`;
    }).join('') : '<li class="muted small">ما فيه أحداث بهالفترة.</li>';
    const names = [adminName, ...users.map(u => u.u)];
    const cur = $('adFUser').value;
    $('adFUser').innerHTML = '<option value="">كل المستخدمين</option>' + names.map(n => `<option value="${h(n)}">${h(n)}</option>`).join('');
    $('adFUser').value = cur;
  };

  const load = async () => {
    try {
      const [u, l] = await Promise.all([api('api/admin/users'), api(`api/admin/log?days=${days}`)]);
      users = u.users; events = l.events;
      renderStats(); renderUsers(); renderLog();
    } catch (err) { $('adUsers').innerHTML = `<li class="err">${h(err.message)}</li>`; }
  };

  $('adCreate').onsubmit = async (e) => {
    e.preventDefault();
    const username = $('adUser').value.trim(), password = $('adPass').value;
    try {
      await api('api/admin/users/create', { username, password });
      $('adCreateMsg').innerHTML = `انضاف. أرسل له: اسم المستخدم <b dir="ltr">${h(username)}</b> والرقم السري <b dir="ltr">${h(password)}</b>`;
      $('adCreateMsg').style.color = 'var(--good)';
      $('adCreate').reset(); await load();
    } catch (err) { say($('adCreateMsg'), err.message, false); }
  };
  $('adPeriod').querySelectorAll('.chip').forEach(c => c.onclick = () => {
    days = +c.dataset.days; $('adPeriod').querySelectorAll('.chip').forEach(x => x.setAttribute('aria-pressed', x === c)); load();
  });
  $('adFUser').onchange = renderLog; $('adFType').onchange = renderLog;
  document.addEventListener('pingah:view', (e) => { if (e.detail === 'admin') load(); });
  load();
}
