import { readFileSync, readdirSync } from 'node:fs'
import { randomUUID } from 'node:crypto'
import pg from 'pg'
export const ADMIN = process.env.TEST_PG ?? 'postgres://postgres:postgres@127.0.0.1:5432/postgres'
pg.types.setTypeParser(1082, v => v)
export async function freshDb(name) {
  const a = new pg.Client(ADMIN); await a.connect()
  await a.query(`drop database if exists ${name} with (force)`); await a.query(`create database ${name}`); await a.end()
  const u = new URL(ADMIN); u.pathname = '/' + name
  const c = new pg.Client(u.toString()); await c.connect()
  c.on('notice', () => {})
  await c.query(readFileSync(new URL('./stub.sql', import.meta.url), 'utf8'))
  const dir = new URL('../supabase/migrations/', import.meta.url)
  for (const f of readdirSync(dir).sort()) await c.query(readFileSync(new URL(f, dir), 'utf8'))
  await c.query(`create table app.clock (d date); insert into app.clock values ('2027-01-05');
    create or replace function app.today() returns date language sql stable as 'select d from app.clock'`)
  const db = {
    c, url: u.toString(),
    q: async (s, p) => (await c.query(s, p)).rows,
    day: d => c.query('update app.clock set d=$1', [d]),
    signup: async (email, provider = 'google') => (await c.query('insert into auth.users(email, raw_app_meta_data) values ($1,$2) returning id', [email, { provider }])).rows[0].id,
    // 실제 앱처럼 authenticated 역할로 호출
    as: async (uid, fn, args = {}, role = 'authenticated') => {
      const k = Object.keys(args), v = Object.values(args).map(x => x !== null && typeof x === 'object' && !(x instanceof Uuids) ? JSON.stringify(x) : x instanceof Uuids ? x.list : x)
      await c.query('begin')
      try {
        await c.query(`set local role ${role}`); await c.query(`select set_config('request.jwt.claim.sub', $1, true)`, [uid ?? ''])
        const r = (await c.query(`select public.${fn}(${k.map((n, i) => `${n} => $${i + 1}`).join(', ')}) as r`, v)).rows[0].r
        await c.query('commit'); return r
      } catch (e) { await c.query('rollback'); throw e }
    },
  }
  return db
}
export class Uuids { constructor(list) { this.list = list } }
export const uu = (...l) => new Uuids(l)
export const person = (o = {}) => ({ id: randomUUID(), nickname: '회원' + Math.random().toString(36).slice(2, 7), birth_year: 1990, gender: '남', sido: '서울특별시', sigungu: '강남구', joined_on: '2026-05-01', phone: null, ...o })
export const event = (o = {}) => ({ id: randomUUID(), title: '북한산 산행', type: '산행', start_on: '2027-01-20', place: '북한산', ...o })
