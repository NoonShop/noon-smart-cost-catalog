import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import { fileURLToPath } from 'node:url'

// `--mode mock` swaps the Supabase data layer for an in-memory one (used for UI tests only).
export default defineConfig(({ mode }) => ({
  plugins: [react()],
  resolve: {
    alias: {
      '@api': fileURLToPath(new URL(mode === 'mock' ? './test/mockApi.js' : './src/lib/api.js', import.meta.url)),
    },
  },
}))
