// مين داخل الحين؟ (الموقع يستخدمه عشان يطلع لوحة التحكم للمدير بس)
export const onRequestGet = ({ data }) =>
  Response.json({ name: data.user?.name || '', admin: !!data.user?.admin }, { headers: { 'cache-control': 'no-store' } });
