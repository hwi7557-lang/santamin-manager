import { createClient, type SupabaseClient } from '@supabase/supabase-js'
import { invoke } from '@tauri-apps/api/core'
import { listen } from '@tauri-apps/api/event'
import { inApp, openBrowser, secureStorage } from './platform'

export class ApiError extends Error { constructor(message: string, public code: 'OFFLINE' | 'NOT_STAFF' | 'CONFLICT' | 'REAUTH' | 'OTHER') { super(message) } }

// 서버 주소와 공개 키. 공개 키는 비밀이 아니며 권한은 서버가 검사한다.
export interface Conn { url: string; key: string }
const baked: Conn = { url: import.meta.env.VITE_SUPABASE_URL ?? '', key: import.meta.env.VITE_SUPABASE_KEY ?? '' }
export const isBaked = !!(baked.url && baked.key)
export function getConn(): Conn | null {
  if (isBaked) return baked
  try { const c = JSON.parse(localStorage.getItem('conn') ?? 'null'); return c?.url && c?.key ? c : null } catch { return null }
}
export const encodeConn = (c: Conn) => 'SM1.' + btoa(JSON.stringify([c.url, c.key])).replace(/=+$/, '')
export function decodeConn(code: string): Conn | null {
  try {
    const [url, key] = JSON.parse(atob(code.trim().replace(/^SM1\./, '')))
    return validConn({ url, key })
  } catch { return null }
}
export function validConn(c: Conn): Conn | null {
  const url = parseUrl(c.url), key = parseKey(c.key)
  return url && key ? { url, key } : null
}
/** 주소 뒤의 /rest/v1/, 따옴표, 'URL=' 같은 군더더기나 관리 화면 주소를 넣어도 서버 주소만 골라낸다 */
export function parseUrl(s: string): string | null {
  const m = s.match(/(?:^|[^a-z0-9.-])([a-z0-9-]+)\.supabase\.co(?![a-z0-9.-])/i) ?? s.match(/supabase\.com\/dashboard\/project\/([a-z0-9]{15,})/i)
  return m ? `https://${m[1].toLowerCase()}.supabase.co` : null
}
/** 공개 키만 받는다. 비밀 키가 섞여 있으면 거부한다. */
export function parseKey(s: string): string | null {
  if (/sb_secret_/.test(s)) return null
  const p = s.match(/sb_publishable_[A-Za-z0-9_-]{8,}/); if (p) return p[0]
  const j = s.match(/eyJ[\w-]+\.([\w-]+)\.[\w-]+/); if (!j) return null
  try { return JSON.parse(atob(j[1].replace(/-/g, '+').replace(/_/g, '/'))).role === 'anon' ? j[0] : null } catch { return null }
}
export const setConn = (c: Conn | null) => { if (c) localStorage.setItem('conn', JSON.stringify(c)); else localStorage.removeItem('conn'); client = null }

let client: SupabaseClient | null = null
export function sb(): SupabaseClient {
  if (!client) {
    const c = getConn()
    if (!c) throw new ApiError('서버 연결이 필요합니다.', 'OTHER')
    client = createClient(c.url, c.key, { auth: { flowType: 'pkce', persistSession: true, autoRefreshToken: true, detectSessionInUrl: false, storage: secureStorage, storageKey: 'santamin-auth' } })
  }
  return client
}

export async function rpc<T = unknown>(fn: string, args?: Record<string, unknown>): Promise<T> {
  const { data, error, status } = await sb().rpc(fn, args)
  if (!error) return data as T
  if (status === 0 || /failed to fetch|networkerror|load failed/i.test(error.message)) throw new ApiError('인터넷 연결을 확인하세요. 저장되지 않았을 수 있습니다.', 'OFFLINE')
  if (status >= 500 || status === 540) throw new ApiError('서버가 응답하지 않습니다. 잠시 후 다시 시도하세요. 계속되면 최고 관리자에게 서버 상태 확인을 요청하세요.', 'OFFLINE')
  const d = error.details ?? ''
  if (d === 'NOT_STAFF' || status === 401) throw new ApiError(d ? error.message : '로그인이 만료되었습니다. 다시 로그인하세요.', 'NOT_STAFF')
  if (d === 'CONFLICT' || d === 'REAUTH') throw new ApiError(error.message, d)
  // 한국어로 쓴 안내만 그대로 보여준다
  throw new ApiError(/[가-힣]/.test(error.message) ? error.message : '처리하지 못했습니다. 입력 내용을 확인하고 다시 시도하세요.', 'OTHER')
}

/** 기본 브라우저에서 Google 로그인. 비밀번호는 앱을 거치지 않는다. */
export async function login(): Promise<void> {
  if (!inApp) throw new ApiError('설치된 앱에서만 로그인할 수 있습니다.', 'OTHER')
  let unlisten = () => {}
  const result = new Promise<string>((ok, fail) => {
    const timer = setTimeout(() => fail(new ApiError('로그인 시간이 지났습니다. 다시 시도하세요.', 'OTHER')), 300_000)
    void listen<string>('oauth-callback', e => { clearTimeout(timer); ok(e.payload) }).then(u => { unlisten = u })
  })
  try {
    const port = await invoke<number>('oauth_start')
    const { data, error } = await sb().auth.signInWithOAuth({ provider: 'google', options: { redirectTo: `http://127.0.0.1:${port}/callback`, skipBrowserRedirect: true, queryParams: { prompt: 'select_account' } } })
    if (error || !data.url) throw new ApiError('로그인 화면을 열지 못했습니다. 인터넷 연결을 확인하세요.', 'OFFLINE')
    await openBrowser(data.url)
    const q = new URLSearchParams(await result), code = q.get('code')
    if (!code) throw new ApiError(/saving new user|NOT_INVITED/i.test(q.get('error_description') ?? '') ? '초대된 운영진 계정이 아닙니다. 최고 관리자에게 초대를 요청하세요.' : '로그인이 취소되었거나 실패했습니다. 다시 시도하세요.', 'OTHER')
    const ex = await sb().auth.exchangeCodeForSession(code)
    if (ex.error) throw new ApiError('로그인을 완료하지 못했습니다. 다시 시도하세요.', 'OTHER')
  } finally { unlisten() }
}
export const logout = async () => { await sb().auth.signOut({ scope: 'local' }).catch(() => {}) }
export const hasSession = async () => !!(await sb().auth.getSession()).data.session

/** 다른 PC의 변경 감지. 실시간 연결이 끊겨도 창을 다시 볼 때와 2분마다 확인한다. */
export function watchChanges(onChange: () => void): () => void {
  let rev: number | null = null, stop = false
  const poll = async () => {
    const { data } = await sb().from('change_feed').select('rev').maybeSingle()
    if (stop || !data) return
    if (rev !== null && data.rev !== rev) onChange()
    rev = data.rev
  }
  const ch = sb().channel('feed').on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'change_feed' }, p => {
    const r = (p.new as { rev: number }).rev; if (r !== rev) { rev = r; onChange() }
  }).subscribe()
  void poll()
  const t = setInterval(poll, 120_000), f = () => void poll()
  window.addEventListener('focus', f)
  return () => { stop = true; clearInterval(t); window.removeEventListener('focus', f); void sb().removeChannel(ch) }
}
