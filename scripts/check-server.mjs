// 배포 전에 서버 주소, 공개 키, 접속 주소가 같은 산타민 서버를 가리키는지 실제로 접속해 확인한다.
const { VITE_SUPABASE_URL: url = '', VITE_SUPABASE_KEY: key = '', DB = '' } = process.env
const stop = m => { console.log(`::error::${m}`); process.exit(1) }
const ref = url.match(/^https:\/\/([a-z0-9]{20})\.supabase\.co$/)?.[1]
if (!ref) stop(`SUPABASE_URL이 올바르지 않습니다(현재 값: ${url || '없음'}). Supabase의 Project URL을 넣으세요. https:// 와 .supabase.co 사이는 영문 소문자·숫자 20자입니다.`)
if (!/^(sb_publishable_|eyJ)/.test(key)) stop('SUPABASE_PUBLISHABLE_KEY에는 sb_publishable_로 시작하는 공개 키를 넣으세요.')
const dbRef = DB.match(/postgres\.([a-z0-9]{20})[:@]/)?.[1] ?? DB.match(/@db\.([a-z0-9]{20})\.supabase/)?.[1]
if (dbRef && dbRef !== ref) stop('SUPABASE_URL과 SUPABASE_DB_URL이 서로 다른 Supabase 프로젝트를 가리킵니다.')
const call = (p, o = {}) => fetch(url + p, { ...o, headers: { apikey: key, 'content-type': 'application/json' }, signal: AbortSignal.timeout(20000) }).catch(() => stop('서버에 접속할 수 없습니다. SUPABASE_URL이 맞는지, Supabase 프로젝트가 정지되지 않았는지 확인하세요.'))
const a = await call('/auth/v1/settings')
if (!a.ok) stop(`서버가 공개 키를 받아들이지 않습니다(${a.status}). SUPABASE_PUBLISHABLE_KEY를 확인하세요.`)
if (!(await a.json()).external?.google) stop('Supabase에서 Google 로그인이 꺼져 있습니다.')
const r = await call('/rest/v1/rpc/session_start', { method: 'POST', body: '{}' })
if (r.status === 404) stop('이 서버에 산타민 데이터 구조가 없습니다. 다른 프로젝트 주소이거나 서버 설치 SQL이 실행되지 않았습니다.')
if (r.ok) stop('로그인하지 않은 접속이 허용되어 있습니다. 배포를 중단합니다.')
console.log('서버 확인 완료')
