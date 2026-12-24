import { cp } from 'node:fs/promises'
import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import tailwind from '@tailwindcss/vite'

export default defineConfig({
  plugins: [
    vue(),
    tailwind(),
    {
      name: 'core-notices',
      apply: 'build',
      async writeBundle({ dir }) {
        if (dir) await cp('../core/dist/licenses', dir + '/licenses/core', { recursive: true })
      },
    },
  ],
  base: './',
  build: {
    rollupOptions: {
      output: {
        manualChunks(id) {
          if (id.includes('/@codemirror/') || id.includes('/@lezer/')) return 'editor'
        },
      },
    },
  },
  worker: { format: 'es' },
  optimizeDeps: { exclude: ['@gitlab-ci-yaml-merger/core'] },
})
