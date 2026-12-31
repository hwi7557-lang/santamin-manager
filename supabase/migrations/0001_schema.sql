-- SANTAMIN MANAGER 데이터 구조
-- 원칙: 앱은 테이블에 직접 접근하지 못한다. 조회와 저장은 모두 권한을 검사하는 함수(0002, 0003)로만 한다.

create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema if not exists app;
revoke all on schema app from public;

-- 설정 ---------------------------------------------------------------------
create table public.app_settings (
  id          int primary key default 1 check (id = 1),
  intro_on    date not null default date '2027-01-01', -- 도입일
  warn_days   int  not null default 14 check (warn_days between 1 and 31),
  last_job_on date
);
insert into public.app_settings default values;

-- 다른 PC에 '바뀐 내용 있음'만 알리는 표 (개인정보 없음)
create table public.change_feed (
  id  int primary key default 1 check (id = 1),
  rev bigint not null default 0,
  at  timestamptz not null default now()
);
insert into public.change_feed default values;

create table public.regions (
  sido    text not null,
  sigungu text not null,
  sort    int  not null,
  primary key (sido, sigungu)
);

-- 운영진 (회원과 분리) --------------------------------------------------------
create table public.staff (
  id           uuid primary key default gen_random_uuid(),
  auth_user_id uuid unique,
  email        text not null unique check (email = lower(email) and email like '%_@_%'),
  name         text not null check (length(btrim(name)) between 1 and 30),
  role         text not null default 'staff' check (role in ('owner', 'staff')),
  status       text not null default 'invited' check (status in ('invited', 'active', 'removed')),
  invited_at   timestamptz not null default now(),
  joined_at    timestamptz,
  removed_at   timestamptz,
  check (role <> 'owner' or status <> 'removed')
);
-- 최고 관리자는 단 한 명
create unique index staff_single_owner on public.staff (role) where role = 'owner';

-- 회원 ----------------------------------------------------------------------
create sequence public.member_no_seq;
create table public.members (
  id            uuid primary key default gen_random_uuid(),
  no            int  not null unique default nextval('public.member_no_seq'),
  nickname      text not null check (length(btrim(nickname)) between 1 and 40),
  birth_year    int,
  gender        text check (gender in ('남', '여')),
  sido          text,
  sigungu       text,
  phone         text check (phone ~ '^0[0-9]{8,11}$'),
  joined_on     date not null,
  registered_at timestamptz not null default now(),
  status        text not null default 'active' check (status in ('active', 'dormant', 'withdrawn')),
  withdrawn_on  date,
  anonymized_at timestamptz,
  version       int not null default 1,
  foreign key (sido, sigungu) references public.regions (sido, sigungu) on update cascade,
  check (anonymized_at is not null or (birth_year is not null and gender is not null and sido is not null and sigungu is not null)),
  check ((status = 'withdrawn') = (withdrawn_on is not null)),
  check (status <> 'withdrawn' or phone is null)
);

-- 활동 기간: 가입·복귀·재가입마다 한 줄. 끝난 날(end_on)부터 휴면/탈퇴
create table public.member_periods (
  id         uuid primary key default gen_random_uuid(),
  member_id  uuid not null references public.members (id),
  kind       text not null check (kind in ('legacy', 'new', 'return', 'rejoin')),
  start_on   date not null,
  end_on     date,
  end_reason text check (end_reason in ('dormant', 'withdrawn')),
  check (end_on is null or end_on >= start_on),
  check ((end_on is null) = (end_reason is null))
);
create unique index member_periods_one_open on public.member_periods (member_id) where end_on is null;
create index on public.member_periods (member_id, start_on);

create table public.member_status_logs (
  id          bigint generated always as identity primary key,
  member_id   uuid not null references public.members (id),
  from_status text,
  to_status   text not null,
  on_date     date not null,
  reason      text,
  memo        text,
  actor_id    uuid,
  actor_name  text not null,
  at          timestamptz not null default now()
);
create index on public.member_status_logs (member_id, at);

-- 정리 검토 수동 처리: flag = 지정(직접 풀 때까지 유지), clear = 해제(그 분기는 충족)
create table public.review_overrides (
  id         bigint generated always as identity primary key,
  member_id  uuid not null references public.members (id),
  kind       text not null check (kind in ('flag', 'clear')),
  on_date    date not null,
  ended_on   date,
  reason     text,
  memo       text,
  actor_id   uuid,
  actor_name text not null,
  at         timestamptz not null default now()
);
create unique index review_one_open_flag on public.review_overrides (member_id) where kind = 'flag' and ended_on is null;

create table public.nickname_logs (
  id         bigint generated always as identity primary key,
  member_id  uuid not null references public.members (id),
  old_name   text not null,
  new_name   text not null,
  actor_id   uuid,
  actor_name text not null,
  at         timestamptz not null default now()
);
create index on public.nickname_logs (member_id);

-- 일정·참석 --------------------------------------------------------------------
create table public.events (
  id            uuid primary key default gen_random_uuid(),
  title         text not null check (length(btrim(title)) between 1 and 80),
  type          text not null check (type in ('정모', '산행', '기타')),
  start_on      date not null,
  end_on        date,
  start_time    time,
  end_time      time,
  place         text not null check (length(btrim(place)) between 1 and 120),
  description   text check (length(description) <= 2000),
  status        text not null default 'active' check (status in ('active', 'cancelled')),
  cancelled_at  timestamptz,
  cancel_reason text,
  created_at    timestamptz not null default now(),
  version       int not null default 1,
  check (end_on is null or end_on >= start_on),
  check (end_time is null or start_time is null or coalesce(end_on, start_on) > start_on or end_time >= start_time)
);
create index on public.events (start_on);

create table public.attendances (
  id            uuid primary key default gen_random_uuid(),
  event_id      uuid not null references public.events (id),
  member_id     uuid not null references public.members (id),
  status        text not null default 'active' check (status in ('active', 'cancelled')),
  created_at    timestamptz not null default now(), -- (재)등록 시각
  created_by    text not null,
  cancelled_at  timestamptz,
  cancelled_by  text,
  cancel_reason text,
  unique (event_id, member_id)                      -- 중복 참석 방지
);
create index on public.attendances (member_id);

-- 변경 이력: 추가만 가능 ----------------------------------------------------------
create table public.audit_logs (
  id         bigint generated always as identity primary key,
  at         timestamptz not null default now(),
  actor_id   uuid,
  actor_name text not null,
  action     text not null,
  member_id  uuid,
  event_id   uuid,
  before     jsonb,
  after      jsonb,
  reason     text
);
create index on public.audit_logs (member_id);
create index on public.audit_logs (action);

create function app.guard_audit() returns trigger language plpgsql as $$
begin
  if tg_op = 'UPDATE' and current_setting('app.privacy_purge', true) = 'on'
     and row(new.id, new.at, new.actor_id, new.actor_name, new.action, new.member_id, new.event_id)
         is not distinct from row(old.id, old.at, old.actor_id, old.actor_name, old.action, old.member_id, old.event_id) then
    return new; -- 탈퇴 회원 개인정보 삭제만 예외
  end if;
  raise exception '변경 이력은 수정하거나 삭제할 수 없습니다.' using errcode = '42501';
end $$;
create trigger audit_no_change before update or delete on public.audit_logs for each row execute function app.guard_audit();
create trigger audit_no_truncate before truncate on public.audit_logs for each statement execute function app.guard_audit();

-- 자동 분류가 바뀐 순간을 이력에 남기기 위한 직전 상태
create table public.review_state (
  member_id uuid primary key,
  in_review boolean not null
);

-- 백업 -----------------------------------------------------------------------
create table public.backups (
  id         uuid primary key default gen_random_uuid(),
  kind       text not null check (kind in ('auto', 'manual', 'pre_restore', 'imported')),
  taken_at   timestamptz not null default now(), -- 데이터 기준 시점
  created_at timestamptz not null default now(),
  actor_name text not null,
  counts     jsonb not null,
  data       jsonb not null
);
create index on public.backups (created_at desc);

-- 개인정보를 지운 기록. 복구해도 되돌아오지 않게 다시 지우는 데 쓴다.
create table public.privacy_purges (
  id        bigint generated always as identity primary key,
  member_id uuid not null,
  level     text not null check (level in ('phone', 'all')),
  at        timestamptz not null default now()
);

-- 접근 차단: 모든 테이블 RLS 사용 + 직접 권한 회수 ----------------------------------
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'public' and tablename in
    ('app_settings','change_feed','regions','staff','members','member_periods','member_status_logs','review_overrides',
     'nickname_logs','events','attendances','audit_logs','review_state','backups','privacy_purges')
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;
revoke all on sequence public.member_no_seq from anon, authenticated;
