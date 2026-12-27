// Launch only against loopback emulators. Never fall back to application credentials.
delete process.env.GOOGLE_APPLICATION_CREDENTIALS
process.env.GCLOUD_PROJECT = 'demo-frb'
process.env.FIREBASE_AUTH_EMULATOR_HOST = '127.0.0.1:9099'
process.env.FIRESTORE_EMULATOR_HOST = '127.0.0.1:8080'
if (process.argv[2] === 'owner') {
  process.env.FRB_OWNER_UID = process.argv[3]
  process.env.FRB_OWNER_EMAIL = process.argv[4]
}
await import('./server.js')
