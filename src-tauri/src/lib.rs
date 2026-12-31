mod oauth;
mod secret;

use tauri::Manager;
use tauri_plugin_dialog::DialogExt;

/// 저장 위치를 사용자에게 물어본 뒤에만 파일을 쓴다. 화면 코드가 임의의 위치에 쓸 수는 없다.
#[tauri::command]
async fn save_file(app: tauri::AppHandle, request: tauri::ipc::Request<'_>) -> Result<bool, String> {
    let tauri::ipc::InvokeBody::Raw(bytes) = request.body() else { return Err("잘못된 파일 형식입니다.".into()) };
    let name = request.headers().get("x-name").and_then(|v| v.to_str().ok()).unwrap_or("SANTAMIN");
    let name = percent_encoding::percent_decode_str(name).decode_utf8_lossy().replace(['\\', '/', ':', '*', '?', '"', '<', '>', '|'], "");
    let ext = name.rsplit('.').next().unwrap_or("xlsx").to_string();
    let bytes = bytes.clone();
    let picked = tauri::async_runtime::spawn_blocking(move || {
        app.dialog().file().set_file_name(&name).add_filter(if ext == "smb" { "SANTAMIN 백업" } else { "Excel" }, &[ext.as_str()]).blocking_save_file()
    })
    .await
    .map_err(|_| "저장 창을 열지 못했습니다.".to_string())?;
    let Some(path) = picked else { return Ok(false) };
    let path = path.into_path().map_err(|_| "저장할 수 없는 위치입니다.".to_string())?;
    std::fs::write(path, bytes).map_err(|_| "파일을 저장하지 못했습니다. 같은 이름의 파일이 엑셀에서 열려 있으면 닫고 다시 시도하세요.".to_string())?;
    Ok(true)
}

pub fn run() {
    let context = tauri::generate_context!();
    let mut app = tauri::Builder::default()
        .plugin(tauri_plugin_single_instance::init(|app, _, _| {
            if let Some(w) = app.get_webview_window("main") {
                let _ = w.unminimize();
                let _ = w.set_focus();
            }
        }))
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_opener::init())
        .plugin(tauri_plugin_process::init());
    // 업데이트 서명 키를 설정한 빌드에서만 자동 업데이트를 켠다
    if context.config().plugins.0.contains_key("updater") {
        app = app.plugin(tauri_plugin_updater::Builder::new().build());
    }
    app.invoke_handler(tauri::generate_handler![save_file, secret::secret_get, secret::secret_set, oauth::oauth_start])
        .run(context)
        .expect("SANTAMIN MANAGER를 시작하지 못했습니다.");
}
