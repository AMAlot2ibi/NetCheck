// تجديد الجلسة وقت التفاعل (بدونه تنتهي بعد ١٥ دقيقة)
import { sessionCookie, makeSession, readSession } from '../../lib/auth.js';
export async function onRequestPost({ request, env, data }) {
  if (!data.user) return new Response('unauthorized', { status: 401 });
  const v = await readSession(request, env);
  return new Response(null, { status: 204, headers: { 'Set-Cookie': sessionCookie(await makeSession(env, v)), 'cache-control': 'no-store' } });
}
