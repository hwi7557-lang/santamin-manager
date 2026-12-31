//! 로그인 토큰 보관. Windows 사용자 계정에 묶인 DPAPI로 암호화하므로 파일을 다른 PC로 복사해도 쓸 수 없다.
use serde_json::{Map, Value};
use std::path::PathBuf;
use std::sync::Mutex;
use tauri::Manager;

static LOCK: Mutex<()> = Mutex::new(());

fn file(app: &tauri::AppHandle) -> Result<PathBuf, String> {
    let dir = app.path().app_local_data_dir().map_err(|e| e.to_string())?;
    std::fs::create_dir_all(&dir).map_err(|e| e.to_string())?;
    Ok(dir.join("session.bin"))
}
fn load(app: &tauri::AppHandle) -> Map<String, Value> {
    file(app).ok().and_then(|p| std::fs::read(p).ok()).and_then(|b| crypt(&b, false)).and_then(|b| serde_json::from_slice(&b).ok()).unwrap_or_default()
}

#[tauri::command]
pub async fn secret_get(app: tauri::AppHandle, key: String) -> Option<String> {
    let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    load(&app).get(&key).and_then(|v| v.as_str()).map(str::to_owned)
}

#[tauri::command]
pub async fn secret_set(app: tauri::AppHandle, key: String, value: Option<String>) -> Result<(), String> {
    let _g = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    let mut m = load(&app);
    match value {
        Some(v) => m.insert(key, Value::String(v)),
        None => m.remove(&key),
    };
    let data = crypt(Value::Object(m).to_string().as_bytes(), true).ok_or("로그인 정보를 저장하지 못했습니다.")?;
    std::fs::write(file(&app)?, data).map_err(|e| e.to_string())
}

#[cfg(windows)]
fn crypt(input: &[u8], protect: bool) -> Option<Vec<u8>> {
    use windows_sys::Win32::Foundation::LocalFree;
    use windows_sys::Win32::Security::Cryptography::{CryptProtectData, CryptUnprotectData, CRYPTPROTECT_UI_FORBIDDEN, CRYPT_INTEGER_BLOB};
    let src = CRYPT_INTEGER_BLOB { cbData: u32::try_from(input.len()).ok()?, pbData: input.as_ptr() as *mut u8 };
    let mut out = CRYPT_INTEGER_BLOB { cbData: 0, pbData: std::ptr::null_mut() };
    // SAFETY: src는 호출 동안 유효하고, out은 성공했을 때만 읽은 뒤 LocalFree로 해제한다.
    unsafe {
        let ok = if protect {
            CryptProtectData(&src, std::ptr::null(), std::ptr::null(), std::ptr::null(), std::ptr::null(), CRYPTPROTECT_UI_FORBIDDEN, &mut out)
        } else {
            CryptUnprotectData(&src, std::ptr::null_mut(), std::ptr::null(), std::ptr::null(), std::ptr::null(), CRYPTPROTECT_UI_FORBIDDEN, &mut out)
        };
        if ok == 0 || out.pbData.is_null() {
            return None;
        }
        let v = std::slice::from_raw_parts(out.pbData, out.cbData as usize).to_vec();
        LocalFree(out.pbData as _);
        Some(v)
    }
}
#[cfg(not(windows))]
fn crypt(input: &[u8], _protect: bool) -> Option<Vec<u8>> {
    Some(input.to_vec()) // 개발용. 배포 대상은 Windows뿐이다.
}
