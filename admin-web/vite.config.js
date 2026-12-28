import { defineConfig } from 'vite'
import react from '@vitejs/plugin-react'
import fs from 'node:fs'
export default defineConfig(({ mode, command, isPreview }) => {
  if (isPreview) return { base: './', preview: { host: '127.0.0.1' } }
  const test = mode === 'emulator'
  if (test && command === 'build') throw Error('Gli emulatori sono disponibili solo in sviluppo')
  if (!test && !fs.existsSync('src/config/firebase.local.json'))
    throw Error('Manca la configurazione Web di FRB. Vedi README.md → Prima compilazione.')
  const config = test
    ? { projectId: 'demo-frb', apiKey: 'demo-frb', appId: '1:123:web:demo' }
    : JSON.parse(fs.readFileSync('src/config/firebase.local.json', 'utf8'))
  if (
    !test &&
    (config.projectId !== 'frb-francesco-redi' ||
      !config.apiKey ||
      !config.appId?.includes(':web:') ||
      Object.keys(config).some((key) =>
        !['apiKey', 'authDomain', 'projectId', 'appId', 'messagingSenderId'].includes(key),
      ))
  )
    throw Error('Controlla Firebase Web')
  return {
    base: './',
    // The first export must not trigger a Vite reload and end the in-memory session.
    optimizeDeps: {
      entries: ['src/main.jsx'],
      include: ['fflate', 'jspdf', 'jspdf-autotable', 'firebase/app', 'firebase/auth', 'firebase/firestore'],
    },
    server: test
      ? {
          // Keep the emulator's streaming and REST requests on one local origin.
          // WebKit on Windows cannot reliably resend POST bodies to its HTTP endpoint.
          proxy: {
            '^/(v1/projects/demo-frb/|google\\.firestore\\.v1\\.Firestore/)': {
              target: 'http://127.0.0.1:8080',
              changeOrigin: true,
            },
          },
        }
      : undefined,
    plugins: [
      {
        name: 'frb-entry',
        transformIndexHtml: {
          order: 'pre',
          handler(html) {
            return html
              .replace('./public/mark.svg', './mark.svg')
              .replace(
                '<script src="./scripts/avvio.js"></script>',
                '<script type="module" src="/src/main.jsx"></script>',
              )
          },
        },
      },
      react(),
      {
        name: 'local-csp',
        apply: 'serve',
        transformIndexHtml(html) {
          return test
            ? html.replace(
                "connect-src 'self'",
                "connect-src 'self' http://127.0.0.1:9099 ws://127.0.0.1:*",
              )
            : html
        },
      },
    ],
    define: { __FIREBASE__: JSON.stringify(config), __EMULATOR__: JSON.stringify(test) },
    build: { target: 'es2022', chunkSizeWarningLimit: 730 },
  }
})
