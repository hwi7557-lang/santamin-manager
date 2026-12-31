# SANTAMIN MANAGER

산타민 운영진용 회원·일정·출석 관리 프로그램입니다. Windows 앱(Tauri 2 + React)과 Supabase 서버로 구성됩니다.

## 폴더

| 위치 | 내용 |
| --- | --- |
| `supabase/migrations` | 테이블, 권한, 출석 계산, API 함수 |
| `supabase/setup.sql` | 위 파일을 합친 최초 설치용 SQL |
| `supabase/update.sql` | 이미 설치한 서버용 누적 업데이트 (0005부터) |
| `src` | 앱 화면 |
| `src-tauri` | Windows 앱, 로그인 수신, 로그인 정보 암호화, 설치 설정 |
| `tests` | 서버 규칙·권한 시험, 화면 시험 |

## 설계 원칙

- 앱은 테이블을 직접 읽거나 쓰지 못합니다. `public` 스키마의 함수만 호출하며, 모든 함수가 첫 줄에서 `app.me()` 또는 `app.owner()`로 권한을 확인합니다.
- 분기 실적과 회원 상태는 저장하지 않고 `app.states(날짜)`가 매번 계산합니다. 규칙을 바꿀 때는 이 함수와 `tests/server.test.mjs`를 함께 고칩니다.
- 운영 중인 서버를 바꿀 때는 새 번호의 파일을 추가하고, `setup.sql`과 `update.sql`에도 합칩니다. 여러 번 실행해도 안전하게 작성하고, `session_start`의 `server` 번호와 `src/App.tsx`의 확인 번호를 함께 올립니다.

## 시험

PostgreSQL 16 이상이 필요합니다. 시험용 데이터베이스만 만들고 지웁니다.

```bash
npm ci
export TEST_PG=postgres://postgres:postgres@127.0.0.1:5432/postgres
npm test                 # 서버 규칙·권한, 엑셀·검색
npx playwright install chromium && node tests/ui.mjs   # 화면
bash tests/nonsuper.sh   # Supabase와 같은 제한된 계정으로 설치
```

## Windows에서 직접 빌드

Node.js 22, Rust, Visual Studio Build Tools(C++)를 설치한 뒤 실행합니다.

```powershell
npm ci
npx tauri build
```

`VITE_SUPABASE_URL`과 `VITE_SUPABASE_KEY`(publishable 키) 환경 변수를 넣고 빌드하면 운영진이 연결 코드를 입력하지 않아도 됩니다. `sb_secret_` 또는 `service_role` 키는 절대 넣지 마세요.

## 자동 업데이트와 배포

1. GitHub에 **공개** 저장소를 만들고 이 폴더를 올립니다. 소스에는 회원 정보나 비밀 키가 없습니다. 비공개 저장소의 설치파일은 앱이 내려받을 수 없습니다.
2. PC에서 `npx tauri signer generate -w santamin.key`를 실행하고 암호를 정합니다. **키 파일과 암호를 잃으면 설치된 앱에 업데이트를 보낼 수 없으므로** 안전한 곳에 따로 보관합니다.
3. 저장소의 Settings > Secrets and variables > Actions에 등록합니다.

| 종류 | 이름 | 값 |
| --- | --- | --- |
| Secret | `TAURI_SIGNING_PRIVATE_KEY` | `santamin.key` 파일 내용 |
| Secret | `TAURI_SIGNING_PRIVATE_KEY_PASSWORD` | 2번에서 정한 암호 |
| Variable | `TAURI_UPDATER_PUBKEY` | `santamin.key.pub` 파일 내용 |
| Variable | `SUPABASE_URL` | Supabase Project URL |
| Variable | `SUPABASE_PUBLISHABLE_KEY` | publishable 키 |

4. `package.json`과 `src-tauri/Cargo.toml`의 `version`, `RELEASE_NOTES.md`를 고쳐 main에 올립니다. Actions > release > **Run workflow**를 누르면 GitHub이 Windows에서 시험·설치·실행을 확인하고, 서버를 백업·업데이트한 뒤 새 버전을 공개합니다. `SUPABASE_DB_URL` Secret이 없으면 서버 업데이트는 건너뜁니다.
5. 자동 업데이트가 켜진 첫 설치파일은 각 PC에서 한 번 직접 설치합니다. 이후에는 앱이 새 버전을 알려 줍니다.
