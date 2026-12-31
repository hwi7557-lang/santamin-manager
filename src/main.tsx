import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import 'pretendard/dist/web/variable/pretendardvariable-dynamic-subset.css'
import './styles.css'
import { App } from './App'
import { initTheme } from './theme'
initTheme()
createRoot(document.getElementById('root')!).render(<StrictMode><App /></StrictMode>)
