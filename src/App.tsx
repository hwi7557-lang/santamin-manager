import { useCallback, useEffect, useState } from 'react'
import { CalendarDays, LayoutDashboard, LogOut, Settings as Cog, Users, WifiOff } from 'lucide-react'
import type { Session } from './types'
import { ApiError, decodeConn, getConn, hasSession, isBaked, login, logout, parseUrl, rpc, setConn, validConn } from './lib/api'
import { checkUpdate, type UpdateState } from './lib/platform'
import { ErrorNote, Field, Modal, useAction } from './ui'
import { StoreProvider, useStore, type Page } from './store'
import { Dashboard } from './pages/Dashboard'
import { Members } from './pages/Members'
import { Events } from './pages/Events'
import { Settings } from './pages/Settings'

type Phase = { k: 'loading' } | { k: 'connect' } | { k: 'login'; note?: string } | { k: 'ready'; s: Session } | { k: 'offline'; note: string }

export function App() {
  const [phase, setPhase] = useState<Phase>({ k: 'loading' }), [page, setPage] = useState<Page>('dashboard'), [upd, setUpd] = useState<UpdateState | null>(null)
  const boot = useCallback(async () => {
    setPhase({ k: 'loading' })
    if (!getConn()) return setPhase({ k: 'connect' })
    try {
      if (!(await hasSession())) return setPhase({ k: 'login' })
      setPhase({ k: 'ready', s: await rpc<Session>('session_start') })
    } catch (e) {
      if (e instanceof ApiError && e.code === 'NOT_STAFF') { await logout(); setPhase({ k: 'login', note: e.message }) }
      else setPhase({ k: 'offline', note: e instanceof Error ? e.message : '서버에 연결하지 못했습니다.' })
    }
  }, [])
  useEffect(() => { void boot(); void checkUpdate().then(u => u.kind === 'available' && setUpd(u)) }, [boot])
  useEffect(() => {
    const bad = (e: Event) => { const x = (e as CustomEvent<ApiError>).detail; if (x.code === 'NOT_STAFF') void logout().then(() => setPhase({ k: 'login', note: x.message })); else if (!navigator.onLine) off() }
    const off = () => setPhase(p => p.k === 'ready' ? { k: 'offline', note: '인터넷이 끊겨 화면을 잠갔습니다. 저장하지 않은 입력은 사라집니다.' } : p), on = () => void boot()
    window.addEventListener('api-problem', bad); window.addEventListener('offline', off); window.addEventListener('online', on)
    return () => { window.removeEventListener('api-problem', bad); window.removeEventListener('offline', off); window.removeEventListener('online', on) }
  }, [boot])
  return <>
    {phase.k === 'loading' && <div className="center"><p className="sub">서버에 연결하는 중입니다.</p></div>}
    {phase.k === 'connect' && <Connect done={boot} />}
    {phase.k === 'login' && <Login note={phase.note} done={boot} />}
    {phase.k === 'offline' && <div className="center"><div className="card gate"><WifiOff size={28} /><h1>연결할 수 없습니다</h1><p>{phase.note}</p><button className="btn prim" onClick={() => void boot()}>다시 연결</button></div></div>}
    {phase.k === 'ready' && <StoreProvider session={phase.s} page={page} setPage={setPage}>{p => <Shell page={p} out={async () => { await logout(); setPhase({ k: 'login' }) }} />}</StoreProvider>}
    {upd?.kind === 'available' && phase.k !== 'loading' && <UpdateDialog u={upd} close={() => setUpd(null)} />}
  </>
}

export function UpdateDialog({ u, close }: { u: Extract<UpdateState, { kind: 'available' }>; close: () => void }) {
  const a = useAction(), [pct, setPct] = useState<number | null>(null)
  return <Modal title={`새 버전 ${u.version}이 있습니다`} onClose={close} busy={a.busy} footer={<><button className="btn" disabled={a.busy} onClick={close}>나중에</button><button className="btn prim" disabled={a.busy} onClick={() => a.run(async () => { try { await u.install(setPct) } catch { throw new Error('업데이트하지 못했습니다. 잠시 후 다시 시도하세요.') } })}>{a.busy ? `내려받는 중${pct !== null ? ` ${pct}%` : ''}` : '업데이트하고 다시 시작'}</button></>}>
    <div className="gap"><p style={{ whiteSpace: 'pre-wrap' }}>{u.notes || '안정성과 사용성을 개선했습니다.'}</p><ErrorNote text={a.error} /></div></Modal>
}

function Connect({ done }: { done: () => void }) {
  const [code, setCode] = useState(''), [url, setUrl] = useState(''), [key, setKey] = useState(''), [manual, setManual] = useState(false), [err, setErr] = useState('')
  const go = () => {
    const c = manual ? validConn({ url, key }) : decodeConn(code)
    if (!c) return setErr(manual ? !parseUrl(url) ? '서버 주소를 확인하세요. https://영문ID.supabase.co 형식입니다.' : /sb_secret_/.test(key) ? '비밀 키는 사용할 수 없습니다. sb_publishable_로 시작하는 키를 넣으세요.' : '공개 키를 확인하세요. sb_publishable_로 시작하는 값 전체를 복사 버튼으로 복사하세요.' : '연결 코드를 확인하세요. 최고 관리자에게 받은 코드를 그대로 붙여 넣으세요.')
    setConn(c); done()
  }
  return <div className="center"><form className="card gate" onSubmit={e => { e.preventDefault(); go() }}><div><h1>서버 연결</h1><p className="sub" style={{ marginTop: 6 }}>처음 한 번만 설정합니다.</p></div>
    {manual ? <><Field label="서버 주소"><input value={url} onChange={e => setUrl(e.target.value)} placeholder="https://….supabase.co" /></Field><Field label="공개 키 (publishable 또는 anon)"><input value={key} onChange={e => setKey(e.target.value)} /></Field></>
      : <Field label="연결 코드"><textarea value={code} onChange={e => setCode(e.target.value)} placeholder="SM1.으로 시작하는 코드" /></Field>}
    <ErrorNote text={err} /><button className="btn prim">연결</button><button type="button" className="btn ghost" onClick={() => { setManual(!manual); setErr('') }}>{manual ? '연결 코드로 입력' : '서버 주소로 직접 입력'}</button></form></div>
}

function Login({ note, done }: { note?: string; done: () => void }) {
  const a = useAction()
  return <div className="center"><div className="card gate"><div><h1>SANTAMIN MANAGER</h1><p className="sub" style={{ marginTop: 6 }}>초대받은 운영진만 사용할 수 있습니다.</p></div>
    <ErrorNote text={a.error || note || ''} /><button className="btn prim" disabled={a.busy} onClick={() => a.run(async () => { await login(); done() })}>{a.busy ? '브라우저에서 로그인하세요' : 'Google 계정으로 로그인'}</button>
    {!isBaked && !a.busy && <button className="btn ghost sm" onClick={() => { setConn(null); done() }}>서버 연결 다시 설정</button>}</div></div>
}

const NAV = [['dashboard', '대시보드', LayoutDashboard], ['members', '회원 관리', Users], ['events', '일정·출석 관리', CalendarDays], ['settings', '설정', Cog]] as const
function Shell({ page, out }: { page: Page; out: () => void }) {
  const { session, go } = useStore()
  return <div className="app"><nav className="side" aria-label="메뉴"><div className="brand">SANTAMIN<small>산타민 운영 관리</small></div>
    {NAV.map(([id, name, I]) => <button key={id} className="nav" aria-current={page === id ? 'page' : undefined} onClick={() => go(id)}><I size={18} />{name}</button>)}
    <div className="who"><div>{session.me.name}<small>{session.me.role === 'owner' ? '최고 관리자' : '운영진'}</small></div><button className="btn ghost icon" aria-label="로그아웃" title="로그아웃" onClick={out}><LogOut size={17} /></button></div></nav>
    <main className="main"><div className="page">{(session.server ?? 0) < 6 && <p className="notice red" role="alert" style={{ marginBottom: 14 }}><b>서버 업데이트가 필요합니다.</b> {session.me.role === 'owner' ? '앱과 서버의 버전이 달라 벙주 같은 새 기능을 쓸 수 없습니다. Supabase SQL Editor에서 서버 업데이트 SQL을 실행한 뒤 앱을 다시 시작하세요.' : '최고 관리자에게 서버 업데이트를 요청하세요. 그동안 벙주 같은 새 기능은 쓸 수 없습니다.'}</p>}{page === 'dashboard' ? <Dashboard /> : page === 'members' ? <Members /> : page === 'events' ? <Events /> : <Settings />}</div></main></div>
}
