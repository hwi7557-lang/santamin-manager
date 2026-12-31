const CHO = [...'ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ']
const isSyllable = (c: string) => c >= '가' && c <= '힣'

/** 검색어 한 글자가 닉네임 한 글자와 맞는지. 초성만 쳐도, 받침을 치기 전이어도 맞는 것으로 본다. */
function charMatch(q: string, t: string): boolean {
  if (q === t) return true
  if (!isSyllable(t)) return false
  const code = t.charCodeAt(0) - 0xac00
  if (CHO.includes(q)) return CHO[Math.floor(code / 588)] === q
  if (isSyllable(q)) { const qc = q.charCodeAt(0) - 0xac00; return qc % 28 === 0 && Math.floor(qc / 28) === Math.floor(code / 28) }
  return false
}
const norm = (s: string) => [...s.normalize('NFC').toLowerCase().replace(/\s/g, '')]

export function hangulIncludes(text: string, query: string): boolean {
  const t = norm(text), q = norm(query)
  if (!q.length) return true
  for (let i = 0; i + q.length <= t.length; i++) if (q.every((c, k) => charMatch(c, t[i + k]))) return true
  return false
}
