import { auth, db, PortalError } from './firebase'
import {
  doc,
  collection,
  query,
  getDocFromServer,
  getDocsFromServer,
  getCountFromServer,
  limit,
  orderBy,
  where,
  runTransaction,
  serverTimestamp,
  startAfter,
} from 'firebase/firestore'
import { stamp, decision, epoch, states } from '../utils/model'
export const ref = (path, id) => doc(db, path, id)
export const read = async (path, id) => {
  const snap = await getDocFromServer(ref(path, id))
  return snap.exists() ? { ...snap.data(), id: snap.id } : null
}
export const scan = async (path, ...filters) =>
  (await getDocsFromServer(query(collection(db, path), ...filters))).docs.map((s) => ({
    ...s.data(),
    id: s.id,
  }))
async function aggregate(target) {
  try {
    return (await getCountFromServer(target)).data().count
  } catch (error) {
    if (error.code !== 'unavailable' || !navigator.onLine) throw error
    await new Promise(resolve => setTimeout(resolve, 600))
    return (await getCountFromServer(target)).data().count
  }
}
export const count = (path, ...filters) => aggregate(query(collection(db, path), ...filters))
export const recent = (path, n, field = 'created') => scan(path, orderBy(field, 'desc'), limit(n))
export async function pages(path, ...constraints) {
  const out = []
  let cursor
  do {
    const page = await getDocsFromServer(
      query(collection(db, path), ...constraints, ...(cursor ? [startAfter(cursor)] : []), limit(250)),
    )
    out.push(...page.docs.map((s) => ({ ...s.data(), id: s.id })))
    cursor = page.size === 250 ? page.docs.at(-1) : null
  } while (cursor)
  return out
}
// A short-lived directory shared by search, charts, lists and reports. Incremental refresh uses server timestamps.
let directory,
  watermark,
  last = 0,
  flight
export function invalidate() {
  last = 0
}
export function users(force = false) {
  if (flight) return flight
  if (!force && directory && Date.now() - last < 120000) return Promise.resolve([...directory.values()])
  flight = (async () => {
    const rows = await pages(
      'users',
      ...(watermark ? [where('updated', '>=', watermark)] : []),
      orderBy('updated'),
    )
    directory ??= new Map()
    for (const row of rows) {
      if (states[row.state]) directory.set(row.id, row)
      else directory.delete(row.id)
    }
    if (rows.length) watermark = rows.at(-1).updated
    last = Date.now()
    return [...directory.values()]
  })().finally(() => {
    flight = null
  })
  return flight
}
// Fetch only the requested portion for the default list and the approval queue.
export async function directoryPage(cache, state, page) {
  const filter = state ? [where('state', '==', state)] : []
  const base = query(collection(db, 'users'), ...filter, orderBy('created', 'desc'))
  if (!cache.data) {
    cache.data = []
    cache.total = await aggregate(base)
  }
  while (cache.data.length < Math.min(cache.total, (page + 1) * 25)) {
    const part = await getDocsFromServer(
      query(base, ...(cache.cursor ? [startAfter(cache.cursor)] : []), limit(25)),
    )
    cache.data.push(...part.docs.map((s) => ({ ...s.data(), id: s.id })))
    cache.cursor = part.docs.at(-1)
    if (part.size < 25) {
      cache.total = cache.data.length
      break
    }
  }
  return { list: cache.data, total: cache.total }
}
const conflict = () => {
  throw new PortalError('Modifica già eseguita o scheda cambiata. Aggiorna i dati e riprova.')
}
function log(tx, id, action, target, before = 'admin', after = 'admin', extra = {}) {
  tx.set(ref('auditLogs', id), {
    action,
    actor: auth.currentUser.uid,
    target,
    before,
    after,
    created: serverTimestamp(),
    outcome: 'ok',
    ...extra,
  })
}
export async function decide(user, action, values = {}, batch = '') {
  let changes
  try {
    changes = decision(user, action, values)
  } catch (e) {
    throw new PortalError(e.message)
  }
  const operation = stamp(),
    uid = user.id
  await runTransaction(db, async (tx) => {
    const r = ref('users', uid),
      before = (await tx.get(r)).data()
    if (
      before?.version !== user.version ||
      !epoch(before.updated, user.updated) ||
      before.role === 'admin' ||
      uid === auth.currentUser.uid
    )
      conflict()
    tx.update(r, {
      ...changes,
      operation,
      updated: serverTimestamp(),
      ...(action === 'suspend' ? { blockedAt: serverTimestamp() } : {}),
    })
    if (action === 'suspend') {
      tx.set(ref('suspensionNotices', uid), {
        reason: changes.reason,
        created: serverTimestamp(),
        validAfter: before.blockedAt ?? null,
      })
    } else if (action === 'restore') {
      tx.delete(ref('suspensionNotices', uid))
    }
    log(
      tx,
      operation,
      action,
      uid,
      before.role,
      changes.role || before.role,
      db.supportsPortal
        ? {
            source: 'web',
            ...(batch ? { batch } : {}),
            ...(changes.reason ? { reason: changes.reason } : {}),
          }
        : {},
    )
    tx.set(doc(db, 'notifications', uid, 'items', operation), {
      action,
      title: 'Stato dell’account aggiornato',
      read: false,
      classId: '',
      created: serverTimestamp(),
    })
  })
  invalidate()
  return operation
}
export async function saveFlags(previous, fields) {
  const id = stamp(),
    data = {
      ...(db.supportsPortal ? fields : { boards: fields.boards, maintenance: fields.maintenance }),
      revision: id,
      updated: serverTimestamp(),
    }
  await runTransaction(db, async (tx) => {
    const r = ref('appConfig', 'settings'),
      old = (await tx.get(r)).data()
    if (old?.revision !== previous?.revision) conflict()
    tx.set(r, data)
    if (db.supportsPortal) tx.set(ref('configHistory', id), data)
    log(tx, id, 'flags', auth.currentUser.uid, 'admin', 'admin', db.supportsPortal ? { source: 'web' } : {})
  })
}
export async function saveRecord(kind, previous, data, privateNote = '') {
  const id = previous?.id || stamp(),
    revision = stamp(),
    path = { bulletin: 'bulletins', ticket: 'tickets', school: 'school' }[kind]
  await runTransaction(db, async (tx) => {
    const r = ref(path, id),
      old = (await tx.get(r)).data()
    if (old?.revision !== previous?.revision || !!old !== !!previous?.updated) conflict()
    const next = { ...data, revision, updated: serverTimestamp(), created: old?.created ?? serverTimestamp() }
    if (kind === 'ticket') {
      tx.update(r, { priority: data.priority, status: data.status, revision, updated: serverTimestamp() })
      tx.set(ref('replies', revision), {
        ticket: id,
        uid: old.uid,
        status: data.status,
        body: data.reply,
        created: serverTimestamp(),
      })
      if (privateNote)
        tx.set(ref('privateNotes', revision), { ticket: id, body: privateNote, created: serverTimestamp() })
    } else {
      tx.set(r, next)
      if (kind === 'bulletin') {
        const { audience, start, end, status, priority, pinned } = data
        tx.set(ref('dispatch', id), {
          revision,
          audience,
          start,
          end,
          status,
          priority,
          pinned,
          updated: serverTimestamp(),
        })
      }
    }
    log(tx, revision, kind, auth.currentUser.uid, 'admin', 'admin', { source: 'web', subject: id })
  })
}
export async function publishLegacy(title, body, classId, profile) {
  const id = stamp()
  await runTransaction(db, async (tx) => {
    tx.set(ref('announcements', id), {
      title,
      body,
      classId,
      kind: 'notice',
      author: profile.id,
      role: 'admin',
      due: 0,
      version: profile.version,
      created: serverTimestamp(),
    })
    log(tx, id, 'publish', profile.id)
  })
}
export const currentFlags = () => read('appConfig', 'settings')
export const history = (path, key, id) => pages(path, where(key, '==', id), orderBy('created', 'desc'))
