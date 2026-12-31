// Windows 앱 기능. 개발용 브라우저에서도 화면을 띄울 수 있게 나눠 둔다.
import { invoke, isTauri } from '@tauri-apps/api/core'

export const inApp = isTauri()

/** 로그인 정보만 Windows 사용자 계정으로 암호화해 보관한다. 회원 데이터는 저장하지 않는다. */
export const secureStorage = {
  getItem: (k: string): Promise<string | null> | string | null => inApp ? invoke<string | null>('secret_get', { key: k }) : sessionStorage.getItem(k),
  setItem: (k: string, v: string): Promise<void> | void => inApp ? invoke('secret_set', { key: k, value: v }) : sessionStorage.setItem(k, v),
  removeItem: (k: string): Promise<void> | void => inApp ? invoke('secret_set', { key: k, value: null }) : sessionStorage.removeItem(k),
}

/** 저장 위치를 물어보고 파일로 저장. 취소하면 false */
export async function saveFile(name: string, bytes: Uint8Array): Promise<boolean> {
  if (inApp) return invoke<boolean>('save_file', bytes, { headers: { 'x-name': encodeURIComponent(name) } })
  const a = document.createElement('a')
  a.href = URL.createObjectURL(new Blob([bytes as BlobPart])); a.download = name; a.click()
  setTimeout(() => URL.revokeObjectURL(a.href), 5000)
  return true
}
export async function openBrowser(url: string) {
  if (inApp) await (await import('@tauri-apps/plugin-opener')).openUrl(url); else window.open(url, '_blank')
}
export async function appVersion(): Promise<string> {
  return inApp ? (await import('@tauri-apps/api/app')).getVersion() : '개발용'
}

export type UpdateState = { kind: 'none' } | { kind: 'off'; message: string } | { kind: 'available'; version: string; notes: string; install: (onProgress: (pct: number) => void) => Promise<void> }
export async function checkUpdate(): Promise<UpdateState> {
  if (!inApp) return { kind: 'off', message: '설치된 앱에서만 확인할 수 있습니다.' }
  try {
    const u = await (await import('@tauri-apps/plugin-updater')).check()
    if (!u) return { kind: 'none' }
    return { kind: 'available', version: u.version, notes: u.body ?? '', install: async on => {
      let total = 0, got = 0
      await u.downloadAndInstall(e => { if (e.event === 'Started') total = e.data.contentLength ?? 0; if (e.event === 'Progress') { got += e.data.chunkLength; if (total) on(Math.round(got / total * 100)) } })
      await (await import('@tauri-apps/plugin-process')).relaunch()
    } }
  } catch { return { kind: 'off', message: '업데이트 서버에 연결할 수 없거나 아직 설정되지 않았습니다.' } }
}
