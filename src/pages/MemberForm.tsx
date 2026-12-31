import { useRef, useState } from 'react'
import { ErrorNote, Field, Modal, useAction } from '../ui'
import { useStore } from '../store'
import { ApiError, rpc } from '../lib/api'
import { REGIONS } from '../lib/regions'
import { dateFmt, memberNo, phoneFmt, STATUS } from '../lib/format'
import type { Duplicate, Member, MemberInput } from '../types'

export const toInput = (m?: Member): MemberInput => ({ nickname: m?.anonymized ? '' : m?.nickname ?? '', birth_year: m?.birth_year ?? '', gender: m?.gender ?? '', sido: m?.sido ?? '', sigungu: m?.sigungu ?? '', phone: phoneFmt(m?.phone ?? null), joined_on: m?.joined_on ?? '' })
export function checkInput(v: MemberInput, today: string): Partial<Record<keyof MemberInput, string>> {
  const e: Partial<Record<keyof MemberInput, string>> = {}, p = v.phone.replace(/\D/g, '')
  if (!v.nickname.trim()) e.nickname = '닉네임을 입력하세요.'
  if (!/^\d{4}$/.test(String(v.birth_year)) || +v.birth_year < 1900 || +v.birth_year > +today.slice(0, 4)) e.birth_year = '4자리 연도를 입력하세요.'
  if (!v.gender) e.gender = '성별을 선택하세요.'
  if (v.joined_on > today) e.joined_on = '오늘보다 늦을 수 없습니다.'
  if (v.phone.trim() && !/^0\d{8,11}$/.test(p)) e.phone = '번호를 확인하세요. 예: 010-1234-5678'
  return e
}
export function MemberFields({ v, set, err, noJoin }: { v: MemberInput; set: (v: MemberInput) => void; err: Partial<Record<keyof MemberInput, string>>; noJoin?: boolean }) {
  const { session } = useStore(), on = (k: keyof MemberInput) => (e: { target: { value: string } }) => set({ ...v, [k]: e.target.value, ...(k === 'sido' ? { sigungu: REGIONS[e.target.value]?.length === 1 ? REGIONS[e.target.value][0] : '' } : {}) })
  return <div className="grid2"><Field label="닉네임" error={err.nickname}><input value={v.nickname} maxLength={40} onChange={on('nickname')} /></Field><Field label="출생년도" error={err.birth_year}><input inputMode="numeric" maxLength={4} placeholder="예: 1990" value={v.birth_year} onChange={on('birth_year')} /></Field>
    <Field label="성별" error={err.gender}><select value={v.gender} onChange={on('gender')}><option value="">선택하세요</option><option>남</option><option>여</option></select></Field><Field label="전화번호" optional error={err.phone}><input value={v.phone} maxLength={16} placeholder="010-1234-5678" onChange={on('phone')} /></Field>
    <Field label="시·도" optional><select value={v.sido} onChange={on('sido')}><option value="">선택하세요</option>{Object.keys(REGIONS).map(s => <option key={s}>{s}</option>)}</select></Field><Field label="시·군·구" optional error={err.sigungu}><select value={v.sigungu} disabled={!v.sido} onChange={on('sigungu')}><option value="">선택하세요</option>{(REGIONS[v.sido] ?? []).map(s => <option key={s}>{s}</option>)}</select></Field>
    {!noJoin && <Field label="실제 가입일" optional error={err.joined_on}><input type="date" max={session.today} value={v.joined_on} onChange={on('joined_on')} /></Field>}{!noJoin && <p className="sub small" style={{ alignSelf: 'end', paddingBottom: 4 }}>오픈채팅방에 가입한 날짜입니다. 비워 두면 기존 회원으로 보고 분기 1회 기준을 적용합니다.</p>}</div>
}
export const DupTable = ({ list }: { list: Duplicate[] }) => <div className="tbl"><table><thead><tr><th>회원</th><th>같은 항목</th><th>출생년도</th><th>성별</th><th>가입일</th><th>상태</th></tr></thead><tbody>{list.map(d => <tr key={d.id}><td><b>{d.nickname}</b> <span className="sub small">{memberNo(d.no)}</span></td><td>{d.why.join(', ')}</td><td>{d.birth_year}</td><td>{d.gender}</td><td className="nowrap">{dateFmt(d.joined_on) || '-'}</td><td>{STATUS[d.status]}</td></tr>)}</tbody></table></div>

const LABEL: Record<string, string> = { nickname: '닉네임', birth_year: '출생년도', gender: '성별', sido: '시·도', sigungu: '시·군·구', phone: '전화번호', joined_on: '실제 가입일' }
export function MemberForm({ m, onClose }: { m?: Member; onClose: () => void }) {
  const { session, refresh, toast, openMember } = useStore(), id = useRef(crypto.randomUUID()), init = useRef(toInput(m)), ver = useRef(m?.version)
  const [v, set] = useState(init.current), [err, setErr] = useState({}), [dups, setDups] = useState<Duplicate[] | null>(null), [confirm, setConfirm] = useState(false), a = useAction()
  const changes = (Object.keys(LABEL) as (keyof MemberInput)[]).filter(k => String(v[k]).trim() !== String(init.current[k]))
  const next = () => a.run(async () => {
    const e = checkInput(v, session.today); setErr(e); if (Object.keys(e).length) return
    if (!m) { const r = await rpc<{ id?: string; duplicates?: Duplicate[] }>('member_create', { p: { ...v, id: id.current } }); if (r.duplicates) return setDups(r.duplicates); return done('회원을 등록했습니다.') }
    if (!changes.length) return onClose()
    const d = changes.some(k => k !== 'sido' && k !== 'sigungu') ? await rpc<Duplicate[]>('member_duplicates', { p: v, p_except: m.id }) : []
    setDups(d.length ? d : null); setConfirm(true)
  })
  const done = async (s: string) => { await refresh(); toast(s); onClose() }
  const save = () => a.run(async () => {
    try {
      if (!m) { await rpc('member_create', { p: { ...v, id: id.current }, p_force: true }); return done('회원을 등록했습니다.') }
      await rpc('member_update', { p_id: m.id, p: v, p_version: ver.current }); await done('회원 정보를 저장했습니다.')
    } catch (e) { if (e instanceof ApiError && e.code === 'CONFLICT') void refresh(); throw e }
  })
  if (!m && dups) return <Modal title="비슷한 회원이 있습니다" width={760} onClose={() => setDups(null)} busy={a.busy} footer={<><button className="btn" onClick={() => setDups(null)}>입력으로 돌아가기</button><button className="btn prim" disabled={a.busy} onClick={save}>다른 사람이므로 등록</button></>}>
    <div className="gap"><p><b>{v.nickname}</b>님과 정보가 겹치는 회원입니다. 같은 사람인지 확인하세요.</p><DupTable list={dups} />{dups.some(d => d.status !== 'active') && <p className="sub">휴면·탈퇴 회원이 돌아온 것이라면 새로 등록하지 말고 해당 회원의 상세 화면에서 복귀·재가입을 처리하세요. <button className="link" onClick={() => { openMember(dups.find(d => d.status !== 'active')!.id); onClose() }}>상세 화면 열기</button></p>}<ErrorNote text={a.error} /></div></Modal>
  if (m && confirm) return <Modal title="변경 내용 확인" width={600} onClose={() => setConfirm(false)} busy={a.busy} footer={<><button className="btn" onClick={() => setConfirm(false)} disabled={a.busy}>돌아가기</button><button className="btn prim" disabled={a.busy} onClick={save}>{a.busy ? '저장 중' : '저장'}</button></>}>
    <div className="gap"><table><thead><tr><th>항목</th><th>변경 전</th><th>변경 후</th></tr></thead><tbody>{changes.map(k => <tr key={k}><td>{LABEL[k]}</td><td className="sub">{init.current[k] || '(없음)'}</td><td><b>{v[k] || '(없음)'}</b></td></tr>)}</tbody></table>
      {changes.includes('joined_on') && m.status === 'active' && <p className="notice yellow">가입일을 바꾸면 첫 참석 기한과 분기 실적을 다시 계산합니다.</p>}{dups && <><p>정보가 겹치는 다른 회원이 있습니다.</p><DupTable list={dups} /></>}<ErrorNote text={a.error} /></div></Modal>
  return <Modal title={m ? '회원 정보 수정' : '회원 등록'} width={600} onClose={onClose} busy={a.busy} footer={<><button className="btn" onClick={onClose} disabled={a.busy}>취소</button><button className="btn prim" disabled={a.busy} onClick={next}>{m ? '변경 내용 확인' : a.busy ? '확인 중' : '등록'}</button></>}><div className="gap"><MemberFields v={v} set={set} err={err} /><ErrorNote text={a.error} /></div></Modal>
}
