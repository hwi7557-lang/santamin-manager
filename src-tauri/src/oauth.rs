//! 기본 브라우저에서 Google 로그인을 마친 뒤 결과를 받는 임시 수신 창구. 이 PC(127.0.0.1)에서만 접속할 수 있고 한 번 받으면 닫힌다.
use std::io::{Read, Write};
use std::net::{Ipv4Addr, TcpListener};
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};
use tauri::Emitter;

const PORTS: [u16; 3] = [47831, 47832, 47833];
static CURRENT: AtomicU64 = AtomicU64::new(0);

#[tauri::command]
pub async fn oauth_start(app: tauri::AppHandle) -> Result<u16, String> {
    // Supabase의 Redirect URLs에 등록한 주소와 같아야 한다. 다른 프로그램이 쓰고 있으면 다음 번호를 쓴다.
    CURRENT.fetch_add(1, Ordering::SeqCst); // 이전 로그인 시도를 닫는다
    std::thread::sleep(Duration::from_millis(250));
    let l = PORTS.iter().find_map(|p| TcpListener::bind((Ipv4Addr::LOCALHOST, *p)).ok()).ok_or("로그인 준비에 실패했습니다. PC를 다시 시작한 뒤 시도하세요.")?;
    l.set_nonblocking(true).map_err(|e| e.to_string())?;
    let port = l.local_addr().map_err(|e| e.to_string())?.port();
    let me = CURRENT.fetch_add(1, Ordering::SeqCst) + 1;
    std::thread::spawn(move || {
        let end = Instant::now() + Duration::from_secs(300);
        while Instant::now() < end && CURRENT.load(Ordering::SeqCst) == me {
            let Ok((mut s, _)) = l.accept() else {
                std::thread::sleep(Duration::from_millis(100));
                continue;
            };
            let _ = s.set_nonblocking(false);
            let _ = s.set_read_timeout(Some(Duration::from_secs(3)));
            let mut buf = Vec::new();
            let mut chunk = [0u8; 2048];
            while buf.len() < 16384 && !buf.windows(4).any(|w| w == b"\r\n\r\n") {
                match s.read(&mut chunk) {
                    Ok(n) if n > 0 => buf.extend_from_slice(&chunk[..n]),
                    _ => break,
                }
            }
            let query = parse(&String::from_utf8_lossy(&buf));
            let (status, msg) = match &query {
                Some(q) if q.split('&').any(|p| p.starts_with("code=")) => ("200 OK", "로그인했습니다. 이 창을 닫고 SANTAMIN MANAGER로 돌아가세요."),
                Some(_) => ("200 OK", "로그인하지 못했습니다. SANTAMIN MANAGER에서 안내를 확인하세요."),
                None => ("404 Not Found", ""),
            };
            let html = format!("<!doctype html><html lang=ko><meta charset=utf-8><title>SANTAMIN MANAGER</title><body style=\"font:16px/1.6 'Malgun Gothic',sans-serif;display:grid;place-items:center;height:90vh\"><p>{msg}</p>");
            let _ = write!(s, "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n{html}", html.len());
            let _ = s.flush();
            if let Some(q) = query {
                let _ = app.emit("oauth-callback", q);
                return;
            }
        }
    });
    Ok(port)
}

fn parse(req: &str) -> Option<String> {
    let path = req.lines().next()?.strip_prefix("GET ")?.split(' ').next()?;
    path.strip_prefix("/callback?").map(str::to_owned)
}

#[cfg(test)]
mod tests {
    use super::parse;
    #[test]
    fn only_callback() {
        assert_eq!(parse("GET /callback?code=abc HTTP/1.1\r\nHost: x\r\n\r\n").as_deref(), Some("code=abc"));
        assert_eq!(parse("GET /favicon.ico HTTP/1.1\r\n\r\n"), None);
        assert_eq!(parse("POST /callback?code=abc HTTP/1.1\r\n\r\n"), None);
        assert_eq!(parse(""), None);
    }
}
