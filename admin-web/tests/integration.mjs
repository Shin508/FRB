import assert from 'node:assert/strict'
import { createServer } from 'vite'

assert.equal(process.env.FIRESTORE_EMULATOR_HOST, '127.0.0.1:8080')
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST, '127.0.0.1:9099')
const server = await createServer({
  mode: 'emulator',
  server: { host: '127.0.0.1', port: 5181, strictPort: true },
})
try {
  await server.listen()
  await import('./rules.mjs')
  await import('./emulator.mjs')
} finally {
  await server.close()
}
