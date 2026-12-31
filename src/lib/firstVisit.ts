import type { Member } from '../types'
export interface Waiting { m: Member; first: string | null; left: number }
const days = (a: string, b: string) => Math.round((Date.parse(a) - Date.parse(b)) / 864e5)
/** 아직 첫 참석을 하지 않은 신입·복귀·재가입 회원. 신청만 한 회원은 참석일 다음 날 빠진다. first: 회원별 첫 유효 일정일 */
export function firstVisitList(members: Member[], first: Record<string, string>, today: string): Waiting[] {
  return candidates(members).map(m => ({ m, first: first[m.id] ?? null, left: days(m.deadline!, today) }))
    .filter(x => !x.first || x.first >= today).sort((a, b) => a.left - b.left || a.m.no - b.m.no)
}
export const candidates = (members: Member[]) => members.filter(m => m.status === 'active' && m.kind !== 'legacy' && m.onboarding && !!m.deadline)
/** 이번 활동 기간의 첫 유효 일정일 */
export const firstOf = (m: Member, at: { start_on: string; valid: boolean }[]) => at.filter(a => a.valid && a.start_on >= m.start_on).map(a => a.start_on).sort()[0]
