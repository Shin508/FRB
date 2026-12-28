import { initializeApp } from 'firebase/app'
import {
  initializeAuth,
  inMemoryPersistence,
  connectAuthEmulator,
  signInWithEmailAndPassword,
  signOut,
  sendPasswordResetEmail,
  reauthenticateWithCredential,
  EmailAuthProvider,
} from 'firebase/auth'
import {
  initializeFirestore,
  memoryLocalCache,
  connectFirestoreEmulator,
  doc,
  getDocFromServer,
} from 'firebase/firestore'
const app = initializeApp(__FIREBASE__)
export const auth = initializeAuth(app, { persistence: inMemoryPersistence })
auth.languageCode = 'it'
export const db = initializeFirestore(app, { localCache: memoryLocalCache() })
if (__EMULATOR__) {
  if (location.hostname !== '127.0.0.1') throw Error('Solo loopback')
  connectAuthEmulator(auth, 'http://127.0.0.1:9099', { disableWarnings: true })
  connectFirestoreEmulator(db, '127.0.0.1', Number(location.port))
}
export class PortalError extends Error {}
export function explain(err) {
  if (err instanceof PortalError) return err.message
  return (
    {
      'permission-denied':
        'Operazione non autorizzata. Verifica sessione, permessi e versione delle regole FRB.',
      unauthenticated: 'Sessione scaduta. Accedi nuovamente.',
      'failed-precondition': 'Controlla che gli indici Firestore siano pronti.',
      'resource-exhausted': 'Quota raggiunta. Controlla la console Firebase.',
      'auth/too-many-requests': 'Troppi tentativi. Attendi prima di riprovare.',
      'auth/network-request-failed': 'Connessione non disponibile. Riprova.',
      'auth/invalid-email': 'Controlla l’indirizzo email.',
      'auth/invalid-credential': 'Email o password non corrette.',
      'auth/wrong-password': 'Password non corretta.',
      'auth/user-not-found': 'Email o password non corrette.',
      'auth/user-disabled': 'Account non disponibile.',
      unavailable: 'Servizio non raggiungibile. Verifica la connessione.',
    }[err?.code] || 'Operazione non completata. Riprova o verifica la configurazione.'
  )
}
export async function verify(user) {
  const denied = new PortalError(
    'Accesso riservato al proprietario di FRB con email verificata e profilo attivo.',
  )
  if (!user?.emailVerified) throw denied
  const t = await user.getIdTokenResult(true)
  if (t.signInProvider !== 'password' || !t.claims.email_verified || t.claims.sub !== user.uid) throw denied
  const profile = (await getDocFromServer(doc(db, 'users', user.uid))).data()
  if (profile?.role !== 'admin' || profile.state !== 'active' || profile.email !== user.email) throw denied
  // This reserved ID is not a valid event UUID. The server still enforces the
  // owner-only read rule even for a missing document, without returning any event.
  await getDocFromServer(doc(db, 'auditLogs', 'owner-access'))
  return { ...profile, id: user.uid }
}
export async function login(email, password) {
  try {
    return await verify((await signInWithEmailAndPassword(auth, email, password)).user)
  } catch (e) {
    await signOut(auth)
    throw e
  }
}
export async function reauthenticate(password) {
  const user = auth.currentUser
  if (!user) throw new PortalError('Accedi nuovamente.')
  await reauthenticateWithCredential(user, EmailAuthProvider.credential(user.email, password))
  await verify(user)
}
export async function reset(email) {
  try {
    await sendPasswordResetEmail(auth, email)
  } catch (e) {
    if (e.code !== 'auth/user-not-found') throw e
  }
}
