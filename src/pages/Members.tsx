import { useMemo, useState } from 'react'
import { Download, Plus, Search, Upload } from 'lucide-react'
import { Badge, Empty, ErrorNote, State, useAction } from '../ui'
import { useQuery, useStore } from '../store'
import { hangulIncludes } from '../lib/hangul'
import { dateFmt, KIND, phoneFmt, qKey, quarterOf, STATUS } from '../lib/format'
import { downloadMatrix, downloadRoster } from '../lib/excel'
import { rpc } from '../lib/api'
import type { Member } from '../types'
import { MemberDetail } from './MemberDetail'
import { MemberForm } from './MemberForm'
import { ImportDialog } from './ImportDialog'

const waiting = (m: Member) => m.code === 'onb_wait' || m.code === 'onb_soon'
const SORTS: Record<string, [string, (a: Member, b: Member) => number]> = {
  joined: ['최근 가입순', (a, b) => (b.joined_on ?? '').localeCompare(a.joined_on ?? '') || b.no - a.no], joinedAsc: ['오래된 가입순', (a, b) => (a.joined_on ?? '9').localeCompare(b.joined_on ?? '9') || a.no - b.no],
  name: ['닉네임 가나다순', (a, b) => a.nickname.localeCompare(b.nickname, 'ko')], last: ['최근 참석일순', (a, b) => (b.last_on ?? '').localeCompare(a.last_on ?? '') || a.nickname.localeCompare(b.nickname, 'ko')],
}
export function Members() {
  const [tab, setTab] = useState<'list' | 'report'>('list'), { memberId, openMember, members } = useStore(), m = members.find(x => x.id === memberId)
  return <><Head tab={tab} /><div className="tabs" role="tablist"><button role="tab" aria-selected={tab === 'list'} onClick={() => setTab('list')}>회원 목록</button><button role="tab" aria-selected={tab === 'report'} onClick={() => setTab('report')}>분기 실적</button></div>
    {tab === 'list' ? <List /> : <Report />}{m && <MemberDetail key={m.id} m={m} onClose={() => openMember(null)} />}</>
}
function Head({ tab }: { tab: string }) {
  const [dlg, setDlg] = useState<'new' | 'import' | null>(null)
  return <div className="top"><h1>회원 관리</h1>{tab === 'list' && <><button className="btn" onClick={() => setDlg('import')}><Upload size={16} />엑셀로 일괄 등록</button><button className="btn prim" onClick={() => setDlg('new')}><Plus size={16} />회원 등록</button></>}
    {dlg === 'new' && <MemberForm onClose={() => setDlg(null)} />}{dlg === 'import' && <ImportDialog onClose={() => setDlg(null)} />}</div>
}

function List() {
  const { members, session, filter, openMember, toast } = useStore(), y = +session.today.slice(0, 4), cq = qKey(y, quarterOf(session.today)), a = useAction()
  const [q, setQ] = useState(''), [status, setStatus] = useState(filter?.status ?? 'all'), [met, setMet] = useState(filter?.code ?? ''), [gender, setGender] = useState(''), [sido, setSido] = useState(''), [from, setFrom] = useState(''), [to, setTo] = useState('')
  const [kind, setKind] = useState(''), [att, setAtt] = useState(''), [attQ, setAttQ] = useState(cq), [sort, setSort] = useState('joined'), [sel, setSel] = useState<Set<string>>(new Set())
  const rows = useMemo(() => {
    const digits = q.replace(/\D/g, ''), byPhone = digits.length >= 3 && !/[^\d\s-]/.test(q)
    return members.filter(m => (status === 'all' ? m.status !== 'withdrawn' : status === 'review' ? m.color === 'red' : status === 'active' ? m.status === 'active' && m.color !== 'red' : m.status === status)
      && (!met || (m.status === 'active' && m.code !== 'before' && (met === 'met' ? m.met : met === 'waiting' ? waiting(m) : !m.met && !waiting(m))))
      && (!gender || m.gender === gender) && (!sido || m.sido === sido) && (!from || (!!m.joined_on && m.joined_on >= from)) && (!to || (!!m.joined_on && m.joined_on <= to)) && (!kind || (m.kind === kind && m.onboarding))
      && (!att || (att === 'yes') === ((m.counts[attQ] ?? 0) > 0)) && (!q.trim() || hangulIncludes(m.nickname, q) || (byPhone && !!m.phone?.includes(digits)))).sort(SORTS[sort][1])
  }, [members, q, status, met, gender, sido, from, to, kind, att, attQ, sort])
  const sidos = useMemo(() => [...new Set(members.map(m => m.sido).filter(Boolean))].sort() as string[], [members])
  const quarters = useMemo(() => { const l: string[] = []; for (let yy = +session.intro_on.slice(0, 4); yy <= Math.max(y, +session.intro_on.slice(0, 4)); yy++) for (let k = 1; k <= 4; k++) l.push(qKey(yy, k)); return l.includes(cq) ? l : [cq, ...l] }, [session, y, cq])
  const shown = rows.filter(r => sel.has(r.id)), all = rows.length > 0 && shown.length === rows.length
  const reset = () => { setQ(''); setStatus('all'); setMet(''); setGender(''); setSido(''); setFrom(''); setTo(''); setKind(''); setAtt('') }
  const dirty = q || status !== 'all' || met || gender || sido || from || to || kind || att
  const exportX = () => a.run(async () => { const list = shown.length ? shown : rows; if (await downloadRoster(list, session.today)) { await rpc('log_export', { p_kind: shown.length ? '선택 회원 명부' : '회원 명부', p_count: list.length }); toast(`회원 ${list.length}명의 명부를 저장했습니다.`) } })
  return <section className="card"><div className="filters">
    <div className="search"><Search size={16} /><input aria-label="닉네임 또는 전화번호 검색" placeholder="닉네임, 초성, 전화번호" value={q} onChange={e => setQ(e.target.value)} /></div>
    <select aria-label="회원 상태" value={status} onChange={e => setStatus(e.target.value)}><option value="all">상태: 전체(탈퇴 제외)</option><option value="active">활동 중</option><option value="review">정리 검토 대상</option><option value="dormant">휴면</option><option value="withdrawn">탈퇴</option></select>
    <select aria-label="참석 기준" value={met} onChange={e => setMet(e.target.value)}><option value="">기준: 전체</option><option value="met">충족</option><option value="unmet">미참석·기준 미달</option><option value="waiting">첫 참석 대기</option></select>
    <select aria-label="구분" value={kind} onChange={e => setKind(e.target.value)}><option value="">구분: 전체</option><option value="new">신입</option><option value="return">복귀</option><option value="rejoin">재가입</option></select>
    <select aria-label="성별" value={gender} onChange={e => setGender(e.target.value)}><option value="">성별: 전체</option><option>남</option><option>여</option></select>
    <select aria-label="지역" value={sido} onChange={e => setSido(e.target.value)}><option value="">지역: 전체</option>{sidos.map(s => <option key={s}>{s}</option>)}</select>
    <span className="row"><select aria-label="분기" value={attQ} onChange={e => setAttQ(e.target.value)}>{quarters.map(k => <option key={k} value={k}>{k.slice(0, 4)}년 {k[5]}분기</option>)}</select><select aria-label="분기 참석 여부" value={att} onChange={e => setAtt(e.target.value)}><option value="">참석 여부: 전체</option><option value="yes">참석</option><option value="no">미참석</option></select></span>
    <span className="row"><span className="sub small">가입일</span><input type="date" aria-label="가입일 시작" value={from} onChange={e => setFrom(e.target.value)} />~<input type="date" aria-label="가입일 끝" value={to} onChange={e => setTo(e.target.value)} /></span>
    {dirty && <button className="btn ghost" onClick={reset}>초기화</button>}</div>
    <div className="row" style={{ padding: '10px 14px', borderBottom: '1px solid var(--line)' }}><b>{rows.length}명</b>{shown.length > 0 && <span className="sub">선택 {shown.length}명 <button className="link" onClick={() => setSel(new Set())}>해제</button></span>}
      <span className="right row"><select aria-label="정렬" value={sort} style={{ width: 'auto' }} onChange={e => setSort(e.target.value)}>{Object.entries(SORTS).map(([k, [n]]) => <option key={k} value={k}>{n}</option>)}</select><button className="btn" disabled={!rows.length || a.busy} onClick={exportX}><Download size={16} />{shown.length ? '선택 회원 엑셀' : '명부 엑셀'}</button></span></div><ErrorNote text={a.error} />
    {rows.length === 0 ? <Empty>{members.length ? '조건에 맞는 회원이 없습니다.' : '등록된 회원이 없습니다. 엑셀로 일괄 등록하거나 한 명씩 등록하세요.'}</Empty> : <div className="tbl"><table><thead><tr><th style={{ width: 40 }}><input type="checkbox" aria-label="전체 선택" checked={all} onChange={() => setSel(all ? new Set() : new Set(rows.map(r => r.id)))} /></th><th>닉네임</th><th>상태</th><th>참석 기준</th><th className="num">이번 분기</th><th>최근 참석일</th><th>출생년도</th><th>성별</th><th>지역</th><th>연락처</th><th>실제 가입일</th></tr></thead>
      <tbody>{rows.map(m => <tr key={m.id} className="click" onClick={() => openMember(m.id)}><td onClick={e => e.stopPropagation()}><input type="checkbox" aria-label={`${m.nickname} 선택`} checked={sel.has(m.id)} onChange={() => { const n = new Set(sel); if (!n.delete(m.id)) n.add(m.id); setSel(n) }} /></td>
        <td className="nowrap"><button className="link">{m.nickname}</button> {m.onboarding && m.status === 'active' && m.kind !== 'legacy' && <span className="tag">{KIND[m.kind]}</span>}</td><td className="nowrap">{m.color === 'red' ? '정리 검토 대상' : STATUS[m.status]}</td><td><State m={m} /></td><td className="num">{m.q_count}회</td><td className="nowrap">{dateFmt(m.last_on)}</td><td>{m.birth_year}</td><td>{m.gender}</td><td className="nowrap">{m.sido} {m.sigungu}</td><td className="nowrap">{phoneFmt(m.phone)}</td><td className="nowrap">{dateFmt(m.joined_on)}</td></tr>)}</tbody></table></div>}</section>
}

type Cell = { n: number; v: string; note: string | null }
interface Rep { year: number; stats: ({ q: number; state: string } & Partial<{ active: number; met: number; unmet: number; waiting: number; attended: number }>)[]; cells: Record<string, Cell> }
const V: Record<string, [string, 'green' | 'yellow' | 'gray']> = { met: ['충족', 'green'], unmet: ['미충족', 'yellow'], waiting: ['첫 참석 대기', 'gray'], dormant: ['휴면', 'gray'], withdrawn: ['탈퇴', 'gray'] }
function Report() {
  const { members, events, session, openMember, toast } = useStore(), now = +session.today.slice(0, 4), base = +session.intro_on.slice(0, 4), [year, setYear] = useState(Math.max(now, base)), [sq, setSq] = useState(now >= base ? quarterOf(session.today) : 1), [q, setQ] = useState(''), a = useAction()
  const { data, error } = useQuery<Rep>('quarter_report', { p_year: year })
  if (!data) return error ? <ErrorNote text={error} /> : <p className="sub">불러오는 중입니다.</p>
  const st = data.stats[sq - 1], done = st.state === 'done', pct = (n = 0, d = 0) => d ? Math.round(n / d * 100) : 0
  const rows = members.filter(m => (m.status !== 'withdrawn' || [1, 2, 3, 4].some(k => (data.cells[`${m.id}:${k}`]?.n ?? 0) > 0)) && hangulIncludes(m.nickname, q)).sort((x, y) => x.nickname.localeCompare(y.nickname, 'ko')), max = Math.max(1, ...data.stats.map(s => s.active ?? 0))
  const years = []; for (let y = Math.max(now, base); y >= base; y--) years.push(y)
  return <div className="gap" style={{ gap: 16 }}><div className="row"><select aria-label="연도" style={{ width: 'auto' }} value={year} onChange={e => setYear(+e.target.value)}>{years.map(y => <option key={y} value={y}>{y}년</option>)}</select><select aria-label="분기" style={{ width: 'auto' }} value={sq} onChange={e => setSq(+e.target.value)}>{[1, 2, 3, 4].map(k => <option key={k} value={k}>{k}분기</option>)}</select>
    <button className="btn right" disabled={a.busy} onClick={() => a.run(async () => { const at = await rpc<Parameters<typeof downloadMatrix>[2]>('attendance_export'); if (await downloadMatrix(members, events, at, year)) { await rpc('log_export', { p_kind: `${year}년 통합 출석표`, p_count: members.length }); toast(`${year}년 통합 출석표를 저장했습니다.`) } })}><Download size={16} />{year}년 통합 출석표 엑셀</button></div><ErrorNote text={a.error} />
    <div className="dash" style={{ marginTop: 0 }}><section className="card"><header><h2>{year}년 {sq}분기 요약</h2></header><div className="body">{!done ? <p className="sub">{st.state === 'before' ? '프로그램 도입 전 분기입니다.' : '아직 시작하지 않은 분기입니다.'}</p> : <dl className="kv" style={{ gridTemplateColumns: '150px 1fr' }}><dt>활동 회원</dt><dd><b>{st.active}명</b></dd><dt>참석률</dt><dd><b>{pct(st.attended, st.active)}%</b> <span className="sub">1회 이상 참석 {st.attended}명</span></dd><dt>기준 충족</dt><dd><b>{st.met}명</b></dd><dt>기준 미달</dt><dd><b>{st.unmet}명</b></dd><dt>첫 참석 대기</dt><dd><b>{st.waiting}명</b></dd></dl>}</div></section>
      <section className="card"><header><h2>{year}년 분기별 활동 회원 수</h2></header><div className="body trend">{data.stats.map(s => <div key={s.q}>{s.state === 'done' ? `${s.active}명` : <span className="sub">-</span>}<div className="col" style={{ height: s.state === 'done' ? Math.max(2, (s.active ?? 0) / max * 78) : 2, background: s.state === 'done' ? 'var(--n)' : 'var(--line2)' }} />{s.q}분기</div>)}</div></section></div>
    <section className="card"><div className="filters"><div className="search"><Search size={16} /><input aria-label="닉네임 검색" placeholder="닉네임, 초성" value={q} onChange={e => setQ(e.target.value)} /></div></div>{rows.length === 0 ? <Empty>표시할 회원이 없습니다.</Empty> : <div className="tbl"><table><thead><tr><th>닉네임</th>{[1, 2, 3, 4].map(k => <th key={k}>{k}분기</th>)}</tr></thead><tbody>{rows.map(m => <tr key={m.id} className="click" onClick={() => openMember(m.id)}><td><button className="link">{m.nickname}</button></td>{[1, 2, 3, 4].map(k => { const c = data.cells[`${m.id}:${k}`], v = c && V[c.v]; return <td key={k}>{!c || c.v === 'before' ? <span className="sub">-</span> : c.v === 'future' ? (c.n ? <span>{c.n}회 <span className="sub small">예정</span></span> : <span className="sub">-</span>) : <span className="row"><span style={{ minWidth: 26 }}>{c.n}회</span><Badge color={v[1]}>{v[0]}</Badge>{c.note && c.v === 'met' && <span className="sub small">{c.note}</span>}</span>}</td> })}</tr>)}</tbody></table></div>}</section></div>
}
