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
