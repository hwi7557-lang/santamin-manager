import { Empty, ErrorNote } from '../ui'
import { useQuery, useStore } from '../store'
import { FirstVisitCard } from './FirstVisitCard'
import { usePreview } from './EventPreview'
import { dateDow, dateFmt, dtFmt, evWhen, quarterOf } from '../lib/format'
import type { Ev } from '../types'

interface Dash {
  counts: { total: number; active: number; review: number; dormant: number; withdrawn: number }; quarter: { active: number; met: number; unmet: number; waiting: number; attended: number }
  recent: { id: string; nickname: string; joined_on: string | null; sido: string | null; sigungu: string | null }[]; events: Ev[]; last_backup: string | null
}
export function Dashboard() {
  const { session, go, openMember, openEvent, isOwner } = useStore(), { data: d, error } = useQuery<Dash>('dashboard'), preview = usePreview()
  if (!d) return error ? <ErrorNote text={error} /> : <p className="sub">불러오는 중입니다.</p>
  const c = d.counts, q = d.quarter, started = session.today >= session.intro_on
  const stale = !d.last_backup || Date.now() - +new Date(d.last_backup) > 36 * 3600e3
  const member = (id: string) => { go('members'); openMember(id) }
  return <><div className="top"><h1>대시보드</h1><span className="sub">{dateDow(session.today)}</span></div>
    {!started && <p className="notice gray" style={{ marginBottom: 14 }}>출석 기준은 {dateFmt(session.intro_on)}부터 적용됩니다. 그전까지 회원을 미리 등록할 수 있습니다.</p>}
    {stale && isOwner && <p className="notice yellow" style={{ marginBottom: 14 }}>최근 하루 안에 만든 백업이 없습니다. 마지막 백업: {d.last_backup ? dtFmt(d.last_backup) : '없음'}. 설정의 백업에서 직접 실행하세요.</p>}
    <section className="card stats" aria-label="회원 현황">{([['전체 회원', c.total, {}, ''], ['활동 중', c.active, { status: 'active' }, ''], ['정리 검토 대상', c.review, { status: 'review' }, c.review ? 'r' : ''], ['휴면', c.dormant, { status: 'dormant' }, ''], ['탈퇴', c.withdrawn, { status: 'withdrawn' }, '']] as const).map(([n, v, f, k]) =>
      <button key={n} className={k} onClick={() => go('members', f)}><span className="sub">{n}</span><b>{v}</b></button>)}</section>
    <div className="dash"><div className="gap" style={{ gap: 16 }}>
      <section className="card"><header><h2>{session.today.slice(0, 4)}년 {quarterOf(session.today)}분기 참석 기준</h2><span className="sub small right">대상 {q.active}명</span></header><div className="body">
        {q.active === 0 ? <p className="sub">{started ? '활동 회원이 없습니다.' : `${dateFmt(session.intro_on)}부터 집계합니다.`}</p> : <><div className="bar" role="img" aria-label={`충족 ${q.met}명, 미충족 ${q.unmet}명, 첫 참석 대기 ${q.waiting}명`}><i style={{ flex: q.met, background: 'var(--g-bar)' }} /><i style={{ flex: q.unmet, background: 'var(--y-bar)' }} /><i style={{ flex: q.waiting, background: 'var(--line2)' }} /></div>
          <div className="legend">{([['충족', q.met, 'met', '--g-bar'], ['미참석·기준 미달', q.unmet, 'unmet', '--y-bar'], ['첫 참석 대기', q.waiting, 'waiting', '--line2']] as const).map(([n, v, f, col]) => <button key={n} onClick={() => go('members', { code: f })}><span className="dot" style={{ background: `var(${col})` }} />{n} <b>{v}</b>명</button>)}</div></>}</div></section>
      <FirstVisitCard onOpen={member} /></div>
      <div className="gap" style={{ gap: 16 }}>
        <section className="card"><header><h2>예정된 일정</h2></header>{d.events.length === 0 ? <Empty>예정된 일정이 없습니다.</Empty> : <div className="list">{d.events.map(e => <button key={e.id} {...preview.on(e)} onClick={() => { go('events'); openEvent(e.id) }}><span className="g"><b>{e.title}</b><br /><span className="sub small">{evWhen(e)}, {e.place}{e.host && `, 벙주 ${e.host}`}</span></span><span className="tag">{e.type}</span><span className="nowrap">{e.count}명</span></button>)}</div>}</section>
        <section className="card"><header><h2>최근 가입 회원</h2></header>{d.recent.length === 0 ? <Empty>등록된 회원이 없습니다.</Empty> : <div className="list">{d.recent.map(m => <button key={m.id} onClick={() => member(m.id)}><span className="g"><b>{m.nickname}</b></span><span className="sub small">{m.sido} {m.sigungu}</span><span className="nowrap">{m.joined_on ? dateFmt(m.joined_on) : <span className="sub">가입일 없음</span>}</span></button>)}</div>}</section></div></div>{preview.view}</>
}
