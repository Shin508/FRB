import assert from 'node:assert/strict'
import { initializeTestEnvironment, assertFails } from '@firebase/rules-unit-testing'
import {
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  writeBatch,
  query,
  where,
  orderBy,
  getDocs,
  collection,
  serverTimestamp,
  limit,
  setLogLevel,
} from 'firebase/firestore'
import { rules } from './firestore.mjs'
import { randomUUID } from 'node:crypto'
import { portalDefaults } from '../src/utils/model.js'
assert.equal(process.env.FIRESTORE_EMULATOR_HOST, '127.0.0.1:8080')
const env = await initializeTestEnvironment({ projectId: 'demo-frb', firestore: { rules } })
setLogLevel('silent')
await env.clearFirestore()
try {
  const as = (uid, age = 0) =>
    env
      .authenticatedContext(uid, {
        email: uid + '@example.invalid',
        email_verified: true,
        auth_time: Math.floor(Date.now() / 1000) - age,
        firebase: { sign_in_provider: 'password' },
      })
      .firestore()
  const owner = as('owner'),
    teacher = as('teacher'),
    pupil = as('pupil'),
    other = as('other'),
    ts = serverTimestamp
  const group = 'Belpasso|3C|Informatica'
  const items = []
  const post = (audience, status = 'published', start = 1, end = 0) => {
    const id = randomUUID()
    items.push({ id, audience, status, start, end })
    return id
  }
  const future = post('all', 'published', Date.now() + 600000)
  const draft = post('all', 'draft')
  const expired = post('all', 'published', 1, Date.now() - 4000)
  const target = post('uid:pupil'),
    room = post(group),
    site = post('Belpasso'),
    course = post('Informatica'),
    all = post('all'),
    role = post('teacher')
  await env.withSecurityRulesDisabled(async (context) => {
    const db = context.firestore()
    await setDoc(doc(db, 'appConfig/owner'), { uid: 'owner' })
    for (const [uid, role] of [
      ['owner', 'admin'],
      ['teacher', 'teacher'],
      ['pupil', 'student'],
      ['other', 'student'],
    ]) {
      await setDoc(doc(db, 'users', uid), {
        role,
        state: 'active',
        email: uid + '@example.invalid',
        site: role === 'teacher' ? '' : 'Belpasso',
        track: role === 'teacher' ? '' : 'Informatica',
        classes: [group],
        authorized: uid !== 'other',
      })
    }
    for (const { id, ...rest } of items) {
      const d = { ...rest, pinned: false, priority: 'Urgente', revision: randomUUID(), updated: ts() }
      await setDoc(doc(db, 'dispatch', id), d)
      await setDoc(doc(db, 'bulletins', id), { ...d, title: 'Test' })
    }
  })
  const message = (db, id) => getDoc(doc(db, 'bulletins', id))
  for (const id of [future, draft, expired, role]) await assertFails(message(pupil, id))
  for (const id of [room, target, site, course]) await assertFails(message(other, id))
  for (const id of [room, site, course, role, all]) assert((await message(teacher, id)).exists())
  for (const id of [target, room, site, course, all]) assert((await message(pupil, id)).exists())
  await assertFails(message(teacher, target))
  await assertFails(getDocs(collection(teacher, 'bulletins')))
  await assertFails(getDocs(collection(other, 'dispatch')))
  const inbox = query(
    collection(teacher, 'dispatch'),
    where('audience', 'in', ['all', 'uid:teacher', 'teacher', group, 'Belpasso', 'Informatica']),
    where('status', '==', 'published'),
    where('start', '<=', Date.now()),
    orderBy('start', 'desc'),
    where('priority', '==', 'Urgente'),
    limit(5),
  )
  assert.equal((await getDocs(inbox)).size, 5)
  console.log('OK · intervalli, classe dichiarata, ruolo, plesso, indirizzo, UID, query iOS')
  const unauth = env.unauthenticatedContext().firestore()
  for (const path of [
    'bulletins/' + all,
    'dispatch/' + all,
    'configHistory/fake',
    'appConfig/settings',
    'school/fake',
    'tickets/fake',
    'replies/fake',
    'privateNotes/fake',
  ]) {
    await assertFails(getDoc(doc(unauth, path)))
  }
  const log = (id, action, subject) => ({
    actor: 'owner',
    target: 'owner',
    action,
    before: 'admin',
    after: 'admin',
    created: ts(),
    outcome: 'ok',
    source: 'web',
    ...(subject ? { subject } : {}),
  })
  function configure(db, change = {}, history = true) {
    const id = randomUUID(),
      batch = writeBatch(db)
    const d = {
      revision: id,
      maintenance: true,
      boards: true,
      portal: { ...portalDefaults, ...change },
      updated: ts(),
    }
    batch.set(doc(db, 'appConfig/settings'), d)
    batch.set(doc(db, 'auditLogs', id), log(id, 'flags'))
    if (history) batch.set(doc(db, 'configHistory', id), d)
    return batch.commit()
  }
  await assertFails(configure(teacher))
  await assertFails(configure(owner, { website: 'javascript:alert()' }))
  await assertFails(configure(owner, { end: 100, start: 200 }))
  await assertFails(configure(owner, { injected: 'key' }))
  await assertFails(configure(owner, {}, false))
  await assertFails(configure(as('owner', 600)))
  await configure(owner, { start: Date.now() + 60000 })
  assert((await message(pupil, all)).exists())
  await configure(owner)
  await assertFails(message(pupil, all))
  await configure(owner, { readOnly: true })
  assert((await message(pupil, all)).exists())
  const id = randomUUID()
  await assertFails(
    setDoc(doc(pupil, 'tickets', id), {
      uid: 'pupil',
      status: 'Nuova',
      topic: 'Bug',
      body: 'Prova',
      priority: 'Ordinaria',
      created: ts(),
      updated: ts(),
      revision: id,
    }),
  )
  await assertFails(updateDoc(doc(owner, 'appConfig/settings'), { boards: false, updated: ts() }))
  await assertFails(
    setDoc(doc(owner, 'school', id), {
      group,
      year: '2026/2027',
      archived: false,
      note: '',
      revision: id,
      created: ts(),
      updated: ts(),
    }),
  )
  await assertFails(setDoc(doc(owner, 'privateNotes', id), { body: 'Prova', ticket: id, created: ts() }))
  await assertFails(setDoc(doc(owner, 'auditLogs', id), log(id, 'bulletin', id)))
  console.log('OK · sessione, manutenzione, cronologia obbligatoria e scritture scollegate')
  const erase = (client, uid = 'pupil', patch = {}, withLog = true, finish = false) => {
    const operation = randomUUID(),
      batch = writeBatch(client)
    batch.set(doc(client, 'users', uid), {
      state: 'deleted',
      updated: ts(),
      operation,
      removal: finish ? 'auth' : 'cleanup',
      ...patch,
    })
    if (withLog)
      batch.set(doc(client, 'auditLogs', operation), {
        actor: 'owner',
        target: uid,
        action: finish ? 'erase' : 'eraseStarted',
        source: 'web',
        outcome: 'ok',
        before: finish ? 'none' : uid === 'owner' ? 'admin' : 'student',
        after: 'none',
        created: ts(),
      })
    return batch.commit()
  }
  await assertFails(erase(owner, 'owner'))
  await assertFails(erase(teacher))
  await assertFails(erase(as('owner', 360)))
  await assertFails(erase(owner, 'pupil', {}, false))
  await assertFails(erase(owner, 'pupil', { first: 'extra' }))
  await assertFails(erase(owner, 'pupil', {}, true, true))
  await assertFails(deleteDoc(doc(owner, 'users/pupil')))
  await assertFails(deleteDoc(doc(owner, 'bulletins', target)))
  await assertFails(getDocs(collection(owner, 'notifications/pupil/items')))
  await erase(owner)
  await assertFails(erase(owner))
  await assertFails(erase(owner, 'pupil', {}, false, true))
  await assertFails(getDocs(collection(pupil, 'notifications/pupil/items')))
  await assertFails(deleteDoc(doc(owner, 'bulletins', target)))
  const removePair = (client, id) => {
    const b = writeBatch(client)
    b.delete(doc(client, 'bulletins', id))
    b.delete(doc(client, 'dispatch', id))
    return b.commit()
  }
  await assertFails(removePair(owner, all))
  await assertFails(removePair(teacher, target))
  await assertFails(removePair(as('owner', 360), target))
  await removePair(owner, target)
  await assertFails(deleteDoc(doc(owner, 'classMemberships/other')))
  await erase(owner, 'pupil', {}, true, true)
  await assertFails(erase(owner, 'pupil', {}, true, true))
  await assertFails(getDocs(collection(owner, 'notifications/pupil/items')))
  console.log('OK · eliminazione protetta, registro, isolamento e ripresa')
} finally {
  await env.cleanup()
}
