import { createContext, useCallback, useContext, useEffect, useRef, useState, type ReactNode } from 'react'
import type { Ev, Member, Session } from './types'
import { ApiError, rpc, watchChanges } from './lib/api'

export type Page = 'dashboard' | 'members' | 'events' | 'settings'
export interface MemberFilter { status?: string; code?: string }
interface Store {
  session: Session; members: Member[]; events: Ev[]; rev: number; isOwner: boolean
  refresh: () => Promise<void>; toast: (s: string) => void; go: (p: Page, f?: MemberFilter) => void; filter: MemberFilter | undefined
  openMember: (id: string | null) => void; memberId: string | null; openEvent: (id: string | null) => void; eventId: string | null
}
const Ctx = createContext<Store | null>(null)
export const useStore = () => useContext(Ctx)!
export const problem = (e: unknown) => { if (e instanceof ApiError && (e.code === 'OFFLINE' || e.code === 'NOT_STAFF')) window.dispatchEvent(new CustomEvent('api-problem', { detail: e })) }

export function StoreProvider({ session: s0, children, page, setPage }: { session: Session; children: (p: Page) => ReactNode; page: Page; setPage: (p: Page) => void }) {
  const [session, setSession] = useState(s0), [data, setData] = useState<{ members: Member[]; events: Ev[]; rev: number } | null>(null), [msg, setMsg] = useState(''), [loadErr, setLoadErr] = useState('')
  const [filter, setFilter] = useState<MemberFilter>(), [memberId, openMember] = useState<string | null>(null), [eventId, openEvent] = useState<string | null>(null)
  const seq = useRef(0)
  const refresh = useCallback(async () => {
    const n = ++seq.current
    try {
      const [s, members, events] = await Promise.all([rpc<Session>('session_start'), rpc<Member[]>('members_list'), rpc<Ev[]>('events_list')])
      if (n === seq.current) { setSession(s); setData(d => ({ members, events, rev: (d?.rev ?? 0) + 1 })); setLoadErr('') }
    } catch (e) { problem(e); if (n === seq.current) setLoadErr(e instanceof Error ? e.message : '불러오지 못했습니다.') }
  }, [])
  useEffect(() => { void refresh(); return watchChanges(() => void refresh()) }, [refresh])
  useEffect(() => { // 자정이 지나면 상태를 다시 계산
    const t = setInterval(() => { const now = new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Seoul' }).format(new Date()); if (now !== day.current) { day.current = now; void refresh() } }, 60_000)
    return () => clearInterval(t)
  }, [refresh])
  const day = useRef(new Intl.DateTimeFormat('sv-SE', { timeZone: 'Asia/Seoul' }).format(new Date()))
  useEffect(() => { if (!msg) return; const t = setTimeout(() => setMsg(''), 3500); return () => clearTimeout(t) }, [msg])
  if (!data) return <div className="center">{loadErr ? <div className="card gate"><p>{loadErr}</p><button className="btn prim" onClick={() => void refresh()}>다시 시도</button></div> : <p className="sub">회원과 일정을 불러오는 중입니다.</p>}</div>
  return <Ctx.Provider value={{ session, ...data, isOwner: session.me.role === 'owner', refresh, toast: setMsg, go: (p, f) => { setFilter(f); setPage(p) }, filter, openMember, memberId, openEvent, eventId }}>
    {children(page)}{msg && <div className="toast" role="status">{msg}</div>}
  </Ctx.Provider>
}
/** rev가 바뀔 때마다 다시 불러오는 조회 */
export function useQuery<T>(fn: string, args: Record<string, unknown> = {}, on = true): { data: T | null; error: string } {
  const { rev } = useStore(), [st, set] = useState<{ data: T | null; error: string }>({ data: null, error: '' }), key = JSON.stringify(args)
  useEffect(() => {
    if (!on) return
    let live = true
    rpc<T>(fn, JSON.parse(key)).then(data => live && set({ data, error: '' })).catch(e => { problem(e); if (live) set(s => ({ ...s, error: e.message })) })
    return () => { live = false }
  }, [fn, key, rev, on])
  return st
}
