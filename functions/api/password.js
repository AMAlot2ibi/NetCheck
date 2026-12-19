// تغيير الرقم السري للشخص الداخل (المدير أو أي مستخدم)، ويبقى داخل بجلسة جديدة
import { COOKIE, SESSION_DAYS, changeOwnPassword, makeSession, logEvent } from '../../lib/auth.js';

export async function onRequestPost(context) {
  const { request, env, data } = context;
  const origin = request.headers.get('Origin');
  if (origin && new URL(origin).host !== new URL(request.url).host) return Response.json({ error: 'طلب مرفوض.' }, { status: 403 });
  if (!data.user) return Response.json({ error: 'سجّل دخول أول.' }, { status: 401 });
  const b = await request.json().catch(() => ({}));
  const r = await changeOwnPassword(env, data.user, String(b.current || ''), String(b.password || ''));
  if (r.error) return Response.json({ error: r.error }, { status: 400 });
  context.waitUntil(logEvent(env, request, { type: 'password_self', u: r.name }));
  const val = await makeSession(env, r); // الجلسات القديمة (أجهزة ثانية) تطلع، وهذا الجهاز يكمل
  return Response.json({ ok: true }, { headers: { 'Set-Cookie': `${COOKIE}=${encodeURIComponent(val)}; Path=/; Max-Age=${SESSION_DAYS * 86400}; HttpOnly; Secure; SameSite=Lax`, 'cache-control': 'no-store' } });
}
