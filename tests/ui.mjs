// 화면 시험: 실제 사용 순서대로 눌러 보고 결과를 확인한다. node tests/ui.mjs
import { spawn } from 'node:child_process'
import { mkdirSync } from 'node:fs'
import assert from 'node:assert/strict'
import { chromium } from 'playwright'
import exceljs from 'exceljs'
import { freshDb } from './db.mjs'
import { gateway, session } from './gateway.mjs'
const OUT = process.env.SHOTS ?? '/tmp/shots'; mkdirSync(OUT, { recursive: true })
const db = await freshDb('santamin_ui'); await db.day('2027-02-18')
await db.q(`select app.setup_owner('owner@gmail.com','시완')`); const own = await db.signup('owner@gmail.com')
await db.q(`insert into staff(email,name) values ('kim@gmail.com','김운영')`); const kim = await db.signup('kim@gmail.com')
const gw = gateway(db.url, 54321), vite = spawn('npx', ['vite', '--port', '1420'], { env: { ...process.env, VITE_SUPABASE_URL: 'http://127.0.0.1:54321', VITE_SUPABASE_KEY: 'sb_publishable_test' }, detached: true, stdio: 'ignore' })
await new Promise(r => setTimeout(r, 2500))
const b = await chromium.launch(process.env.CHROMIUM ? { executablePath: process.env.CHROMIUM } : {}), errs = []
const open = async (sub) => { const c = await b.newContext({ viewport: { width: 1440, height: 900 }, acceptDownloads: true, locale: 'ko-KR' }), p = await c.newPage(); p.on('pageerror', e => errs.push(e.message)); p.on('console', m => m.type() === 'error' && !/WebSocket|ERR_|Failed to load/.test(m.text()) && errs.push(m.text())); if (sub) await c.addInitScript(s => { if (!sessionStorage.getItem('santamin-auth')) sessionStorage.setItem('santamin-auth', s) }, session(sub)); await p.goto('http://127.0.0.1:1420'); return p }
const shot = (p, n) => p.screenshot({ path: `${OUT}/${n}.png` })
let step = ''; const T = async (n, f) => { step = n; await f(); console.log('✔', n) }
const nav = (p, n) => p.getByRole('navigation').getByRole('button', { name: n }).click()
const modal = p => p.getByRole('dialog').last(), field = (p, n) => modal(p).getByLabel(n, { exact: false }).first(), btn = (p, n) => modal(p).getByRole('button', { name: n, exact: true }).click()
const toast = async (p, re) => { await p.getByRole('status').filter({ hasText: re }).waitFor({ timeout: 5000 }) }
let p, k
try {
  await T('로그인 전 화면', async () => { const x = await open(); await x.getByText('Google 계정으로 로그인').waitFor(); await shot(x, '01-login'); await x.context().close() })
  p = await open(own); k = await open(kim)
  await T('빈 대시보드', async () => { await p.getByRole('heading', { name: '대시보드' }).waitFor(); await shot(p, '02-empty') })
  await T('엑셀 양식 내려받아 채운 뒤 일괄 등록 (오류·중복 확인)', async () => {
    await nav(p, '회원 관리'); await p.getByRole('button', { name: '엑셀로 일괄 등록' }).click()
    const [d] = await Promise.all([p.waitForEvent('download'), btn(p, '전용 양식 받기')]); await d.saveAs('/tmp/form.xlsx')
    const wb = new exceljs.Workbook(); await wb.xlsx.readFile('/tmp/form.xlsx'); const ws = wb.getWorksheet('회원 등록')
    const N = '바람꽃 산토끼 구름나그네 도토리 능선지기 새벽별 솔향기 막걸리 하늘소 돌담길 이슬비 청설모 정상석 봄동산 너럭바위 물소리 해돋이 단풍잎 억새풀 까치밥 산울림 두루미 옹달샘 별헤는밤 참나무 느린걸음 솔방울 꽃길 백운대 인수봉'.split(' ')
    const R = [['서울특별시', '강남구'], ['경기도', '수원시'], ['인천광역시', '서해구'], ['서울특별시', '노원구']]
    N.forEach((n, i) => { const r = ws.getRow(i + 2); r.getCell(1).value = n; r.getCell(2).value = 1972 + i; r.getCell(3).value = i % 2 ? '여' : '남'; r.getCell(4).value = R[i % 4][0]; r.getCell(5).value = R[i % 4][1]; r.getCell(6).value = `2025-${String(i % 12 + 1).padStart(2, '0')}-1${i % 9}`; if (i % 3) r.getCell(7).value = `010-2000-${1000 + i}` })
    ws.getRow(33).getCell(1).value = '꽃 길'; ws.getRow(33).getCell(2).value = 88; await wb.xlsx.writeFile('/tmp/form2.xlsx')
    await modal(p).locator('input[type=file]').setInputFiles('/tmp/form2.xlsx'); await modal(p).getByText('오류 1명').waitFor(); assert.ok(await modal(p).getByRole('button', { name: '31명 등록' }).isDisabled()); await shot(p, '03-import')
    await modal(p).getByLabel('33행 등록').uncheck(); await modal(p).getByText(/중복 후보 1명을/).click(); await btn(p, '30명 등록'); await toast(p, '30명')
    assert.equal((await db.q('select count(*)::int c from members'))[0].c, 30)
  })
  await T('회원 등록: 필수값 확인, 신입 2명', async () => {
    for (const [n, j, y] of [['시완', '2027-01-15', 1991], ['새내기', '2027-01-28', 1995]]) {
      await p.getByRole('button', { name: '회원 등록', exact: true }).click(); await btn(p, '등록'); await modal(p).getByText('닉네임을 입력하세요.').waitFor()
      await field(p, '닉네임').fill(n); await field(p, '출생년도').fill(String(y)); await field(p, '성별').selectOption('남'); await field(p, '시·도').selectOption('경기도'); await field(p, '시·군·구').selectOption('성남시'); await field(p, '실제 가입일').fill(j); await btn(p, '등록'); await toast(p, '등록했습니다'); await modal(p).waitFor({ state: 'detached' }).catch(() => {})
    }
  })
  await T('필수 3개만으로 등록', async () => {
    await p.getByRole('button', { name: '회원 등록', exact: true }).click(); await field(p, '닉네임').fill('홍길'); await field(p, '출생년도').fill('1988'); await field(p, '성별').selectOption('여'); await shot(p, '03b-form'); await btn(p, '등록'); await toast(p, '등록했습니다'); await modal(p).waitFor({ state: 'detached' })
    await p.getByRole('button', { name: '홍길' }).click(); await shot(p, '03c-detail'); await p.keyboard.press('Escape'); const { id } = (await db.q(`select id from members where nickname='홍길'`))[0]; for (const t of ['attendances', 'member_periods', 'member_status_logs']) await db.q(`delete from ${t} where member_id=$1`, [id]); await db.q('delete from members where id=$1', [id]); await db.q('delete from review_state where member_id=$1', [id]); await p.reload(); await nav(p, '회원 관리')
  })
  await T('중복 후보 안내', async () => { await p.getByRole('button', { name: '회원 등록', exact: true }).click(); await field(p, '닉네임').fill('시 완'); await field(p, '출생년도').fill('1980'); await field(p, '성별').selectOption('남'); await field(p, '시·도').selectOption('세종특별자치시'); await field(p, '실제 가입일').fill('2026-01-15'); await btn(p, '등록'); await modal(p).getByText('비슷한 회원이 있습니다').waitFor(); await shot(p, '04-dup'); await btn(p, '입력으로 돌아가기'); await btn(p, '취소') })
  await T('초성 검색과 정렬', async () => { const s = p.getByLabel('닉네임 또는 전화번호 검색'); await s.fill('ㅅㅇ'); await p.getByRole('button', { name: '시완' }).waitFor(); assert.equal(await p.locator('tbody tr').count(), 2); await s.fill('20001001'); assert.equal(await p.locator('tbody tr').count(), 1); await s.fill(''); assert.match(await p.locator('tbody tr').first().innerText(), /새내기/); await shot(p, '05-members') })
  await T('일정 등록과 참석자 다중 선택', async () => {
    for (const [t, d, ty] of [['신년 산행', '2027-01-09', '산행'], ['2월 정기모임', '2027-02-27', '정모'], ['관악산 산행', '2027-03-20', '산행']]) {
      await nav(k, '일정·출석'); await k.getByRole('button', { name: '일정 등록' }).click(); await field(k, '일정명').fill(t); await field(k, '일정 유형').selectOption(ty); await field(k, '장소').fill('사당역 4번 출구'); await field(k, '일정 날짜').fill(d); await field(k, '시작 시간').fill('09:00'); await btn(k, '등록'); await k.getByRole('button', { name: '참석자 선택' }).waitFor()
      if (t !== '관악산 산행') { await btn(k, '참석자 선택'); const names = t === '신년 산행' ? ['ㅂㄹㄲ', '산토끼', '도토리', '능선', '솔', '막걸리', '하늘소', '돌담길', '이슬비', '청설모', '정상석'] : ['시와', '단풍', 'ㅇㅅㅍ', '도토리']
        for (const n of names) { await modal(k).getByLabel('회원 검색').fill(n); await modal(k).locator('.pane').first().locator('.opt').first().click() } await modal(k).getByLabel('회원 검색').fill(''); await shot(k, '06-pick'); await btn(k, '참석자 저장'); await toast(k, '추가') }
      await modal(k).getByRole('button', { name: '닫기' }).click()
    }
    const s = (await db.as(own, 'members_list')).find(m => m.nickname === '시완'); assert.equal(s.label, '충족'); assert.equal(s.note, '기한 후 참석')
  })
  await T('벙주 선택, 참석자 미리보기, 바깥 눌러 닫기', async () => {
    await k.getByRole('button', { name: '일정 등록' }).click(); await field(k, '일정명').fill('도봉산 벙'); await field(k, '장소').fill('도봉산역'); await field(k, '일정 날짜').fill('2027-03-13')
    const c = modal(k).getByRole('combobox', { name: /벙주/ }); await c.click(); await c.fill('ㅂㅇㄷ'); await modal(k).getByRole('option', { name: '백운대' }).waitFor(); await shot(k, '06b-host'); await c.press('Enter'); assert.equal(await c.inputValue(), '백운대')
    await c.click(); await c.press('Escape'); await modal(k).getByRole('button', { name: '등록', exact: true }).waitFor(); await k.mouse.click(5, 5); await btn(k, '등록'); await toast(k, '등록했습니다')
    await modal(k).getByText('참석 신청 1명').waitFor(); await shot(k, '06c-detail'); await modal(k).getByText('도봉산역').click(); assert.equal(await k.getByRole('dialog').count(), 1); await k.mouse.click(5, 5); await k.getByRole('dialog').waitFor({ state: 'detached' })
    await k.mouse.move(700, 100); await k.getByRole('row', { name: /2월 정기모임/ }).hover(); await k.getByRole('tooltip').getByText(/도토리/).waitFor(); await shot(k, '06d-hover'); await k.mouse.move(700, 60); await k.getByRole('tooltip').waitFor({ state: 'detached' })
  })
  await T('첫 참석 전 회원: 가입 직후 표시, 참석 예정, 참석 다음 날 제외, 가입일 수정', async () => {
    const card = p.locator('section').filter({ hasText: '첫 참석 전 회원' }), day = async d => { await db.day(d); await p.reload(); await card.getByText(/전체 \d+명/).waitFor() }, r = n => card.getByRole('button', { name: new RegExp(n) })
    await day('2027-02-01'); await r('새내기').getByText('27일 남음').waitFor()
    await day('2027-02-18'); await r('시완').getByText('02.27 (토) 참석 예정').waitFor(); await r('새내기').getByText('10일 남음').waitFor(); await shot(p, '06e-first'); assert.equal(await r('도토리').count(), 0)
    await day('2027-02-27'); await r('시완').getByText('오늘 참석').waitFor(); await day('2027-02-28'); assert.equal(await r('시완').count(), 0); assert.equal(await r('새내기').count(), 1)
    await day('2027-02-18'); await nav(p, '회원 관리'); await p.getByRole('button', { name: '울림' }).or(p.getByRole('button', { name: '산울림' })).first().click(); await btn(p, '수정'); await field(p, '실제 가입일').fill('2027-02-10'); await btn(p, '변경 내용 확인'); await btn(p, '저장'); await toast(p, '저장했습니다'); await p.keyboard.press('Escape'); await nav(p, '대시보드'); await r('산울림').getByText('20일 남음').waitFor()
    const m = (await db.as(own, 'members_list')).find(x => x.nickname === '산울림'); await db.as(own, 'member_update', { p_id: m.id, p: { ...m, joined_on: '2025-09-12' }, p_version: m.version }); await p.reload()
  })
  await T('다른 PC에 반영 (동기화)', async () => { await p.evaluate(() => window.dispatchEvent(new Event('focus'))); await nav(p, '일정·출석'); await p.getByRole('button', { name: '관악산 산행' }).waitFor(); await shot(p, '07-events') })
  await T('참석 취소와 일정 수정·취소', async () => { await p.getByRole('button', { name: '2월 정기모임' }).click(); await btn(p, '참석자 선택'); await modal(p).getByRole('button', { name: '도토리 빼기' }).click(); await modal(p).getByLabel(/취소 사유/).fill('개인 일정'); await btn(p, '참석자 저장'); await toast(p, '취소 1명'); await modal(p).getByText('참석 취소 1명').waitFor(); await shot(p, '08-event')
    await btn(p, '일정 수정'); await field(p, '일정 날짜').fill('2027-04-03'); await modal(p).getByText(/2분기로 옮겨집니다/).waitFor(); await btn(p, '취소'); await modal(p).getByRole('button', { name: '닫기' }).click()
    await p.getByRole('button', { name: '관악산 산행' }).click(); await btn(p, '일정 취소'); await btn(p, '일정 취소'); await toast(p, '취소했습니다'); await modal(p).getByRole('button', { name: '닫기' }).click(); await p.getByRole('tab', { name: '취소된 일정 1' }).click(); await p.getByRole('button', { name: '관악산 산행' }).waitFor() })
  await T('회원 수정: 변경 전후 확인, 동시 수정 충돌', async () => {
    await nav(p, '회원 관리'); await nav(k, '회원 관리'); for (const x of [p, k]) { await x.getByRole('button', { name: '바람꽃' }).click(); await btn(x, '수정') }
    await field(p, '닉네임').fill('바람꽃향'); await btn(p, '변경 내용 확인'); await modal(p).getByText('변경 후').waitFor(); await shot(p, '09-diff'); await btn(p, '저장'); await toast(p, '저장했습니다')
    await field(k, '닉네임').fill('바람꽃2'); await btn(k, '변경 내용 확인'); await btn(k, '저장'); await modal(k).getByText(/다른 운영진이 먼저 수정/).waitFor(); assert.equal((await db.q(`select 1 from members where nickname='바람꽃2'`)).length, 0)
    await k.keyboard.press('Escape'); await k.keyboard.press('Escape'); await k.keyboard.press('Escape') })
  await T('권한별 버튼: 일반 운영진에게 휴면·탈퇴·백업 없음', async () => { await k.getByRole('dialog').waitFor({ state: 'detached' }); await k.getByRole('button', { name: '새벽별' }).click(); assert.equal(await modal(k).getByRole('button', { name: /휴면 처리|탈퇴 처리/ }).count(), 0); assert.equal(await modal(k).getByRole('button', { name: '정리 검토 지정' }).count(), 1); await k.keyboard.press('Escape'); await nav(k, '설정'); assert.equal(await k.getByRole('tab', { name: '백업·복구' }).count(), 0) })
  await T('휴면·복귀·탈퇴·재가입·정리 검토', async () => {
    const d = modal(p), go = async (b1, re, b2) => { await btn(p, b1); if (await modal(p).getByLabel('변경 사유').count()) await modal(p).getByLabel('변경 사유').selectOption('본인 요청'); await btn(p, b2 ?? b1); await toast(p, re) }
    await go('정리 검토 지정', '지정했습니다', '지정'); await go('정리 검토 해제', '해제했습니다', '해제'); await d.getByText('운영진 인정').first().waitFor()
    await go('휴면 처리', '휴면 처리했습니다'); await go('복귀 처리', '복귀 처리했습니다'); await d.getByText('첫 참석 대기').first().waitFor(); await shot(p, '10-detail'); await btn(p, '탈퇴 처리'); await shot(p, '11-withdraw'); await modal(p).getByLabel('변경 사유').selectOption('본인 요청'); await btn(p, '탈퇴 처리'); await toast(p, '탈퇴 처리했습니다'); await go('재가입 처리', '재가입 처리했습니다'); await p.keyboard.press('Escape') })
  await T('분기 전환 후 대시보드', async () => { await db.day('2027-04-01'); await db.q('update app_settings set last_job_on=null'); await db.q('select app.daily_job()'); await db.day('2027-03-05'); await p.reload(); await p.getByText('첫 참석 전 회원').waitFor(); await shot(p, '12-dashboard-mar'); await db.day('2027-04-06'); await p.reload(); await p.getByText('첫 참석 전 회원').waitFor(); await shot(p, '13-dashboard-apr'); await p.getByRole('button', { name: /^정리 검토 대상/ }).click(); await p.locator('tbody tr').first().waitFor(); await shot(p, '14-review') })
  await T('분기 실적과 엑셀 3종', async () => { await p.getByRole('tab', { name: '분기 실적' }).click(); await p.getByText('요약').waitFor(); await p.getByLabel('분기', { exact: true }).selectOption('1'); await shot(p, '15-report'); const dl = async b => { const [d] = await Promise.all([p.waitForEvent('download'), b.click()]); await d.saveAs('/tmp/x-' + d.suggestedFilename()); const wb = new exceljs.Workbook(); await wb.xlsx.readFile('/tmp/x-' + d.suggestedFilename()); return wb.worksheets[0] }
    assert.equal((await dl(p.getByRole('button', { name: /통합 출석표/ }))).rowCount, 33); await p.getByRole('tab', { name: '회원 목록' }).click(); assert.equal((await dl(p.getByRole('button', { name: '명부 엑셀' }))).rowCount > 1, true); await p.getByRole('button', { name: '초기화' }).click().catch(() => {}); await p.getByRole('button', { name: '도토리' }).click(); assert.equal((await dl(modal(p).getByRole('button', { name: '엑셀' }))).getCell('E2').value, '참석 취소'); await p.keyboard.press('Escape') })
  await T('운영진 초대와 권한 회수 → 상대 화면 즉시 차단', async () => { await nav(p, '설정'); await p.getByRole('tab', { name: '운영진' }).click(); await p.getByRole('button', { name: '운영진 초대' }).click(); await field(p, '이름').fill('박산행'); await field(p, 'Google 계정').fill('park@gmail.com'); await btn(p, '초대'); await toast(p, '초대했습니다'); await shot(p, '16-staff'); await p.getByRole('row', { name: /김운영/ }).getByRole('button', { name: '탈퇴 처리' }).click(); await btn(p, '권한 회수'); await toast(p, '회수했습니다'); await k.getByRole('tab', { name: '변경 이력' }).click(); await k.getByText('Google 계정으로 로그인').waitFor(); await k.getByText(/접근 권한이 없습니다|초대된 운영진/).waitFor() })
  await T('변경 이력', async () => { await p.getByRole('tab', { name: '변경 이력' }).click(); await p.getByRole('cell', { name: '운영진 탈퇴' }).first().waitFor(); await shot(p, '17-audit') })
  await T('백업, 암호 파일 저장, 변경, 복구', async () => { await p.getByRole('tab', { name: '백업·복구' }).click(); await p.getByRole('button', { name: '지금 백업' }).click(); await toast(p, '만들었습니다'); await p.locator('tbody tr').first().getByRole('button', { name: 'PC에 저장' }).click(); await modal(p).getByLabel('파일 암호 (10자 이상)').fill('santamin-2027'); await modal(p).getByLabel('파일 암호 확인').fill('santamin-2027'); const [d] = await Promise.all([p.waitForEvent('download'), btn(p, '저장')]); await d.saveAs('/tmp/b.smb')
    const n0 = (await db.q('select count(*)::int c from members'))[0].c; await db.as(own, 'member_create', { p: { id: crypto.randomUUID(), nickname: '지워질회원', birth_year: 1990, gender: '남', sido: '경기도', sigungu: '수원시', joined_on: '2027-04-01' } })
    await p.getByRole('button', { name: '백업 파일 불러오기' }).click(); await modal(p).locator('input[type=file]').setInputFiles('/tmp/b.smb'); await modal(p).getByLabel('파일 암호').fill('santamin-2027'); await btn(p, '불러오기'); await toast(p, '추가했습니다')
    await p.getByRole('row', { name: /파일에서 불러옴/ }).getByRole('button', { name: '복구' }).click(); await modal(p).getByLabel(/복구합니다/).fill('복구합니다'); await shot(p, '18-restore'); await btn(p, '복구 실행'); await toast(p, '복구했습니다'); assert.equal((await db.q('select count(*)::int c from members'))[0].c, n0) })
  await T('테마 3종과 재시작 후 유지', async () => { await p.getByRole('tab', { name: '화면' }).click(); for (const [n, i] of [['화이트', 'white'], ['블랙', 'black']]) { await p.getByRole('button', { name: new RegExp('^' + n) }).click(); await nav(p, '대시보드'); await p.getByText('첫 참석 전 회원').waitFor(); await shot(p, '19-' + i); await nav(p, '회원 관리'); await p.locator('tbody tr').first().waitFor(); await shot(p, '20-' + i); await nav(p, '설정') } await p.reload(); assert.equal(await p.evaluate(() => document.documentElement.dataset.theme), 'black') })
  await T('인터넷 끊김: 화면 잠금, 다시 연결', async () => { await p.getByRole('heading', { name: '대시보드' }).waitFor(); await p.context().setOffline(true); await p.getByText('연결할 수 없습니다').waitFor(); assert.equal(await p.getByText('도토리').count(), 0); await p.context().setOffline(false); await p.getByRole('heading', { name: '대시보드' }).waitFor() })
  assert.deepEqual(errs, [])
  console.log('화면 시험 전체 통과')
} catch (e) { console.log('✖', step, e.message.slice(0, 1200)); if (p) await shot(p, 'fail-p'); if (k) await shot(k, 'fail-k').catch(() => {}); console.log(errs); process.exitCode = 1 }
await b.close(); await gw.close(); await db.c.end(); process.kill(-vite.pid)
