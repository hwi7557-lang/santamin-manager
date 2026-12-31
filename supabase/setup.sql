-- SANTAMIN MANAGER 서버 설치. Supabase > SQL Editor에 전체를 붙여 넣고 한 번만 실행한다.
begin;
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

-- 시·도 / 시·군·구 (2026년 7월 1일 행정구역 개편 반영: 인천 9구 2군, 전남광주통합특별시)
insert into public.regions (sido, sigungu, sort) values
  ('서울특별시','종로구',1),
  ('서울특별시','중구',2),
  ('서울특별시','용산구',3),
  ('서울특별시','성동구',4),
  ('서울특별시','광진구',5),
  ('서울특별시','동대문구',6),
  ('서울특별시','중랑구',7),
  ('서울특별시','성북구',8),
  ('서울특별시','강북구',9),
  ('서울특별시','도봉구',10),
  ('서울특별시','노원구',11),
  ('서울특별시','은평구',12),
  ('서울특별시','서대문구',13),
  ('서울특별시','마포구',14),
  ('서울특별시','양천구',15),
  ('서울특별시','강서구',16),
  ('서울특별시','구로구',17),
  ('서울특별시','금천구',18),
  ('서울특별시','영등포구',19),
  ('서울특별시','동작구',20),
  ('서울특별시','관악구',21),
  ('서울특별시','서초구',22),
  ('서울특별시','강남구',23),
  ('서울특별시','송파구',24),
  ('서울특별시','강동구',25),
  ('부산광역시','중구',26),
  ('부산광역시','서구',27),
  ('부산광역시','동구',28),
  ('부산광역시','영도구',29),
  ('부산광역시','부산진구',30),
  ('부산광역시','동래구',31),
  ('부산광역시','남구',32),
  ('부산광역시','북구',33),
  ('부산광역시','해운대구',34),
  ('부산광역시','사하구',35),
  ('부산광역시','금정구',36),
  ('부산광역시','강서구',37),
  ('부산광역시','연제구',38),
  ('부산광역시','수영구',39),
  ('부산광역시','사상구',40),
  ('부산광역시','기장군',41),
  ('대구광역시','중구',42),
  ('대구광역시','동구',43),
  ('대구광역시','서구',44),
  ('대구광역시','남구',45),
  ('대구광역시','북구',46),
  ('대구광역시','수성구',47),
  ('대구광역시','달서구',48),
  ('대구광역시','달성군',49),
  ('대구광역시','군위군',50),
  ('인천광역시','제물포구',51),
  ('인천광역시','영종구',52),
  ('인천광역시','미추홀구',53),
  ('인천광역시','연수구',54),
  ('인천광역시','남동구',55),
  ('인천광역시','부평구',56),
  ('인천광역시','계양구',57),
  ('인천광역시','서해구',58),
  ('인천광역시','검단구',59),
  ('인천광역시','강화군',60),
  ('인천광역시','옹진군',61),
  ('대전광역시','동구',62),
  ('대전광역시','중구',63),
  ('대전광역시','서구',64),
  ('대전광역시','유성구',65),
  ('대전광역시','대덕구',66),
  ('울산광역시','중구',67),
  ('울산광역시','남구',68),
  ('울산광역시','동구',69),
  ('울산광역시','북구',70),
  ('울산광역시','울주군',71),
  ('세종특별자치시','세종시',72),
  ('경기도','수원시',73),
  ('경기도','성남시',74),
  ('경기도','의정부시',75),
  ('경기도','안양시',76),
  ('경기도','부천시',77),
  ('경기도','광명시',78),
  ('경기도','평택시',79),
  ('경기도','동두천시',80),
  ('경기도','안산시',81),
  ('경기도','고양시',82),
  ('경기도','과천시',83),
  ('경기도','구리시',84),
  ('경기도','남양주시',85),
  ('경기도','오산시',86),
  ('경기도','시흥시',87),
  ('경기도','군포시',88),
  ('경기도','의왕시',89),
  ('경기도','하남시',90),
  ('경기도','용인시',91),
  ('경기도','파주시',92),
  ('경기도','이천시',93),
  ('경기도','안성시',94),
  ('경기도','김포시',95),
  ('경기도','화성시',96),
  ('경기도','광주시',97),
  ('경기도','양주시',98),
  ('경기도','포천시',99),
  ('경기도','여주시',100),
  ('경기도','연천군',101),
  ('경기도','가평군',102),
  ('경기도','양평군',103),
  ('강원특별자치도','춘천시',104),
  ('강원특별자치도','원주시',105),
  ('강원특별자치도','강릉시',106),
  ('강원특별자치도','동해시',107),
  ('강원특별자치도','태백시',108),
  ('강원특별자치도','속초시',109),
  ('강원특별자치도','삼척시',110),
  ('강원특별자치도','홍천군',111),
  ('강원특별자치도','횡성군',112),
  ('강원특별자치도','영월군',113),
  ('강원특별자치도','평창군',114),
  ('강원특별자치도','정선군',115),
  ('강원특별자치도','철원군',116),
  ('강원특별자치도','화천군',117),
  ('강원특별자치도','양구군',118),
  ('강원특별자치도','인제군',119),
  ('강원특별자치도','고성군',120),
  ('강원특별자치도','양양군',121),
  ('충청북도','청주시',122),
  ('충청북도','충주시',123),
  ('충청북도','제천시',124),
  ('충청북도','보은군',125),
  ('충청북도','옥천군',126),
  ('충청북도','영동군',127),
  ('충청북도','증평군',128),
  ('충청북도','진천군',129),
  ('충청북도','괴산군',130),
  ('충청북도','음성군',131),
  ('충청북도','단양군',132),
  ('충청남도','천안시',133),
  ('충청남도','공주시',134),
  ('충청남도','보령시',135),
  ('충청남도','아산시',136),
  ('충청남도','서산시',137),
  ('충청남도','논산시',138),
  ('충청남도','계룡시',139),
  ('충청남도','당진시',140),
  ('충청남도','금산군',141),
  ('충청남도','부여군',142),
  ('충청남도','서천군',143),
  ('충청남도','청양군',144),
  ('충청남도','홍성군',145),
  ('충청남도','예산군',146),
  ('충청남도','태안군',147),
  ('전북특별자치도','전주시',148),
  ('전북특별자치도','군산시',149),
  ('전북특별자치도','익산시',150),
  ('전북특별자치도','정읍시',151),
  ('전북특별자치도','남원시',152),
  ('전북특별자치도','김제시',153),
  ('전북특별자치도','완주군',154),
  ('전북특별자치도','진안군',155),
  ('전북특별자치도','무주군',156),
  ('전북특별자치도','장수군',157),
  ('전북특별자치도','임실군',158),
  ('전북특별자치도','순창군',159),
  ('전북특별자치도','고창군',160),
  ('전북특별자치도','부안군',161),
  ('전남광주통합특별시','동구',162),
  ('전남광주통합특별시','서구',163),
  ('전남광주통합특별시','남구',164),
  ('전남광주통합특별시','북구',165),
  ('전남광주통합특별시','광산구',166),
  ('전남광주통합특별시','목포시',167),
  ('전남광주통합특별시','여수시',168),
  ('전남광주통합특별시','순천시',169),
  ('전남광주통합특별시','나주시',170),
  ('전남광주통합특별시','광양시',171),
  ('전남광주통합특별시','담양군',172),
  ('전남광주통합특별시','곡성군',173),
  ('전남광주통합특별시','구례군',174),
  ('전남광주통합특별시','고흥군',175),
  ('전남광주통합특별시','보성군',176),
  ('전남광주통합특별시','화순군',177),
  ('전남광주통합특별시','장흥군',178),
  ('전남광주통합특별시','강진군',179),
  ('전남광주통합특별시','해남군',180),
  ('전남광주통합특별시','영암군',181),
  ('전남광주통합특별시','무안군',182),
  ('전남광주통합특별시','함평군',183),
  ('전남광주통합특별시','영광군',184),
  ('전남광주통합특별시','장성군',185),
  ('전남광주통합특별시','완도군',186),
  ('전남광주통합특별시','진도군',187),
  ('전남광주통합특별시','신안군',188),
  ('경상북도','포항시',189),
  ('경상북도','경주시',190),
  ('경상북도','김천시',191),
  ('경상북도','안동시',192),
  ('경상북도','구미시',193),
  ('경상북도','영주시',194),
  ('경상북도','영천시',195),
  ('경상북도','상주시',196),
  ('경상북도','문경시',197),
  ('경상북도','경산시',198),
  ('경상북도','의성군',199),
  ('경상북도','청송군',200),
  ('경상북도','영양군',201),
  ('경상북도','영덕군',202),
  ('경상북도','청도군',203),
  ('경상북도','고령군',204),
  ('경상북도','성주군',205),
  ('경상북도','칠곡군',206),
  ('경상북도','예천군',207),
  ('경상북도','봉화군',208),
  ('경상북도','울진군',209),
  ('경상북도','울릉군',210),
  ('경상남도','창원시',211),
  ('경상남도','진주시',212),
  ('경상남도','통영시',213),
  ('경상남도','사천시',214),
  ('경상남도','김해시',215),
  ('경상남도','밀양시',216),
  ('경상남도','거제시',217),
  ('경상남도','양산시',218),
  ('경상남도','의령군',219),
  ('경상남도','함안군',220),
  ('경상남도','창녕군',221),
  ('경상남도','고성군',222),
  ('경상남도','남해군',223),
  ('경상남도','하동군',224),
  ('경상남도','산청군',225),
  ('경상남도','함양군',226),
  ('경상남도','거창군',227),
  ('경상남도','합천군',228),
  ('제주특별자치도','제주시',229),
  ('제주특별자치도','서귀포시',230);

-- 권한 확인, 출석 계산, 변경 이력, 백업의 공통 함수 (앱에서 직접 호출할 수 없음)

create function app.today() returns date language sql stable as
$$ select (now() at time zone 'Asia/Seoul')::date $$;

create function app.qstart(d date) returns date language sql immutable as
$$ select date_trunc('quarter', d)::date $$;
create function app.qend(d date) returns date language sql immutable as
$$ select (date_trunc('quarter', d) + interval '3 months' - interval '1 day')::date $$;
-- 달력 1개월. 1월 31일 -> 2월 말일
create function app.deadline(d date) returns date language sql immutable as
$$ select (d + interval '1 month')::date $$;

create function app.fail(msg text, code text default 'P0001') returns void language plpgsql as
$$ begin raise exception '%', msg using errcode = code; end $$;

-- 권한 ---------------------------------------------------------------------
create function app.is_staff() returns boolean language sql stable security definer set search_path = '' as
$$ select exists (select 1 from public.staff where auth_user_id = auth.uid() and status = 'active') $$;

create function app.me() returns public.staff language plpgsql stable security definer set search_path = '' as $$
declare s public.staff;
begin
  select * into s from public.staff where auth_user_id = auth.uid() and status = 'active';
  if s.id is null then raise exception '접근 권한이 없습니다. 최고 관리자에게 문의하세요.' using errcode = '42501', detail = 'NOT_STAFF'; end if;
  return s;
end $$;

create function app.owner() returns public.staff language plpgsql stable security definer set search_path = '' as $$
declare s public.staff := app.me();
begin
  if s.role <> 'owner' then raise exception '최고 관리자만 할 수 있는 작업입니다.' using errcode = '42501', detail = 'NOT_OWNER'; end if;
  return s;
end $$;

-- 초대되지 않은 Google 계정은 계정 생성 단계에서 거부
create function app.guard_signup() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if coalesce(new.raw_app_meta_data ->> 'provider', '') <> 'google'
     or not exists (select 1 from public.staff where email = lower(new.email) and status in ('invited', 'active')) then
    raise exception 'NOT_INVITED' using errcode = '42501';
  end if;
  return new;
end $$;
create trigger santamin_invited_only before insert on auth.users for each row execute function app.guard_signup();

-- 설치 때 한 번 실행: select app.setup_owner('이메일', '이름');
-- 최고 관리자가 계정을 잃었을 때도 Supabase 소유자가 같은 명령으로 복구한다.
create function app.setup_owner(p_email text, p_name text) returns text language plpgsql set search_path = '' as $$
declare prev public.staff;
begin
  select * into prev from public.staff where role = 'owner';
  if prev.email = lower(btrim(p_email)) then return '이미 최고 관리자입니다: ' || prev.email; end if;
  update public.staff set role = 'staff' where role = 'owner';
  insert into public.staff (email, name, role) values (lower(btrim(p_email)), p_name, 'owner')
    on conflict (email) do update set role = 'owner', name = excluded.name, removed_at = null,
      status = case when public.staff.status = 'removed' then 'invited' else public.staff.status end;
  insert into public.audit_logs (actor_name, action, before, after)
    values ('시스템 소유자', '최고 관리자 지정', case when prev.id is not null then jsonb_build_object('email', prev.email) end, jsonb_build_object('email', lower(btrim(p_email)), 'name', p_name));
  return '최고 관리자로 지정했습니다: ' || lower(btrim(p_email));
end $$;

-- 변경 이력 ------------------------------------------------------------------
create function app.log(s public.staff, p_action text, p_member uuid, p_event uuid, p_before jsonb, p_after jsonb, p_reason text default null)
returns void language sql set search_path = '' as $$
  insert into public.audit_logs (actor_id, actor_name, action, member_id, event_id, before, after, reason)
  values ((s).id, coalesce((s).name, '시스템'), p_action, p_member, p_event, p_before, p_after, nullif(btrim(p_reason), ''))
$$;

create function app.member_json(m public.members) returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('nickname', m.nickname, 'birth_year', m.birth_year, 'gender', m.gender, 'sido', m.sido,
    'sigungu', m.sigungu, 'phone', m.phone, 'joined_on', m.joined_on, 'status', m.status)
$$;
create function app.event_json(e public.events) returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('title', e.title, 'type', e.type, 'start_on', e.start_on, 'end_on', e.end_on, 'start_time', e.start_time,
    'end_time', e.end_time, 'place', e.place, 'description', e.description, 'status', e.status)
$$;
-- 바뀐 항목만 남긴다
create function app.diff(a jsonb, b jsonb) returns jsonb language sql immutable set search_path = '' as $$
  select coalesce(jsonb_object_agg(key, value), '{}') from jsonb_each(a) where value is distinct from b -> key
$$;

-- 출석 계산 ------------------------------------------------------------------
-- 유효한 참석: 취소되지 않은 정모·산행이면서 그 회원의 활동 기간 안에 시작한 일정.
-- 아직 열리지 않은 일정도 등록 즉시 인정한다.
create view app.valid_attendance as
  select a.member_id, p.id as period_id, e.id as event_id, e.start_on, app.qstart(e.start_on) as q,
         (a.created_at at time zone 'Asia/Seoul')::date as registered_on
  from public.attendances a
  join public.events e on e.id = a.event_id and e.status = 'active' and e.type in ('정모', '산행')
  join public.member_periods p on p.member_id = a.member_id
    and e.start_on >= p.start_on and (p.end_on is null or e.start_on <= p.end_on)
  where a.status = 'active';

-- d일 기준 모든 회원의 상태. 과거 분기는 그 분기 마지막 날을 넣어 계산한다.
create function app.states(d date) returns table (
  member_id uuid, period_kind text, period_start date, deadline date, onboarding boolean, first_on date, late boolean,
  q_count int, met boolean, code text, color text, label text, note text, days_left int)
language sql stable set search_path = '' as $$
with cfg as (select intro_on, warn_days, app.qstart(d) as q, app.qend(d) as qe, (app.qstart(d) - interval '3 months')::date as pq from public.app_settings),
cur as ( -- 그날의 활동 기간. 도입일 전이라 시작한 기간이 없으면 첫 기간
  select distinct on (p.member_id) p.*, p.start_on <= d as started
  from public.member_periods p
  order by p.member_id, (p.start_on <= d) desc, case when p.start_on <= d then p.start_on end desc nulls last,
           (p.end_on is null) desc, p.start_on
),
va as ( -- 과거 시점 계산에서는 그날까지 등록된 미래 일정만 인정
  select distinct v.period_id, v.event_id, v.start_on, v.q from app.valid_attendance v where v.start_on <= d or v.registered_on <= d
),
agg as (
  select c.member_id, min(va.start_on) as first_on,
         count(*) filter (where va.q = cfg.q)::int as cnt_q, count(*) filter (where va.q = cfg.pq)::int as cnt_pq
  from cur c cross join cfg left join va on va.period_id = c.id group by c.member_id
),
clr as (
  select c.member_id, min(app.qstart(r.on_date)) as first_q,
         coalesce(bool_or(app.qstart(r.on_date) = cfg.q), false) as this_q, coalesce(bool_or(app.qstart(r.on_date) = cfg.pq), false) as prev_q
  from cur c cross join cfg join public.review_overrides r on r.member_id = c.member_id and r.kind = 'clear' and r.on_date >= c.start_on and r.on_date <= d
    and (r.ended_on is null or r.ended_on <= c.end_on) -- 이전 활동 기간의 해제는 새 기간에 이어지지 않는다
  group by c.member_id
),
flg as (
  select distinct r.member_id from public.review_overrides r where r.kind = 'flag' and r.on_date <= d and (r.ended_on is null or r.ended_on > d)
),
b as (
  select c.member_id, c.kind, c.start_on, c.started, c.end_on, c.end_reason, cfg.*,
         case when c.kind <> 'legacy' then app.deadline(c.start_on) end as dl,
         agg.first_on, agg.cnt_q, agg.cnt_pq, coalesce(clr.this_q, false) as clr_q, coalesce(clr.prev_q, false) as clr_pq,
         flg.member_id is not null as flagged,
         least(app.qstart(agg.first_on), clr.first_q) as onboard_q
  from cur c cross join cfg join agg on agg.member_id = c.member_id
  left join clr on clr.member_id = c.member_id left join flg on flg.member_id = c.member_id
),
j as (
  select b.*, b.kind <> 'legacy' and (b.onboard_q is null or b.q <= b.onboard_q) as onb,
         -- 직전 분기에 기존 기준이 적용됐는데 충족하지 못했는가
         b.cnt_pq = 0 and not b.clr_pq and case when b.kind = 'legacy' then b.pq >= app.qstart(b.start_on)
                                                else b.onboard_q is not null and b.pq > b.onboard_q end as prev_failed
  from b
),
k as (
  select j.*, case
    when end_on is not null and d >= end_on then end_reason
    when not started then 'before'
    when flagged then 'flagged'
    when clr_q then 'waived'
    when onb and first_on is not null then 'onb_ok'
    when onb and d > dl then 'onb_over'
    when onb and dl - d <= warn_days then 'onb_soon'
    when onb then 'onb_wait'
    when cnt_q > 0 then 'ok'
    when prev_failed then 'q_failed'
    when qe - d <= warn_days then 'q_soon'
    else 'q_none' end as c
  from j
)
select member_id, kind, start_on, dl, onb, first_on, coalesce(kind <> 'legacy' and first_on > dl, false), cnt_q,
  c in ('waived', 'onb_ok', 'ok') or (c = 'flagged' and (cnt_q > 0 or clr_q)), c,
  case when c in ('waived', 'onb_ok', 'ok') then 'green' when c in ('onb_soon', 'q_soon', 'q_none') then 'yellow'
       when c in ('flagged', 'onb_over', 'q_failed') then 'red' else 'gray' end,
  case c when 'dormant' then '휴면' when 'withdrawn' then '탈퇴' when 'before' then '도입 전' when 'onb_wait' then '첫 참석 대기'
    when 'q_none' then '미참석' when 'onb_soon' then '참석 기한 임박' when 'q_soon' then '참석 기한 임박'
    when 'flagged' then '정리 검토 대상' when 'onb_over' then '정리 검토 대상' when 'q_failed' then '정리 검토 대상' else '충족' end,
  case c when 'flagged' then '운영진 지정' when 'onb_over' then '첫 참석 기한 초과' when 'q_failed' then '직전 분기 미참석'
    when 'waived' then '운영진 인정' when 'onb_ok' then case when first_on > dl then '기한 후 참석' else '첫 참석 완료' end
    when 'before' then to_char(start_on, 'YYYY-MM-DD') || '부터 적용' else null end,
  case when c in ('onb_wait', 'onb_soon', 'onb_over') then dl - d when c in ('q_soon', 'q_none') then qe - d end
from k $$;

-- 자동 분류가 바뀐 회원을 이력에 남기고, 다른 PC에 알린다. 모든 저장 함수의 마지막에 실행
create function app.commit_change() returns void language plpgsql set search_path = '' as $$
declare r record;
begin
  for r in
    select s.member_id, s.color = 'red' as now_red, coalesce(p.in_review, false) as was_red, s.code, s.note
    from app.states(app.today()) s left join public.review_state p on p.member_id = s.member_id
    where p.member_id is null or p.in_review <> (s.color = 'red')
  loop
    if r.now_red and r.code <> 'flagged' then
      insert into public.audit_logs (actor_name, action, member_id, before, after, reason)
        values ('시스템', '정리 검토 자동 분류', r.member_id, '{"review": false}', '{"review": true}', r.note);
    elsif r.was_red and not r.now_red and r.code in ('ok', 'onb_ok') then
      insert into public.audit_logs (actor_name, action, member_id, before, after, reason)
        values ('시스템', '활동 중 자동 복귀', r.member_id, '{"review": true}', '{"review": false}', '참석 등록');
    end if;
    insert into public.review_state values (r.member_id, r.now_red) on conflict (member_id) do update set in_review = excluded.in_review;
  end loop;
  update public.change_feed set rev = rev + 1, at = now() where id = 1;
end $$;

-- 개인정보 삭제 ----------------------------------------------------------------
create function app.scrub(j jsonb, keys text[]) returns jsonb language sql immutable set search_path = '' as $$
  select case when j is null then null else (select coalesce(jsonb_object_agg(key, case when key = any (keys) and value <> 'null' then '"(삭제됨)"'::jsonb else value end), '{}') from jsonb_each(j)) end
$$;

create function app.purge(p_member uuid, p_level text) returns void language plpgsql set search_path = '' as $$
declare keys text[] := case when p_level = 'phone' then array['phone'] else array['phone', 'nickname', 'birth_year', 'gender', 'sido', 'sigungu', 'memo'] end;
begin
  if p_level = 'phone' then
    update public.members set phone = null where id = p_member;
  else
    update public.members set phone = null, birth_year = null, gender = null, sido = null, sigungu = null, anonymized_at = now(),
      nickname = '탈퇴회원 M-' || lpad(no::text, 4, '0') where id = p_member;
    update public.nickname_logs set old_name = '(삭제됨)', new_name = '(삭제됨)' where member_id = p_member;
    update public.member_status_logs set memo = null where member_id = p_member;
    update public.review_overrides set memo = null where member_id = p_member;
  end if;
  perform set_config('app.privacy_purge', 'on', true);
  update public.audit_logs set before = app.scrub(before, keys), after = app.scrub(after, keys) where member_id = p_member;
  perform set_config('app.privacy_purge', '', true);
end $$;

-- 백업 ----------------------------------------------------------------------
create function app.snapshot() returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('format', 1,
    'members',            (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.members t),
    'member_periods',     (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.member_periods t),
    'member_status_logs', (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.member_status_logs t),
    'review_overrides',   (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.review_overrides t),
    'nickname_logs',      (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.nickname_logs t),
    'events',             (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.events t),
    'attendances',        (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.attendances t),
    'staff',              (select coalesce(jsonb_agg(to_jsonb(t) - 'auth_user_id'), '[]') from public.staff t),
    'staff_logs',         (select coalesce(jsonb_agg(to_jsonb(t)), '[]') from public.audit_logs t where t.action like '운영진%' or t.action like '최고 관리자%'))
$$;

create function app.backup(p_kind text, p_actor text) returns uuid language plpgsql set search_path = '' as $$
declare v uuid; j jsonb := app.snapshot();
begin
  insert into public.backups (kind, actor_name, data, counts) values (p_kind, p_actor, j, jsonb_build_object(
    'members', jsonb_array_length(j -> 'members'), 'events', jsonb_array_length(j -> 'events'),
    'attendances', jsonb_array_length(j -> 'attendances'))) returning id into v;
  return v;
end $$;

-- 매일 할 일: 자동 백업, 30일 지난 백업 삭제, 탈퇴 1년 지난 회원 익명화, 자동 분류 이력
-- pg_cron이 새벽에 실행한다. 서버가 쉬었다면 그날 처음 로그인할 때 대신 실행된다.
create function app.daily_job() returns void language plpgsql security definer set search_path = '' set jit = off as $$
declare r record; t date := app.today();
begin
  update public.app_settings set last_job_on = t where id = 1 and last_job_on is distinct from t;
  if not found then return; end if;
  for r in select id from public.members where status = 'withdrawn' and anonymized_at is null and withdrawn_on + interval '1 year' <= t loop
    perform app.purge(r.id, 'all');
    insert into public.privacy_purges (member_id, level) values (r.id, 'all');
    insert into public.audit_logs (actor_name, action, member_id, reason) values ('시스템', '탈퇴 회원 익명화', r.id, '탈퇴 후 1년 경과');
  end loop;
  perform app.backup('auto', '시스템');
  delete from public.backups where created_at < now() - interval '30 days';
  perform app.commit_change();
end $$;

-- 앱이 호출하는 함수. 모든 함수는 첫 줄에서 운영진(app.me) 또는 최고 관리자(app.owner)인지 확인한다.

-- 접속 ----------------------------------------------------------------------
create function public.session_start() returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.staff; u record; cfg public.app_settings;
begin
  select id, lower(email) as email, raw_app_meta_data ->> 'provider' as provider into u from auth.users where id = auth.uid();
  if u.id is null then raise exception '로그인이 필요합니다.' using errcode = '42501', detail = 'NOT_STAFF'; end if;
  select * into s from public.staff where status <> 'removed' and (auth_user_id = u.id or (email = u.email and status = 'invited')) order by auth_user_id nulls last limit 1;
  if s.id is null then raise exception '초대된 운영진 계정이 아닙니다. 최고 관리자에게 초대를 요청하세요.' using errcode = '42501', detail = 'NOT_STAFF'; end if;
  if s.status = 'invited' then
    update public.staff set auth_user_id = u.id, status = 'active', joined_at = now() where id = s.id returning * into s;
    perform app.log(s, '운영진 첫 로그인', null, null, null, jsonb_build_object('email', s.email, 'name', s.name));
  end if;
  perform app.daily_job();
  select * into cfg from public.app_settings;
  return jsonb_build_object('me', jsonb_build_object('id', s.id, 'name', s.name, 'email', s.email, 'role', s.role),
    'today', app.today(), 'intro_on', cfg.intro_on, 'warn_days', cfg.warn_days);
end $$;

-- 회원 조회 --------------------------------------------------------------------
create function public.members_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := app.today();
begin
  perform app.me();
  return (
    with at as (
      select member_id, jsonb_object_agg(q, n) as by_q, max(last_on) as last_on from (
        select member_id, to_char(q, 'YYYY"Q"Q') as q, count(distinct event_id) as n, max(start_on) filter (where start_on <= t) as last_on
        from app.valid_attendance group by member_id, q) x group by member_id)
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'no', m.no, 'nickname', m.nickname, 'birth_year', m.birth_year, 'gender', m.gender, 'sido', m.sido, 'sigungu', m.sigungu,
      'phone', m.phone, 'joined_on', m.joined_on, 'registered_at', m.registered_at, 'status', m.status, 'withdrawn_on', m.withdrawn_on,
      'anonymized', m.anonymized_at is not null, 'version', m.version,
      'counts', coalesce(at.by_q, '{}'), 'q_count', coalesce((at.by_q ->> to_char(t, 'YYYY"Q"Q'))::int, 0), 'last_on', at.last_on,
      'kind', s.period_kind, 'start_on', s.period_start, 'deadline', s.deadline, 'onboarding', s.onboarding, 'met', s.met,
      'code', s.code, 'color', s.color, 'label', s.label, 'note', s.note, 'days_left', s.days_left)
      order by m.joined_on desc, m.no desc), '[]')
    from public.members m join app.states(t) s on s.member_id = m.id left join at on at.member_id = m.id);
end $$;

create function public.member_detail(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me();
  return jsonb_build_object(
    'attendances', (select coalesce(jsonb_agg(jsonb_build_object('event_id', e.id, 'title', e.title, 'type', e.type, 'start_on', e.start_on,
        'end_on', e.end_on, 'event_status', e.status, 'status', a.status, 'created_at', a.created_at, 'created_by', a.created_by,
        'cancelled_at', a.cancelled_at, 'cancelled_by', a.cancelled_by, 'cancel_reason', a.cancel_reason,
        'valid', exists (select 1 from app.valid_attendance v where v.event_id = e.id and v.member_id = p_id)) order by e.start_on desc), '[]')
      from public.attendances a join public.events e on e.id = a.event_id where a.member_id = p_id),
    'nicknames', (select coalesce(jsonb_agg(jsonb_build_object('old', old_name, 'new', new_name, 'at', at, 'by', actor_name) order by id desc), '[]')
      from public.nickname_logs where member_id = p_id),
    'statuses', (select coalesce(jsonb_agg(jsonb_build_object('from', from_status, 'to', to_status, 'on', on_date, 'reason', reason, 'memo', memo, 'at', at, 'by', actor_name) order by id desc), '[]')
      from public.member_status_logs where member_id = p_id),
    'reviews', (select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'on', on_date, 'ended_on', ended_on, 'reason', reason, 'memo', memo, 'at', at, 'by', actor_name) order by id desc), '[]')
      from public.review_overrides where member_id = p_id),
    'periods', (select coalesce(jsonb_agg(jsonb_build_object('kind', kind, 'start_on', start_on, 'end_on', end_on, 'end_reason', end_reason) order by start_on desc), '[]')
      from public.member_periods where member_id = p_id));
end $$;

-- 회원 저장 --------------------------------------------------------------------
create function app.clean_phone(p text) returns text language sql immutable set search_path = '' as
$$ select nullif(regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g'), '') $$;

create function app.member_errors(p jsonb) returns text[] language plpgsql stable set search_path = '' as $$
declare e text[] := '{}'; d date; y int;
begin
  if coalesce(length(btrim(p ->> 'nickname')), 0) not between 1 and 40 then e := e || '닉네임을 40자 이내로 입력하세요.'::text; end if;
  begin
    y := (p ->> 'birth_year')::int;
    if y is null or y not between 1900 and extract(year from app.today())::int then e := e || '출생년도를 4자리로 입력하세요.'::text; end if;
  exception when others then e := e || '출생년도를 4자리로 입력하세요.'::text; end;
  if coalesce(p ->> 'gender', '') not in ('남', '여') then e := e || '성별은 남 또는 여로 입력하세요.'::text; end if;
  if not exists (select 1 from public.regions where sido = p ->> 'sido' and sigungu = p ->> 'sigungu') then e := e || '지역(시·도, 시·군·구)을 목록에서 선택하세요.'::text; end if;
  begin
    d := (p ->> 'joined_on')::date;
    if d is null then e := e || '실제 가입일을 입력하세요.'::text;
    elsif d > app.today() then e := e || '가입일은 오늘보다 늦을 수 없습니다.'::text;
    elsif d < date '2000-01-01' then e := e || '가입일을 확인하세요.'::text; end if;
  exception when others then e := e || '가입일은 2026-01-31 형식으로 입력하세요.'::text; end;
  if app.clean_phone(p ->> 'phone') !~ '^0[0-9]{8,11}$' then e := e || '전화번호 형식을 확인하세요.'::text; end if;
  return e;
end $$;

create function app.norm(t text) returns text language sql immutable set search_path = '' as $$ select lower(regexp_replace(coalesce(t, ''), '\s', '', 'g')) $$;

create function app.duplicates(p jsonb, p_except uuid default null) returns jsonb language sql stable set search_path = '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'no', no, 'nickname', nickname, 'birth_year', birth_year, 'gender', gender,
    'joined_on', joined_on, 'phone', phone, 'status', status, 'why', why) order by no), '[]')
  from (select m.*, array_remove(array[
      case when app.norm(m.nickname) = app.norm(p ->> 'nickname') then '닉네임' end,
      case when m.phone = app.clean_phone(p ->> 'phone') then '전화번호' end,
      case when m.birth_year::text = p ->> 'birth_year' and m.gender = p ->> 'gender' and m.joined_on::text = p ->> 'joined_on' then '출생년도·성별·가입일' end], null) as why
    from public.members m where m.anonymized_at is null and m.id is distinct from p_except) x where cardinality(why) > 0
$$;

create function public.member_duplicates(p jsonb, p_except uuid default null) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin perform app.me(); return app.duplicates(p, p_except); end $$;

create function app.insert_member(s public.staff, p jsonb) returns uuid language plpgsql set search_path = '' as $$
declare m public.members; errs text[] := app.member_errors(p); intro date; k text;
begin
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  select intro_on into intro from public.app_settings;
  insert into public.members (id, nickname, birth_year, gender, sido, sigungu, phone, joined_on)
    values ((p ->> 'id')::uuid, btrim(p ->> 'nickname'), (p ->> 'birth_year')::int, p ->> 'gender', p ->> 'sido', p ->> 'sigungu', app.clean_phone(p ->> 'phone'), (p ->> 'joined_on')::date)
    returning * into m;
  k := case when m.joined_on < intro then 'legacy' else 'new' end;
  insert into public.member_periods (member_id, kind, start_on) values (m.id, k, greatest(m.joined_on, intro));
  insert into public.member_status_logs (member_id, to_status, on_date, actor_id, actor_name) values (m.id, 'active', m.joined_on, s.id, s.name);
  return m.id;
end $$;

create function public.member_create(p jsonb, p_force boolean default false) returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); d jsonb; m public.members;
begin
  if (p ->> 'id') is null then perform app.fail('잘못된 요청입니다.'); end if;
  if exists (select 1 from public.members where id = (p ->> 'id')::uuid) then return jsonb_build_object('id', p ->> 'id'); end if; -- 같은 요청 재전송
  perform pg_advisory_xact_lock(7301);
  if not p_force then
    d := app.duplicates(p);
    if jsonb_array_length(d) > 0 then return jsonb_build_object('duplicates', d); end if;
  end if;
  perform app.insert_member(s, p);
  select * into m from public.members where id = (p ->> 'id')::uuid;
  perform app.log(s, '회원 등록', m.id, null, null, app.member_json(m));
  perform app.commit_change();
  return jsonb_build_object('id', m.id);
end $$;

create function public.member_update(p_id uuid, p jsonb, p_version int, p_reason text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); o public.members; n public.members; errs text[]; intro date; fp public.member_periods; bj jsonb; aj jsonb;
begin
  select * into o from public.members where id = p_id for update;
  if o.id is null then perform app.fail('회원을 찾을 수 없습니다.'); end if;
  if o.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 저장하세요.' using detail = 'CONFLICT'; end if;
  if o.status = 'withdrawn' then perform app.fail('탈퇴 회원의 정보는 수정할 수 없습니다. 재가입 처리 후 수정하세요.'); end if;
  errs := app.member_errors(p);
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  update public.members set nickname = btrim(p ->> 'nickname'), birth_year = (p ->> 'birth_year')::int, gender = p ->> 'gender', sido = p ->> 'sido',
    sigungu = p ->> 'sigungu', phone = app.clean_phone(p ->> 'phone'), joined_on = (p ->> 'joined_on')::date, version = version + 1
    where id = p_id returning * into n;
  if n.joined_on <> o.joined_on then -- 첫 활동 기간도 함께 옮긴다
    select intro_on into intro from public.app_settings;
    select * into fp from public.member_periods where member_id = p_id order by start_on, end_on nulls last limit 1;
    if fp.end_on < greatest(n.joined_on, intro) then perform app.fail('가입일이 이후의 휴면·탈퇴일보다 늦습니다.'); end if;
    update public.member_periods set kind = case when n.joined_on < intro then 'legacy' else 'new' end, start_on = greatest(n.joined_on, intro) where id = fp.id;
  end if;
  bj := app.member_json(o); aj := app.member_json(n);
  if bj = aj then return; end if;
  if n.nickname <> o.nickname then
    insert into public.nickname_logs (member_id, old_name, new_name, actor_id, actor_name) values (p_id, o.nickname, n.nickname, s.id, s.name);
  end if;
  perform app.log(s, case when app.diff(aj, bj) - 'nickname' = '{}' then '닉네임 변경' else '회원 정보 수정' end, p_id, null, app.diff(bj, aj), app.diff(aj, bj), p_reason);
  perform app.commit_change();
end $$;

-- 엑셀 일괄 등록 ------------------------------------------------------------------
create function public.members_import_check(p_rows jsonb) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('errors', to_jsonb(app.member_errors(r)), 'duplicates', app.duplicates(r)) order by i), '[]')
          from jsonb_array_elements(p_rows) with ordinality as x (r, i));
end $$;

create function public.members_import(p_rows jsonb, p_file text) returns int language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); r jsonb; m public.members; n int := 0;
begin
  if jsonb_array_length(p_rows) not between 1 and 1000 then perform app.fail('한 번에 1명에서 1,000명까지 등록할 수 있습니다.'); end if;
  perform pg_advisory_xact_lock(7301);
  for r in select value from jsonb_array_elements(p_rows) loop
    continue when exists (select 1 from public.members where id = (r ->> 'id')::uuid); -- 같은 파일 재전송
    begin
      perform app.insert_member(s, r);
    exception when others then raise exception '% 행: % 한 명도 등록하지 않았습니다.', r ->> 'row', sqlerrm; end;
    select * into m from public.members where id = (r ->> 'id')::uuid;
    perform app.log(s, '회원 등록', m.id, null, null, app.member_json(m), '엑셀 일괄 등록');
    n := n + 1;
  end loop;
  if n > 0 then
    perform app.log(s, '엑셀 일괄 등록', null, null, null, jsonb_build_object('count', n, 'file', left(p_file, 200)));
    perform app.commit_change();
  end if;
  return n;
end $$;

-- 회원 상태 변경 ------------------------------------------------------------------
create function app.end_period(s public.staff, m public.members, p_to text, p_reason text, p_memo text) returns void language plpgsql set search_path = '' as $$
declare t date := app.today(); ids uuid[];
begin
  update public.member_periods set end_on = greatest(t, start_on), end_reason = p_to where member_id = m.id and end_on is null;
  if p_to = 'withdrawn' then update public.member_periods set end_reason = 'withdrawn' where id = (select id from public.member_periods where member_id = m.id order by start_on desc, end_on desc nulls first limit 1); end if;
  update public.review_overrides set ended_on = t where member_id = m.id and ended_on is null;
  with c as (
    update public.attendances a set status = 'cancelled', cancelled_at = now(), cancelled_by = s.name, cancel_reason = case p_to when 'dormant' then '휴면 처리' else '탈퇴 처리' end
    from public.events e where e.id = a.event_id and a.member_id = m.id and a.status = 'active' and e.status = 'active' and e.start_on > t returning a.event_id)
  select array_agg(event_id) into ids from c;
  if ids is not null then
    insert into public.audit_logs (actor_id, actor_name, action, event_id, before, after, reason)
      select s.id, s.name, '참석 취소', x, null, jsonb_build_object('removed', jsonb_build_array(m.id)), case p_to when 'dormant' then '휴면 처리' else '탈퇴 처리' end from unnest(ids) x;
  end if;
  insert into public.member_status_logs (member_id, from_status, to_status, on_date, reason, memo, actor_id, actor_name)
    values (m.id, m.status, p_to, t, p_reason, nullif(btrim(p_memo), ''), s.id, s.name);
end $$;

create function app.lock_member(p_id uuid, p_version int) returns public.members language plpgsql set search_path = '' as $$
declare m public.members;
begin
  select * into m from public.members where id = p_id for update;
  if m.id is null then perform app.fail('회원을 찾을 수 없습니다.'); end if;
  if m.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 시도하세요.' using detail = 'CONFLICT'; end if;
  return m;
end $$;

create function public.member_set_dormant(p_id uuid, p_version int, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); m public.members := app.lock_member(p_id, p_version);
begin
  if m.status <> 'active' then perform app.fail('활동 중이거나 정리 검토 대상인 회원만 휴면 처리할 수 있습니다.'); end if;
  if coalesce(btrim(p_reason), '') = '' then perform app.fail('변경 사유를 선택하세요.'); end if;
  perform app.end_period(s, m, 'dormant', p_reason, p_memo);
  update public.members set status = 'dormant', version = version + 1 where id = p_id;
  perform app.log(s, '휴면 처리', p_id, null, '{"status":"active"}', jsonb_build_object('status', 'dormant', 'memo', p_memo), p_reason);
  perform app.commit_change();
end $$;

create function public.member_withdraw(p_id uuid, p_version int, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); m public.members := app.lock_member(p_id, p_version);
begin
  if m.status = 'withdrawn' then perform app.fail('이미 탈퇴한 회원입니다.'); end if;
  if coalesce(btrim(p_reason), '') = '' then perform app.fail('변경 사유를 선택하세요.'); end if;
  perform app.end_period(s, m, 'withdrawn', p_reason, p_memo);
  update public.members set status = 'withdrawn', withdrawn_on = app.today(), phone = null, version = version + 1 where id = p_id;
  perform app.purge(p_id, 'phone');
  insert into public.privacy_purges (member_id, level) values (p_id, 'phone');
  perform app.log(s, '탈퇴 처리', p_id, null, jsonb_build_object('status', m.status), jsonb_build_object('status', 'withdrawn', 'memo', p_memo), p_reason);
  perform app.log(s, '개인정보 삭제', p_id, null, null, '{"items":"전화번호"}', '탈퇴 처리');
  perform app.commit_change();
end $$;

create function app.reopen(s public.staff, m public.members, p_kind text, p_on date, p_reason text, p_memo text) returns void language plpgsql set search_path = '' as $$
declare last_end date;
begin
  select max(end_on) into last_end from public.member_periods where member_id = m.id;
  if p_on is null or p_on > app.today() then perform app.fail('날짜는 오늘 또는 그 이전이어야 합니다.'); end if;
  if p_on < last_end then perform app.fail('날짜가 휴면·탈퇴 처리일(' || last_end || ')보다 빠릅니다.'); end if;
  if coalesce(btrim(p_reason), '') = '' then perform app.fail('변경 사유를 선택하세요.'); end if;
  insert into public.member_periods (member_id, kind, start_on) values (m.id, p_kind, greatest(p_on, (select intro_on from public.app_settings)));
  insert into public.member_status_logs (member_id, from_status, to_status, on_date, reason, memo, actor_id, actor_name)
    values (m.id, m.status, 'active', p_on, p_reason, nullif(btrim(p_memo), ''), s.id, s.name);
end $$;

create function public.member_return(p_id uuid, p_version int, p_on date, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); m public.members := app.lock_member(p_id, p_version);
begin
  if m.status <> 'dormant' then perform app.fail('휴면 회원만 복귀 처리할 수 있습니다.'); end if;
  perform app.reopen(s, m, 'return', p_on, p_reason, p_memo);
  update public.members set status = 'active', version = version + 1 where id = p_id;
  perform app.log(s, '휴면 회원 복귀', p_id, null, '{"status":"dormant"}', jsonb_build_object('status', 'active', 'on', p_on, 'memo', p_memo), p_reason);
  perform app.commit_change();
end $$;

-- 재가입: 회원 ID와 출석 이력을 유지한다. 익명화된 회원은 정보를 새로 입력받는다.
create function public.member_rejoin(p_id uuid, p_version int, p_on date, p jsonb, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); m public.members := app.lock_member(p_id, p_version); n public.members; errs text[];
begin
  if m.status <> 'withdrawn' then perform app.fail('탈퇴 회원만 재가입 처리할 수 있습니다.'); end if;
  p := p || jsonb_build_object('joined_on', m.joined_on);
  errs := app.member_errors(p);
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  perform app.reopen(s, m, 'rejoin', p_on, p_reason, p_memo);
  update public.members set status = 'active', withdrawn_on = null, anonymized_at = null, nickname = btrim(p ->> 'nickname'), birth_year = (p ->> 'birth_year')::int,
    gender = p ->> 'gender', sido = p ->> 'sido', sigungu = p ->> 'sigungu', phone = app.clean_phone(p ->> 'phone'), version = version + 1 where id = p_id returning * into n;
  if n.nickname <> m.nickname then
    insert into public.nickname_logs (member_id, old_name, new_name, actor_id, actor_name) values (p_id, m.nickname, n.nickname, s.id, s.name);
  end if;
  perform app.log(s, '탈퇴 회원 재가입', p_id, null, app.diff(app.member_json(m), app.member_json(n)), app.diff(app.member_json(n), app.member_json(m)) || jsonb_build_object('on', p_on, 'memo', p_memo), p_reason);
  perform app.commit_change();
end $$;

create function public.member_review_set(p_id uuid, p_flag boolean, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); m public.members; t date := app.today(); red boolean;
begin
  select * into m from public.members where id = p_id for update;
  if m.id is null or m.status <> 'active' then perform app.fail('휴면·탈퇴 회원에게는 적용할 수 없습니다.'); end if;
  if coalesce(btrim(p_reason), '') = '' then perform app.fail('변경 사유를 선택하세요.'); end if;
  select color = 'red' into red from app.states(t) where member_id = p_id;
  if p_flag then
    if exists (select 1 from public.review_overrides where member_id = p_id and kind = 'flag' and ended_on is null) then perform app.fail('이미 정리 검토 대상으로 지정되어 있습니다.'); end if;
    insert into public.review_overrides (member_id, kind, on_date, reason, memo, actor_id, actor_name) values (p_id, 'flag', t, p_reason, nullif(btrim(p_memo), ''), s.id, s.name);
    perform app.log(s, '정리 검토 지정', p_id, null, jsonb_build_object('review', red), jsonb_build_object('review', true, 'memo', p_memo), p_reason);
  else
    if not red then perform app.fail('정리 검토 대상이 아닌 회원입니다.'); end if;
    update public.review_overrides set ended_on = t where member_id = p_id and kind = 'flag' and ended_on is null;
    insert into public.review_overrides (member_id, kind, on_date, reason, memo, actor_id, actor_name) values (p_id, 'clear', t, p_reason, nullif(btrim(p_memo), ''), s.id, s.name);
    perform app.log(s, '정리 검토 해제', p_id, null, '{"review":true}', jsonb_build_object('review', false, 'memo', p_memo), p_reason);
  end if;
  perform app.commit_change();
end $$;

-- 일정 ----------------------------------------------------------------------
create function public.events_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(app.event_json(e) || jsonb_build_object('id', e.id, 'version', e.version, 'cancel_reason', e.cancel_reason,
      'count', (select count(*) from public.attendances a where a.event_id = e.id and a.status = 'active')) order by e.start_on, e.start_time nulls first, e.title), '[]') from public.events e);
end $$;

create function public.event_attendees(p_id uuid) returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me(); -- 전화번호는 내려보내지 않는다
  return (select coalesce(jsonb_agg(jsonb_build_object('member_id', m.id, 'nickname', m.nickname, 'status', a.status, 'at', coalesce(a.cancelled_at, a.created_at),
      'by', coalesce(a.cancelled_by, a.created_by), 'reason', a.cancel_reason) order by m.nickname), '[]')
    from public.attendances a join public.members m on m.id = a.member_id where a.event_id = p_id);
end $$;

create function public.event_save(p jsonb, p_version int default null, p_reason text default null) returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); o public.events; n public.events; intro date; bj jsonb; aj jsonb; v_id uuid := (p ->> 'id')::uuid;
begin
  if v_id is null then perform app.fail('잘못된 요청입니다.'); end if;
  p := (select jsonb_object_agg(key, value) from jsonb_each(p) where value <> '""'); -- 비운 입력칸은 없는 값으로 본다
  if coalesce(btrim(p ->> 'title'), '') = '' or coalesce(btrim(p ->> 'place'), '') = '' or (p ->> 'start_on') is null or coalesce(p ->> 'type', '') not in ('정모', '산행', '기타')
    then perform app.fail('일정명, 유형, 날짜, 장소를 모두 입력하세요.'); end if;
  select intro_on into intro from public.app_settings;
  if (p ->> 'start_on')::date < intro then perform app.fail('도입일(' || intro || ') 이전 일정은 등록할 수 없습니다.'); end if;
  if (p ->> 'end_on')::date < (p ->> 'start_on')::date then perform app.fail('종료 날짜가 시작 날짜보다 빠릅니다.'); end if;
  if coalesce((p ->> 'end_on')::date, (p ->> 'start_on')::date) = (p ->> 'start_on')::date and nullif(p ->> 'end_time', '')::time < nullif(p ->> 'start_time', '')::time
    then perform app.fail('종료 시간이 시작 시간보다 빠릅니다.'); end if;
  select * into o from public.events where id = v_id for update;
  if o.id is null then
    insert into public.events (id, title, type, start_on, end_on, start_time, end_time, place, description)
      values (v_id, btrim(p ->> 'title'), p ->> 'type', (p ->> 'start_on')::date, nullif(p ->> 'end_on', '')::date, nullif(p ->> 'start_time', '')::time,
        nullif(p ->> 'end_time', '')::time, btrim(p ->> 'place'), nullif(btrim(p ->> 'description'), '')) returning * into n;
    perform app.log(s, '일정 등록', null, v_id, null, app.event_json(n));
  else
    if p_version is null then return v_id; end if; -- 등록 요청 재전송
    if o.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 저장하세요.' using detail = 'CONFLICT'; end if;
    if o.status = 'cancelled' then perform app.fail('취소된 일정은 수정할 수 없습니다.'); end if;
    update public.events set title = btrim(p ->> 'title'), type = p ->> 'type', start_on = (p ->> 'start_on')::date, end_on = nullif(p ->> 'end_on', '')::date,
      start_time = nullif(p ->> 'start_time', '')::time, end_time = nullif(p ->> 'end_time', '')::time, place = btrim(p ->> 'place'),
      description = nullif(btrim(p ->> 'description'), ''), version = version + 1 where id = v_id returning * into n;
    bj := app.event_json(o); aj := app.event_json(n);
    if bj = aj then return v_id; end if;
    perform app.log(s, '일정 수정', null, v_id, app.diff(bj, aj), app.diff(aj, bj), p_reason);
  end if;
  perform app.commit_change();
  return v_id;
end $$;

create function public.event_cancel(p_id uuid, p_version int, p_reason text) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); o public.events;
begin
  select * into o from public.events where id = p_id for update;
  if o.id is null then perform app.fail('일정을 찾을 수 없습니다.'); end if;
  if o.status = 'cancelled' then return; end if;
  if o.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 시도하세요.' using detail = 'CONFLICT'; end if;
  update public.events set status = 'cancelled', cancelled_at = now(), cancel_reason = nullif(btrim(p_reason), ''), version = version + 1 where id = p_id;
  perform app.log(s, '일정 취소', null, p_id, jsonb_build_object('status', 'active', 'title', o.title, 'start_on', o.start_on), '{"status":"cancelled"}', p_reason);
  perform app.commit_change();
end $$;

-- 참석: 추가할 사람과 취소할 사람만 보낸다. 두 운영진이 동시에 저장해도 서로의 입력이 지워지지 않는다.
create function public.attendance_save(p_event uuid, p_add uuid[], p_remove uuid[], p_reason text default null) returns jsonb language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.me(); e public.events; bad text; added uuid[]; removed uuid[]; n0 int; n1 int;
begin
  select * into e from public.events where id = p_event for update;
  if e.id is null then perform app.fail('일정을 찾을 수 없습니다.'); end if;
  if e.status = 'cancelled' then perform app.fail('취소된 일정의 참석자는 수정할 수 없습니다.'); end if;
  select string_agg(coalesce(m.nickname, '알 수 없는 회원'), ', ') into bad from unnest(p_add) x left join public.members m on m.id = x
    where not exists (select 1 from public.member_periods p where p.member_id = x and e.start_on >= p.start_on and (p.end_on is null or e.start_on <= p.end_on));
  if bad is not null then perform app.fail('일정 날짜에 활동 회원이 아니어서 등록할 수 없습니다: ' || bad); end if;
  select count(*) into n0 from public.attendances where event_id = p_event and status = 'active';
  with c as (insert into public.attendances (event_id, member_id, created_by) select distinct p_event, x, s.name from unnest(p_add) x
    on conflict (event_id, member_id) do update set status = 'active', created_at = now(), created_by = excluded.created_by, cancelled_at = null, cancelled_by = null, cancel_reason = null
      where public.attendances.status = 'cancelled' returning member_id)
  select array_agg(member_id) into added from c;
  with c as (update public.attendances set status = 'cancelled', cancelled_at = now(), cancelled_by = s.name, cancel_reason = nullif(btrim(p_reason), '')
    where event_id = p_event and member_id = any (p_remove) and status = 'active' returning member_id)
  select array_agg(member_id) into removed from c;
  select count(*) into n1 from public.attendances where event_id = p_event and status = 'active';
  if added is not null then perform app.log(s, '참석 등록', null, p_event, jsonb_build_object('count', n0), jsonb_build_object('count', n0 + cardinality(added), 'added', to_jsonb(added)), p_reason); end if;
  if removed is not null then perform app.log(s, '참석 취소', null, p_event, jsonb_build_object('count', n0 + coalesce(cardinality(added), 0)), jsonb_build_object('count', n1, 'removed', to_jsonb(removed)), p_reason); end if;
  if added is not null or removed is not null then perform app.commit_change(); end if;
  return jsonb_build_object('added', coalesce(cardinality(added), 0), 'removed', coalesce(cardinality(removed), 0), 'count', n1);
end $$;

-- 대시보드·통계 ------------------------------------------------------------------
create function app.summary(d date) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('active', count(*), 'met', count(*) filter (where met), 'waiting', count(*) filter (where code in ('onb_wait', 'onb_soon')),
    'unmet', count(*) filter (where not met and code not in ('onb_wait', 'onb_soon')), 'attended', count(*) filter (where q_count > 0))
  from app.states(d) where code not in ('dormant', 'withdrawn', 'before')
$$;

create function public.dashboard() returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := app.today();
begin
  perform app.me();
  return jsonb_build_object('today', t,
    'counts', (select jsonb_build_object('total', count(*) filter (where m.status <> 'withdrawn'), 'active', count(*) filter (where m.status = 'active' and s.color <> 'red'),
        'review', count(*) filter (where s.color = 'red'), 'dormant', count(*) filter (where m.status = 'dormant'), 'withdrawn', count(*) filter (where m.status = 'withdrawn'))
      from public.members m join app.states(t) s on s.member_id = m.id),
    'quarter', app.summary(t),
    'due', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nickname', m.nickname, 'kind', s.period_kind, 'code', s.code, 'deadline', s.deadline, 'days_left', s.days_left) order by s.deadline, m.no), '[]')
      from app.states(t) s join public.members m on m.id = s.member_id where s.code in ('onb_soon', 'onb_over')),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nickname', nickname, 'joined_on', joined_on, 'sido', sido, 'sigungu', sigungu) order by joined_on desc, no desc), '[]')
      from (select * from public.members where status <> 'withdrawn' order by joined_on desc, no desc limit 5) x),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'title', title, 'type', type, 'start_on', start_on, 'end_on', end_on, 'start_time', start_time, 'place', place, 'count', n) order by start_on, start_time), '[]')
      from (select e.*, (select count(*) from public.attendances a where a.event_id = e.id and a.status = 'active') as n from public.events e
            where e.status = 'active' and coalesce(e.end_on, e.start_on) >= t order by e.start_on, e.start_time limit 5) x),
    'last_backup', (select max(created_at) from public.backups where kind in ('auto', 'manual')));
end $$;

create function public.quarter_report(p_year int) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare t date := app.today(); intro date; res jsonb := '{}'; stats jsonb := '[]'; q int; qs date; d date;
begin
  perform app.me();
  if p_year not between 2000 and 2200 then perform app.fail('연도를 확인하세요.'); end if;
  select intro_on into intro from public.app_settings;
  for q in 1..4 loop
    qs := make_date(p_year, q * 3 - 2, 1); d := least(app.qend(qs), t);
    if qs > t or app.qend(qs) < intro then stats := stats || jsonb_build_object('q', q, 'state', case when qs > t then 'future' else 'before' end);
    else stats := stats || (app.summary(d) || jsonb_build_object('q', q, 'state', 'done')); end if;
    -- 과거 분기의 횟수는 활동 기간과 무관하게 그 분기에 인정된 참석 전체
    select res || coalesce(jsonb_object_agg(m.id || ':' || q, jsonb_build_object('n', coalesce(c.n, 0),
        'v', case when qs > t then 'future' when s.code in ('before', 'dormant', 'withdrawn') then s.code when s.met then 'met' when s.code in ('onb_wait', 'onb_soon') then 'waiting' else 'unmet' end,
        'note', case when qs <= t then s.note end)), '{}') into res
      from public.members m join app.states(greatest(d, least(qs, t))) s on s.member_id = m.id
      left join (select member_id, count(distinct event_id) as n from app.valid_attendance v where v.q = qs group by member_id) c on c.member_id = m.id;
  end loop;
  return jsonb_build_object('year', p_year, 'stats', stats, 'cells', res);
end $$;

create function public.attendance_export() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('member_id', a.member_id, 'event_id', a.event_id, 'status', a.status,
    'valid', exists (select 1 from app.valid_attendance v where v.event_id = a.event_id and v.member_id = a.member_id))), '[]') from public.attendances a);
end $$;

-- 명부가 PC 밖으로 나가는 순간을 이력에 남긴다
create function public.log_export(p_kind text, p_count int) returns void language plpgsql security definer set search_path = '' as $$
begin perform app.log(app.me(), '엑셀 다운로드', null, null, null, jsonb_build_object('kind', left(p_kind, 60), 'count', p_count)); end $$;

create function public.audit_list(p_action text default null, p_text text default null, p_before bigint default null, p_limit int default 50) returns jsonb language plpgsql stable security definer set search_path = '' as $$
declare rows jsonb;
begin
  perform app.me();
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'by', a.actor_name, 'action', a.action, 'member', a.member, 'member_no', a.no, 'event', a.title,
      'before', a.before, 'after', a.after, 'reason', a.reason,
      'names', (select jsonb_agg(m.nickname order by m.nickname) from public.members m where m.id::text in
         (select jsonb_array_elements_text(coalesce(a.after -> 'added', a.after -> 'removed', '[]'))))) order by a.id desc), '[]') into rows
  from (select l.*, m.nickname as member, m.no, e.title from public.audit_logs l left join public.members m on m.id = l.member_id left join public.events e on e.id = l.event_id
        where (p_action is null or l.action = p_action) and (p_before is null or l.id < p_before)
          and (coalesce(btrim(p_text), '') = '' or m.nickname ilike '%' || btrim(p_text) || '%' or e.title ilike '%' || btrim(p_text) || '%' or l.actor_name ilike '%' || btrim(p_text) || '%')
        order by l.id desc limit least(p_limit, 200)) a;
  return jsonb_build_object('rows', rows, 'actions', (select jsonb_agg(distinct action) from public.audit_logs));
end $$;

-- 운영진 관리 (최고 관리자) ----------------------------------------------------------
create function public.staff_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'name', name, 'email', email, 'role', role, 'status', status, 'invited_at', invited_at, 'joined_at', joined_at, 'removed_at', removed_at)
    order by role, status = 'removed', name), '[]') from public.staff);
end $$;

create function public.staff_invite(p_email text, p_name text) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); v text := lower(btrim(p_email)); o public.staff;
begin
  if v !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then perform app.fail('이메일 주소를 확인하세요.'); end if;
  if coalesce(length(btrim(p_name)), 0) not between 1 and 30 then perform app.fail('이름을 30자 이내로 입력하세요.'); end if;
  select * into o from public.staff where email = v for update;
  if o.status in ('invited', 'active') then perform app.fail('이미 등록된 운영진입니다.'); end if;
  insert into public.staff (email, name) values (v, btrim(p_name))
    on conflict (email) do update set name = excluded.name, status = 'invited', role = 'staff', auth_user_id = null, invited_at = now(), joined_at = null, removed_at = null;
  perform app.log(s, '운영진 초대', null, null, null, jsonb_build_object('email', v, 'name', btrim(p_name)));
  perform app.commit_change();
end $$;

create function public.staff_remove(p_id uuid, p_reason text default null) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); o public.staff;
begin
  select * into o from public.staff where id = p_id for update;
  if o.id is null or o.status = 'removed' then perform app.fail('이미 탈퇴한 운영진입니다.'); end if;
  if o.role = 'owner' then perform app.fail('최고 관리자는 권한을 먼저 이관해야 합니다.'); end if;
  update public.staff set status = 'removed', removed_at = now() where id = p_id;
  perform app.log(s, '운영진 탈퇴', null, null, jsonb_build_object('email', o.email, 'name', o.name, 'status', o.status), '{"status":"removed"}', p_reason);
  perform app.commit_change();
end $$;

-- 최근 5분 안에 다시 로그인한 최고 관리자만 이관할 수 있다
create function public.staff_transfer(p_id uuid) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); o public.staff; last timestamptz;
begin
  select last_sign_in_at into last from auth.users where id = auth.uid();
  if last is null or last < now() - interval '5 minutes' then raise exception '본인 확인을 위해 다시 로그인한 뒤 5분 안에 이관하세요.' using errcode = '42501', detail = 'REAUTH'; end if;
  select * into o from public.staff where id = p_id for update;
  if o.id is null or o.status <> 'active' or o.id = s.id then perform app.fail('로그인한 적이 있는 활성 운영진에게만 이관할 수 있습니다.'); end if;
  update public.staff set role = 'staff' where id = s.id;
  update public.staff set role = 'owner' where id = p_id;
  perform app.log(s, '최고 관리자 이관', null, null, jsonb_build_object('email', s.email, 'name', s.name), jsonb_build_object('email', o.email, 'name', o.name));
  perform app.commit_change();
end $$;

create function public.settings_save(p_warn_days int) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); o int;
begin
  if p_warn_days not between 1 and 31 then perform app.fail('1일에서 31일 사이로 입력하세요.'); end if;
  select warn_days into o from public.app_settings;
  if o = p_warn_days then return; end if;
  update public.app_settings set warn_days = p_warn_days where id = 1;
  perform app.log(s, '설정 변경', null, null, jsonb_build_object('warn_days', o), jsonb_build_object('warn_days', p_warn_days));
  perform app.commit_change();
end $$;

-- 백업·복구 (최고 관리자) -----------------------------------------------------------
create function public.backup_list() returns jsonb language plpgsql stable security definer set search_path = '' as $$
begin
  perform app.owner();
  return (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'kind', kind, 'taken_at', taken_at, 'created_at', created_at, 'by', actor_name, 'counts', counts) order by created_at desc), '[]') from public.backups);
end $$;

create function public.backup_create() returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); v uuid;
begin
  v := app.backup('manual', s.name);
  perform app.log(s, '백업', null, null, null, (select counts || jsonb_build_object('kind', '수동') from public.backups where id = v));
  perform app.commit_change();
  return v;
end $$;

-- 내려받는 파일은 최고 관리자가 정한 암호로 암호화한다. 암호는 저장하지 않는다.
create function public.backup_export(p_id uuid, p_pass text) returns text language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); b public.backups;
begin
  if coalesce(length(p_pass), 0) < 10 then perform app.fail('암호는 10자 이상이어야 합니다.'); end if;
  select * into b from public.backups where id = p_id;
  if b.id is null then perform app.fail('백업을 찾을 수 없습니다.'); end if;
  perform app.log(s, '백업 파일 다운로드', null, null, null, jsonb_build_object('taken_at', b.taken_at));
  return encode(extensions.pgp_sym_encrypt(jsonb_build_object('app', 'santamin', 'taken_at', b.taken_at, 'data', b.data)::text, p_pass, 'cipher-algo=aes256, s2k-count=1048576'), 'base64');
end $$;

create function public.backup_import(p_file text, p_pass text) returns uuid language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); j jsonb; v uuid;
begin
  begin j := extensions.pgp_sym_decrypt(decode(p_file, 'base64'), p_pass)::jsonb;
  exception when others then perform app.fail('암호가 다르거나 손상된 백업 파일입니다.'); end;
  if j ->> 'app' is distinct from 'santamin' or j -> 'data' ->> 'format' <> '1' then perform app.fail('SANTAMIN MANAGER 백업 파일이 아닙니다.'); end if;
  insert into public.backups (kind, taken_at, actor_name, data, counts) values ('imported', (j ->> 'taken_at')::timestamptz, s.name, j -> 'data', jsonb_build_object(
    'members', jsonb_array_length(j -> 'data' -> 'members'), 'events', jsonb_array_length(j -> 'data' -> 'events'), 'attendances', jsonb_array_length(j -> 'data' -> 'attendances'))) returning id into v;
  perform app.log(s, '백업 파일 불러오기', null, null, null, jsonb_build_object('taken_at', j -> 'taken_at'));
  return v;
end $$;

create function public.backup_restore(p_id uuid, p_confirm text) returns void language plpgsql security definer set search_path = '' as $$
declare s public.staff := app.owner(); b public.backups; r record;
begin
  if btrim(p_confirm) is distinct from '복구합니다' then perform app.fail('확인 문구를 정확히 입력하세요.'); end if;
  select * into b from public.backups where id = p_id;
  if b.id is null then perform app.fail('백업을 찾을 수 없습니다.'); end if;
  lock table public.members, public.events, public.attendances in access exclusive mode;
  perform app.backup('pre_restore', s.name);
  delete from public.attendances where true; delete from public.nickname_logs where true; delete from public.review_overrides where true;
  delete from public.member_status_logs where true; delete from public.member_periods where true; delete from public.members where true;
  delete from public.events where true; delete from public.review_state where true;
  insert into public.members            select * from jsonb_populate_recordset(null::public.members, b.data -> 'members');
  insert into public.member_periods     select * from jsonb_populate_recordset(null::public.member_periods, b.data -> 'member_periods');
  insert into public.events             select * from jsonb_populate_recordset(null::public.events, b.data -> 'events');
  insert into public.attendances        select * from jsonb_populate_recordset(null::public.attendances, b.data -> 'attendances');
  insert into public.member_status_logs overriding system value select * from jsonb_populate_recordset(null::public.member_status_logs, b.data -> 'member_status_logs');
  insert into public.review_overrides   overriding system value select * from jsonb_populate_recordset(null::public.review_overrides, b.data -> 'review_overrides');
  insert into public.nickname_logs      overriding system value select * from jsonb_populate_recordset(null::public.nickname_logs, b.data -> 'nickname_logs');
  perform setval('public.member_no_seq', greatest((select coalesce(max(no), 0) from public.members), (select last_value from public.member_no_seq)));
  perform setval(pg_get_serial_sequence('public.member_status_logs', 'id'), (select coalesce(max(id), 0) + 1 from public.member_status_logs), false);
  perform setval(pg_get_serial_sequence('public.review_overrides', 'id'), (select coalesce(max(id), 0) + 1 from public.review_overrides), false);
  perform setval(pg_get_serial_sequence('public.nickname_logs', 'id'), (select coalesce(max(id), 0) + 1 from public.nickname_logs), false);
  -- 백업 시점 이후에 지운 개인정보는 다시 지운다
  for r in select member_id, case when bool_or(level = 'all') then 'all' else 'phone' end as level from public.privacy_purges
           where at > b.taken_at and member_id in (select id from public.members) group by member_id loop
    perform app.purge(r.member_id, r.level);
  end loop;
  -- 여러 PC가 옛 화면으로 덮어쓰지 못하게 수정 번호를 올린다
  update public.members set version = version + 1000 where true;
  update public.events set version = version + 1000 where true;
  perform app.log(s, '백업 복구', null, null, null, b.counts || jsonb_build_object('taken_at', b.taken_at, 'result', '성공'));
  perform app.commit_change();
end $$;

-- 실행 권한: 로그인한 사용자만 호출할 수 있고, 실제 권한은 각 함수가 다시 확인한다 -----------------
do $$
declare f record;
begin
  for f in select p.oid::regprocedure as sig from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.prosecdef and p.proname in
    ('session_start','members_list','member_detail','member_duplicates','member_create','member_update','members_import_check','members_import','member_set_dormant',
     'member_withdraw','member_return','member_rejoin','member_review_set','events_list','event_attendees','event_save','event_cancel','attendance_save','dashboard',
     'quarter_report','attendance_export','log_export','audit_list','staff_list','staff_invite','staff_remove','staff_transfer','settings_save',
     'backup_list','backup_create','backup_export','backup_import','backup_restore')
  loop
    execute format('revoke all on function %s from public, anon', f.sig);
    execute format('grant execute on function %s to authenticated', f.sig);
    execute format('alter function %s set jit = off', f.sig); -- 작은 데이터에서는 JIT 준비 시간이 더 길다
  end loop;
end $$;
revoke all on all functions in schema app from public, anon, authenticated;

-- 실시간 알림: 운영진만 '바뀜' 신호를 받는다
grant usage on schema app to authenticated;
grant execute on function app.is_staff() to authenticated;
grant select on public.change_feed to authenticated;
create policy staff_read_feed on public.change_feed for select to authenticated using (app.is_staff());
do $$ begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then alter publication supabase_realtime add table public.change_feed; end if;
end $$;

-- 매일 03:10 (한국시간) 자동 작업
do $$ begin
  create extension if not exists pg_cron;
  perform cron.schedule('santamin-daily', '10 18 * * *', 'select app.daily_job()');
exception when others then raise notice 'pg_cron을 사용할 수 없어 첫 로그인 때 자동 작업을 실행합니다: %', sqlerrm; end $$;

-- 회원 등록 필수 항목을 닉네임, 출생년도, 성별로 줄인다. 지역과 실제 가입일은 선택.
-- 가입일이 없으면 기존 회원으로 보고, 등록한 분기부터 분기 1회 기준을 적용한다.
-- 이미 설치한 서버: SQL Editor에서 이 파일만 한 번 실행한다. 기존 데이터는 바뀌지 않는다.
alter table public.members alter column joined_on drop not null;
do $$
declare c text;
begin
  select conname into c from pg_constraint where conrelid = 'public.members'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%birth_year IS NOT NULL%';
  if c is not null then execute format('alter table public.members drop constraint %I', c); end if;
end $$;
alter table public.members drop constraint if exists members_required, drop constraint if exists members_region;
alter table public.members add constraint members_required check (anonymized_at is not null or (birth_year is not null and gender is not null));
alter table public.members add constraint members_region check (sigungu is null or sido is not null);


create or replace function app.member_errors(p jsonb) returns text[] language plpgsql stable set search_path = '' as $$
declare e text[] := '{}'; d date; y int;
begin
  if coalesce(length(btrim(p ->> 'nickname')), 0) not between 1 and 40 then e := e || '닉네임을 40자 이내로 입력하세요.'::text; end if;
  begin
    y := (p ->> 'birth_year')::int;
    if y is null or y not between 1900 and extract(year from app.today())::int then e := e || '출생년도를 4자리로 입력하세요.'::text; end if;
  exception when others then e := e || '출생년도를 4자리로 입력하세요.'::text; end;
  if coalesce(p ->> 'gender', '') not in ('남', '여') then e := e || '성별은 남 또는 여로 입력하세요.'::text; end if;
  if coalesce(p ->> 'sido', '') = '' then
    if coalesce(p ->> 'sigungu', '') <> '' then e := e || '시·도를 함께 선택하세요.'::text; end if;
  elsif not exists (select 1 from public.regions where sido = p ->> 'sido' and (coalesce(p ->> 'sigungu', '') = '' or sigungu = p ->> 'sigungu')) then
    e := e || '지역(시·도, 시·군·구)을 목록에서 선택하세요.'::text;
  end if;
  begin
    d := nullif(p ->> 'joined_on', '')::date;
    if d > app.today() then e := e || '가입일은 오늘보다 늦을 수 없습니다.'::text;
    elsif d < date '2000-01-01' then e := e || '가입일을 확인하세요.'::text; end if;
  exception when others then e := e || '가입일은 2026-01-31 형식으로 입력하세요.'::text; end;
  if app.clean_phone(p ->> 'phone') !~ '^0[0-9]{8,11}$' then e := e || '전화번호 형식을 확인하세요.'::text; end if;
  return e;
end $$;

create or replace function app.insert_member(s public.staff, p jsonb) returns uuid language plpgsql set search_path = '' as $$
declare m public.members; errs text[] := app.member_errors(p); intro date; k text;
begin
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  select intro_on into intro from public.app_settings;
  insert into public.members (id, nickname, birth_year, gender, sido, sigungu, phone, joined_on)
    values ((p ->> 'id')::uuid, btrim(p ->> 'nickname'), (p ->> 'birth_year')::int, p ->> 'gender', nullif(p ->> 'sido', ''), nullif(p ->> 'sigungu', ''), app.clean_phone(p ->> 'phone'), nullif(p ->> 'joined_on', '')::date)
    returning * into m;
  k := case when m.joined_on is null or m.joined_on < intro then 'legacy' else 'new' end;
  insert into public.member_periods (member_id, kind, start_on) values (m.id, k, greatest(coalesce(m.joined_on, app.qstart(app.today())), intro));
  insert into public.member_status_logs (member_id, to_status, on_date, actor_id, actor_name) values (m.id, 'active', coalesce(m.joined_on, app.today()), s.id, s.name);
  return m.id;
end $$;

create or replace function public.member_update(p_id uuid, p jsonb, p_version int, p_reason text default null) returns void language plpgsql security definer set search_path = '' set jit = off as $$
declare s public.staff := app.me(); o public.members; n public.members; errs text[]; intro date; fp public.member_periods; bj jsonb; aj jsonb;
begin
  select * into o from public.members where id = p_id for update;
  if o.id is null then perform app.fail('회원을 찾을 수 없습니다.'); end if;
  if o.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 저장하세요.' using detail = 'CONFLICT'; end if;
  if o.status = 'withdrawn' then perform app.fail('탈퇴 회원의 정보는 수정할 수 없습니다. 재가입 처리 후 수정하세요.'); end if;
  errs := app.member_errors(p);
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  update public.members set nickname = btrim(p ->> 'nickname'), birth_year = (p ->> 'birth_year')::int, gender = p ->> 'gender', sido = nullif(p ->> 'sido', ''),
    sigungu = nullif(p ->> 'sigungu', ''), phone = app.clean_phone(p ->> 'phone'), joined_on = nullif(p ->> 'joined_on', '')::date, version = version + 1
    where id = p_id returning * into n;
  if n.joined_on is distinct from o.joined_on then -- 첫 활동 기간도 함께 옮긴다
    select intro_on into intro from public.app_settings;
    select * into fp from public.member_periods where member_id = p_id order by start_on, end_on nulls last limit 1;
    if n.joined_on is not null and fp.end_on < greatest(n.joined_on, intro) then perform app.fail('가입일이 이후의 휴면·탈퇴일보다 늦습니다.'); end if;
    update public.member_periods set kind = case when n.joined_on is null or n.joined_on < intro then 'legacy' else 'new' end,
      start_on = case when n.joined_on is null then least(fp.start_on, greatest(app.qstart((n.registered_at at time zone 'Asia/Seoul')::date), intro)) else greatest(n.joined_on, intro) end where id = fp.id;
  end if;
  bj := app.member_json(o); aj := app.member_json(n);
  if bj = aj then return; end if;
  if n.nickname <> o.nickname then
    insert into public.nickname_logs (member_id, old_name, new_name, actor_id, actor_name) values (p_id, o.nickname, n.nickname, s.id, s.name);
  end if;
  perform app.log(s, case when app.diff(aj, bj) - 'nickname' = '{}' then '닉네임 변경' else '회원 정보 수정' end, p_id, null, app.diff(bj, aj), app.diff(aj, bj), p_reason);
  perform app.commit_change();
end $$;

create or replace function public.member_rejoin(p_id uuid, p_version int, p_on date, p jsonb, p_reason text, p_memo text default null) returns void language plpgsql security definer set search_path = '' set jit = off as $$
declare s public.staff := app.me(); m public.members := app.lock_member(p_id, p_version); n public.members; errs text[];
begin
  if m.status <> 'withdrawn' then perform app.fail('탈퇴 회원만 재가입 처리할 수 있습니다.'); end if;
  p := p || jsonb_build_object('joined_on', m.joined_on);
  errs := app.member_errors(p);
  if cardinality(errs) > 0 then perform app.fail(array_to_string(errs, ' ')); end if;
  perform app.reopen(s, m, 'rejoin', p_on, p_reason, p_memo);
  update public.members set status = 'active', withdrawn_on = null, anonymized_at = null, nickname = btrim(p ->> 'nickname'), birth_year = (p ->> 'birth_year')::int,
    gender = p ->> 'gender', sido = nullif(p ->> 'sido', ''), sigungu = nullif(p ->> 'sigungu', ''), phone = app.clean_phone(p ->> 'phone'), version = version + 1 where id = p_id returning * into n;
  if n.nickname <> m.nickname then
    insert into public.nickname_logs (member_id, old_name, new_name, actor_id, actor_name) values (p_id, m.nickname, n.nickname, s.id, s.name);
  end if;
  perform app.log(s, '탈퇴 회원 재가입', p_id, null, app.diff(app.member_json(m), app.member_json(n)), app.diff(app.member_json(n), app.member_json(m)) || jsonb_build_object('on', p_on, 'memo', p_memo), p_reason);
  perform app.commit_change();
end $$;

create or replace function public.members_list() returns jsonb language plpgsql stable security definer set search_path = '' set jit = off as $$
declare t date := app.today();
begin
  perform app.me();
  return (
    with at as (
      select member_id, jsonb_object_agg(q, n) as by_q, max(last_on) as last_on from (
        select member_id, to_char(q, 'YYYY"Q"Q') as q, count(distinct event_id) as n, max(start_on) filter (where start_on <= t) as last_on
        from app.valid_attendance group by member_id, q) x group by member_id)
    select coalesce(jsonb_agg(jsonb_build_object(
      'id', m.id, 'no', m.no, 'nickname', m.nickname, 'birth_year', m.birth_year, 'gender', m.gender, 'sido', m.sido, 'sigungu', m.sigungu,
      'phone', m.phone, 'joined_on', m.joined_on, 'registered_at', m.registered_at, 'status', m.status, 'withdrawn_on', m.withdrawn_on,
      'anonymized', m.anonymized_at is not null, 'version', m.version,
      'counts', coalesce(at.by_q, '{}'), 'q_count', coalesce((at.by_q ->> to_char(t, 'YYYY"Q"Q'))::int, 0), 'last_on', at.last_on,
      'kind', s.period_kind, 'start_on', s.period_start, 'deadline', s.deadline, 'onboarding', s.onboarding, 'met', s.met,
      'code', s.code, 'color', s.color, 'label', s.label, 'note', s.note, 'days_left', s.days_left)
      order by m.joined_on desc nulls last, m.no desc), '[]')
    from public.members m join app.states(t) s on s.member_id = m.id left join at on at.member_id = m.id);
end $$;

create or replace function public.dashboard() returns jsonb language plpgsql stable security definer set search_path = '' set jit = off as $$
declare t date := app.today();
begin
  perform app.me();
  return jsonb_build_object('today', t,
    'counts', (select jsonb_build_object('total', count(*) filter (where m.status <> 'withdrawn'), 'active', count(*) filter (where m.status = 'active' and s.color <> 'red'),
        'review', count(*) filter (where s.color = 'red'), 'dormant', count(*) filter (where m.status = 'dormant'), 'withdrawn', count(*) filter (where m.status = 'withdrawn'))
      from public.members m join app.states(t) s on s.member_id = m.id),
    'quarter', app.summary(t),
    'due', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nickname', m.nickname, 'kind', s.period_kind, 'code', s.code, 'deadline', s.deadline, 'days_left', s.days_left) order by s.deadline, m.no), '[]')
      from app.states(t) s join public.members m on m.id = s.member_id where s.code in ('onb_soon', 'onb_over')),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nickname', nickname, 'joined_on', joined_on, 'sido', sido, 'sigungu', sigungu) order by joined_on desc nulls last, no desc), '[]')
      from (select * from public.members where status <> 'withdrawn' order by joined_on desc nulls last, no desc limit 5) x),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'title', title, 'type', type, 'start_on', start_on, 'end_on', end_on, 'start_time', start_time, 'place', place, 'count', n) order by start_on, start_time), '[]')
      from (select e.*, (select count(*) from public.attendances a where a.event_id = e.id and a.status = 'active') as n from public.events e
            where e.status = 'active' and coalesce(e.end_on, e.start_on) >= t order by e.start_on, e.start_time limit 5) x),
    'last_backup', (select max(created_at) from public.backups where kind in ('auto', 'manual')));
end $$;

-- 일정에 벙주를 추가한다. 벙주를 고르면 참석자로 자동 등록한다.
alter table public.events add column if not exists host_id uuid references public.members (id);

create or replace function app.event_json(e public.events) returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('title', e.title, 'type', e.type, 'host_id', e.host_id, 'start_on', e.start_on, 'end_on', e.end_on, 'start_time', e.start_time,
    'end_time', e.end_time, 'place', e.place, 'description', e.description, 'status', e.status)
$$;

create or replace function public.session_start() returns jsonb language plpgsql security definer set search_path = '' set jit = off as $$
declare s public.staff; u record; cfg public.app_settings;
begin
  select id, lower(email) as email, raw_app_meta_data ->> 'provider' as provider into u from auth.users where id = auth.uid();
  if u.id is null then raise exception '로그인이 필요합니다.' using errcode = '42501', detail = 'NOT_STAFF'; end if;
  select * into s from public.staff where status <> 'removed' and (auth_user_id = u.id or (email = u.email and status = 'invited')) order by auth_user_id nulls last limit 1;
  if s.id is null then raise exception '초대된 운영진 계정이 아닙니다. 최고 관리자에게 초대를 요청하세요.' using errcode = '42501', detail = 'NOT_STAFF'; end if;
  if s.status = 'invited' then
    update public.staff set auth_user_id = u.id, status = 'active', joined_at = now() where id = s.id returning * into s;
    perform app.log(s, '운영진 첫 로그인', null, null, null, jsonb_build_object('email', s.email, 'name', s.name));
  end if;
  perform app.daily_job();
  select * into cfg from public.app_settings;
  return jsonb_build_object('me', jsonb_build_object('id', s.id, 'name', s.name, 'email', s.email, 'role', s.role),
    'today', app.today(), 'intro_on', cfg.intro_on, 'warn_days', cfg.warn_days, 'server', 6);
end $$;

create or replace function public.events_list() returns jsonb language plpgsql stable security definer set search_path = '' set jit = off as $$
begin
  perform app.me();
  return (select coalesce(jsonb_agg(app.event_json(e) || jsonb_build_object('id', e.id, 'version', e.version, 'cancel_reason', e.cancel_reason,
      'host', (select nickname from public.members m where m.id = e.host_id),
      'count', (select count(*) from public.attendances a where a.event_id = e.id and a.status = 'active')) order by e.start_on, e.start_time nulls first, e.title), '[]') from public.events e);
end $$;

create or replace function public.dashboard() returns jsonb language plpgsql stable security definer set search_path = '' set jit = off as $$
declare t date := app.today();
begin
  perform app.me();
  return jsonb_build_object('today', t,
    'counts', (select jsonb_build_object('total', count(*) filter (where m.status <> 'withdrawn'), 'active', count(*) filter (where m.status = 'active' and s.color <> 'red'),
        'review', count(*) filter (where s.color = 'red'), 'dormant', count(*) filter (where m.status = 'dormant'), 'withdrawn', count(*) filter (where m.status = 'withdrawn'))
      from public.members m join app.states(t) s on s.member_id = m.id),
    'quarter', app.summary(t),
    'due', (select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'nickname', m.nickname, 'kind', s.period_kind, 'code', s.code, 'deadline', s.deadline, 'days_left', s.days_left) order by s.deadline, m.no), '[]')
      from app.states(t) s join public.members m on m.id = s.member_id where s.code in ('onb_soon', 'onb_over')),
    'recent', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nickname', nickname, 'joined_on', joined_on, 'sido', sido, 'sigungu', sigungu) order by joined_on desc nulls last, no desc), '[]')
      from (select * from public.members where status <> 'withdrawn' order by joined_on desc nulls last, no desc limit 5) x),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'title', title, 'type', type, 'start_on', start_on, 'end_on', end_on, 'start_time', start_time, 'place', place, 'host', host, 'count', n) order by start_on, start_time), '[]')
      from (select e.*, (select count(*) from public.attendances a where a.event_id = e.id and a.status = 'active') as n,
              (select nickname from public.members m where m.id = e.host_id) as host from public.events e
            where e.status = 'active' and coalesce(e.end_on, e.start_on) >= t order by e.start_on, e.start_time limit 5) x),
    'last_backup', (select max(created_at) from public.backups where kind in ('auto', 'manual')));
end $$;

create or replace function public.event_save(p jsonb, p_version int default null, p_reason text default null) returns uuid language plpgsql security definer set search_path = '' set jit = off as $$
declare s public.staff := app.me(); o public.events; n public.events; intro date; bj jsonb; aj jsonb; v_id uuid := (p ->> 'id')::uuid; has_host boolean := p ? 'host_id'; v_host uuid; n_add int;
begin
  if v_id is null then perform app.fail('잘못된 요청입니다.'); end if;
  p := (select jsonb_object_agg(key, value) from jsonb_each(p) where value <> '""'); -- 비운 입력칸은 없는 값으로 본다
  if coalesce(btrim(p ->> 'title'), '') = '' or coalesce(btrim(p ->> 'place'), '') = '' or (p ->> 'start_on') is null or coalesce(p ->> 'type', '') not in ('정모', '산행', '기타')
    then perform app.fail('일정명, 유형, 날짜, 장소를 모두 입력하세요.'); end if;
  select intro_on into intro from public.app_settings;
  if (p ->> 'start_on')::date < intro then perform app.fail('도입일(' || intro || ') 이전 일정은 등록할 수 없습니다.'); end if;
  if (p ->> 'end_on')::date < (p ->> 'start_on')::date then perform app.fail('종료 날짜가 시작 날짜보다 빠릅니다.'); end if;
  if coalesce((p ->> 'end_on')::date, (p ->> 'start_on')::date) = (p ->> 'start_on')::date and nullif(p ->> 'end_time', '')::time < nullif(p ->> 'start_time', '')::time
    then perform app.fail('종료 시간이 시작 시간보다 빠릅니다.'); end if;
  select * into o from public.events where id = v_id for update;
  v_host := case when has_host then (p ->> 'host_id')::uuid else o.host_id end; -- 벙주를 모르는 이전 버전 앱이 저장해도 지워지지 않게 한다
  if v_host is not null and v_host is distinct from o.host_id and not exists (select 1 from public.member_periods m
    where m.member_id = v_host and (p ->> 'start_on')::date >= m.start_on and (m.end_on is null or (p ->> 'start_on')::date <= m.end_on))
    then perform app.fail('일정 날짜에 활동 중인 회원만 벙주로 선택할 수 있습니다.'); end if;
  if o.id is null then
    insert into public.events (id, title, type, start_on, end_on, start_time, end_time, place, description, host_id)
      values (v_id, btrim(p ->> 'title'), p ->> 'type', (p ->> 'start_on')::date, nullif(p ->> 'end_on', '')::date, nullif(p ->> 'start_time', '')::time,
        nullif(p ->> 'end_time', '')::time, btrim(p ->> 'place'), nullif(btrim(p ->> 'description'), ''), v_host) returning * into n;
    perform app.log(s, '일정 등록', null, v_id, null, app.event_json(n));
  else
    if p_version is null then return v_id; end if; -- 등록 요청 재전송
    if o.version <> p_version then raise exception '다른 운영진이 먼저 수정했습니다. 바뀐 내용을 확인한 뒤 다시 저장하세요.' using detail = 'CONFLICT'; end if;
    if o.status = 'cancelled' then perform app.fail('취소된 일정은 수정할 수 없습니다.'); end if;
    update public.events set title = btrim(p ->> 'title'), type = p ->> 'type', start_on = (p ->> 'start_on')::date, end_on = nullif(p ->> 'end_on', '')::date,
      start_time = nullif(p ->> 'start_time', '')::time, end_time = nullif(p ->> 'end_time', '')::time, place = btrim(p ->> 'place'),
      description = nullif(btrim(p ->> 'description'), ''), host_id = v_host, version = version + 1 where id = v_id returning * into n;
    bj := app.event_json(o); aj := app.event_json(n);
    if bj = aj then return v_id; end if;
    perform app.log(s, '일정 수정', null, v_id, app.diff(bj, aj), app.diff(aj, bj), p_reason);
  end if;
  if n.host_id is not null and n.host_id is distinct from o.host_id then
    insert into public.attendances (event_id, member_id, created_by) values (v_id, n.host_id, s.name)
      on conflict (event_id, member_id) do update set status = 'active', created_at = now(), created_by = excluded.created_by, cancelled_at = null, cancelled_by = null, cancel_reason = null
        where public.attendances.status = 'cancelled';
    get diagnostics n_add = row_count;
    if n_add > 0 then perform app.log(s, '참석 등록', null, v_id, null, jsonb_build_object('added', jsonb_build_array(n.host_id)), '벙주 자동 등록'); end if;
  end if;
  perform app.commit_change();
  return v_id;
end $$;

create or replace function public.audit_list(p_action text default null, p_text text default null, p_before bigint default null, p_limit int default 50) returns jsonb language plpgsql stable security definer set search_path = '' set jit = off as $$
declare rows jsonb;
begin
  perform app.me();
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'at', a.at, 'by', a.actor_name, 'action', a.action, 'member', a.member, 'member_no', a.no, 'event', a.title,
      'before', a.before, 'after', a.after, 'reason', a.reason,
      'hosts', (select jsonb_object_agg(m.id, m.nickname) from public.members m where m.id::text in (a.before ->> 'host_id', a.after ->> 'host_id')),
      'names', (select jsonb_agg(m.nickname order by m.nickname) from public.members m where m.id::text in
         (select jsonb_array_elements_text(coalesce(a.after -> 'added', a.after -> 'removed', '[]'))))) order by a.id desc), '[]') into rows
  from (select l.*, m.nickname as member, m.no, e.title from public.audit_logs l left join public.members m on m.id = l.member_id left join public.events e on e.id = l.event_id
        where (p_action is null or l.action = p_action) and (p_before is null or l.id < p_before)
          and (coalesce(btrim(p_text), '') = '' or m.nickname ilike '%' || btrim(p_text) || '%' or e.title ilike '%' || btrim(p_text) || '%' or l.actor_name ilike '%' || btrim(p_text) || '%')
        order by l.id desc limit least(p_limit, 200)) a;
  return jsonb_build_object('rows', rows, 'actions', (select jsonb_agg(distinct action) from public.audit_logs));
end $$;

create or replace function public.backup_restore(p_id uuid, p_confirm text) returns void language plpgsql security definer set search_path = '' set jit = off as $$
declare s public.staff := app.owner(); b public.backups; r record;
begin
  if btrim(p_confirm) is distinct from '복구합니다' then perform app.fail('확인 문구를 정확히 입력하세요.'); end if;
  select * into b from public.backups where id = p_id;
  if b.id is null then perform app.fail('백업을 찾을 수 없습니다.'); end if;
  lock table public.members, public.events, public.attendances in access exclusive mode;
  perform app.backup('pre_restore', s.name);
  delete from public.attendances where true; delete from public.nickname_logs where true; delete from public.review_overrides where true;
  delete from public.member_status_logs where true; delete from public.member_periods where true; delete from public.events where true;
  delete from public.members where true; delete from public.review_state where true;
  insert into public.members            select * from jsonb_populate_recordset(null::public.members, b.data -> 'members');
  insert into public.member_periods     select * from jsonb_populate_recordset(null::public.member_periods, b.data -> 'member_periods');
  insert into public.events             select * from jsonb_populate_recordset(null::public.events, b.data -> 'events');
  insert into public.attendances        select * from jsonb_populate_recordset(null::public.attendances, b.data -> 'attendances');
  insert into public.member_status_logs overriding system value select * from jsonb_populate_recordset(null::public.member_status_logs, b.data -> 'member_status_logs');
  insert into public.review_overrides   overriding system value select * from jsonb_populate_recordset(null::public.review_overrides, b.data -> 'review_overrides');
  insert into public.nickname_logs      overriding system value select * from jsonb_populate_recordset(null::public.nickname_logs, b.data -> 'nickname_logs');
  perform setval('public.member_no_seq', greatest((select coalesce(max(no), 0) from public.members), (select last_value from public.member_no_seq)));
  perform setval(pg_get_serial_sequence('public.member_status_logs', 'id'), (select coalesce(max(id), 0) + 1 from public.member_status_logs), false);
  perform setval(pg_get_serial_sequence('public.review_overrides', 'id'), (select coalesce(max(id), 0) + 1 from public.review_overrides), false);
  perform setval(pg_get_serial_sequence('public.nickname_logs', 'id'), (select coalesce(max(id), 0) + 1 from public.nickname_logs), false);
  -- 백업 시점 이후에 지운 개인정보는 다시 지운다
  for r in select member_id, case when bool_or(level = 'all') then 'all' else 'phone' end as level from public.privacy_purges
           where at > b.taken_at and member_id in (select id from public.members) group by member_id loop
    perform app.purge(r.member_id, r.level);
  end loop;
  -- 여러 PC가 옛 화면으로 덮어쓰지 못하게 수정 번호를 올린다
  update public.members set version = version + 1000 where true;
  update public.events set version = version + 1000 where true;
  perform app.log(s, '백업 복구', null, null, null, b.counts || jsonb_build_object('taken_at', b.taken_at, 'result', '성공'));
  perform app.commit_change();
end $$;

commit;
