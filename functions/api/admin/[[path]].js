// لوحة المدير: إنشاء المستخدمين وإدارتهم، وقراءة سجل الدخول والخروج
import { USERNAME_RE, hashPassword, getUser, putUser, listUsers, isAdminName, logEvent, readLog, LOG_DAYS } from '../../../lib/auth.js';

const J = (o, status = 200) => Response.json(o, { status, headers: { 'cache-control': 'no-store' } });
const bad = (msg, status = 400) => J({ error: msg }, status);

export async function onRequest(context) {
  const { request, env, data, params } = context;
  if (!data.user?.admin) return bad('هذي الصفحة للمدير بس.', 403);
  if (!env.AUTH_KV) return bad('التخزين (KV) مو مربوط.', 503);
  // حماية من الطلبات القادمة من مواقع ثانية
  if (request.method !== 'GET') {
    const origin = request.headers.get('Origin');
    if (origin && new URL(origin).host !== new URL(request.url).host) return bad('طلب مرفوض.', 403);
  }
  const route = (params.path || []).join('/');
  const body = request.method === 'POST' ? await request.json().catch(() => ({})) : {};
  const me = data.user.name;

  // ---- القراءة
  if (request.method === 'GET' && route === 'users') {
    const users = await listUsers(env);
    return J({ admin: me, users: users.sort((a, b) => b.created - a.created) });
  }
  if (request.method === 'GET' && route === 'log') {
    const days = Math.min(LOG_DAYS, Math.max(1, +new URL(request.url).searchParams.get('days') || 7));
    return J({ days, events: await readLog(env, Date.now() - days * 86400e3) });
  }

  // ---- الكتابة
  if (request.method === 'POST') {
    const u = String(body.username || '').trim();
    if (!USERNAME_RE.test(u)) return bad('اسم المستخدم من ٣ إلى ٣٢ حرف: إنجليزي وأرقام و _ - بس.');
    if (await isAdminName(env, u)) return bad('هذا اسم حساب المدير.');
    const rec = await getUser(env, u);

    if (route === 'users/create') {
      if (rec) return bad('فيه مستخدم بنفس الاسم.');
      const pw = String(body.password || '');
      if (pw.length < 8) return bad('الرقم السري ٨ خانات على الأقل.');
      await putUser(env, { u, ...(await hashPassword(pw)), v: 1, created: Date.now(), by: me, disabled: false });
      context.waitUntil(logEvent(env, request, { type: 'user_create', u, by: me }));
      return J({ ok: true });
    }
    if (!rec) return bad('المستخدم مو موجود.', 404);

    if (route === 'users/password') {
      const pw = String(body.password || '');
      if (pw.length < 8) return bad('الرقم السري ٨ خانات على الأقل.');
      // نرفع النسخة عشان أي جلسة قديمة له تطلع
      await putUser(env, { ...rec, ...(await hashPassword(pw)), v: (rec.v || 1) + 1 });
      context.waitUntil(logEvent(env, request, { type: 'user_reset', u: rec.u, by: me }));
      return J({ ok: true });
    }
    if (route === 'users/disable' || route === 'users/enable') {
      const disabled = route === 'users/disable';
      await putUser(env, { ...rec, disabled, v: (rec.v || 1) + (disabled ? 1 : 0) });
      context.waitUntil(logEvent(env, request, { type: disabled ? 'user_disable' : 'user_enable', u: rec.u, by: me }));
      return J({ ok: true });
    }
    if (route === 'users/delete') {
      await env.AUTH_KV.delete(`user:${rec.u.toLowerCase()}`);
      context.waitUntil(logEvent(env, request, { type: 'user_delete', u: rec.u, by: me }));
      return J({ ok: true });
    }
  }
  return bad('مسار غير معروف.', 404);
}
