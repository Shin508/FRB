import {randomUUID, createHash} from 'node:crypto'
import {FieldValue, FieldPath} from 'firebase-admin/firestore'
import {Denied, check, application, current, administrator, decide, line, post, audience} from './policy.js'

const now = () => FieldValue.serverTimestamp()
const seconds = () => Math.floor(Date.now()/1000)
const hash = value => createHash('sha256').update(value).digest('hex')
const id = value => { check(typeof value === 'string' && /^[\w-]{1,128}$/.test(value)); return value }
const rows = snap => snap.docs.map(d => ({...d.data(), id:d.id, created:d.get('created')?.toMillis() || 0}))
const revision = (signal, settings) => (signal || '') + ':' + (settings || '')
const titles = {
  activate:'Account studente attivo', approve:'Account approvato', reject:'Richiesta rifiutata', correction:'Correzione richiesta',
  assign:'Autorizzazioni aggiornate', restore:'Account riattivato', suspend:'Account sospeso',
  apply:'Nuova richiesta da verificare', publish:'Nuova comunicazione'
}

export function accounts({db, auth, messaging}) {
  const ref = (name, key) => db.collection(name).doc(id(key))
  const profile = uid => ref('users', uid)
  const inbox = uid => ref('notifications', uid).collection('items')
  const config = ref('appConfig', 'settings')
  const owner = ref('appConfig','owner')
  const devices = uid => db.collection('deviceTokens').where('uid','==',uid)
  const log = (tx, key, actor, target, action, before, after, outcome='ok') => {
    tx.create(ref('auditLogs',key), {actor,target,action,before:before || 'none',after:after || 'none',outcome,created:now()})
  }
  function notify(tx, uid, key, action, classId='') {
    tx.set(inbox(uid).doc(key), {title:titles[action], action, classId, read:false, created:now()})
    tx.set(ref('signals',uid), {revision:randomUUID()})
  }
  function membership(tx, uid, user) {
    const groups = user.state === 'active' ? user.classes : []
    tx.set(ref('classMemberships',uid),{classes:groups,updated:now()})
    for (const group of groups)
      tx.set(db.collection('classes').doc(group),{site:group.split('|')[0]},{merge:true})
  }
  async function push(uid) {
    if (!messaging) return
    const tokens = (await devices(uid).limit(10).get()).docs
    if (!tokens.length) return
    const result = await messaging.sendEachForMulticast({
      tokens:tokens.map(t=>t.get('token')), notification:{title:'Francesco Redi',body:'Apri FRB per le novità.'},
      data:{frb:'inbox'}, apns:{headers:{'apns-expiration':String(seconds()+300)}}
    })
    await Promise.all(result.responses.map((r,i) => r.error?.code === 'messaging/registration-token-not-registered'
      ? tokens[i].ref.delete({lastUpdateTime:tokens[i].updateTime}) : null))
  }
  async function synchronize(uid) {
    const user = (await profile(uid).get()).data()
    if (!user || user.state === 'deleted') return
    const record = await auth.getUser(uid)
    if (record.customClaims?.frbRole === user.role && record.customClaims?.frbVersion === user.version) return
    await auth.setCustomUserClaims(uid,{...record.customClaims,frbRole:user.role,frbVersion:user.version})
  }
  // These two operations are available only to the local operator, never to the app.
  const pending = db.collection('registrationRequests').where('state','==','pending').limit(2)
  async function ownerCandidate() {
    check(!(await owner.get()).exists,409)
    const requests = await pending.get()
    check(requests.size === 1,409)
    const request = requests.docs[0]
    const record = await auth.getUser(id(request.id))
    check(!record.disabled && record.emailVerified && record.email && request.get('email') === record.email,403)
    return {uid:request.id,email:record.email}
  }
  async function bootstrap(uid, email, {onlyPending=false}={}) {
    const record = await auth.getUser(id(uid))
    check(!record.disabled && record.emailVerified && email && record.email === email,403)
    await db.runTransaction(async tx => {
      const currentOwner = await tx.get(owner)
      const user = (await tx.get(profile(uid))).data()
      check(user?.email === email,409)
      if (currentOwner.exists) {
        check(currentOwner.get('uid') === uid && user.role === 'admin' && user.state === 'active',409)
        return
      }
      const request = ref('registrationRequests',uid)
      const form = (await tx.get(request)).data()
      check(form?.email === email && form.requested === user.requested,409)
      if (onlyPending) {
        const queue = await tx.get(pending)
        check(queue.size === 1 && queue.docs[0].id === uid,409)
      }
      // A manual "approved" on an old profile never grants access by itself.
      const legacy = form.state === 'pending' && user.role === 'none' &&
        ['pending','approved'].includes(user.state)
      const student = !onlyPending && form.state === 'active' && user.role === 'student' && user.state === 'active'
      check((legacy || student) && Number.isSafeInteger(user.version),409)
      const grant = {role:'admin', state:'active', version:user.version+1, reason:'', updated:now()}
      tx.create(owner,{uid})
      tx.update(profile(uid),grant)
      tx.update(request,grant)
      notify(tx,uid,randomUUID(),'approve')
      log(tx,randomUUID(),uid,uid,'bootstrap',user.role,'admin')
    })
    await synchronize(uid)
    const [fresh,profileDoc,ownerDoc] = await Promise.all([auth.getUser(uid),profile(uid).get(),owner.get()])
    check(ownerDoc.get('uid') === uid && profileDoc.get('state') === 'active' &&
      profileDoc.get('role') === 'admin' && fresh.customClaims?.frbRole === 'admin' &&
      fresh.customClaims?.frbVersion === profileDoc.get('version') &&
      !fresh.disabled && fresh.emailVerified && fresh.email === email,409)
  }
  async function purge(uid) {
    const doc = await profile(uid).get()
    check(doc.get('state') === 'deleted',409)
    await auth.deleteUser(uid).catch(e=>{ if(e.code !== 'auth/user-not-found') throw e })
    await db.recursiveDelete(ref('notifications',uid))
    for (const q of [devices(uid),db.collection('announcements').where('author','==',uid)]) {
      for (;;) {
        const batch = await q.limit(100).get()
        if (batch.empty) break
        await Promise.all(batch.docs.map(d=>d.ref.delete({lastUpdateTime:d.updateTime})))
      }
    }
    await ref('signals',uid).delete()
    // Tombstone remains until Auth and all dependent records are gone.
    await doc.ref.delete({lastUpdateTime:doc.updateTime})
  }
  async function handle(token, command, input={}, context={}) {
    const uid = id(token.uid)
    check(token.email && token.email_verified === true,403)
    const me = profile(uid)
    const key = hash(uid + '/' + id(input.operation || randomUUID()))
    const selfDelete = command === 'remove'
    const target = command === 'decision' ? id(input.uid) : uid
    const result = await db.runTransaction(async tx => {
      const user = (await tx.get(me)).data()
      const settings = (await tx.get(config)).data() || {}
      check(!user?.revoked || token.auth_time > user.revoked,401)
      check(!user || user.state !== 'deleted',401)
      check(!user || user.email === token.email,403)
      if (context.deadline) check(Date.now() < context.deadline,408)
      context.permit = {version:user?.version || 0,config:settings.revision || ''}
      const active = current(token,user)
      const admin = active && user.role === 'admin'
      const paused = !!settings.maintenance && !admin
      if (command === 'state') {
        const signal = await tx.get(ref('signals',uid))
        const fresh = user?.state !== 'active' || active
        const notices = user && user.state !== 'suspended' && !paused && fresh
          ? rows(await tx.get(inbox(uid).orderBy('created','desc').limit(50))) : []
        return {value:{user:user && {...user,id:uid,created:user.created.toMillis()}, admin, refresh:!fresh,
          paused, maintenance:!!settings.maintenance, boards:!!settings.boards && active, notices, revision:revision(signal.get('revision'),settings.revision)}}
      }
      if (command === 'apply') {
        check(!paused,503)
        const data = application(input,token.email,user)
        const automatic = data.role === 'student'
        const adminUID = automatic ? null : (await tx.get(owner)).get('uid')
        tx.set(me,{...data,created:user?.created || now(),updated:now()})
        tx.set(ref('registrationRequests',uid),{...data,created:now(),updated:now()})
        if (automatic) {
          membership(tx,uid,data)
          notify(tx,uid,key,'activate')
          log(tx,key,uid,uid,'activate',user?.role,'student')
          return {sync:uid}
        }
        if (adminUID) notify(tx,adminUID,key,'apply')
        return {push:adminUID}
      }
      if (command === 'revoke') {
        check(user && user.state !== 'suspended',403)
        check(seconds()-token.auth_time < 300,401)
        tx.update(me,{revoked:seconds(),version:user.version+1})
        tx.set(ref('signals',uid),{revision:randomUUID()})
        return {revoke:uid}
      }
      if (command === 'decision' || selfDelete) {
        if (selfDelete) check(user && seconds()-token.auth_time < 300,401)
        else administrator(token,user)
        check(input.operation && (selfDelete || uid !== target),403)
        const action = selfDelete ? 'delete' : line(input.action,16)
        const receipt = await tx.get(ref('auditLogs',key))
        if (receipt.exists) {
          check(receipt.get('target')===target && receipt.get('action')===action && receipt.get('outcome')==='ok',409)
          return {}
        }
        const previous = (await tx.get(profile(target))).data()
        const next = decide(previous,{...input,action})
        if (action === 'suspend') next.revoked = seconds()
        if (action === 'delete') {
          tx.delete(ref('registrationRequests',target))
          tx.delete(ref('classMemberships',target))
          tx.set(ref('signals',target),{revision:randomUUID()})
        } else {
          tx.update(ref('registrationRequests',target),{state:next.state,reason:next.reason,updated:now()})
          membership(tx,target,next)
          notify(tx,target,key,action)
        }
        tx.set(profile(target),{...next,updated:now()})
        log(tx,key,uid,target,action,previous.role,next.role)
        return action === 'delete' ? {purge:target} :
          {sync:target,revoke:action==='suspend'?target:null,push:target}
      }
      check(user && user.state !== 'suspended' && !paused,403)
      if (command === 'read') {
        const item = inbox(uid).doc(id(input.item))
        check((await tx.get(item)).exists,404)
        tx.update(item,{read:true})
        tx.set(ref('signals',uid),{revision:randomUUID()})
        return {}
      }
      if (command === 'export') {
        return {value:{profile:user,request:(await tx.get(ref('registrationRequests',uid))).data(),
          notifications:rows(await tx.get(inbox(uid))),posts:rows(await tx.get(db.collection('announcements').where('author','==',uid)))}}
      }
      if (command === 'device') {
        const device = line(input.token,4096)
        const doc = ref('deviceTokens',hash(device))
        if (input.remove) {
          if ((await tx.get(doc)).get('uid')===uid) tx.delete(doc)
        } else {
          const slots = await tx.get(devices(uid).limit(10))
          check(slots.size < 10 || slots.docs.some(d=>d.id===doc.id),409)
          tx.set(doc,{uid,token:device,created:now()})
        }
        return {}
      }
      check(active,403)
      if (command === 'rename') {
        tx.update(me,{first:line(input.first),last:line(input.last),updated:now()})
        tx.set(ref('signals',uid),{revision:randomUUID()})
        return {}
      }
      if (command === 'directory' || command === 'history') {
        administrator(token,user)
        let q = command === 'history' ? db.collection('auditLogs').orderBy('created','desc') :
          db.collection('users').orderBy(FieldPath.documentId())
        if (input.cursor) {
          const doc = await tx.get(ref(command === 'history'?'auditLogs':'users',input.cursor))
          check(doc.exists,409)
          q = q.startAfter(doc)
        }
        const items = rows(await tx.get(q.limit(51)))
        return {value:{items:items.slice(0,50).filter(x=>x.state!=='deleted'),cursor:items.length>50?items[49].id:''}}
      }
      if (command === 'flags') {
        administrator(token,user)
        check(typeof input.maintenance === 'boolean' && typeof input.boards === 'boolean' && input.operation)
        if ((await tx.get(ref('auditLogs',key))).exists) return {}
        const change = randomUUID()
        tx.set(config,{revision:change,maintenance:input.maintenance,boards:input.boards,updated:now()})
        tx.set(ref('frbMeta','config'),{revision:change})
        log(tx,key,uid,uid,command,user.role,user.role)
        return {}
      }
      if (command === 'board') {
        check(settings.boards,403)
        if (input.classId !== 'all' && !(user.site && input.classId === user.site)) {
          if (admin) check(['Belpasso','Biancavilla','Paternò'].includes(input.classId),403)
          else audience(user,input.classId)
        }
        const list = await tx.get(db.collection('announcements').where('classId','==',input.classId)
          .orderBy('created','desc').limit(50))
        return {value:{items:rows(list).map(({author,...data})=>({...data,mine:author===uid}))}}
      }
      if (command === 'publish') {
        check(settings.boards && input.operation,403)
        const data = post(user,input)
        if ((await tx.get(ref('announcements',key))).exists) return {}
        tx.create(ref('announcements',key),{...data,author:uid,created:now()})
        if (admin) log(tx,key,uid,uid,command,user.role,user.role)
        return {broadcast:data.classId}
      }
      throw new Denied(404)
    }).catch(async error => {
      if (['decision','flags','publish'].includes(command) && error instanceof Denied) {
        const op = ['approve','assign','reject','correction','suspend','restore','delete'].includes(input.action) ? input.action : command
        await db.runTransaction(async tx=>{
          if (!(await tx.get(ref('auditLogs',key))).exists) log(tx,key,uid,target,op,null,null,'denied')
        })
      }
      throw error
    })
    if (result.revoke) {
      await auth.revokeRefreshTokens(result.revoke)
      for (const d of (await devices(result.revoke).get()).docs) await d.ref.delete({lastUpdateTime:d.updateTime})
    }
    if (result.purge) await purge(result.purge)
    if (result.sync || result.value?.refresh) await synchronize(result.sync || uid)
    if (result.push) push(result.push).catch(()=>console.warn('FCM delivery failed'))
    if (result.broadcast) await broadcast(key,result.broadcast)
    return result.value || {}
  }

  async function broadcast(key,group) {
    let q = db.collection('users')
    if (group.includes('|')) q = q.where('classes','array-contains',group)
    else if (group !== 'all') q = q.where('site','==',group)
    for await (const d of q.stream()) {
      if (d.get('state') !== 'active') continue
      const batch = db.batch()
      notify(batch,d.id,key,'publish',group)
      await batch.commit()
      await push(d.id).catch(()=>console.warn('FCM delivery failed'))
    }
  }
  // No personal payload on the invalidation channel. The next request verifies the token again.
  function watch(uid, previous, response) {
    check(typeof previous === 'string' && previous.length <= 100)
    const stops = []
    let finished = false
    const finish = changed => {
      if (finished) return
      finished = true
      clearTimeout(timer)
      for (const stop of stops) stop()
      if (!response.destroyed && !response.writableEnded) response.end(JSON.stringify({changed}))
    }
    const timer = setTimeout(()=>finish(false),45000)
    response.on('close',()=>finish(false))
    // Compare both initial snapshots, including changes made between state and watch.
    const expected = previous.split(':')
    for (const [index, document] of [ref('signals',uid),config].entries()) {
      stops.push(document.onSnapshot(doc=>{
        if ((doc.get('revision') || '') !== expected[index]) finish(true)
      },()=>finish(false)))
    }
  }
  return {handle,bootstrap,ownerCandidate,watch,purge}
}
