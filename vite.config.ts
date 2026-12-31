import { defineConfig } from 'vitest/config'
import react from '@vitejs/plugin-react'
export default defineConfig({
  plugins: [react()],
  clearScreen: false,
  server: { port: 1420, strictPort: true },
  build: { target: 'chrome110', chunkSizeWarningLimit: 1200 },
  test: { include: ['src/**/*.test.ts'] },
})
