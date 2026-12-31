import { expect, test } from 'vitest'
import { hangulIncludes } from './hangul'
import { buildMatrix, buildRoster, buildTemplate, normDate, normPhone, normRegion, parseMembers } from './excel'
import { decodeConn, encodeConn, validConn } from './api'
import { firstOf, firstVisitList } from './firstVisit'
import { evWhen, phoneFmt } from './format'

test('초성 검색', () => {
  for (const [t, q, r] of [['시완', 'ㅅㅇ', true], ['시완', '시ㅇ', true], ['시완', '시와', true], ['시완', 'ㅇㅅ', false], ['산타 민', '타민', true], ['꽃님', 'ㄱㄴ', false], ['Kim산', 'kimㅅ', true], ['시완', '', true], ['김시완', 'ㅅㅇ', true]] as const) expect(hangulIncludes(t, q), `${t}/${q}`).toBe(r)
})
test('엑셀 값 정리', () => {
  expect(normDate('2026.1.5')).toBe('2026-01-05'); expect(normDate('2026년 1월 5일')).toBe('2026-01-05'); expect(normDate('20260105')).toBe('2026-01-05'); expect(normDate('46027')).toBe('2026-01-05'); expect(normDate('2026-02-30')).toBe('2026-02-30')
  expect(normPhone('1012345678')).toBe('01012345678'); expect(normPhone('010-1234-5678')).toBe('01012345678'); expect(normPhone('')).toBe('')
  expect(normRegion('서울', '강남')).toEqual(['서울특별시', '강남구']); expect(normRegion('경기', '수원시 영통구')).toEqual(['경기도', '수원시']); expect(normRegion('광주광역시', '북구')).toEqual(['전남광주통합특별시', '북구']); expect(normRegion('인천', '서구')).toEqual(['인천광역시', '서구'])
  expect(phoneFmt('01012345678')).toBe('010-1234-5678'); expect(phoneFmt('021234567')).toBe('02-123-4567'); expect(phoneFmt('0311234567')).toBe('031-123-4567')
})
test('양식에 입력해 다시 읽기', async () => {
  const wb = await buildTemplate(), ws = wb.getWorksheet('회원 등록')!
  ws.getRow(2).getCell(1).value = '시완'; ws.getRow(2).getCell(2).value = 1990; ws.getRow(2).getCell(3).value = '남'; ws.getRow(2).getCell(4).value = '서울특별시'; ws.getRow(2).getCell(5).value = '강남구'; ws.getRow(2).getCell(6).value = new Date('2026-01-31T00:00:00Z')
  const rows = await parseMembers(await wb.xlsx.writeBuffer() as ArrayBuffer)
  expect(rows).toHaveLength(1); expect(rows[0]).toMatchObject({ row: 2, nickname: '시완', birth_year: '1990', gender: '남', sido: '서울특별시', sigungu: '강남구', joined_on: '2026-01-31', phone: '' })
  await expect(parseMembers(new TextEncoder().encode('x').buffer as ArrayBuffer)).rejects.toThrow(/열 수 없습니다/)
})
test('필수 항목만 있는 엑셀', async () => {
  const X = (await import('exceljs')).default, wb = new X.Workbook(), ws = wb.addWorksheet('회원 등록'); ws.addRows([['닉네임', '출생년도', '성별'], ['시완', 1990, '남']])
  expect((await parseMembers(await wb.xlsx.writeBuffer() as ArrayBuffer))[0]).toMatchObject({ nickname: '시완', sido: '', sigungu: '', joined_on: '', phone: '' })
})
test('명부와 통합 출석표: 취소 구분, 수식 주입 방지', async () => {
  const m = { id: 'm', no: 1, nickname: '=1+1', counts: { '2027Q1': 1 }, status: 'active', kind: 'new', color: 'green', label: '충족', note: null, registered_at: '2027-01-01T00:00:00Z', phone: null } as never
  const ev = (id: string, status: string) => ({ id, title: id, type: '산행', start_on: '2027-01-02', status }) as never
  const at = (e: string, status: string, valid: boolean) => ({ member_id: 'm', event_id: e, status, valid })
  const row = (await buildMatrix([m], [ev('a', 'active'), ev('b', 'active'), ev('c', 'cancelled')], [at('a', 'active', true), at('b', 'cancelled', false), at('c', 'active', false)], 2027)).worksheets[0].getRow(2)
  expect([4, 8, 9, 10].map(i => row.getCell(i).value)).toEqual([1, '○', '참석 취소', '일정 취소'])
  expect((await buildRoster([m])).worksheets[0].getCell('B2').value).toBe('=1+1')
})
test('서버 연결 코드', () => {
  const c = { url: 'https://abcd.supabase.co', key: 'sb_publishable_abcdefghijkl' }
  expect(decodeConn(encodeConn(c))).toEqual(c); expect(decodeConn('zz')).toBeNull(); expect(validConn({ ...c, key: 'sb_secret_abcdefghijklmnop' })).toBeNull(); expect(validConn({ ...c, url: 'http://evil.com' })).toBeNull()
  for (const url of [c.url + '/rest/v1/', 'abcd.supabase.co', `NEXT_PUBLIC_SUPABASE_URL="${c.url}"`, ' ' + c.url + '/ ']) expect(validConn({ url, key: `KEY="${c.key}"` })).toEqual(c)
  expect(validConn({ ...c, url: 'https://supabase.com/dashboard/project/abcdefghijklmnopqrst/settings' })?.url).toBe('https://abcdefghijklmnopqrst.supabase.co'); expect(validConn({ ...c, url: 'https://abcd.supabase.co.evil.com' })).toBeNull(); expect(validConn({ ...c, key: '' })).toBeNull()
  expect(validConn({ ...c, key: `eyJh.${btoa('{"role":"service_role"}')}.x` })).toBeNull()
})
test('일정 기간 표시', () => { expect(evWhen({ start_on: '2027-01-02', end_on: '2027-01-03', start_time: '09:00:00' })).toBe('2027.01.02 (토) ~ 2027.01.03 (일) 09:00') })
test('첫 참석 전 회원 목록', () => {
  const m = (id: string, o = {}) => ({ id, no: 1, status: 'active', kind: 'new', onboarding: true, start_on: '2027-01-10', deadline: '2027-02-10', counts: {}, ...o }) as never
  const ids = (today: string, first = {}, o = {}) => firstVisitList([m('a', o)], first, today).map(x => x.left)
  expect(ids('2027-01-10')).toEqual([31]); expect(ids('2027-03-10')).toEqual([-28]); expect(ids('2027-01-20', { a: '2027-01-20' })).toHaveLength(1); expect(ids('2027-01-21', { a: '2027-01-20' })).toHaveLength(0)
  for (const o of [{ kind: 'legacy' }, { status: 'dormant' }, { onboarding: false }]) expect(ids('2027-01-20', {}, o)).toHaveLength(0)
  expect(firstOf(m('a', { kind: 'return', start_on: '2027-05-20' }), [{ start_on: '2027-05-03', valid: true }, { start_on: '2027-06-05', valid: true }, { start_on: '2027-05-25', valid: false }])).toBe('2027-06-05')
})
