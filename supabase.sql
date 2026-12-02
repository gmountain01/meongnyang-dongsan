-- 멍냥이 동산: Supabase 설정용 SQL
-- Supabase 대시보드 > SQL Editor에 붙여 넣고 Run 하세요.

-- 1) 돌보미별 저장 데이터 (익명 로그인 사용자 1명당 1줄)
create table if not exists public.saves (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  data       jsonb not null,
  updated_at timestamptz not null default now()
);

-- 2) 자기 데이터만 읽고 쓸 수 있게 (RLS)
alter table public.saves enable row level security;

drop policy if exists "saves_select_own" on public.saves;
drop policy if exists "saves_insert_own" on public.saves;
drop policy if exists "saves_update_own" on public.saves;

create policy "saves_select_own" on public.saves
  for select using (auth.uid() = user_id);
create policy "saves_insert_own" on public.saves
  for insert with check (auth.uid() = user_id);
create policy "saves_update_own" on public.saves
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- 마을 동산(실시간)은 Realtime의 Broadcast·Presence 채널만 써서 따로 만들 테이블이 없어요.

-- 3) 마을 동산 신고 (쓰기만 가능, 읽기는 대시보드에서 관리자만)
create table if not exists public.reports (
  id          bigserial primary key,
  reporter    uuid not null default auth.uid() references auth.users(id) on delete set null,
  target_pid  text not null,
  target_name text,
  reason      text not null,
  room        text,
  created_at  timestamptz not null default now()
);
alter table public.reports enable row level security;
drop policy if exists "reports_insert_own" on public.reports;
create policy "reports_insert_own" on public.reports
  for insert with check (auth.uid() = reporter);
-- 신고 목록은 Supabase 대시보드 > Table Editor > reports 에서 확인하세요.

-- 4) 동산 손님 신청서 (소개 페이지의 "내 아이 신청하기")
--    누구나 신청서를 넣을 수는 있지만, 읽기·고치기·지우기는 대시보드에서 운영자만 할 수 있어요.
create table if not exists public.applications (
  id          uuid primary key,
  created_at  timestamptz not null default now(),
  pet_name    text not null check (char_length(pet_name) <= 60),
  kind        text check (char_length(kind) <= 20),
  breed       text check (char_length(breed) <= 60),
  age         text check (char_length(age) <= 40),
  sex         text check (char_length(sex) <= 20),
  coat        text check (char_length(coat) <= 200),
  trait       text check (char_length(trait) <= 300),
  now_status  text check (char_length(now_status) <= 40),
  message     text check (char_length(message) <= 2000),
  nick        text check (char_length(nick) <= 40),
  email       text check (char_length(email) <= 120),
  photos      text[] not null default '{}' check (cardinality(photos) <= 3),
  page        text check (char_length(page) <= 200)
);
alter table public.applications enable row level security;
grant insert on public.applications to anon, authenticated;
drop policy if exists "applications_insert_any" on public.applications;
create policy "applications_insert_any" on public.applications
  for insert to anon, authenticated with check (true);
-- 신청 목록은 Supabase 대시보드 > Table Editor > applications 에서 확인하세요.

-- 5) 신청 사진 저장 공간: 사진만, 한 장에 5MB까지.
--    주소를 아는 사람만 사진을 열 수 있고(주소는 추측할 수 없는 무작위 값), 목록 보기·덮어쓰기·지우기는 막혀 있어요.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('applications', 'applications', true, 5242880, array['image/*'])
on conflict (id) do update
  set public = true, file_size_limit = 5242880, allowed_mime_types = array['image/*'];
drop policy if exists "applications_photo_upload" on storage.objects;
create policy "applications_photo_upload" on storage.objects
  for insert to anon, authenticated with check (bucket_id = 'applications');
-- 사진은 대시보드 > Storage > applications > (신청 번호) 폴더에서도 볼 수 있어요.
