-- بِنقة: جدول نتائج فحص السرعة لكل مستخدم (اختياري — الموقع يحفظ في المتصفح حتى بدونه)
-- شغّله مرة وحدة من Supabase → SQL Editor

create table if not exists public.speed_results (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  created_at timestamptz not null default now(),
  down_mbps double precision,
  up_mbps double precision,
  ping_ms double precision,
  jitter_ms double precision
);

alter table public.speed_results enable row level security;

-- كل مستخدم يشوف ويضيف نتائجه هو بس
create policy "own rows read" on public.speed_results for select using (auth.uid() = user_id);
create policy "own rows insert" on public.speed_results for insert with check (auth.uid() = user_id);
create policy "own rows delete" on public.speed_results for delete using (auth.uid() = user_id);
