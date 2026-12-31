import { useEffect, useMemo, useState } from 'react'
import { Badge, Empty, ErrorNote } from '../ui'
import { problem, useStore } from '../store'
import { rpc } from '../lib/api'
import { dateDow, dateFmt, dday, KIND } from '../lib/format'
import { candidates, firstOf, firstVisitList } from '../lib/firstVisit'

export function FirstVisitCard({ onOpen }: { onOpen: (id: string) => void }) {
  const { members, session } = useStore(), [first, setFirst] = useState<Record<string, string> | null>(null), [err, setErr] = useState('')
  useEffect(() => {
    let live = true
    const need = candidates(members).filter(m => Object.keys(m.counts).length > 0) // 참석 신청이 있는 회원만 일정일을 확인
    Promise.all(need.map(async m => [m.id, firstOf(m, (await rpc<{ attendances: { start_on: string; valid: boolean }[] }>('member_detail', { p_id: m.id })).attendances)] as const))
      .then(r => { if (live) { setFirst(Object.fromEntries(r.filter(x => x[1])) as Record<string, string>); setErr('') } }).catch(e => { problem(e); if (live) setErr(e.message) })
    return () => { live = false }
  }, [members])
  const list = useMemo(() => first ? firstVisitList(members, first, session.today) : null, [members, first, session.today])
  const over = list?.filter(x => !x.first && x.left < 0 && x.m.color === 'red').length ?? 0, booked = list?.filter(x => x.first).length ?? 0
  return <section className="card"><header><div><h2>첫 참석 전 회원</h2><p className="sub small">가입·복귀 후 1개월 안에 참석해야 합니다. 참석한 다음 날 목록에서 빠집니다.</p></div>{list && <span className="sub small right nowrap">전체 {list.length}명, 기한 초과 {over}명, 참석 예정 {booked}명</span>}</header>
    <ErrorNote text={err} />{!list ? !err && <Empty>불러오는 중입니다.</Empty> : list.length === 0 ? <Empty>첫 참석을 기다리는 회원이 없습니다.</Empty> : <div className="list" style={{ maxHeight: 420, overflow: 'auto' }}>{list.map(({ m, first: f, left }) =>
      <button key={m.id} onClick={() => onOpen(m.id)}><span className="tag">{KIND[m.kind]}</span><span className="g"><b>{m.nickname}</b><br /><span className="sub small">{dateFmt(m.start_on)} {m.kind === 'return' ? '복귀' : m.kind === 'rejoin' ? '재가입' : '가입'}, {dateFmt(m.deadline)}까지</span></span>
        {m.code === 'flagged' ? <Badge color="red">운영진 지정</Badge> : m.code === 'waived' ? <Badge color="green">운영진 인정</Badge> : f ? <Badge color="green">{f === session.today ? '오늘 참석' : `${dateDow(f).slice(5)} 참석 예정`}</Badge> : <Badge color={m.color}>{dday(left)}</Badge>}</button>)}</div>}</section>
}
