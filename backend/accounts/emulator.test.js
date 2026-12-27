import {test,after} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {spawn} from 'node:child_process'
import {once} from 'node:events'
import {randomUUID} from 'node:crypto'
import {initializeTestEnvironment,assertFails} from '@firebase/rules-unit-testing'
import {doc,getDoc,setDoc} from 'firebase/firestore'
import {initializeApp,deleteApp} from 'firebase-admin/app'
import {getAuth} from 'firebase-admin/auth'
import {getFirestore} from 'firebase-admin/firestore'
import {accounts} from './service.js'

const projectId='demo-frb'
assert.equal(process.env.FIRESTORE_EMULATOR_HOST,'127.0.0.1:8080')
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST,'127.0.0.1:9099')
const app=initializeApp({projectId})
const auth=getAuth(app), db=getFirestore(app)
const env=await initializeTestEnvironment({projectId,firestore:{rules:readFileSync('../../firestore.rules','utf8')}})
after(async()=>{ await env.cleanup(); await deleteApp(app) })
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
  await service.handle(token,'apply',form)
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
