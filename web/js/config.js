// إعدادات بِنقة. مفتاح Supabase "anon" عام ومخصص للمتصفح، فما فيه خطر لو ظهر في المستودع.
// ضع هنا رابط مشروعك والمفتاح العام من: Supabase → Project Settings → API
export const SUPABASE_URL = '';
export const SUPABASE_ANON_KEY = '';

// معرّف إضافة بِنقة للمتصفح (ثابت لأنه مبني على المفتاح في manifest.json)
export const EXTENSION_ID = 'ghknbdobfdblbdjejjgpnckhncoiadhf';

// مؤقتاً: دخول مباشر بدون بريد (للتجربة). غيّرها إلى true لما نفعّل التسجيل.
export const REQUIRE_LOGIN = false;

export const authConfigured = () => !!(SUPABASE_URL && SUPABASE_ANON_KEY);
