import {test,after} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import {randomUUID} from 'node:crypto'
import {initializeTestEnvironment,assertFails} from '@firebase/rules-unit-testing'
import {doc,getDoc,setDoc,serverTimestamp,updateDoc,deleteDoc} from 'firebase/firestore'
import {initializeApp,deleteApp} from 'firebase-admin/app'
import {getAuth} from 'firebase-admin/auth'
import {getFirestore} from 'firebase-admin/firestore'
import {accounts} from './service.js'
import {identity,relay} from './relay.js'

const projectId='demo-frb'
assert.equal(process.env.FIRESTORE_EMULATOR_HOST,'127.0.0.1:8080')
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST,'127.0.0.1:9099')
const app=initializeApp({projectId})
const auth=getAuth(app), db=getFirestore(app)
const env=await initializeTestEnvironment({projectId,firestore:{rules:readFileSync('../../firestore.rules','utf8')}})
after(async()=>{ await env.cleanup(); await deleteApp(app) })
test('Worker rechecks account identity, session validity and current role',()=>{
  const request={email:'test@example.invalid',authTime:1000,role:'admin',version:2}
  const account={uid:'x',email:request.email,emailVerified:true,tokensValidAfterTime:new Date(999000).toISOString(),
    customClaims:{frbRole:'admin',frbVersion:3}}
  assert.equal(identity('x',request,account).frbRole,'none')
  assert.equal(identity('x',{...request,version:3},account).frbRole,'admin')
  for(const patch of [{disabled:true},{emailVerified:false},{email:'other'},{tokensValidAfterTime:new Date(1001000).toISOString()}])
    assert.throws(()=>identity('x',request,{...account,...patch}))
})
test('Rules reject direct reads and writes even with admin claims',async()=>{
  for(const ctx of [env.unauthenticatedContext(),env.authenticatedContext('a'),env.authenticatedContext('b',{frbRole:'admin'})]){
    const store=ctx.firestore()
    for(const path of ['users/a','registrationRequests/a','classMemberships/a','classes/x','notifications/b/items/x','auditLogs/x','deviceTokens/x','announcements/y','appConfig/owner']){
      const record=doc(store,path)
      await assertFails(getDoc(record))
      await assertFails(setDoc(record,{role:'admin'}))
    }
  }
})
test('Auth email verification, password recovery, claims, request lifecycle and access revocation',async()=>{
  const service=accounts({auth,db})
  const base='http://127.0.0.1:9099'
  const call=async(method,body)=>{
    const res=await fetch(base+'/identitytoolkit.googleapis.com/v1/accounts:'+method+'?key=demo-frb',
      {method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(body)})
    assert.equal(res.status,200,method)
    return res.json()
  }
  const credentials={email:randomUUID()+'@example.org',password:randomUUID()+'Aa1',returnSecureToken:true}
  const login=async()=>auth.verifyIdToken((await call('signInWithPassword',credentials)).idToken)
  const oob=async(type)=>{
    const {oobCodes}=await (await fetch(base+'/emulator/v1/projects/demo-frb/oobCodes')).json()
    return oobCodes.find(c=>c.email===credentials.email && c.requestType===type).oobCode
  }
  const signup=await call('signUp',credentials)
  const form={first:'Ada',last:'Test',requested:'student',site:'Belpasso',section:'3C',track:'Informatica',privacy:5}
  await assert.rejects(service.handle(await login(),'apply',form))
  await call('sendOobCode',{requestType:'VERIFY_EMAIL',idToken:signup.idToken})
  await call('update',{oobCode:await oob('VERIFY_EMAIL')})
  await call('sendOobCode',{requestType:'PASSWORD_RESET',email:credentials.email})
  credentials.password=randomUUID()+'Aa2'
  await call('resetPassword',{oobCode:await oob('PASSWORD_RESET'),newPassword:credentials.password})
  const token=await login()
  // Use the same REST commit, server transform and Auth token as the iPhone app.
  const worker=relay({db,auth,service})
  const stop=worker.start()
  try {
    const idToken=(await call('signInWithPassword',credentials)).idToken
    const signed=await auth.verifyIdToken(idToken)
    const root='projects/demo-frb/databases/(default)/documents'
    const slot='/frbJobs/'+signed.uid
    const api='http://127.0.0.1:8080/v1/'+root
    const headers={Authorization:'Bearer '+idToken,'Content-Type':'application/json'}
    const send=async(command,input={})=>{
      const nonce=randomUUID().replaceAll('-','')
      const fields={phase:{stringValue:'queued'},command:{stringValue:command},body:{stringValue:JSON.stringify(input)},
        nonce:{stringValue:nonce},email:{stringValue:signed.email},authTime:{integerValue:String(signed.auth_time)},
        role:{stringValue:'none'},version:{integerValue:'0'}}
      const write={update:{name:root+slot,fields},updateTransforms:[{fieldPath:'created',setToServerValue:'REQUEST_TIME'}]}
      const res=await fetch(api+':commit',{method:'POST',headers,body:JSON.stringify({writes:[write]})})
      assert.equal(res.status,200)
      for(let i=0;i<60;i++){
        const answer=await fetch(api+slot,{headers})
        assert.equal(answer.status,200)
        const reply=(await answer.json()).fields
        assert.equal(reply.nonce.stringValue,nonce)
        if(reply.phase.stringValue==='done'){
          assert.equal(reply.code.integerValue,'200')
          assert.equal(reply.body,undefined)
          return JSON.parse(reply.result.stringValue)
        }
        await new Promise(resolve=>setTimeout(resolve,150))
      }
      assert.fail('No worker reply')
    }
    assert.equal((await send('state')).admin,false)
    assert.deepEqual(await send('apply',form),{})
    assert.equal((await send('state')).user.state,'pending')
    assert.equal((await fetch(api+slot,{headers:{}})).status,403)
  } finally { await stop() }
  await assert.rejects(service.handle(token,'directory'))
  const owner=await auth.createUser({email:randomUUID()+'@example.org',emailVerified:true})
  const admin={uid:owner.uid,email:owner.email,email_verified:true,frbRole:'admin',frbVersion:2}
  await service.handle(admin,'apply',form)
  await service.bootstrap(admin.uid,admin.email)
  const decision=(action,version,extra={})=>service.handle(admin,'decision',{action,version,uid:token.uid,
    operation:randomUUID(),reason:'Test',classes:['Belpasso|3C|Informatica'],...extra})
  await decision('reject',1)
  await service.handle(token,'apply',form)
  const operation=randomUUID()
  await decision('approve',3,{operation})
  await decision('approve',3,{operation})
  const proc=spawn(process.execPath,['local.js'],{env:{...process.env,PORT:'8789'},stdio:['ignore','pipe','inherit']})
  try {
    await once(proc.stdout,'data',{signal:AbortSignal.timeout(15000)})
    const request=(command,idToken,input={})=>fetch('http://127.0.0.1:8789/v1/'+command,{
      method:'POST',headers:{Authorization:'Bearer '+idToken,'Content-Type':'application/json'},body:JSON.stringify(input)})
    const valid=(await call('signInWithPassword',credentials)).idToken
    assert.equal((await request('state','invalid')).status,401)
    const snapshot=await request('state',valid)
    assert.equal(snapshot.status,200)
    const state=await snapshot.json()
    assert.equal(state.user.state,'active')
    assert.equal(state.admin,false)
    assert.equal(state.maintenance,false)
    assert.equal((await request('directory',valid)).status,403)
    assert.equal((await request('decision',valid,{action:'delete',uid:admin.uid,operation:randomUUID()})).status,403)
    const watch=async revision=>(await request('watch',valid,{revision})).json()
    assert.deepEqual(await watch('different'),{changed:true})
    await service.handle(admin,'flags',{operation:randomUUID(),boards:false,maintenance:true})
    assert.deepEqual(await watch(state.revision),{changed:true})
    assert.equal((await (await request('state',valid)).json()).paused,true)
    await service.handle(admin,'flags',{operation:randomUUID(),boards:false,maintenance:false})
    const before=await (await request('state',valid)).json()
    const changed=watch(before.revision)
    assert.equal((await request('read',valid,{item:before.notices[0].id})).status,200)
    assert.deepEqual(await changed,{changed:true})
    const updated=await (await request('state',valid)).json()
    assert.equal(updated.notices.find(n=>n.id===before.notices[0].id).read,true)
  } finally { proc.kill() }
  const active=await login()
  assert.equal(active.frbRole,'student')
  await service.handle(admin,'flags',{operation:randomUUID(),boards:true,maintenance:false})
  await assert.rejects(service.handle(active,'board',{classId:'Paternò|3C|Informatica'}))
  assert.equal((await service.handle(active,'state')).notices.length,2)
  await decision('assign',4,{role:'representative'})
  await assert.rejects(service.handle(active,'board',{classId:'all'}))
  const rep=await login()
  assert.equal(rep.frbRole,'representative')
  await service.handle(rep,'publish',{classId:'Belpasso|3C|Informatica',kind:'notice',title:'Prova',
    body:'Avviso fittizio',operation:randomUUID()})
  const board=await service.handle(rep,'board',{classId:'Belpasso|3C|Informatica'})
  assert.equal(board.items[0].mine,true)
  assert.equal(board.items[0].author,undefined)
  await decision('suspend',5)
  await assert.rejects(service.handle(rep,'board',{classId:'all'}))
  await decision('restore',6)
  await assert.rejects(service.handle(rep,'board',{classId:'all'}))
  await decision('delete',7,{confirm:true})
  assert.equal((await db.doc('users/'+token.uid).get()).exists,false)
  await assert.rejects(auth.getUser(token.uid))
})

test('Private relay rejects forged roles, timestamps, updates and cross-user reads',async()=>{
  const uid='relaytest'
  const claims={email:'test@example.invalid',email_verified:true,auth_time:100,
    firebase:{sign_in_provider:'password',identities:{}}}
  const own=env.authenticatedContext(uid,claims).firestore()
  const ref=doc(own,'frbJobs/'+uid)
  const other=doc(env.authenticatedContext('other',claims).firestore(),'frbJobs/'+uid)
  const job={nonce:'b'.repeat(32),role:'none',version:0,authTime:100,email:claims.email,
    phase:'queued',command:'state',body:'{}',created:serverTimestamp()}
  for(const forged of [{role:'admin'},{version:1},{command:'decision'},{extra:true},{created:new Date(1)},
    {command:'owner'},{phase:'done'},{body:[]},{body:'a'.repeat(16385)},{authTime:101},{email:'x'}])
    await assertFails(setDoc(ref,{...job,...forged}))
  await assertFails(setDoc(other,job))
  const unverified=env.authenticatedContext(uid,{...claims,email_verified:false}).firestore()
  await assertFails(setDoc(doc(unverified,'frbJobs/'+uid),job))
  await setDoc(ref,job)
  await assertFails(updateDoc(ref,{phase:'done'}))
  await assertFails(setDoc(ref,{...job,nonce:'c'.repeat(32)}))
  await assertFails(deleteDoc(ref))
  await assertFails(getDoc(other))
  const entry=db.doc('frbJobs/'+uid)
  const user=db.doc('users/'+uid)
  const config=(await db.doc('appConfig/settings').get()).get('revision') || ''
  await user.set({version:1,email:claims.email})
  await entry.set({created:new Date(),version:1,config,phase:'done',email:claims.email,
    authTime:100,result:'{"ok":true}',code:200,nonce:job.nonce})
  assert.equal((await getDoc(ref)).data().code,200)
  await assertFails(getDoc(other))
  await user.update({version:2})
  await assertFails(getDoc(ref))
  await entry.update({version:2,created:new Date(Date.now()-120000)})
  await assertFails(getDoc(ref))
  await entry.delete()
  await user.delete()
})
