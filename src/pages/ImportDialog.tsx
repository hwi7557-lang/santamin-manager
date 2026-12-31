import { useState } from 'react'
import { Download } from 'lucide-react'
import { Badge, ErrorNote, Modal, useAction } from '../ui'
import { useStore } from '../store'
import { rpc } from '../lib/api'
import { downloadTemplate, parseMembers, type ImportRow } from '../lib/excel'
import { dateFmt, memberNo, phoneFmt, STATUS } from '../lib/format'
import type { Duplicate } from '../types'

type Row = ImportRow & { errors: string[]; dups: Duplicate[]; inFile: number[]; skip: boolean }
const n = (s: string) => s.toLowerCase().replace(/\s/g, '')
export function ImportDialog({ onClose }: { onClose: () => void }) {
  const { refresh, toast } = useStore(), a = useAction(), [rows, setRows] = useState<Row[] | null>(null), [file, setFile] = useState(''), [ok, setOk] = useState(false), [only, setOnly] = useState(false)
  const load = (f?: File) => f && a.run(async () => {
    setRows(null); setOk(false); setOnly(false); setFile(f.name)
    if (f.size > 5e6) throw new Error('파일이 너무 큽니다. 전용 양식만 올릴 수 있습니다.')
    const l = await parseMembers(await f.arrayBuffer())
    if (!l.length) throw new Error('입력된 회원이 없습니다. 둘째 줄부터 회원 정보를 입력하세요.')
    if (l.length > 1000) throw new Error('한 번에 1,000명까지 등록할 수 있습니다.')
    const c = await rpc<{ errors: string[]; duplicates: Duplicate[] }[]>('members_import_check', { p_rows: l })
    setRows(l.map((r, i) => ({ ...r, errors: c[i].errors, dups: c[i].duplicates, skip: false, inFile: l.filter((o, k) => k !== i && (n(o.nickname) === n(r.nickname) || (!!r.phone && o.phone === r.phone))).map(o => o.row) })))
  })
  const use = rows?.filter(r => !r.skip) ?? [], bad = use.filter(r => r.errors.length), dup = use.filter(r => r.dups.length || r.inFile.length), view = rows?.filter(r => !only || r.errors.length || r.dups.length || r.inFile.length) ?? []
  const save = () => a.run(async () => { const c = await rpc<number>('members_import', { p_rows: use.map(({ errors: _e, dups: _d, inFile: _f, skip: _s, ...r }) => r), p_file: file }); await refresh(); toast(`회원 ${c}명을 등록했습니다.`); onClose() })
  return <Modal title="엑셀로 회원 일괄 등록" width={rows ? 1080 : 560} onClose={onClose} busy={a.busy} footer={rows && <>{dup.length > 0 && !bad.length && <label className="row" style={{ marginRight: 'auto' }}><input type="checkbox" checked={ok} onChange={e => setOk(e.target.checked)} />중복 후보 {dup.length}명을 확인했고, 다른 사람이므로 등록합니다.</label>}<button className="btn" onClick={() => setRows(null)} disabled={a.busy}>다른 파일 선택</button><button className="btn prim" disabled={a.busy || !use.length || !!bad.length || (!!dup.length && !ok)} onClick={save}>{a.busy ? '등록 중' : `${use.length}명 등록`}</button></>}>
    {!rows ? <div className="gap"><p>전용 양식에 회원 정보를 입력한 뒤 올리세요. 올린 내용은 등록 전에 확인할 수 있습니다.</p><div><button className="btn" disabled={a.busy} onClick={() => a.run(async () => { if (await downloadTemplate()) toast('양식을 저장했습니다.') })}><Download size={16} />전용 양식 받기</button></div>
      <label className="f"><span>작성한 엑셀 파일</span><input type="file" accept=".xlsx" onChange={e => load(e.target.files?.[0])} style={{ padding: 6 }} /></label>{a.busy && <p className="sub">확인하는 중입니다.</p>}<ErrorNote text={a.error} /></div>
      : <div className="gap"><div className="row"><b>전체 {rows.length}명</b><Badge color={bad.length ? 'red' : 'gray'}>오류 {bad.length}명</Badge><Badge color={dup.length ? 'yellow' : 'gray'}>중복 후보 {dup.length}명</Badge><label className="row right"><input type="checkbox" checked={only} onChange={e => setOnly(e.target.checked)} />확인이 필요한 행만 보기</label></div>
        {bad.length > 0 && <p className="notice red">오류가 있으면 등록할 수 없습니다. 엑셀에서 고쳐 다시 올리거나 해당 행을 제외하세요.</p>}<ErrorNote text={a.error} />
        <div className="tbl" style={{ maxHeight: '52vh' }}><table><thead><tr><th>행</th><th>등록</th><th>닉네임</th><th>출생년도</th><th>성별</th><th>지역</th><th>가입일</th><th>전화번호</th><th>확인할 내용</th></tr></thead><tbody>{view.map(r => <tr key={r.id} className={r.skip ? 'off' : ''}><td>{r.row}</td><td><input type="checkbox" aria-label={`${r.row}행 등록`} checked={!r.skip} onChange={() => { setOk(false); setRows(rows.map(x => x.id === r.id ? { ...x, skip: !x.skip } : x)) }} /></td><td className="t">{r.nickname}</td><td>{r.birth_year}</td><td>{r.gender}</td><td>{r.sido} {r.sigungu}</td><td className="nowrap">{dateFmt(r.joined_on)}</td><td className="nowrap">{phoneFmt(r.phone)}</td>
          <td className="small">{r.errors.map(e => <div key={e} style={{ color: 'var(--r)' }}>{e}</div>)}{r.dups.map(d => <div key={d.id} style={{ color: 'var(--y)' }}>{d.why.join('·')} 일치: {d.nickname} {memberNo(d.no)} ({d.birth_year}, {d.joined_on ? `${dateFmt(d.joined_on)} 가입` : '가입일 없음'}, {STATUS[d.status]})</div>)}{r.inFile.length > 0 && <div style={{ color: 'var(--y)' }}>파일 안에서 {r.inFile.join(', ')}행과 닉네임 또는 전화번호가 같습니다.</div>}</td></tr>)}</tbody></table></div></div>}
  </Modal>
}
