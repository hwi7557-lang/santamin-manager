// 화면 시험용 서버: 실제 PostgreSQL의 함수를 Supabase와 같은 주소 형식으로 연결한다. 배포본에는 포함되지 않는다.
import http from 'node:http'
import pg from 'pg'
export function gateway(url, port) {
  const pool = new pg.Pool({ connectionString: url, max: 5 }), state = { down: false }
  const s = http.createServer(async (q, r) => {
    const h = { 'access-control-allow-origin': '*', 'access-control-allow-headers': '*', 'access-control-allow-methods': '*', 'content-type': 'application/json' }, send = (c, b) => { r.writeHead(c, h); r.end(JSON.stringify(b)) }
    if (q.method === 'OPTIONS') return send(200, {})
    if (state.down) return q.socket.destroy()
    let body = ''; for await (const c of q) body += c
    const p = new URL(q.url, 'http://x').pathname, sub = (() => { try { return JSON.parse(Buffer.from(q.headers.authorization.split(' ')[1].split('.')[1], 'base64url')).sub } catch { return '' } })()
    if (p.startsWith('/auth/v1/logout')) return send(200, {})
    const c = await pool.connect()
    try {
      await c.query('begin'); await c.query('set local role authenticated'); await c.query(`select set_config('request.jwt.claim.sub',$1,true)`, [sub ?? ''])
      let out
      if (p === '/rest/v1/change_feed') out = (await c.query('select rev from public.change_feed')).rows
      else {
        const fn = p.replace('/rest/v1/rpc/', ''); if (!/^[a-z_]+$/.test(fn)) throw Object.assign(new Error('nf'), { code: 'PGRST202' })
        const a = JSON.parse(body || '{}'), k = Object.keys(a), types = (await c.query(`select proargnames n, proargtypes::regtype[]::text[] t from pg_proc where proname=$1 and pronamespace='public'::regnamespace`, [fn])).rows[0]
        out = (await c.query(`select public.${fn}(${k.map((n, i) => `${n} => $${i + 1}`)}) r`, k.map(n => types.t[types.n.indexOf(n)] === 'jsonb' ? JSON.stringify(a[n]) : a[n]))).rows[0].r
      }
      await c.query('commit'); send(200, out === '' ? null : out)
    } catch (e) { await c.query('rollback'); send(e.code === '42501' ? 403 : 400, { message: e.message, details: e.detail ?? null, code: e.code, hint: null }) } finally { c.release() }
  }).listen(port, '127.0.0.1')
  return { state, close: () => { s.closeAllConnections(); s.close(); return pool.end() } }
}
export const session = sub => { const b = o => Buffer.from(JSON.stringify(o)).toString('base64url'), exp = Math.floor(Date.now() / 1000) + 86400; return JSON.stringify({ access_token: `${b({ alg: 'none' })}.${b({ sub, exp, role: 'authenticated' })}.x`, refresh_token: 'x', token_type: 'bearer', expires_in: 86400, expires_at: exp, user: { id: sub, aud: 'authenticated', email: '' } }) }
