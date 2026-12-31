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
