import { useEffect, useId, useRef, useState, type ReactNode } from 'react'
import { X } from 'lucide-react'
import type { Color } from './types'
import { REASONS } from './lib/format'
import { ApiError } from './lib/api'

export const Badge = ({ color, children }: { color: Color; children: ReactNode }) => <span className={`badge ${color}`}>{children}</span>
export const State = ({ m }: { m: { color: Color; label: string; note: string | null } }) => <span className="row nowrap" style={{ flexWrap: 'nowrap' }}><Badge color={m.color}>{m.label}</Badge>{m.note && <span className="sub small">{m.note}</span>}</span>
export const Empty = ({ children }: { children: ReactNode }) => <div className="empty">{children}</div>
export const Field = ({ label, optional, error, children, span }: { label: string; optional?: boolean; error?: string; children: ReactNode; span?: boolean }) =>
  <label className={'f' + (span ? ' span2' : '')}><span>{label} {optional && <i>(선택)</i>}</span>{children}{error && <span className="err">{error}</span>}</label>

export function Modal({ title, width, onClose, children, footer, busy, outside }: { title: ReactNode; width?: number; onClose: () => void; children: ReactNode; footer?: ReactNode; busy?: boolean; /** 바깥을 눌러 닫기. 입력 중인 내용이 없는 조회 창에만 쓴다 */ outside?: boolean }) {
  const ref = useRef<HTMLDivElement>(null), id = useId(), down = useRef(false), close = useRef(onClose); close.current = busy ? () => {} : onClose
  useEffect(() => {
    const prev = document.activeElement as HTMLElement | null, el = ref.current!
    ;(el.querySelector<HTMLElement>('.body input:not([type=checkbox]),.body select,.body textarea') ?? el).focus()
    const key = (e: KeyboardEvent) => {
      if ([...document.querySelectorAll('.modal')].at(-1) !== el) return
      if (e.key === 'Escape') close.current()
      if (e.key === 'Tab') {
        const f = [...el.querySelectorAll<HTMLElement>('button,input,select,textarea,a[href]')].filter(x => !x.hasAttribute('disabled'))
        if (!f.length) return
        if (e.shiftKey && document.activeElement === f[0]) { e.preventDefault(); f.at(-1)!.focus() } else if (!e.shiftKey && document.activeElement === f.at(-1)) { e.preventDefault(); f[0].focus() }
      }
    }
    document.addEventListener('keydown', key)
    return () => { document.removeEventListener('keydown', key); prev?.focus?.() }
  }, [])
  return <div className="shade" onMouseDown={e => { down.current = e.target === e.currentTarget }} onClick={e => { if (outside && down.current && e.target === e.currentTarget) close.current() }}><div className="modal" role="dialog" aria-modal="true" aria-labelledby={id} tabIndex={-1} ref={ref} style={{ ['--w' as string]: `${width ?? 520}px` }}>
    <header><h2 id={id}>{title}</h2><button className="btn ghost icon right" aria-label="닫기" onClick={() => close.current()}><X size={18} /></button></header>
    <div className="body">{children}</div>{footer && <footer>{footer}</footer>}
  </div></div>
}

/** 저장 중 중복 클릭을 막고 오류 문구를 화면에 남긴다 */
export function useAction() {
  const [busy, setBusy] = useState(false), [error, setError] = useState(''), lock = useRef(false)
  const run = async (f: () => Promise<void>) => {
    if (lock.current) return
    lock.current = true; setBusy(true); setError('')
    try { await f() } catch (e) {
      setError(e instanceof Error ? e.message : '처리하지 못했습니다.')
      if (e instanceof ApiError && (e.code === 'NOT_STAFF' || e.code === 'OFFLINE')) window.dispatchEvent(new CustomEvent('api-problem', { detail: e }))
    } finally { lock.current = false; setBusy(false) }
  }
  return { busy, error, run, setError }
}
export const ErrorNote = ({ text }: { text: string }) => text ? <p className="notice red" role="alert">{text}</p> : null

export function ReasonDialog({ title, body, confirm, risk, date, onSubmit, onClose, children }: { title: string; body: ReactNode; confirm: string; risk?: boolean; date?: { label: string; value: string; max: string }; onSubmit: (reason: string, memo: string, date: string) => Promise<void>; onClose: () => void; children?: ReactNode }) {
  const [reason, setReason] = useState(''), [memo, setMemo] = useState(''), [d, setD] = useState(date?.value ?? ''), a = useAction()
  return <Modal title={title} onClose={onClose} busy={a.busy} footer={<><button className="btn" onClick={onClose} disabled={a.busy}>닫기</button><button className={'btn ' + (risk ? 'risk' : 'prim')} disabled={!reason || a.busy || (!!date && !d)} onClick={() => a.run(() => onSubmit(reason, memo, d))}>{a.busy ? '처리 중' : confirm}</button></>}>
    <div className="gap"><div>{body}</div>
      {date && <Field label={date.label}><input type="date" value={d} max={date.max} onChange={e => setD(e.target.value)} /></Field>}{children}
      <Field label="변경 사유"><select value={reason} onChange={e => setReason(e.target.value)}><option value="">선택하세요</option>{REASONS.map(r => <option key={r}>{r}</option>)}</select></Field>
      <Field label="메모" optional><textarea value={memo} maxLength={500} onChange={e => setMemo(e.target.value)} /></Field><ErrorNote text={a.error} /></div>
  </Modal>
}
