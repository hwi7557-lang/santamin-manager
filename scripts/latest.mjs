// 앱이 확인하는 업데이트 정보 파일을 만든다: node scripts/latest.mjs 소유자/저장소 설치파일폴더 결과파일
import { readFileSync, readdirSync, writeFileSync } from 'node:fs'
const [repo, dir, out] = process.argv.slice(2), { version } = JSON.parse(readFileSync('package.json', 'utf8'))
const sig = readdirSync(dir).filter(f => f.includes(`_${version}_`) && f.endsWith('-setup.exe.sig'))
if (!repo || sig.length !== 1) throw new Error(`서명 파일을 찾을 수 없습니다: ${sig.join(', ') || '없음'}`)
writeFileSync(out, JSON.stringify({ version, notes: readFileSync('RELEASE_NOTES.md', 'utf8').trim(), pub_date: new Date().toISOString(), platforms: { 'windows-x86_64': { signature: readFileSync(`${dir}/${sig[0]}`, 'utf8').trim(), url: `https://github.com/${repo}/releases/download/v${version}/SANTAMIN-MANAGER-Setup.exe` } } }, null, 1))
