import type { Ev, Member, MemberInput } from '../types'
import { dateFmt, KIND, memberNo, phoneFmt, STATUS } from './format'
import { REGIONS } from './regions'
import { saveFile } from './platform'
import type { Workbook, Worksheet, CellValue } from 'exceljs'

const lib = async () => (await import('exceljs')).default
export const COLS = ['닉네임', '출생년도', '성별', '시·도', '시·군·구', '실제 가입일', '전화번호'] as const

// '='로 시작하는 닉네임 등이 수식으로 실행되지 않도록 항상 글자로 넣는다 (exceljs는 문자열을 수식으로 바꾸지 않음)
function head(ws: Worksheet, widths: number[]) {
  widths.forEach((w, i) => { ws.getColumn(i + 1).width = w })
  const r = ws.getRow(1); r.font = { bold: true }; r.height = 22; r.alignment = { vertical: 'middle' }
  r.eachCell(c => { c.fill = { type: 'pattern', pattern: 'solid', fgColor: { argb: 'FFEDEEF0' } }; c.border = { bottom: { style: 'thin', color: { argb: 'FFB5B8BE' } } } })
  ws.views = [{ state: 'frozen', ySplit: 1 }]
}
const out = async (wb: Workbook, name: string) => saveFile(name, new Uint8Array(await wb.xlsx.writeBuffer() as ArrayBuffer))

export async function buildTemplate(): Promise<Workbook> {
  const X = await lib(), wb = new X.Workbook()
  const ws = wb.addWorksheet('회원 등록'); ws.addRow([...COLS]); head(ws, [20, 12, 8, 22, 16, 16, 18])
  const rg = wb.addWorksheet('지역 목록'), names = Object.keys(REGIONS)
  names.forEach((s, i) => { rg.getCell(1, i + 1).value = s; REGIONS[s].forEach((g, k) => { rg.getCell(k + 2, i + 1).value = g }) })
  head(rg, names.map(() => 20))
  const last = rg.getColumn(names.length).letter
  for (let r = 2; r <= 501; r++) {
    ws.getCell(r, 3).dataValidation = { type: 'list', allowBlank: true, formulae: ['"남,여"'], showErrorMessage: true, error: '남 또는 여를 선택하세요.' }
    ws.getCell(r, 4).dataValidation = { type: 'list', allowBlank: true, formulae: [`'지역 목록'!$A$1:$${last}$1`], showErrorMessage: true, error: '목록에서 선택하세요.' }
    ws.getCell(r, 5).dataValidation = { type: 'list', allowBlank: true, formulae: [`OFFSET('지역 목록'!$A$2,0,MATCH($D${r},'지역 목록'!$A$1:$${last}$1,0)-1,COUNTA(OFFSET('지역 목록'!$A$2,0,MATCH($D${r},'지역 목록'!$A$1:$${last}$1,0)-1,40,1)),1)`] }
    ws.getCell(r, 6).numFmt = 'yyyy-mm-dd'; ws.getCell(r, 7).numFmt = '@'
  }
  const g = wb.addWorksheet('작성 방법')
  g.addRows([['항목', '필수', '작성 방법'], ['닉네임', '필수', '카카오톡 오픈채팅방 닉네임'], ['출생년도', '필수', '4자리 숫자. 예: 1990'], ['성별', '필수', '남 또는 여'], ['시·도', '선택', '목록에서 선택'],
    ['시·군·구', '선택', '시·도를 먼저 고른 뒤 목록에서 선택'], ['실제 가입일', '선택', '오픈채팅방에 가입한 날짜. 예: 2026-01-31. 비우면 기존 회원으로 등록'], ['전화번호', '선택', '없으면 비워 둡니다']])
  head(g, [16, 8, 56])
  return wb
}
export const downloadTemplate = async () => out(await buildTemplate(), 'SANTAMIN 회원등록 양식.xlsx')

const text = (v: CellValue): string => {
  if (v == null) return ''
  if (typeof v === 'object') {
    if (v instanceof Date) return v.toISOString().slice(0, 10)
    if ('result' in v) return text(v.result as CellValue)
    if ('richText' in v) return v.richText.map(t => t.text).join('')
    if ('text' in v) return String(v.text)
    return ''
  }
  return String(v).trim()
}
const SIDO: Record<string, string> = { 충북: '충청북도', 충남: '충청남도', 경북: '경상북도', 경남: '경상남도', 전북: '전북특별자치도', 전라북도: '전북특별자치도', 강원: '강원특별자치도', 강원도: '강원특별자치도',
  전남: '전남광주통합특별시', 전라남도: '전남광주통합특별시', 광주: '전남광주통합특별시', 광주광역시: '전남광주통합특별시', 제주도: '제주특별자치도', 세종시: '세종특별자치시' }
export function normRegion(sido: string, sigungu: string): [string, string] {
  let s = sido.replace(/\s/g, ''), g = sigungu.trim()
  s = SIDO[s] ?? Object.keys(REGIONS).find(k => k === s || (s.length >= 2 && k.startsWith(s))) ?? s
  if (s === '세종특별자치시') g = '세종시'
  const list = REGIONS[s] ?? []
  if (!list.includes(g)) g = list.find(x => x === g.split(' ')[0]) ?? list.find(x => x.slice(0, -1) === g && x.length > 2) ?? g
  return [s, g]
}
export function normDate(v: string): string {
  if (/^\d{5}$/.test(v)) return new Date(Date.UTC(1899, 11, 30) + +v * 864e5).toISOString().slice(0, 10) // 엑셀 날짜 숫자
  const m = v.match(/^(\d{4})\s*[-./년]?\s*(\d{1,2})\s*[-./월]?\s*(\d{1,2})\s*[일.]?$/)
  if (!m) return v
  const d = `${m[1]}-${m[2].padStart(2, '0')}-${m[3].padStart(2, '0')}`, t = new Date(d + 'T00:00:00Z')
  return !isNaN(+t) && t.toISOString().slice(0, 10) === d ? d : v
}
export const normPhone = (v: string) => { const d = v.replace(/\D/g, ''); return /^1[016789]\d{7,8}$/.test(d) ? '0' + d : d || (v ? v : '') } // 앞자리 0이 사라진 번호 복원
export type ImportRow = MemberInput & { id: string; row: number }

export async function parseMembers(buf: ArrayBuffer): Promise<ImportRow[]> {
  const X = await lib(), wb = new X.Workbook()
  try { await wb.xlsx.load(buf) } catch { throw new Error('엑셀(.xlsx) 파일을 열 수 없습니다. 전용 양식으로 다시 저장하세요.') }
  const ws = wb.getWorksheet('회원 등록') ?? wb.worksheets[0]
  if (!ws) throw new Error('엑셀 파일에 시트가 없습니다.')
  const key = (s: string) => s.replace(/[\s·*]/g, ''), idx: Record<string, number> = {}
  ws.getRow(1).eachCell((c, i) => { idx[key(text(c.value))] = i })
  const miss = COLS.slice(0, 3).filter(c => !idx[key(c)])
  if (miss.length) throw new Error(`전용 양식이 아닙니다. 첫 줄에 없는 항목: ${miss.join(', ')}`)
  const rows: ImportRow[] = []
  ws.eachRow((r, n) => {
    if (n === 1) return
    const f = (c: string) => idx[key(c)] ? text(r.getCell(idx[key(c)]).value) : ''
    const v = COLS.map(f); if (v.every(x => !x)) return
    const [sido, sigungu] = normRegion(v[3], v[4])
    rows.push({ id: crypto.randomUUID(), row: n, nickname: v[0], birth_year: v[1].replace(/년$/, ''), gender: ({ 남자: '남', 남성: '남', 여자: '여', 여성: '여' } as Record<string, string>)[v[2]] ?? v[2], sido, sigungu, joined_on: normDate(v[5]), phone: normPhone(v[6]) })
  })
  return rows
}

export async function buildRoster(ms: Member[]): Promise<Workbook> {
  const X = await lib(), wb = new X.Workbook(), ws = wb.addWorksheet('회원 명부')
  ws.addRow(['회원 ID', '닉네임', '출생년도', '성별', '시·도', '시·군·구', '연락처', '실제 가입일', '구분', '회원 상태', '활동 기준', '이번 분기 참석', '최근 참석일', '프로그램 등록일'])
  for (const m of ms) ws.addRow([memberNo(m.no), m.nickname, m.birth_year, m.gender, m.sido, m.sigungu, phoneFmt(m.phone), m.joined_on, KIND[m.kind], m.color === 'red' ? '정리 검토 대상' : STATUS[m.status], m.label + (m.note ? ` (${m.note})` : ''), m.q_count, m.last_on, m.registered_at.slice(0, 10)])
  head(ws, [10, 20, 10, 8, 20, 14, 16, 14, 10, 16, 28, 14, 14, 16]); ws.autoFilter = { from: 'A1', to: 'N1' }
  return wb
}
export const downloadRoster = async (ms: Member[], today: string) => out(await buildRoster(ms), `SANTAMIN 회원명부 ${today}.xlsx`)

export interface HistRow { title: string; type: string; start_on: string; event_status: string; status: string; valid: boolean; created_at: string; cancelled_at: string | null; cancel_reason: string | null }
const verdict = (a: { event_status: string; status: string; valid: boolean; type: string }) => a.event_status === 'cancelled' ? '일정 취소' : a.status === 'cancelled' ? '참석 취소' : a.valid ? '참석' : a.type === '기타' ? '참석(실적 제외)' : '참석(활동 기간 외)'
export async function buildHistory(m: Member, rows: HistRow[]): Promise<Workbook> {
  const X = await lib(), wb = new X.Workbook(), ws = wb.addWorksheet('출석 이력')
  ws.addRow(['일정일', '분기', '일정명', '유형', '구분', '취소 사유'])
  for (const a of rows) { const r = ws.addRow([a.start_on, `${a.start_on.slice(0, 4)}년 ${Math.ceil(+a.start_on.slice(5, 7) / 3)}분기`, a.title, a.type, verdict(a), a.cancel_reason ?? '']); if (a.status === 'cancelled' || a.event_status === 'cancelled') r.font = { color: { argb: 'FF8A8F98' }, strike: true } }
  head(ws, [14, 16, 32, 10, 20, 24]); ws.name = `${m.nickname.replace(/[\\/?*[\]:]/g, '')}`.slice(0, 31) || '출석 이력'
  return wb
}
export const downloadHistory = async (m: Member, rows: HistRow[]) => out(await buildHistory(m, rows), `SANTAMIN 출석이력 ${m.nickname.replace(/[\\/:*?"<>|]/g, '')}.xlsx`)

export async function buildMatrix(ms: Member[], evs: Ev[], at: { member_id: string; event_id: string; status: string; valid: boolean }[], year: number): Promise<Workbook> {
  const X = await lib(), wb = new X.Workbook(), ws = wb.addWorksheet(`${year}년 출석표`), list = evs.filter(e => e.start_on.startsWith(String(year)))
  const map = new Map(at.map(a => [a.member_id + a.event_id, a]))
  ws.addRow(['회원 ID', '닉네임', '상태', '1분기', '2분기', '3분기', '4분기', ...list.map(e => `${dateFmt(e.start_on)}\n${e.title}\n(${e.status === 'cancelled' ? '취소된 일정' : e.type}${e.host ? `, 벙주 ${e.host}` : ''})`)])
  for (const m of ms) ws.addRow([memberNo(m.no), m.nickname, STATUS[m.status], ...[1, 2, 3, 4].map(q => m.counts[`${year}Q${q}`] ?? 0), ...list.map(e => { const a = map.get(m.id + e.id); return !a ? '' : a.status === 'cancelled' ? '참석 취소' : e.status === 'cancelled' ? '일정 취소' : a.valid ? '○' : '△' })])
  head(ws, [10, 20, 10, 8, 8, 8, 8, ...list.map(() => 16)])
  const h = ws.getRow(1); h.height = 52; h.alignment = { wrapText: true, vertical: 'middle', horizontal: 'center' }
  ws.views = [{ state: 'frozen', ySplit: 1, xSplit: 2 }]
  list.forEach((e, i) => { const c = ws.getColumn(8 + i); c.alignment = { horizontal: 'center', wrapText: true, vertical: 'middle' }; if (e.status === 'cancelled') c.eachCell(x => { x.font = { color: { argb: 'FF8A8F98' }, italic: true } }) })
  const l = wb.addWorksheet('표시 설명'); l.addRows([['표시', '뜻'], ['○', '분기 실적으로 인정된 참석'], ['△', '참석했지만 실적 제외 (기타 일정 또는 활동 기간 밖)'], ['참석 취소', '참석 신청을 취소한 기록'], ['일정 취소', '일정 자체가 취소됨']]); head(l, [14, 50])
  return wb
}
export const downloadMatrix = async (...a: Parameters<typeof buildMatrix>) => out(await buildMatrix(...a), `SANTAMIN 통합출석표 ${a[3]}년.xlsx`)
