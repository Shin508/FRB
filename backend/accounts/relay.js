import {FieldValue} from 'firebase-admin/firestore'
import {check, Denied} from './policy.js'

// Only the Admin SDK handles business data. A slot belongs to one Firebase UID.
// The mobile client never puts its ID token or its password in the document.
export const operations = new Set(['state','apply','revoke','decision','remove','read','export',
  'device','rename','directory','history','flags','board','publish'])
const now = () => FieldValue.serverTimestamp()

export function identity(uid, request, account) {
  check(account.uid === uid && !account.disabled && account.emailVerified &&
    account.email === request.email && Number.isSafeInteger(request.authTime) &&
    Number.isFinite(Date.parse(account.tokensValidAfterTime)) &&
    request.authTime * 1000 >= Date.parse(account.tokensValidAfterTime), 401)
  const claims = account.customClaims || {}
  // Never synthesize a current claim from a stale client. "state" can request a token refresh.
  const matches = claims.frbRole === request.role && claims.frbVersion === request.version
  return {uid, email:account.email, email_verified:true, auth_time:request.authTime,
    frbRole:matches ? claims.frbRole : 'none', frbVersion:matches ? claims.frbVersion : 0}
}

export function relay({db, auth, service}) {
  const limits = new Map()
  const queue = db.collection('frbJobs')
  const active = new Set()
  let unsubscribe, retry, stopped = false
  function limit(uid) {
    const minute = Math.floor(Date.now()/60000)
    const previous = limits.get(uid)
    const count = previous?.minute === minute ? previous.count+1 : 1
    limits.set(uid,{minute,count})
    check(count <= 45,429)
  }
  async function processOne(snapshot) {
    const doc = snapshot.ref, uid = doc.id, request = snapshot.data()
    if (request?.phase !== 'queued') return
    const age = Date.now() - snapshot.updateTime.toMillis()
    if (age > 20000) {
      await doc.delete({lastUpdateTime:snapshot.updateTime}).catch(()=>{})
      return
    }
    // A precondition prevents two worker processes from executing one request twice.
    const claimed = await doc.update({phase:'working'}, {lastUpdateTime:snapshot.updateTime})
      .catch(error=>{ if (error.code !== 9 && error.code !== 5) throw error })
    if (!claimed) return
    const finish = async (code, body, permit) => {
      const result = JSON.stringify(body)
      const oversized = Buffer.byteLength(result,'utf8') > 900000
      const record = {phase:'done', nonce:request.nonce, authTime:request.authTime, email:request.email,
        code:oversized ? 413 : code, result:oversized ? '{}' : result, created:now(),
        version:permit?.version ?? -1, config:permit?.config ?? ''}
      // set() cannot be conditioned on updateTime. A transaction replaces the complete request.
      await db.runTransaction(async tx=>{
        const current = await tx.get(doc)
        if (!current.exists || !current.updateTime.isEqual(claimed.writeTime)) return
        tx.set(doc,record)
      })
    }
    let body, permit
    try {
      limit(uid)
      check(operations.has(request.command) && typeof request.body === 'string' &&
        Buffer.byteLength(request.body,'utf8') <= 16384,400)
      let input
      try { input = JSON.parse(request.body) } catch { throw new Denied(400) }
      check(input && typeof input === 'object' && !Array.isArray(input),400)
      const token = identity(uid,request,await auth.getUser(uid))
      const context = {deadline:snapshot.updateTime.toMillis()+20000}
      body = await service.handle(token,request.command,input,context)
      if (['directory','history','state','board','export'].includes(request.command)) permit=context.permit
    } catch (error) {
      const code = error instanceof Denied ? error.status : error.code === 'auth/user-not-found' ? 401 : 503
      return finish(code,{})
    }
    await finish(200,body,permit)
  }
  async function sweep() {
    // Includes abandoned requests and replies left behind by a power interruption.
    for (const [uid,l] of limits) if (l.minute < Math.floor(Date.now()/60000)-1) limits.delete(uid)
    const stale = await queue.where('created','<',new Date(Date.now()-90000)).limit(200).get()
    await Promise.all(stale.docs.map(d=>d.ref.delete({lastUpdateTime:d.updateTime}).catch(()=>{})))
    console.log('FRB worker online')
  }
  function listen() {
    unsubscribe = queue.where('phase','==','queued').onSnapshot(snapshot=>{
      for (const change of snapshot.docChanges()) {
        if (change.type === 'removed') continue
        const work = processOne(change.doc).catch(()=>console.warn('FRB request interrupted'))
        active.add(work)
        work.finally(()=>active.delete(work))
      }
    },()=>{
      if (!stopped) retry = setTimeout(listen,10000)
    })
  }
  function start() {
    listen()
    const clean = ()=>sweep().catch(()=>console.warn('FRB temporary data cleanup interrupted'))
    clean()
    const timer = setInterval(clean,60000)
    return async () => {
      stopped=true
      clearTimeout(retry)
      clearInterval(timer)
      unsubscribe?.()
      await Promise.allSettled([...active])
    }
  }
  return {start,processOne,sweep}
}
