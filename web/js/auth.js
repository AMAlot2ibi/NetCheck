// الدخول بالبريد + رمز من ٦ أرقام (Supabase Auth — Email OTP)
import { SUPABASE_URL, SUPABASE_ANON_KEY, authConfigured, REQUIRE_LOGIN } from './config.js';
import { reveal } from './motion.js';

let supabase = null;
export const getClient = () => supabase;

export async function initAuth(onSignedIn) {
  const $ = (id) => document.getElementById(id);
  const authEl = $('auth');
  if (!REQUIRE_LOGIN) { onSignedIn(null); return; }

  if (!authConfigured()) {
    // ما فيه مفاتيح بعد: نعرض الشاشة مع ملاحظة، ونسمح بالتجربة عشان تشوف الموقع
    authEl.hidden = false; reveal(authEl);
    $('setupNote').hidden = false;
    const btn = $('sendBtn'); btn.textContent = 'تجربة بدون تسجيل';
    $('emailForm').addEventListener('submit', (e) => { e.preventDefault(); onSignedIn({ email: 'تجربة' }); });
    return;
  }

  const { createClient } = await import('https://esm.sh/@supabase/supabase-js@2.45.4');
  supabase = createClient(SUPABASE_URL, SUPABASE_ANON_KEY, { auth: { persistSession: true, autoRefreshToken: true } });

  const { data } = await supabase.auth.getSession();
  if (data.session) { onSignedIn(data.session.user); return; }

  authEl.hidden = false; reveal(authEl);
  let email = '';
  let timer = 0;

  const showErr = (el, msg) => { el.textContent = msg; el.hidden = !msg; };
  const digits = [...document.querySelectorAll('.otp-d')];

  const startResendCountdown = () => {
    let s = 60; const r = $('resend'); r.disabled = true;
    clearInterval(timer);
    timer = setInterval(() => {
      s -= 1; r.textContent = s > 0 ? `إعادة الإرسال (${s})` : 'إعادة الإرسال';
      if (s <= 0) { clearInterval(timer); r.disabled = false; }
    }, 1000);
  };

  const send = async () => {
    const btn = $('sendBtn');
    btn.disabled = true; btn.textContent = 'جاري الإرسال...';
    const { error } = await supabase.auth.signInWithOtp({ email, options: { shouldCreateUser: true } });
    btn.disabled = false; btn.textContent = 'أرسل الرمز';
    if (error) {
      const m = /rate|seconds/i.test(error.message) ? 'طلبت رموز كثير. انتظر دقيقة وجرّب.' : 'ما قدرنا نرسل الرمز. تأكد من البريد وجرّب مرة ثانية.';
      return m;
    }
    return '';
  };

  $('emailForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    email = $('email').value.trim().toLowerCase();
    if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email)) { showErr($('emailErr'), 'اكتب بريد صحيح، مثل name@gmail.com'); $('email').focus(); return; }
    showErr($('emailErr'), '');
    const err = await send();
    if (err) { showErr($('emailErr'), err); return; }
    $('sentTo').textContent = email;
    $('emailForm').hidden = true; $('codeForm').hidden = false;
    reveal($('codeForm')); digits[0].focus(); startResendCountdown();
  });

  // خانات الرمز: لصق، انتقال تلقائي، ومسح للخلف
  digits.forEach((d, i) => {
    d.addEventListener('input', () => {
      const v = d.value.replace(/\D/g, '');
      if (v.length > 1) { // لصق أو تعبئة تلقائية من iOS
        v.slice(0, 6).split('').forEach((c, j) => { if (digits[j]) digits[j].value = c; });
        digits[Math.min(v.length, 6) - 1].focus();
      } else { d.value = v; if (v && digits[i + 1]) digits[i + 1].focus(); }
      if (digits.every(x => x.value)) $('codeForm').requestSubmit();
    });
    d.addEventListener('keydown', (e) => { if (e.key === 'Backspace' && !d.value && digits[i - 1]) digits[i - 1].focus(); });
  });

  $('codeForm').addEventListener('submit', async (e) => {
    e.preventDefault();
    const token = digits.map(d => d.value).join('');
    if (token.length !== 6) { showErr($('codeErr'), 'الرمز ٦ أرقام.'); return; }
    const btn = $('verifyBtn'); btn.disabled = true; btn.textContent = 'جاري التحقق...';
    const { data: v, error } = await supabase.auth.verifyOtp({ email, token, type: 'email' });
    btn.disabled = false; btn.textContent = 'دخول';
    if (error) {
      showErr($('codeErr'), /expired/i.test(error.message) ? 'الرمز انتهى. اطلب رمز جديد.' : 'الرمز غير صحيح. تأكد منه وجرّب.');
      digits.forEach(d => (d.value = '')); digits[0].focus(); return;
    }
    clearInterval(timer);
    onSignedIn(v.user);
  });

  $('resend').addEventListener('click', async () => {
    const err = await send(); showErr($('codeErr'), err); if (!err) startResendCountdown();
  });
  $('changeEmail').addEventListener('click', () => {
    $('codeForm').hidden = true; $('emailForm').hidden = false; digits.forEach(d => (d.value = '')); $('email').focus();
  });
}

export async function signOut() {
  if (supabase) await supabase.auth.signOut();
  location.href = '/__logout';
}
