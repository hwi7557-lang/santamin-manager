import { useState } from 'react'
import { Download, Pencil } from 'lucide-react'
import { Badge, Empty, ErrorNote, Modal, ReasonDialog, State, useAction } from '../ui'
import { useQuery, useStore } from '../store'
import { rpc } from '../lib/api'
import { downloadHistory, type HistRow } from '../lib/excel'
import { dateFmt, dday, dtFmt, KIND, memberNo, phoneFmt, STATUS } from '../lib/format'
import { checkInput, MemberFields, MemberForm, toInput } from './MemberForm'
import type { Kind, Member, MemberInput } from '../types'

interface Detail {
  attendances: (HistRow & { event_id: string; created_by: string; cancelled_by: string | null })[]; nicknames: { old: string; new: string; at: string; by: string }[]
  statuses: { from: keyof typeof STATUS | null; to: keyof typeof STATUS; on: string; reason: string | null; memo: string | null; at: string; by: string }[]
  reviews: { kind: 'flag' | 'clear'; on: string; ended_on: string | null; reason: string; memo: string | null; at: string; by: string }[]; periods: { kind: Kind; start_on: string; end_on: string | null; end_reason: string | null }[]
}
type Act = 'edit' | 'flag' | 'clear' | 'dormant' | 'withdraw' | 'return' | 'rejoin'
export function MemberDetail({ m, onClose }: { m: Member; onClose: () => void }) {
  const { session, isOwner, refresh, toast } = useStore(), { data: d, error } = useQuery<Detail>('member_detail', { p_id: m.id }), [act, setAct] = useState<Act | null>(null), a = useAction()
  const finish = async (s: string) => { setAct(null); toast(s); await refresh() }
  const call = (fn: string, msg: string, extra: Record<string, unknown> = {}) => async (reason: string, memo: string) => { await rpc(fn, { p_id: m.id, p_reason: reason, p_memo: memo, ...extra }); await finish(msg) }
  const past = [...(d?.statuses.filter(s => s.from).map(s => ({ t: `${STATUS[s.from!]} → ${STATUS[s.to]}`, ...s })) ?? []), ...(d?.reviews.map(r => ({ t: r.kind === 'flag' ? '정리 검토 지정' : '정리 검토 해제', ...r })) ?? []), ...(d?.nicknames.map(n => ({ t: `닉네임 변경: ${n.old} → ${n.new}`, reason: null, memo: null, ...n })) ?? [])].sort((x, y) => y.at.localeCompare(x.at))
  return <Modal title={<span className="row">{m.nickname}<span className="sub small">{memberNo(m.no)}</span><State m={m} /></span>} width={980} outside onClose={onClose} footer={<>
    {m.status === 'active' && m.code !== 'before' && (m.color === 'red' ? <button className="btn" onClick={() => setAct('clear')}>정리 검토 해제</button> : <button className="btn" onClick={() => setAct('flag')}>정리 검토 지정</button>)}
    {m.status === 'active' && isOwner && <button className="btn" onClick={() => setAct('dormant')}>휴면 처리</button>}{m.status !== 'withdrawn' && isOwner && <button className="btn risk" onClick={() => setAct('withdraw')}>탈퇴 처리</button>}
    {m.status === 'dormant' && <button className="btn prim" onClick={() => setAct('return')}>복귀 처리</button>}{m.status === 'withdrawn' && <button className="btn prim" onClick={() => setAct('rejoin')}>재가입 처리</button>}</>}>
    <div style={{ display: 'grid', gridTemplateColumns: '300px minmax(0,1fr)', gap: 24 }}><div className="gap" style={{ alignContent: 'start' }}>
      <div className="row"><h2>기본 정보</h2>{m.status !== 'withdrawn' && <button className="btn sm right" onClick={() => setAct('edit')}><Pencil size={14} />수정</button>}</div>
      <dl className="kv"><dt>상태</dt><dd>{m.color === 'red' ? '정리 검토 대상' : STATUS[m.status]}</dd><dt>출생년도</dt><dd>{m.birth_year ?? '-'}</dd><dt>성별</dt><dd>{m.gender ?? '-'}</dd><dt>지역</dt><dd>{m.sido ? `${m.sido} ${m.sigungu ?? ''}` : '-'}</dd><dt>연락처</dt><dd>{phoneFmt(m.phone) || '-'}</dd><dt>실제 가입일</dt><dd>{dateFmt(m.joined_on) || '-'}</dd><dt>등록일</dt><dd>{dtFmt(m.registered_at).slice(0, 13)}</dd>
        {m.withdrawn_on && <><dt>탈퇴일</dt><dd>{dateFmt(m.withdrawn_on)}</dd></>}{(m.kind === 'return' || m.kind === 'rejoin') && m.status === 'active' && <><dt>{KIND[m.kind]}일</dt><dd>{dateFmt(m.start_on)}</dd></>}{m.onboarding && m.deadline && m.status === 'active' && <><dt>첫 참석 기한</dt><dd>{dateFmt(m.deadline)}{m.days_left !== null && !m.met && <span className="sub"> ({dday(m.days_left)})</span>}</dd></>}</dl>
      {past.length > 0 && <><h2>상태·닉네임 이력</h2><div className="gap" style={{ gap: 10 }}>{past.map((p, i) => <div key={i} className="small"><b>{p.t}</b><br /><span className="sub">{dtFmt(p.at)}, {p.by}{p.reason ? `, ${p.reason}` : ''}</span>{p.memo && <><br />{p.memo}</>}</div>)}</div></>}</div>
      <div className="gap" style={{ alignContent: 'start' }}><div className="row"><h2>출석 이력</h2><span className="sub">이번 분기 {m.q_count}회</span><button className="btn sm right" disabled={!d || a.busy} onClick={() => a.run(async () => { if (await downloadHistory(m, d!.attendances)) { await rpc('log_export', { p_kind: `${memberNo(m.no)} 출석 이력`, p_count: d!.attendances.length }); toast('출석 이력을 저장했습니다.') } })}><Download size={14} />엑셀</button></div><ErrorNote text={a.error || error} />
        {!d ? <p className="sub">불러오는 중입니다.</p> : d.attendances.length === 0 ? <Empty>참석 기록이 없습니다.</Empty> : <div className="tbl"><table><thead><tr><th>일정일</th><th>일정</th><th>구분</th></tr></thead><tbody>{d.attendances.map(x => { const off = x.status === 'cancelled' || x.event_status === 'cancelled'; return <tr key={x.event_id} className={off ? 'off' : ''}><td className="nowrap">{dateFmt(x.start_on)}</td><td><span className="t">{x.title}</span> <span className="tag">{x.type}</span></td><td>{x.event_status === 'cancelled' ? '일정 취소' : x.status === 'cancelled' ? <>참석 취소 <span className="small">{x.cancelled_by}{x.cancel_reason && `, ${x.cancel_reason}`}</span></> : x.valid ? <Badge color="green">{x.start_on > session.today ? '참석 예정' : '참석'}</Badge> : <span className="sub">실적 제외</span>}</td></tr> })}</tbody></table></div>}</div></div>
    {act === 'edit' && <MemberForm m={m} onClose={() => setAct(null)} />}
    {act === 'flag' && <ReasonDialog title="정리 검토 대상으로 지정" confirm="지정" onClose={() => setAct(null)} onSubmit={call('member_review_set', '정리 검토 대상으로 지정했습니다.', { p_flag: true })} body="운영진이 직접 해제할 때까지 유지됩니다. 그동안 참석해도 자동으로 풀리지 않습니다." />}
    {act === 'clear' && <ReasonDialog title="정리 검토 해제" confirm="해제" onClose={() => setAct(null)} onSubmit={call('member_review_set', '정리 검토를 해제했습니다.', { p_flag: false })} body="이번 분기는 참석 기준을 충족한 것으로 봅니다. 다음 분기부터 분기 1회 기준을 다시 적용합니다." />}
    {act === 'dormant' && <ReasonDialog title="휴면 처리" confirm="휴면 처리" onClose={() => setAct(null)} onSubmit={call('member_set_dormant', '휴면 처리했습니다.', { p_version: m.version })} body="과거 기록은 보존됩니다. 내일 이후 일정의 참석 신청은 취소됩니다." />}
    {act === 'withdraw' && <ReasonDialog risk title="탈퇴 처리" confirm="탈퇴 처리" onClose={() => setAct(null)} onSubmit={call('member_withdraw', '탈퇴 처리했습니다.', { p_version: m.version })} body={<><p><b>전화번호는 즉시 삭제되며 되돌릴 수 없습니다.</b></p><p style={{ marginTop: 6 }}>닉네임, 출생년도, 성별, 지역은 1년간 보관한 뒤 익명으로 바꿉니다. 출석 기록은 보존되고, 내일 이후 일정의 참석 신청은 취소됩니다.</p></>} />}
    {act === 'return' && <ReasonDialog title="휴면 회원 복귀" confirm="복귀 처리" date={{ label: '복귀일', value: session.today, max: session.today }} onClose={() => setAct(null)} onSubmit={async (r, memo, on) => { await rpc('member_return', { p_id: m.id, p_version: m.version, p_on: on, p_reason: r, p_memo: memo }); await finish('복귀 처리했습니다.') }} body="복귀일부터 1개월 안에 첫 참석을 해야 합니다. 기존 가입일과 출석 기록은 유지됩니다." />}
    {act === 'rejoin' && <Rejoin m={m} onClose={() => setAct(null)} finish={finish} />}
  </Modal>
}
function Rejoin({ m, onClose, finish }: { m: Member; onClose: () => void; finish: (s: string) => Promise<void> }) {
  const { session } = useStore(), [v, set] = useState<MemberInput>(toInput(m)), [err, setErr] = useState({})
  return <ReasonDialog title="탈퇴 회원 재가입" confirm="재가입 처리" date={{ label: '재가입일', value: session.today, max: session.today }} onClose={onClose} body="기존 회원 ID와 출석 이력을 유지합니다. 재가입일부터 1개월 안에 첫 참석을 해야 합니다."
    onSubmit={async (r, memo, on) => { const e = checkInput(v, session.today); setErr(e); if (Object.keys(e).length) throw new Error('회원 정보를 확인하세요.'); await rpc('member_rejoin', { p_id: m.id, p_version: m.version, p_on: on, p: v, p_reason: r, p_memo: memo }); await finish('재가입 처리했습니다.') }}><MemberFields v={v} set={set} err={err} noJoin /></ReasonDialog>
}
