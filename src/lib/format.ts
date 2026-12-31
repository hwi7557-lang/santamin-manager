import type { Ev, Kind } from '../types'
export const phoneFmt = (p: string | null) => !p ? '' : p.length === 11 ? `${p.slice(0, 3)}-${p.slice(3, 7)}-${p.slice(7)}` : p.startsWith('02') ? `02-${p.slice(2, -4)}-${p.slice(-4)}` : `${p.slice(0, 3)}-${p.slice(3, -4)}-${p.slice(-4)}`
const DOW = '일월화수목금토'
export const dow = (d: string) => DOW[new Date(d + 'T00:00:00Z').getUTCDay()]
export const dateFmt = (d: string | null) => d ? `${d.replaceAll('-', '.')}` : ''
export const dateDow = (d: string) => `${dateFmt(d)} (${dow(d)})`
export const dtFmt = (iso: string | null) => iso ? new Intl.DateTimeFormat('ko-KR', { timeZone: 'Asia/Seoul', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit', hour12: false }).format(new Date(iso)) : ''
export const memberNo = (n: number) => `M-${String(n).padStart(4, '0')}`
export const quarterOf = (d: string) => Math.floor((+d.slice(5, 7) - 1) / 3) + 1
export const qKey = (y: number, q: number) => `${y}Q${q}`
export const KIND: Record<Kind, string> = { legacy: '기존', new: '신입', return: '복귀', rejoin: '재가입' }
export const STATUS = { active: '활동 중', dormant: '휴면', withdrawn: '탈퇴' } as const
export const evWhen = (e: Pick<Ev, 'start_on' | 'end_on' | 'start_time'> & { end_time?: string | null }) =>
  dateDow(e.start_on) + (e.end_on && e.end_on !== e.start_on ? ` ~ ${dateDow(e.end_on)}` : '') + (e.start_time ? ` ${e.start_time.slice(0, 5)}` : '') + (e.end_time ? `~${e.end_time.slice(0, 5)}` : '')
export const REASONS = ['본인 요청', '장기 미활동', '분기 참석 기준 미충족', '신입 또는 복귀 첫 참석 기한 초과', '개인 사정', '운영진 판단', '기타']
export const dday = (n: number) => n > 0 ? `${n}일 남음` : n === 0 ? '오늘까지' : `${-n}일 지남`
