import { test, before, after, beforeEach } from 'node:test'
import assert from 'node:assert/strict'
import { randomUUID } from 'node:crypto'
import { freshDb, uu, person, event } from './db.mjs'
let db, own, st, api, sapi
before(async () => {
  db = await freshDb('santamin_test')
  await db.q(`select app.setup_owner('Owner@Gmail.com','시완')`)
  own = await db.signup('owner@gmail.com'); await db.as(own, 'session_start')
  api = (f, a) => db.as(own, f, a); sapi = (f, a) => db.as(st, f, a)
  await api('staff_invite', { p_email: 'staff@gmail.com', p_name: '운영진A' })
  st = await db.signup('staff@gmail.com'); await db.as(st, 'session_start')
})
after(() => db.c.end())
beforeEach(() => db.day('2027-01-05'))
const mk = async (o) => { const p = person(o); await api('member_create', { p, p_force: true }); return p.id }
const ev = async (o) => { const p = event(o); await sapi('event_save', { p }); return p.id }
const join = (e, ...m) => sapi('attendance_save', { p_event: e, p_add: uu(...m), p_remove: uu() })
const leave = (e, ...m) => sapi('attendance_save', { p_event: e, p_add: uu(), p_remove: uu(...m), p_reason: '본인 요청' })
const row = async id => (await api('members_list')).find(m => m.id === id)
const st8 = async (d, id) => { await db.day(d); const r = await row(id); return `${r.color}/${r.label}` + (r.note ? `/${r.note}` : '') }
const RED = 'red/정리 검토 대상'
const rejects = (p, re) => assert.rejects(p, e => (re.test(e.message) || re.test(e.detail ?? '')) || assert.fail(`다른 오류: ${e.message}`))

test('첫 참석 기한: 달력 1개월, 말일, 윤년', async () => {
  const f = async d => (await db.q('select app.deadline($1::date) d', [d]))[0].d
  assert.equal(await f('2027-01-15'), '2027-02-15'); assert.equal(await f('2027-03-10'), '2027-04-10')
  assert.equal(await f('2027-01-31'), '2027-02-28'); assert.equal(await f('2028-01-31'), '2028-02-29'); assert.equal(await f('2027-12-31'), '2028-01-31')
})
test('신입: 대기 → 임박(14일 전) → 기한 당일 → 초과', async () => {
  await db.day('2027-01-20'); const m = await mk({ joined_on: '2027-01-15' })
  assert.equal(await st8('2027-01-31', m), 'gray/첫 참석 대기'); assert.equal(await st8('2027-02-01', m), 'yellow/참석 기한 임박')
  assert.equal(await st8('2027-02-15', m), 'yellow/참석 기한 임박'); assert.equal(await st8('2027-02-16', m), RED + '/첫 참석 기한 초과')
  assert.equal(await st8('2027-06-16', m), RED + '/첫 참석 기한 초과')
})
test('신입: 기한 당일 일정 참석 → 분기 말까지 충족, 다음 분기부터 기존 기준', async () => {
  await db.day('2027-01-20'); const m = await mk({ joined_on: '2027-01-15' }); await join(await ev({ start_on: '2027-02-15' }), m)
  assert.equal(await st8('2027-03-31', m), 'green/충족/첫 참석 완료'); assert.equal(await st8('2027-04-01', m), 'yellow/미참석')
  assert.equal(await st8('2027-06-16', m), 'yellow/참석 기한 임박'); assert.equal(await st8('2027-07-01', m), RED + '/직전 분기 미참석')
})
test('신입: 기한 후 일정에 등록하면 등록 즉시 활동 중', async () => {
  await db.day('2027-01-20'); const m = await mk({ joined_on: '2027-01-15' }); await db.day('2027-02-10')
  const e = await ev({ start_on: '2027-02-20' }); await join(e, m)
  assert.equal(await st8('2027-02-10', m), 'green/충족/기한 후 참석'); assert.equal(await st8('2027-02-18', m), 'green/충족/기한 후 참석')
  await leave(e, m); assert.equal(await st8('2027-02-18', m), RED + '/첫 참석 기한 초과')
  await join(e, m); assert.equal(await st8('2027-02-18', m), 'green/충족/기한 후 참석')
})
test('신입: 3월 가입, 4월 첫 참석 → 2분기까지 신입, 7월부터 기존', async () => {
  await db.day('2027-03-15'); const m = await mk({ joined_on: '2027-03-10' }); await join(await ev({ start_on: '2027-04-05' }), m)
  assert.equal(await st8('2027-06-30', m), 'green/충족/첫 참석 완료'); assert.equal((await row(m)).onboarding, true)
  assert.equal(await st8('2027-07-01', m), 'yellow/미참석')
})
test('기존: 분기 시작부터 노란색, 0회로 끝나면 다음 분기 첫날 빨간색, 등록 즉시 복귀', async () => {
  const m = await mk({})
  assert.equal(await st8('2027-01-01', m), 'yellow/미참석'); assert.equal(await st8('2027-03-17', m), 'yellow/참석 기한 임박')
  assert.equal(await st8('2027-03-31', m), 'yellow/참석 기한 임박'); assert.equal(await st8('2027-04-01', m), RED + '/직전 분기 미참석')
  await db.day('2027-04-05'); await join(await ev({ start_on: '2027-05-08' }), m)
  assert.equal(await st8('2027-04-05', m), 'green/충족'); assert.equal(await st8('2027-07-01', m), 'yellow/미참석')
})
test('기타 일정은 실적이 아니고, 1박 2일은 시작일 분기로 한 번만 인정', async () => {
  const m = await mk({}); await join(await ev({ type: '기타' }), m); assert.equal((await row(m)).q_count, 0)
  await join(await ev({ start_on: '2027-03-31', end_on: '2027-04-01' }), m)
  const r = await row(m); assert.deepEqual(r.counts, { '2027Q1': 1 }); assert.equal(r.color, 'green')
})
test('일정 날짜 변경·취소 시 분기 실적 재계산', async () => {
  const m = await mk({}); const e = event({ start_on: '2027-03-30' }); await sapi('event_save', { p: e }); await join(e.id, m)
  await sapi('event_save', { p: { ...e, start_on: '2027-04-03' }, p_version: 1 })
  assert.deepEqual((await row(m)).counts, { '2027Q2': 1 }); assert.equal(await st8('2027-03-01', m), 'yellow/미참석')
  await sapi('event_cancel', { p_id: e.id, p_version: 2, p_reason: '우천' }); assert.deepEqual((await row(m)).counts, {})
  await rejects(join(e.id, m), /취소된 일정/)
  await sapi('event_cancel', { p_id: e.id, p_version: 2, p_reason: '우천' })
})
test('수동 지정은 참석해도 유지, 수동 해제한 분기는 충족, 다음 분기부터 일반 기준', async () => {
  const m = await mk({}); await sapi('member_review_set', { p_id: m, p_flag: true, p_reason: '운영진 판단' })
  await join(await ev({}), m); assert.equal(await st8('2027-02-01', m), RED + '/운영진 지정'); assert.equal(await st8('2027-05-01', m), RED + '/운영진 지정')
  await sapi('member_review_set', { p_id: m, p_flag: false, p_reason: '운영진 판단' })
  assert.equal(await st8('2027-05-01', m), 'green/충족/운영진 인정'); assert.equal((await row(m)).q_count, 0)
  assert.equal(await st8('2027-07-01', m), 'yellow/미참석'); assert.equal(await st8('2027-10-01', m), RED + '/직전 분기 미참석')
  await db.day('2027-01-05'); await rejects(sapi('member_review_set', { p_id: (await mk({})), p_flag: false, p_reason: 'x' }), /아닌 회원/)
})
test('신입을 수동 해제하면 다음 분기부터 기존 기준', async () => {
  await db.day('2027-01-20'); const m = await mk({ joined_on: '2027-01-15' }); await db.day('2027-02-20')
  await sapi('member_review_set', { p_id: m, p_flag: false, p_reason: '개인 사정' })
  assert.equal(await st8('2027-03-31', m), 'green/충족/운영진 인정'); assert.equal(await st8('2027-04-01', m), 'yellow/미참석'); assert.equal(await st8('2027-07-01', m), RED + '/직전 분기 미참석')
})
test('휴면·복귀: 최고 관리자만 휴면, 복귀 전 참석은 첫 참석이 아님, 과거 기록 보존', async () => {
  await db.day('2027-05-03'); const m = await mk({}); await join(await ev({ start_on: '2027-05-03' }), m); const fut = await ev({ start_on: '2027-06-05' }); await join(fut, m)
  await db.day('2027-05-10'); const v = async () => (await row(m)).version
  await rejects(sapi('member_set_dormant', { p_id: m, p_version: await v(), p_reason: '본인 요청' }), /최고 관리자/)
  await api('member_set_dormant', { p_id: m, p_version: await v(), p_reason: '본인 요청' }); assert.equal(await st8('2027-05-10', m), 'gray/휴면')
  assert.equal((await sapi('event_attendees', { p_id: fut })).find(a => a.member_id === m).status, 'cancelled')
  await rejects(join(fut, m), /활동 회원이 아니어서/)
  await db.day('2027-05-21'); await sapi('member_return', { p_id: m, p_version: await v(), p_on: '2027-05-20', p_reason: '본인 요청' })
  assert.equal(await st8('2027-05-21', m), 'gray/첫 참석 대기'); assert.equal((await row(m)).deadline, '2027-06-20'); assert.equal((await row(m)).q_count, 1)
  assert.equal(await st8('2027-06-21', m), RED + '/첫 참석 기한 초과')
  assert.equal((await row(m)).joined_on, '2026-05-01')
})
test('같은 날 해제 → 휴면 → 복귀해도 이전 해제가 새 기간에 이어지지 않음', async () => {
  await db.day('2027-02-18'); const m = await mk({}); const v = async () => (await row(m)).version
  await sapi('member_review_set', { p_id: m, p_flag: true, p_reason: '기타' }); await sapi('member_review_set', { p_id: m, p_flag: false, p_reason: '기타' })
  await api('member_set_dormant', { p_id: m, p_version: await v(), p_reason: '기타' }); await sapi('member_return', { p_id: m, p_version: await v(), p_on: '2027-02-18', p_reason: '기타' })
  assert.equal(await st8('2027-02-18', m), 'gray/첫 참석 대기')
})
test('탈퇴: 전화번호 즉시 삭제(이력 포함), 1년 유지, 1년 후 익명화, 재가입', async () => {
  const m = await mk({ nickname: '탈퇴예정', phone: '010-1234-5678' }); await db.day('2027-01-10'); const r0 = await row(m)
  await sapi('member_update', { p_id: m, p: { ...r0, phone: '01099998888' }, p_version: r0.version }); const v = (await row(m)).version
  await rejects(sapi('member_withdraw', { p_id: m, p_version: v, p_reason: '본인 요청' }), /최고 관리자/)
  await api('member_withdraw', { p_id: m, p_version: v, p_reason: '본인 요청' })
  let r = await row(m); assert.equal(r.phone, null); assert.equal(r.nickname, '탈퇴예정'); assert.equal(r.birth_year, 1990); assert.equal(r.sigungu, '강남구')
  const dump = async () => JSON.stringify(await db.q('select * from audit_logs where member_id=$1', [m]))
  assert.doesNotMatch(await dump(), /01099998888|01012345678/)
  await db.day('2028-01-09'); await db.q('select app.daily_job()'); assert.equal((await row(m)).nickname, '탈퇴예정')
  await db.day('2028-01-10'); await db.q('select app.daily_job()'); r = await row(m); assert.match(r.nickname, /^탈퇴회원 M-/); assert.equal(r.birth_year, null)
  assert.doesNotMatch(await dump(), /탈퇴예정|강남구/)
  await sapi('member_rejoin', { p_id: m, p_version: r.version, p_on: '2028-01-10', p: person({ nickname: '돌아온회원' }), p_reason: '본인 요청' })
  r = await row(m); assert.equal(r.no, r0.no); assert.equal(r.deadline, '2028-02-10'); assert.equal(r.label, '첫 참석 대기')
})
test('권한: 초대·탈퇴·이관·즉시 차단', async () => {
  await rejects(db.signup('stranger@gmail.com'), /NOT_INVITED/); await rejects(db.signup('staff2@gmail.com', 'email'), /NOT_INVITED/)
  for (const [f, a] of [['staff_invite', { p_email: 'x@y.com', p_name: 'x' }], ['staff_remove', { p_id: randomUUID() }], ['staff_transfer', { p_id: randomUUID() }], ['backup_list', {}], ['backup_create', {}],
    ['backup_export', { p_id: randomUUID(), p_pass: '1234567890' }], ['backup_import', { p_file: '', p_pass: '' }], ['backup_restore', { p_id: randomUUID(), p_confirm: '복구합니다' }], ['settings_save', { p_warn_days: 7 }]])
    await rejects(sapi(f, a), /최고 관리자/)
  await api('staff_invite', { p_email: 'temp@gmail.com', p_name: '임시' }); const t = await db.signup('temp@gmail.com')
  await rejects(db.as(t, 'members_list'), /접근 권한/); await db.as(t, 'session_start'); await db.as(t, 'members_list')
  const id = (await api('staff_list')).find(s => s.email === 'temp@gmail.com').id
  await api('staff_remove', { p_id: id }); await rejects(db.as(t, 'members_list'), /접근 권한/); await rejects(db.as(t, 'session_start'), /초대된/)
  await db.c.query('begin'); await db.c.query('set local role authenticated'); await db.c.query(`select set_config('request.jwt.claim.sub',$1,true)`, [t])
  assert.equal((await db.q('select * from change_feed')).length, 0); await db.c.query('rollback')
  assert.ok((await db.q(`select 1 from audit_logs where action='운영진 첫 로그인' and actor_name='임시'`)).length)
  await api('staff_invite', { p_email: 'temp@gmail.com', p_name: '임시' }); await db.as(t, 'session_start'); await db.as(t, 'members_list') // 재초대
  await rejects(db.q(`insert into staff(email,name,role) values ('z@z.com','z','owner')`), /staff_single_owner/)
})
test('권한: 테이블 직접 접근과 비로그인 호출 차단, 공개 함수 목록', async () => {
  const tables = (await db.q(`select tablename t from pg_tables where schemaname='public'`)).map(r => r.t)
  for (const role of ['anon', 'authenticated']) for (const t of tables) for (const s of [`select * from ${t}`, `delete from ${t}`, `insert into ${t} default values`]) {
    if (t === 'change_feed' && role === 'authenticated' && s.startsWith('select')) continue
    await db.c.query('begin'); await db.c.query(`set local role ${role}`); await db.c.query(`select set_config('request.jwt.claim.sub',$1,true)`, [own])
    await rejects(db.c.query(s), /permission denied/); await db.c.query('rollback')
  }
  const fns = await db.q(`select p.proname n, has_function_privilege('anon',p.oid,'execute') a, p.prosecdef d from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public'`)
  assert.equal(fns.length, 33); for (const f of fns) { assert.equal(f.a, false, f.n); assert.equal(f.d, true, f.n) }
  await rejects(db.as(own, 'members_list', {}, 'anon'), /permission denied/); await rejects(db.as(null, 'members_list'), /접근 권한/)
  const inner = await db.q(`select p.proname n from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='app' and p.proname not in ('is_staff','today') and has_function_privilege('authenticated',p.oid,'execute')`)
  assert.deepEqual(inner, [])
})
test('변경 이력: 내용 기록, 수정·삭제 불가', async () => {
  const m = await mk({ nickname: '옛이름' }); const r = await row(m)
  await sapi('member_update', { p_id: m, p: { ...r, nickname: '새이름' }, p_version: r.version })
  const a = (await sapi('audit_list', { p_text: '새이름' })).rows.find(x => x.action === '닉네임 변경')
  assert.deepEqual([a.before, a.after, a.by], [{ nickname: '옛이름' }, { nickname: '새이름' }, '운영진A'])
  assert.equal((await sapi('member_detail', { p_id: m })).nicknames[0].old, '옛이름')
  await rejects(db.q('update audit_logs set action=$1', ['x']), /수정하거나 삭제/); await rejects(db.q('delete from audit_logs'), /수정하거나 삭제/); await rejects(db.q('truncate audit_logs'), /수정하거나 삭제/)
  await rejects(sapi('member_update', { p_id: m, p: r, p_version: r.version }), /CONFLICT/)
})
test('자동 분류와 자동 복귀가 이력에 남음', async () => {
  const m = await mk({ nickname: '자동회원' }); await db.day('2027-04-01'); await db.q('update app_settings set last_job_on=null'); await db.q('select app.daily_job()')
  await join(await ev({ start_on: '2027-04-10' }), m)
  const l = (await sapi('audit_list', { p_text: '자동회원' })).rows.map(r => r.action); assert.ok(l.includes('정리 검토 자동 분류')); assert.ok(l.includes('활동 중 자동 복귀'))
})
test('중복 회원 탐지와 중복 참석 방지', async () => {
  const a = await mk({ nickname: '홍 길동', phone: '01011112222', birth_year: 1985, joined_on: '2025-03-03' })
  const why = async o => (await sapi('member_create', { p: person(o) })).duplicates?.find(d => d.id === a)?.why
  assert.deepEqual(await why({ nickname: '홍길동' }), ['닉네임']); assert.deepEqual(await why({ phone: '010-1111-2222' }), ['전화번호'])
  assert.deepEqual(await why({ birth_year: 1985, joined_on: '2025-03-03' }), ['출생년도·성별·가입일'])
  const p = person({ nickname: '유일한사람', birth_year: 1971 }); await sapi('member_create', { p }); await sapi('member_create', { p }) // 재전송
  assert.equal((await db.q('select 1 from members where nickname=$1', ['유일한사람'])).length, 1)
  const e = await ev({}); await join(e, a); assert.deepEqual(await join(e, a, a), { added: 0, removed: 0, count: 1 })
})
test('등록 차단: 도입일 이전, 가입 전 일정, 잘못된 값', async () => {
  await rejects(sapi('event_save', { p: event({ start_on: '2026-12-31' }) }), /도입일/)
  await db.day('2027-02-01'); const m = await mk({ joined_on: '2027-01-25' }); await rejects(join(await ev({ start_on: '2027-01-24' }), m), /활동 회원이 아니어서/)
  for (const o of [{ joined_on: '2027-02-02' }, { birth_year: 'abc' }, { gender: '' }, { sigungu: '없는구' }, { phone: '123' }, { nickname: ' ' }]) await rejects(sapi('member_create', { p: person(o), p_force: true }), /./)
  await rejects(sapi('event_save', { p: event({ start_time: '10:00', end_time: '09:00' }) }), /종료 시간/)
})
test('일정의 선택 항목을 비워도 저장', async () => {
  const p = event({ end_on: '', start_time: '', end_time: '', description: '' }); await sapi('event_save', { p }); await sapi('event_save', { p: { ...p, start_time: '08:30' }, p_version: 1 })
  const e = (await sapi('events_list')).find(x => x.id === p.id); assert.equal(e.start_time, '08:30:00'); assert.equal(e.end_on, null)
})
test('엑셀 일괄 등록: 하나라도 오류면 전체 취소', async () => {
  const n = async () => +(await db.q('select count(*) c from members'))[0].c; const n0 = await n()
  const rows = [person({ row: 2, phone: '' }), person({ row: 3 })]
  await rejects(sapi('members_import', { p_rows: [...rows, person({ row: 4, gender: 'x' })], p_file: 'a.xlsx' }), /4 행/); assert.equal(await n(), n0)
  const c = await sapi('members_import_check', { p_rows: [rows[0], person({ gender: 'x' })] }); assert.equal(c[0].errors.length, 0); assert.equal(c[1].errors.length, 1)
  assert.equal(await sapi('members_import', { p_rows: rows, p_file: 'a.xlsx' }), 2); assert.equal(await sapi('members_import', { p_rows: rows, p_file: 'a.xlsx' }), 0); assert.equal(await n(), n0 + 2)
})
test('도입일 전 등록한 기존 회원은 도입 전, 1월 1일부터 적용', async () => {
  await db.day('2026-12-30'); const m = await mk({ joined_on: '2026-12-20' })
  assert.equal(await st8('2026-12-30', m), 'gray/도입 전/2027-01-01부터 적용'); assert.equal(await st8('2027-01-01', m), 'yellow/미참석')
})
test('닉네임, 출생년도, 성별만으로 등록: 기존 회원 기준', async () => {
  await db.day('2027-02-10'); const only = o => ({ id: randomUUID(), nickname: '필수만' + Math.random().toString(36).slice(2, 6), birth_year: '1990', gender: '여', sido: '', sigungu: '', joined_on: '', phone: '', ...o })
  const p = only(); await sapi('member_create', { p }); let r = await row(p.id); assert.deepEqual([r.kind, r.joined_on, r.sido, r.deadline], ['legacy', null, null, null])
  assert.equal(await st8('2027-02-10', p.id), 'yellow/미참석'); await join(await ev({ start_on: '2027-01-09' }), p.id); assert.equal(await st8('2027-02-10', p.id), 'green/충족')
  assert.equal(await st8('2027-07-01', p.id), RED + '/직전 분기 미참석')
  await db.day('2027-02-10'); const q = only({ sido: '경기도' }); await sapi('member_create', { p: q }); assert.equal((await row(q.id)).sido, '경기도')
  await sapi('member_update', { p_id: q.id, p: { ...q, joined_on: '2027-02-01' }, p_version: 1 }); r = await row(q.id); assert.deepEqual([r.kind, r.deadline], ['new', '2027-03-01'])
  await sapi('member_update', { p_id: q.id, p: q, p_version: 2 }); r = await row(q.id); assert.deepEqual([r.kind, r.start_on], ['legacy', '2027-01-01'])
  await api('member_withdraw', { p_id: q.id, p_version: 3, p_reason: '기타' }); await sapi('member_rejoin', { p_id: q.id, p_version: 4, p_on: '2027-02-10', p: q, p_reason: '기타' }); assert.equal((await row(q.id)).deadline, '2027-03-10')
  assert.equal(await sapi('members_import', { p_rows: [only({ row: 2 })], p_file: 'a.xlsx' }), 1); await sapi('dashboard')
  for (const o of [{ nickname: '' }, { birth_year: '' }, { gender: '' }, { sigungu: '수원시' }, { sido: '없는도' }]) await rejects(sapi('member_create', { p: only(o), p_force: true }), /[가-힣]/)
})
test('벙주: 선택 사항, 자동 참석, 변경, 이전 앱 저장, 이력, 복구', async () => {
  const h = await mk({ nickname: '벙주하나' }), h2 = await mk({ nickname: '벙주둘' }), late = (await db.day('2027-02-01'), await mk({ joined_on: '2027-01-25' })); await db.day('2027-01-05')
  const p = event({ host_id: h }), get = async () => (await sapi('events_list')).find(e => e.id === p.id), who = async () => (await sapi('event_attendees', { p_id: p.id })).filter(a => a.status === 'active').map(a => a.nickname).sort()
  await sapi('event_save', { p }); assert.deepEqual([(await get()).host, (await get()).count], ['벙주하나', 1]); assert.equal(await st8('2027-01-05', h), 'green/충족')
  await leave(p.id, h); await sapi('event_save', { p: { ...p, place: '도봉산' }, p_version: 1 }); assert.deepEqual(await who(), []) // 따로 뺀 벙주를 다시 넣지 않음
  await sapi('event_save', { p: { ...p, host_id: h2 }, p_version: 2 }); assert.deepEqual(await who(), ['벙주둘'])
  const { host_id: _, ...old } = p; await sapi('event_save', { p: { ...old, title: '이전 앱' }, p_version: 3 }); assert.equal((await get()).host, '벙주둘')
  const log = (await sapi('audit_list', { p_text: '이전 앱' })).rows.find(r => r.before?.host_id); assert.deepEqual([log.hosts[log.before.host_id], log.hosts[log.after.host_id]], ['벙주하나', '벙주둘'])
  await rejects(sapi('event_save', { p: event({ start_on: '2027-01-20', host_id: late }) }), /활동 중인 회원만/)
  const b = await api('backup_create'); await sapi('event_save', { p: { ...p, host_id: '' }, p_version: 4 }); assert.equal((await get()).host, null)
  await api('backup_restore', { p_id: b, p_confirm: '복구합니다' }); assert.equal((await get()).host, '벙주둘')
  const n = event({}); await sapi('event_save', { p: n }); assert.equal((await sapi('events_list')).find(e => e.id === n.id).count, 0)
})
test('분기 실적표와 대시보드', async () => {
  const m = await mk({}); await join(await ev({ start_on: '2027-02-02' }), m); await db.day('2027-05-01')
  const r = await sapi('quarter_report', { p_year: 2027 }); assert.deepEqual([r.cells[m + ':1'].n, r.cells[m + ':1'].v, r.cells[m + ':2'].v, r.cells[m + ':3'].v], [1, 'met', 'unmet', 'future'])
  const b = await sapi('quarter_report', { p_year: 2026 }); assert.equal(b.cells[m + ':4'].v, 'before'); assert.equal(b.stats[3].state, 'before')
  const d = await sapi('dashboard'); assert.equal(d.counts.total, d.counts.active + d.counts.review + d.counts.dormant)
  assert.equal(d.quarter.active, d.quarter.met + d.quarter.unmet + d.quarter.waiting)
  assert.equal(r.stats[1].active, d.quarter.active)
})
test('백업·복구: 데이터 복원, 직전 백업, 탈퇴 개인정보 재삭제, 암호 파일', async () => {
  const keep = await mk({ nickname: '복구대상', phone: '01077776666' }); const gone = await mk({ nickname: '탈퇴자', phone: '01055554444' })
  const e = await ev({ start_on: '2027-01-30' }); await join(e, keep, gone)
  const sum = async () => (await db.q(`select (select count(*) from members) m,(select count(*) from attendances) a,(select count(*) from events) e,(select count(*) from member_periods) p`))[0]
  const id = await api('backup_create'); const s0 = await sum(); const list0 = (await api('members_list')).find(x => x.id === keep)
  const file = await api('backup_export', { p_id: id, p_pass: 'santamin-2027!' })
  assert.doesNotMatch(Buffer.from(file, 'base64').toString('latin1'), /01077776666/)
  await leave(e, keep); await mk({}); await api('member_withdraw', { p_id: gone, p_version: 1, p_reason: '본인 요청' })
  const v = await row(keep); await api('member_update', { p_id: keep, p: { ...v, nickname: '바뀐이름' }, p_version: v.version })
  await rejects(api('backup_restore', { p_id: id, p_confirm: '네' }), /확인 문구/)
  const logs = +(await db.q('select count(*) c from audit_logs'))[0].c
  await api('backup_restore', { p_id: id, p_confirm: '복구합니다' })
  assert.deepEqual(await sum(), s0); const r = await row(keep); assert.deepEqual({ ...r, version: 0 }, { ...list0, version: 0 }); assert.equal((await row(gone)).phone, null)
  assert.ok(+(await db.q('select count(*) c from audit_logs'))[0].c > logs); assert.equal((await api('backup_list'))[0].kind, 'pre_restore')
  await rejects(api('backup_import', { p_file: file, p_pass: 'wrong-password' }), /암호/)
  const imp = await api('backup_import', { p_file: file, p_pass: 'santamin-2027!' }); await api('backup_restore', { p_id: imp, p_confirm: '복구합니다' }); assert.deepEqual(await sum(), s0)
  await mk({}); await join(await ev({}), keep) // 복구 후에도 새 등록 가능
})
test('자동 작업은 하루 한 번, 30일 지난 백업 삭제', async () => {
  await db.q(`update app_settings set last_job_on=null; update backups set created_at = now() - interval '31 days'`)
  await db.q('select app.daily_job()'); await db.q('select app.daily_job()'); assert.equal((await db.q('select 1 from backups')).length, 1)
})
test('최고 관리자 이관: 최근 로그인 필요, 단 한 명 유지, 계정 분실 복구', async () => {
  const id = (await api('staff_list')).find(s => s.email === 'staff@gmail.com').id
  await db.q(`update auth.users set last_sign_in_at = now() - interval '6 minutes'`); await rejects(api('staff_transfer', { p_id: id }), /다시 로그인/)
  await db.q(`update auth.users set last_sign_in_at = now()`); await api('staff_transfer', { p_id: id })
  await rejects(api('backup_list'), /최고 관리자/); await sapi('backup_list')
  await db.q(`select app.setup_owner('owner@gmail.com','시완')`); await api('backup_list'); assert.equal((await db.q(`select 1 from staff where role='owner'`)).length, 1)
})
test('규모: 회원 500명, 5년치 일정', async () => {
  await db.q(`with m as (insert into members(nickname,birth_year,gender,sido,sigungu,joined_on) select 'L'||g,1990,'남','경기도','수원시','2025-01-01' from generate_series(1,500) g returning id)
    insert into member_periods(member_id,kind,start_on) select id,'legacy','2027-01-01' from m`)
  await db.q(`with e as (insert into events(title,type,start_on,place) select 'E'||g,'산행',date '2027-01-02'+g*7,'산' from generate_series(1,260) g returning id)
    insert into attendances(event_id,member_id,created_by) select e.id,m.id,'t' from e, lateral (select id from members where nickname like 'L%' order by md5(id::text||e.id::text) limit 30) m`)
  await db.q('analyze'); await db.day('2031-06-01')
  for (const [f, a] of [['members_list', {}], ['quarter_report', { p_year: 2030 }], ['dashboard', {}]]) { const t = performance.now(); await api(f, a); const ms = performance.now() - t; console.log(f, ms.toFixed(0) + 'ms'); assert.ok(ms < 2000) }
})
