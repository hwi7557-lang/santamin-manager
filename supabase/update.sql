-- SANTAMIN MANAGER 서버 업데이트 (1.1.0까지 누적). 이전 업데이트를 실행했는지와 관계없이 이 파일만 실행하면 된다.
-- 여러 번 실행해도 안전하며 기존 데이터는 바뀌지 않는다.
begin;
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
select '서버 업데이트 완료 (1.1.0)' as 결과;
