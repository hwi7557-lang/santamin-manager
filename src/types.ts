export type Color = 'green' | 'yellow' | 'red' | 'gray'
export type Kind = 'legacy' | 'new' | 'return' | 'rejoin'
export interface Me { id: string; name: string; email: string; role: 'owner' | 'staff' }
export interface Session { me: Me; today: string; intro_on: string; warn_days: number; server?: number }
export interface Member {
  id: string; no: number; nickname: string; birth_year: number | null; gender: '남' | '여' | null; sido: string | null; sigungu: string | null; phone: string | null
  joined_on: string | null; registered_at: string; status: 'active' | 'dormant' | 'withdrawn'; withdrawn_on: string | null; anonymized: boolean; version: number
  counts: Record<string, number>; q_count: number; last_on: string | null
  kind: Kind; start_on: string; deadline: string | null; onboarding: boolean; met: boolean
  code: string; color: Color; label: string; note: string | null; days_left: number | null
}
export type EventType = '정모' | '산행' | '기타'
export interface Ev {
  id: string; title: string; type: EventType; start_on: string; end_on: string | null; start_time: string | null; end_time: string | null
  place: string; description: string | null; status: 'active' | 'cancelled'; cancel_reason: string | null; version: number; count: number; host_id?: string | null; host?: string | null
}
export interface Duplicate { id: string; no: number; nickname: string; birth_year: number; gender: string; joined_on: string | null; phone: string | null; status: Member['status']; why: string[] }
export interface MemberInput { id?: string; nickname: string; birth_year: string | number; gender: string; sido: string; sigungu: string; phone: string; joined_on: string }
