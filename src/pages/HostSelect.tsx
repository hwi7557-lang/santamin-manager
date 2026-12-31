import { useId, useMemo, useRef, useState } from 'react'
import { X } from 'lucide-react'
import { useStore } from '../store'
import { hangulIncludes } from '../lib/hangul'

/** 닉네임·초성으로 찾아 한 명을 고른다 */
export function HostSelect({ value, date, onChange }: { value: string; date: string; onChange: (id: string) => void }) {
  const { members } = useStore(), [q, setQ] = useState(''), [open, setOpen] = useState(false), [i, setI] = useState(0), lid = useId(), box = useRef<HTMLDivElement>(null)
  const cur = members.find(m => m.id === value)
  const list = useMemo(() => members.filter(m => m.status === 'active' && (!date || m.start_on <= date) && hangulIncludes(m.nickname, q)).sort((a, b) => a.nickname.localeCompare(b.nickname, 'ko')), [members, date, q])
  const pick = (id: string) => { onChange(id); setOpen(false); setQ('') }, move = (n: number) => { setOpen(true); setI(n); requestAnimationFrame(() => box.current?.querySelector('[aria-selected=true]')?.scrollIntoView({ block: 'nearest' })) }
  return <div className="combo" ref={box}>
    <input role="combobox" aria-expanded={open} aria-controls={lid} aria-autocomplete="list" autoComplete="off" placeholder="닉네임, 초성으로 검색" value={open ? q : cur?.nickname ?? ''}
      onFocus={() => { setQ(''); setI(0) }} onClick={() => setOpen(true)} onBlur={() => { setOpen(false); setQ('') }} onChange={e => { setQ(e.target.value); setI(0); setOpen(true) }}
      onKeyDown={e => {
        if (e.nativeEvent.isComposing) return
        if (e.key === 'ArrowDown') { e.preventDefault(); move(open ? Math.min(i + 1, list.length - 1) : 0) }
        else if (e.key === 'ArrowUp') { e.preventDefault(); move(Math.max(i - 1, 0)) }
        else if (e.key === 'Enter' && open) { e.preventDefault(); if (list[i]) pick(list[i].id) }
        else if (e.key === 'Escape' && open) { e.stopPropagation(); setOpen(false); setQ('') }
      }} />
    {cur && !open && <button type="button" className="btn ghost icon" aria-label="벙주 지우기" onClick={e => { e.preventDefault(); onChange('') }}><X size={15} /></button>}
    {open && <ul id={lid} role="listbox" aria-label="벙주">{list.length === 0 ? <li className="sub">{date ? '검색 결과가 없습니다. 일정 날짜에 활동 중인 회원만 나옵니다.' : '검색 결과가 없습니다.'}</li> : list.map((m, k) => <li key={m.id} role="option" aria-selected={k === i} onMouseEnter={() => setI(k)} onMouseDown={e => { e.preventDefault(); pick(m.id) }}>{m.nickname}{m.id === value && <span className="tag">현재</span>}</li>)}</ul>}
  </div>
}
