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

-- 6) 새 신청이 들어오면 텔레그램으로 알림 (선택)
--    봇 토큰과 채팅 번호는 비밀이라 이 파일에 적지 않아요. 아래 두 줄의 값을 바꿔 SQL Editor에서 직접 실행하세요.
--    insert into private.settings (key, value) values
--      ('telegram_token', '여기에_봇_토큰'), ('telegram_chat', '여기에_채팅_번호')
--    on conflict (key) do update set value = excluded.value;
create schema if not exists private;                       -- 바깥(API)에서는 보이지 않는 공간
create table if not exists private.settings (key text primary key, value text not null);
revoke all on schema private from anon, authenticated;
revoke all on all tables in schema private from anon, authenticated;
create extension if not exists pg_net;

create or replace function private.notify_application() returns trigger
language plpgsql security definer set search_path = '' as $$
declare tok text; chat text; msg text; u text;
begin
  select value into tok  from private.settings where key = 'telegram_token';
  select value into chat from private.settings where key = 'telegram_chat';
  if tok is null or chat is null then return new; end if;
  msg := '🐾 새 동산 손님 신청' || E'\n'
      || '이름: ' || new.pet_name || coalesce(' (' || nullif(new.kind, '') || ')', '') || E'\n'
      || coalesce('품종: ' || nullif(new.breed, '') || E'\n', '')
      || coalesce('나이: ' || nullif(new.age, '') || E'\n', '')
      || coalesce('성별: ' || nullif(new.sex, '') || E'\n', '')
      || coalesce('털색·무늬: ' || nullif(new.coat, '') || E'\n', '')
      || coalesce('성격: ' || nullif(new.trait, '') || E'\n', '')
      || coalesce('지금: ' || nullif(new.now_status, '') || E'\n', '')
      || coalesce('하고 싶은 말: ' || nullif(new.message, '') || E'\n', '')
      || coalesce('보호자: ' || nullif(new.nick, '') || E'\n', '')
      || '사진 ' || coalesce(cardinality(new.photos), 0) || '장 · 신청 번호 ' || new.id;
  perform net.http_post(
    url  := 'https://api.telegram.org/bot' || tok || '/sendMessage',
    body := jsonb_build_object('chat_id', chat, 'text', msg),
    timeout_milliseconds := 15000);
  foreach u in array coalesce(new.photos, '{}') loop
    perform net.http_post(
      url  := 'https://api.telegram.org/bot' || tok || '/sendPhoto',
      body := jsonb_build_object('chat_id', chat, 'photo', u),
      timeout_milliseconds := 20000);                       -- 텔레그램이 사진을 받아 가는 데 시간이 걸려요
  end loop;
  return new;
exception when others then
  return new;                                              -- 알림이 실패해도 신청 저장은 막지 않아요
end $$;

drop trigger if exists applications_notify on public.applications;
create trigger applications_notify after insert on public.applications
  for each row execute function private.notify_application();
