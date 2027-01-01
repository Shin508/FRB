import { createInterface } from 'node:readline/promises'
import { pathToFileURL } from 'node:url'
import { randomUUID } from 'node:crypto'
import { FieldValue } from 'firebase-admin/firestore'
import { services } from './account.mjs'

const now = () => FieldValue.serverTimestamp()
function requireMatch(ok) {
  if (!ok) throw new Error('Verifica amministrativa non riuscita')
}

// The destination is entered independently by the operator. A free-form ticket
// alone is never authorization to change the login.
async function review({ db, auth }, uid, email) {
  requireMatch(/^[a-zA-Z0-9_-]{1,128}$/.test(uid))
  requireMatch(email.length <= 254 && /^[a-z0-9.!#$%&'*+/=?^_~{|}-]{1,64}@[a-z0-9.-]+\.[a-z]{2,63}$/.test(email))
  const config = await db.doc('appConfig/owner').get()
  const actor = config.get('uid')
  requireMatch(actor && actor !== uid)
  const [owner, person] = await db.getAll(db.doc('users/' + actor), db.doc('users/' + uid))
  requireMatch(owner.get('role') === 'admin' && owner.get('state') === 'active')
  const admin = await auth.getUser(actor)
  requireMatch(admin.emailVerified && !admin.disabled && admin.email === owner.get('email'))
  requireMatch(person.get('state') === 'active' && person.get('role') !== 'admin')
  const before = person.get('email')
  requireMatch(before && before !== email)
  const login = await auth.getUser(uid)
  // Re-run the same approved operation after an interrupted Firestore commit.
  requireMatch(!login.disabled && (login.email === before || (login.email === email && !login.emailVerified)))
  const prefix = 'Richiesta di modifica del profilo\nCampo: Email\nNuovo valore: ' + email + '\nMotivazione: '
  const tickets = await db.collection('tickets').where('uid', '==', uid).get()
  const matches = tickets.docs.filter((item) =>
    item.get('topic') === 'Dati personali' && item.get('status') === 'Presa in carico' &&
    item.get('body').startsWith(prefix) && item.get('body').slice(prefix.length).trim(),
  )
  requireMatch(matches.length === 1)
  const ticket = matches[0]
  const decision = await db.doc('auditLogs/' + ticket.get('revision')).get()
  requireMatch(decision.get('actor') === actor && decision.get('action') === 'ticket' &&
    decision.get('subject') === ticket.id && decision.get('source') === 'web')
  return { actor, person, ticket, before, login }
}

export async function changeEmail(clients, uid, email, confirm) {
  const { db, auth } = clients
  const initial = await review(clients, uid, email)
  requireMatch(await confirm(initial.before, email))
  const { actor, person, ticket, before, login } = await review(clients, uid, email)
  requireMatch(actor === initial.actor && before === initial.before &&
    person.updateTime.isEqual(initial.person.updateTime) &&
    ticket.id === initial.ticket.id && ticket.updateTime.isEqual(initial.ticket.updateTime) &&
    initial.login.metadata.creationTime === login.metadata.creationTime)
  if (login.email !== email) await auth.updateUser(uid, { email, emailVerified: false })
  await auth.revokeRefreshTokens(uid)
  const current = await auth.getUser(uid)
  requireMatch(current.email === email && !current.emailVerified && !current.disabled)
  const operation = randomUUID()
  const role = person.get('role')
  const batch = db.batch()
  batch.update(person.ref, {
    email, action: 'editEmail', operation, version: person.get('version') + 1, blockedAt: now(), updated: now(),
  }, { lastUpdateTime: person.updateTime })
  batch.update(ticket.ref, { status: 'Risolta', updated: now(), revision: operation },
    { lastUpdateTime: ticket.updateTime })
  batch.create(db.doc('replies/' + operation), {
    uid, ticket: ticket.id, created: now(), status: 'Risolta',
    body: 'Email aggiornata. Accedi con il nuovo indirizzo e verifica la casella.',
  })
  batch.create(db.doc('auditLogs/' + operation), {
    actor, target: uid, action: 'editEmail', subject: ticket.id, source: 'pc',
    before: role, after: role, outcome: 'ok', created: now(),
  })
  await batch.commit()
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const rl = createInterface({ input: process.stdin, output: process.stdout })
  let clients
  try {
    console.log('FRB | Cambio email. Verifica prima identità e nuova casella con un canale indipendente.')
    console.log('Nel portale porta una sola richiesta Email allo stato Presa in carico e salva la risposta.')
    const uid = (await rl.question('UID dalla scheda utente: ')).trim()
    const email = (await rl.question('Nuova email verificata con la persona: ')).trim().toLowerCase()
    clients = services()
    await changeEmail(clients, uid, email, async (old, next) => {
      console.log('Da %s a %s. Le sessioni saranno revocate. Serve la verifica della nuova casella.', old, next)
      return (await rl.question('Scrivi CAMBIA seguito da uno spazio e dalla nuova email: ')) === 'CAMBIA ' + next
    })
    console.log('Email aggiornata. Indica alla persona di accedere con il nuovo indirizzo e scegliere Invia un altro link.')
  } catch {
    console.error('Cambio non confermato. Controlla richiesta e login. Se il login è già cambiato, ripeti con gli stessi dati prima di qualsiasi altra modifica.')
    process.exitCode = 1
  } finally {
    rl.close()
    if (clients) await clients.db.terminate()
  }
}
