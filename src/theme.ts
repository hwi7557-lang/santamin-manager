export const THEMES = [
  { id: 'base', name: '기본', desc: '밝은 회색 배경의 추천 디자인' },
  { id: 'white', name: '화이트', desc: '흰색 중심의 단순한 디자인' },
  { id: 'black', name: '블랙', desc: '어두운 배경 디자인' },
] as const
export type ThemeId = (typeof THEMES)[number]['id']
export const getTheme = (): ThemeId => { const t = localStorage.getItem('theme'); return THEMES.some(x => x.id === t) ? t as ThemeId : 'base' }
export const setTheme = (t: ThemeId) => { localStorage.setItem('theme', t); document.documentElement.dataset.theme = t }
export const initTheme = () => { document.documentElement.dataset.theme = getTheme() }
