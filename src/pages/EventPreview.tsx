import { useEffect, useRef, useState, type MouseEvent } from 'react'
import { useStore } from '../store'
import { rpc } from '../lib/api'
import type { Ev } from '../types'

type Names = { member_id: string; nickname: string; status: string }[]
const MAX = 40
/** 일정에 마우스를 잠시 올리면 참석자를 미리 보여준다. 전화번호는 내려받지 않는다. */
export function usePreview() {
  const { rev } = useStore(), [at, setAt] = useState<{ e: Ev; x: number; y: number } | null>(null), [names, setNames] = useState<Record<string, Names | 'error'>>({}), timer = useRef<ReturnType<typeof setTimeout>>(undefined)
  useEffect(() => { setNames({}); setAt(null) }, [rev])
  useEffect(() => {
    const hide = () => { clearTimeout(timer.current); setAt(null) }
    window.addEventListener('scroll', hide, true)
    return () => { clearTimeout(timer.current); window.removeEventListener('scroll', hide, true) }
  }, [])
  const id = at?.e.id, need = !!id && !names[id]
  useEffect(() => {
    if (!need) return
    let live = true
    rpc<Names>('event_attendees', { p_id: id }).then(r => live && setNames(n => ({ ...n, [id!]: r.filter(x => x.status === 'active') }))).catch(() => live && setNames(n => ({ ...n, [id!]: 'error' })))
    return () => { live = false }
  }, [id, need])
  const off = () => { clearTimeout(timer.current); setAt(null) }
  const on = (e: Ev) => ({
    onMouseEnter: (m: MouseEvent) => { const x = m.clientX, y = m.clientY; clearTimeout(timer.current); timer.current = setTimeout(() => setAt({ e, x, y }), 250) },
    onMouseLeave: off, onMouseDown: off,
  })
  const list = id ? names[id] : undefined, right = at ? at.x + 356 > window.innerWidth : false, up = at ? at.y > window.innerHeight * 0.55 : false
  const view = at && <div className="peek" role="tooltip" style={{ left: right ? undefined : at.x + 16, right: right ? window.innerWidth - at.x + 16 : undefined, top: up ? undefined : at.y + 16, bottom: up ? window.innerHeight - at.y + 12 : undefined }}>
    <b>{at.e.title}</b>{at.e.host && <div className="small">벙주 {at.e.host}</div>}
    <div className="sub small" style={{ marginTop: 6 }}>참석 신청 {Array.isArray(list) ? list.length : at.e.count}명</div>
    <div className="small">{!list ? '불러오는 중입니다.' : list === 'error' ? '참석자를 불러오지 못했습니다.' : !list.length ? '등록된 참석자가 없습니다.' : list.slice(0, MAX).map(x => x.nickname).join(', ') + (list.length > MAX ? ` 외 ${list.length - MAX}명` : '')}</div></div>
  return { on, view }
}
