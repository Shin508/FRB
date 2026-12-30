import { initializeApp } from 'firebase-admin/app'
import { getAuth } from 'firebase-admin/auth'
import { FieldValue, Firestore } from 'firebase-admin/firestore'
import { OAuth2Client } from 'google-auth-library'
import { createInterface } from 'node:readline/promises'
import { randomUUID } from 'node:crypto'
import { execFileSync } from 'node:child_process'
import { join } from 'node:path'
import { pathToFileURL } from 'node:url'

const timestamp = () => FieldValue.serverTimestamp()
class Denied extends Error {}
function check(ok) {
  if (!ok) throw new Denied()
}

// Never use cloud credentials in emulator mode. Production uses a short-lived
// in-memory token from the dedicated Windows profile, never a service key.
export function services(demo = false) {
  const env = process.env
  if (demo) {
    check(
      env.FIRESTORE_EMULATOR_HOST === '127.0.0.1:8080' &&
        env.FIREBASE_AUTH_EMULATOR_HOST === '127.0.0.1:9099',
    )
    const projectId = 'demo-frb'
    return { db: new Firestore({ projectId }), auth: getAuth(initializeApp({ projectId }, 'removal-demo')) }
  }
  check(!env.FIRESTORE_EMULATOR_HOST && !env.FIREBASE_AUTH_EMULATOR_HOST && process.platform === 'win32')
  const projectId = 'frb-francesco-redi'
  env.GOOGLE_CLOUD_QUOTA_PROJECT = projectId
  const token = execFileSync(
    'cmd.exe',
    ['/d', '/c', 'gcloud.cmd auth print-access-token --project=frb-francesco-redi'],
    {
      encoding: 'utf8',
      windowsHide: true,
      timeout: 30000,
      env: { ...env, CLOUDSDK_CONFIG: join(env.LOCALAPPDATA, 'FRBHost', 'gcloud') },
      stdio: ['ignore', 'pipe', 'ignore'],
    },
  ).trim()
  check(!!token)
  const authClient = new OAuth2Client()
  authClient.setCredentials({ access_token: token })
  const credential = { getAccessToken: async () => ({ access_token: token, expires_in: 600 }) }
  return {
    db: new Firestore({ projectId, authClient, preferRest: true }),
    auth: getAuth(initializeApp({ projectId, credential }, 'removal')),
  }
}
async function identity(auth, uid) {
  try {
    return await auth.getUser(uid)
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e
  }
}
// This tool never accepts an arbitrary Auth UID. It only acts on completed,
// logged FRB removals. The archived UID blocks any surviving client session.
async function pending(db, uid) {
  check(typeof uid === 'string' && /^[a-zA-Z0-9_-]{1,128}$/.test(uid))
  const config = await db.doc('appConfig/owner').get()
  const actor = config.get('uid')
  check(actor && actor !== uid)
  const [me, person] = await db.getAll(db.doc('users/' + actor), db.doc('users/' + uid))
  check(me.get('state') === 'active' && me.get('role') === 'admin')
  check(person.get('state') === 'deleted' && person.get('removal') === 'auth')
  const log = await db.doc('auditLogs/' + person.get('operation')).get()
  check(
    log.get('action') === 'erase' &&
      log.get('actor') === actor &&
      log.get('target') === uid &&
      log.get('source') === 'web',
  )
  return { person, actor }
}
export async function removeLogin({ auth, db }, uid, confirm) {
  await pending(db, uid)
  const user = await identity(auth, uid)
  check(await confirm(user?.email || uid))
  const { person, actor } = await pending(db, uid)
  if (user) {
    const current = await identity(auth, uid)
    check(
      current && current.email === user.email && current.metadata.creationTime === user.metadata.creationTime,
    )
    await auth.deleteUser(uid)
  }
  check(!(await identity(auth, uid)))
  const batch = db.batch()
  batch.update(
    person.ref,
    { removal: FieldValue.delete(), operation: FieldValue.delete(), updated: timestamp() },
    { lastUpdateTime: person.updateTime },
  )
  batch.create(db.doc('auditLogs/' + randomUUID()), {
    actor,
    target: uid,
    source: 'pc',
    action: 'eraseLogin',
    before: 'none',
    after: 'none',
    outcome: 'ok',
    created: timestamp(),
  })
  await batch.commit()
}
if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  let clients
  try {
    console.log('FRB | Rimozione del solo accesso Firebase dopo la cancellazione dal portale.')
    const uid = (await rl.question('Incolla l’UID dalla pagina Eliminazioni in sospeso: ')).trim()
    clients = services()
    await removeLogin(clients, uid, async (value) => {
      console.log('ATTENZIONE. Il login sarà eliminato definitivamente. Controlla il destinatario.')
      const answer = await rl.question(
        'Per confermare, scrivi ELIMINA ' + value + ' oppure premi Invio per annullare: ',
      )
      return answer === 'ELIMINA ' + value
    })
    console.log('Identità Firebase assente. Registro aggiornato. Aggiorna il portale.')
  } catch {
    console.error(
      'Operazione annullata o incompleta. Verifica UID, stato sul portale e accesso Google Cloud FRBHost prima di riprovare.',
    )
    process.exitCode = 1
  } finally {
    rl.close()
    if (clients) await clients.db.terminate()
  }
}
