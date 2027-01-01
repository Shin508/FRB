import {test,after} from 'node:test'
import assert from 'node:assert/strict'
import {readFileSync} from 'node:fs'
import {randomUUID} from 'node:crypto'
import {initializeTestEnvironment,assertFails} from '@firebase/rules-unit-testing'
import {initializeApp,deleteApp} from 'firebase/app'
import {getAuth,connectAuthEmulator,createUserWithEmailAndPassword,signOut,signInWithEmailAndPassword,
  sendEmailVerification,applyActionCode,sendPasswordResetEmail,confirmPasswordReset,updatePassword,deleteUser} from 'firebase/auth'
import {getFirestore,connectFirestoreEmulator,doc,getDoc,setDoc,serverTimestamp,updateDoc,deleteDoc,
  writeBatch,collection,getDocs,where,orderBy,limit,query,getCountFromServer,startAfter,Timestamp,
  enableNetwork,disableNetwork,getDocFromServer,getDocFromCache,runTransaction,setLogLevel} from 'firebase/firestore'

const projectId='demo-frb'
assert.equal(process.env.FIRESTORE_EMULATOR_HOST,'127.0.0.1:8080')
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST,'127.0.0.1:9099')
const env=await initializeTestEnvironment({projectId,firestore:{rules:readFileSync('../../firestore.rules','utf8')}})
await env.clearFirestore()
after(async()=>{ await env.cleanup() })
setLogLevel('silent')
const a='Belpasso|3C|Informatica', b='Paternò|3C|Informatica'
const now=serverTimestamp
const email=uid=>uid+'@example.invalid'
const client=(uid,claims={})=>env.authenticatedContext(uid,{email:email(uid),email_verified:true,
  firebase:{sign_in_provider:'password'},auth_time:Math.floor(Date.now()/1000),...claims}).firestore()
const owner=client('owner')
const user=(db,id)=>doc(db,'users',id)
const suspension=(db,id)=>doc(db,'suspensionNotices',id)
const group=(key)=>{const [site,section,track]=key.split('|');return {site,section,track}}
const form=(uid,requested='student',changes={})=>({
  first:'Ada',last:'Prova',email:email(uid),requested,privacy:6,
  ...group(requested==='teacher'?'||':a),authorized:false,material:false,classes:[],
  state:requested==='student'?'active':'pending',role:requested==='student'?'student':'none',
  action:requested==='student'?'activate':'apply',reason:'',operation:randomUUID(),
  created:now(),updated:now(),version:1,...changes
})
function notice(batch,db,uid,id,action){
  batch.set(doc(db,'notifications',uid,'items',id),{action,read:false,classId:'',created:now(),
    title:action==='activate'?'Account studente attivo':'Stato dell’account aggiornato'})
}
function apply(db,uid,requested,changes){
  const batch=writeBatch(db), data=form(uid,requested,changes)
  batch.set(user(db,uid),data)
  if(data.role==='student') notice(batch,db,uid,data.operation,'activate')
  return batch.commit()
}
function audit(batch,id,target,action,before='admin',after='admin'){
  batch.set(doc(owner,'auditLogs',id),{actor:'owner',target,action,before,after,outcome:'ok',created:now()})
}
async function decide(uid,action,patch={},opts={}){
  const ref=user(owner,uid),before=(await getDoc(ref)).data(),operation=randomUUID()
  const data={action,operation,version:before.version+1,updated:now(),reason:'',...patch}
  const batch=writeBatch(owner)
  batch.update(ref,data)
  if(action==='suspend') batch.set(suspension(owner,uid),{
    reason:patch.reason,created:now(),validAfter:before.blockedAt??null,...opts.suspension
  })
  if(action==='restore') batch.delete(suspension(owner,uid))
  if(!opts.noLog) audit(batch,operation,uid,action,before.role,opts.fake?'admin':patch.role??before.role)
  if(!opts.noNotice) notice(batch,owner,uid,operation,action)
  await batch.commit()
  return operation
}
function flags(maintenance=false,boards=true){
  const batch=writeBatch(owner), revision=randomUUID()
  batch.set(doc(owner,'appConfig/settings'),{maintenance,boards,revision,updated:now()})
  audit(batch,revision,'owner','flags')
  return batch.commit()
}
function post(db,uid,role,classId,version=2,extra={}){
  return setDoc(doc(db,'announcements',randomUUID()),{author:uid,role,classId,version,
    title:'Prova',body:'Sintetico',kind:'notice',due:0,created:now(),...extra})
}
function board(db,id){
  return getDocs(query(collection(db,'announcements'),where('classId','==',id),orderBy('created','desc'),limit(50)))
}
const legacy=form('owner','teacher',{privacy:5,role:'admin',state:'active',version:2})
for(const field of ['operation','authorized','action']) delete legacy[field]
await env.withSecurityRulesDisabled(async context=>{
  const db=context.firestore()
  await setDoc(doc(db,'appConfig/owner'),{uid:'owner'})
  await setDoc(user(db,'owner'),legacy)
  await setDoc(doc(db,'registrationRequests/owner'),legacy)
})

test('Legacy owner preserved without claims, role from email or a second administrator',async()=>{
  assert.equal((await getDoc(user(owner,'owner'))).get('role'),'admin')
  assert.equal((await getDoc(doc(owner,'registrationRequests/owner'))).get('version'),2)
  await assertFails(setDoc(doc(owner,'appConfig/owner'),{uid:'other'}))
  await assertFails(updateDoc(user(owner,'owner'),{role:'student',updated:now()}))
  await assertFails(deleteDoc(user(owner,'owner')))
  await assertFails(setDoc(user(owner,'owner'),{state:'deleted',updated:now()}))
  await assertFails(getDoc(user(client('other',{email:email('owner'),frbRole:'admin'}),'owner')))
  await assertFails(getDoc(user(env.unauthenticatedContext().firestore(),'owner')))
  await assertFails(getDoc(user(client('owner',{email:'wrong@example.invalid'}),'owner')))
  await assertFails(getDoc(user(client('owner',{email_verified:false}),'owner')))
  await assertFails(setDoc(doc(owner,'frbJobs/owner'),{phase:'queued'}))
  await assertFails(setDoc(doc(owner,'appConfig/settings'),{boards:true,maintenance:false,revision:randomUUID(),updated:now()}))
  await flags()
})

test('Registration requires verified email, password provider and strict schema',async()=>{
  const uid='student',db=client(uid,{frbRole:'admin'})
  await assertFails(apply(client(uid,{email_verified:false}),uid))
  await assertFails(apply(client(uid,{firebase:{sign_in_provider:'anonymous'}}),uid))
  for(const payload of [{requested:'admin'},{role:'admin'},{password:'forbidden'},{email:email('owner')},
    {site:'Other'},{section:'9X'},{track:'any'},{authorized:true},{classes:[a]},{first:' '},{last:12},
    {created:Timestamp.fromMillis(0)},{version:55},{material:true},{action:'approve'}]){
    await assertFails(apply(db,uid,'student',payload))
  }
  await apply(db,uid,'student',{privacy:8})
  const ref=user(db,uid)
  assert.equal((await getDoc(ref)).get('state'),'active')
  for (const patch of [{first:'Cambio'}, {last:'Altro'}, {first:'Ada',last:'Cambiato'},
    {site:'Paternò'}, {section:'1B'}, {track:'Liceo'}, {email:'altro@example.org'},
    {first:'Cambio',blockedAt:now()}]) await assertFails(updateDoc(ref,{...patch,updated:now()}))
  assert.equal((await getDoc(ref)).get('first'),'Ada')
  for(const data of [{role:'admin'},{classes:[a]},{state:'pending'},{email:email('owner')},{last:''},{material:true},{authorized:true}]){
    await assertFails(updateDoc(ref,{...data,updated:now()}))
  }
  await assertFails(getDoc(user(db,'owner')))
  await assertFails(getDocs(collection(db,'users')))
  await assertFails(getDocs(collection(db,'auditLogs')))
  await assertFails(getDoc(doc(db,'appConfig/owner')))
  await assertFails(setDoc(doc(db,'classMemberships',uid),{classes:[a]}))
  await assertFails(post(db,uid,'student',a,1))
  await assertFails(board(db,a))
  await board(db,'all')
  const inbox=collection(db,'notifications',uid,'items')
  const unread=query(inbox,where('read','==',false))
  assert.equal((await getCountFromServer(unread)).data().count,1)
  const n=(await getDocs(inbox)).docs[0]
  await updateDoc(n.ref,{read:true})
  assert.equal((await getCountFromServer(unread)).data().count,0)
  await assertFails(updateDoc(n.ref,{title:'falso'}))
  await assertFails(getDocs(collection(client('other'),'notifications',uid,'items')))
})

test('Only an audited owner decision changes active user names',async()=>{
  const uid='correctionTest', db=client(uid)
  await apply(db,uid)
  await assertFails(updateDoc(user(owner,uid),{first:'Esempio',updated:now()}))
  await assertFails(decide(uid,'edit',{first:'Esempio'},{noLog:true}))
  await assertFails(decide(uid,'edit',{first:'Esempio',email:'other@example.org'}))
  await decide(uid,'edit',{first:'Esempio',last:'Modificato'})
  assert.equal((await getDocFromServer(user(db,uid))).get('last'),'Modificato')
})

test('Pending, correction, rejection, resubmission and atomic approval with mandatory evidence',async()=>{
  const uid='rep', db=client(uid), ref=user(db,uid)
  await apply(db,uid,'representative')
  await assertFails(updateDoc(ref,{role:'representative',state:'active',updated:now()}))
  await assertFails(board(db,'all'))
  await assertFails(decide(uid,'reject',{state:'rejected'}))
  for(const [action,state] of [['correction','correction'],['reject','rejected']]){
    await decide(uid,action,{state,reason:'Verificare il plesso'})
    const old=(await getDoc(ref)).data()
    assert.equal(old.state,state)
    await assertFails(board(db,a))
    await apply(db,uid,'representative',{created:old.created,version:old.version+1})
  }
  const grant={role:'representative',state:'active',classes:[a],authorized:true}
  for(const opts of [{noNotice:true},{fake:true},{noLog:true}]) await assertFails(decide(uid,'approve',grant,opts))
  await assertFails(decide(uid,'approve',{...grant,classes:[b],...group(b)}))
  await assertFails(decide(uid,'approve',{...grant,role:'admin'}))
  await assertFails(decide(uid,'approve',{...grant,version:1}))
  const id=await decide(uid,'approve',grant)
  const log=doc(owner,'auditLogs',id)
  await assertFails(updateDoc(log,{outcome:'changed'}))
  await assertFails(deleteDoc(log))
  const version=(await getDoc(ref)).get('version')
  await post(db,uid,'representative',a,version)
  await assertFails(post(db,uid,'representative',b,version))
  await assertFails(post(db,uid,'representative',a,version,{author:'owner'}))
  await assertFails(board(db,b))
  await assertFails(board(client('student'),a))
  await decide('student','assign',{state:'active',role:'student',authorized:true,classes:[a]})
  assert.equal((await board(client('student'),a)).size,1)
  await assertFails(board(client('student'),b))
  await assertFails(getDoc(user(db,'student')))
})

test('Multi-campus teacher, HTTPS materials and publication, maintenance and stale grants',async()=>{
  const uid='teacher',db=client(uid)
  await apply(db,uid,'teacher')
  const grant={state:'active',role:'teacher',classes:[a,b],material:true,authorized:true}
  await assertFails(decide(uid,'approve',{...grant,classes:[a,12]}))
  await assertFails(decide(uid,'approve',{...grant,classes:[a,a]}))
  await assertFails(decide(uid,'approve',{...grant,classes:[a+'#'+b]}))
  await assertFails(decide(uid,'approve',{...grant,classes:[a,'']}))
  await decide(uid,'approve',grant)
  await post(db,uid,'teacher',b,2,{kind:'material',body:'https://example.org/lezione'})
  await assertFails(post(db,uid,'teacher',b,2,{kind:'material',body:'http://example.org'}))
  await assertFails(post(db,uid,'teacher',b,2,{kind:'material',body:'https://name:pw@example.org'}))
  await assertFails(post(db,uid,'teacher',b,2,{kind:'deadline'}))
  await board(db,a)
  await board(db,b)
  await board(db,"Paternò")
  await assertFails(board(db,"Biancavilla"))
  await assertFails(board(db,'Biancavilla|3C|Informatica'))
  await flags(true)
  await assertFails(board(db,a))
  await assertFails(apply(client('new'),'new'))
  await flags(false,false)
  await assertFails(board(db,b))
  await flags()
  const groups = Array.from({length:30},(_,i)=>'Belpasso|'+(1+Math.floor(i/10))+String.fromCharCode(65+i%10)+'|ITIS')
  await decide(uid,'assign',{...grant,classes:groups})
  await assertFails(decide(uid,'assign',{...grant,classes:[...groups,a]}))
  await assertFails(decide(uid,'assign',{...grant,classes:[...groups.slice(0,29),'all']}))
  await decide(uid,'assign',grant)
  await disableNetwork(db)
  assert.equal((await getDocFromCache(user(db,uid))).get('state'),'pending')
  await assert.rejects(getDocFromServer(user(db,uid)))
  const queued=assertFails(post(db,uid,'teacher',b,4))
  const profileUpdate=assertFails(updateDoc(user(db,uid),{last:'Aggiornato',updated:now()}))
  await decide(uid,'revokeRole',{role:'student',classes:[],authorized:false,material:false})
  await enableNetwork(db)
  await Promise.all([queued,profileUpdate])
  assert.equal((await getDocFromServer(user(db,uid))).get('last'),'Prova')
  await assertFails(board(db,b))
  await assertFails(post(db,uid,'teacher',a,4))
  await assertFails(board(client(uid,{frbRole:'teacher',frbVersion:4}),b))
})
test('Suspension invalidates the previous session after restoration, self revoke and immutable owner',async()=>{
  const uid='student', db=client(uid,{auth_time:1000})
  const patch={state:'suspended',reason:'Controllo',blockedAt:now()}
  await assertFails(decide(uid,'suspend',patch,{suspension:{reason:'Diverso'}}))
  await assertFails(decide(uid,'suspend',patch,{suspension:{extra:'Privato'}}))
  await decide(uid,'suspend',{state:'suspended',reason:'Controllo',blockedAt:now()})
  await assertFails(getDocFromServer(user(db,uid)))
  assert.equal((await getDocFromServer(suspension(db,uid))).get('reason'),'Controllo')
  await assertFails(getDocFromServer(suspension(client('other'),uid)))
  await assertFails(getDocFromServer(suspension(client(uid,{email_verified:false}),uid)))
  await assertFails(getDocFromServer(suspension(client(uid,{email:email('other')}),uid)))
  await assertFails(getDocs(collection(db,'suspensionNotices')))
  await assertFails(updateDoc(suspension(db,uid),{reason:'Cambio'}))
  await assertFails(deleteDoc(suspension(db,uid)))
  await assertFails(updateDoc(suspension(owner,uid),{reason:'Cambio'}))
  await assertFails(board(db,'all'))
  const fresh=client(uid,{auth_time:Math.floor(Date.now()/1000)+5})
  assert.equal((await getDoc(user(fresh,uid))).get('state'),'suspended')
  await assertFails(apply(fresh,uid))
  await assertFails(updateDoc(user(fresh,uid),{state:'active',updated:now()}))
  await assertFails(board(fresh,a))
  await decide(uid,'restore',{state:'active'})
  await assertFails(getDocFromServer(suspension(db,uid)))
  await assertFails(getDocFromServer(user(db,uid)))
  await assertFails(board(db,a))
  await board(fresh,a)
  const other=client('teacher')
  await updateDoc(user(other,'teacher'),{blockedAt:now(),updated:now()})
  await assertFails(getDocFromServer(user(other,'teacher')))
  await assertFails(updateDoc(user(other,'teacher'),{blockedAt:Timestamp.fromMillis(0),updated:now()}))
  await updateDoc(user(owner,'owner'),{first:'Nuovo',updated:now()})
  assert.equal((await getDoc(user(owner,'owner'))).get('role'),'admin')
  await assertFails(decide('owner','suspend',{state:'suspended',reason:'Test',blockedAt:now()}))
})
test('A later suspension never discloses its reason to a previously revoked session',async()=>{
  const uid='secondSuspension', db=client(uid)
  await apply(db,uid)
  await updateDoc(user(db,uid),{blockedAt:now(),updated:now()})
  const patch={state:'suspended',reason:'Controllo successivo',blockedAt:now()}
  await assertFails(decide(uid,'suspend',patch,{suspension:{validAfter:null}}))
  await decide(uid,'suspend',patch)
  await assertFails(getDocFromServer(suspension(db,uid)))
  const fresh=client(uid,{auth_time:Math.floor(Date.now()/1000)+5})
  assert.equal((await getDocFromServer(suspension(fresh,uid))).get('reason'),patch.reason)
  const batch=writeBatch(fresh)
  batch.set(user(fresh,uid),{state:'deleted',updated:now()})
  batch.delete(suspension(fresh,uid))
  await batch.commit()
  await assertFails(getDocFromServer(suspension(fresh,uid)))
})
test('Admin flags, posts and audit history are atomic and scoped',async()=>{
  await assertFails(post(owner,'owner','admin','all'))
  const id=randomUUID(),batch=writeBatch(owner)
  batch.set(doc(owner,'announcements',id),{author:'owner',role:'admin',classId:'all',version:2,
    title:'Generale',body:'Avviso',kind:'notice',due:0,created:now()})
  audit(batch,id,'owner','publish')
  await batch.commit()
  const history=await getDocs(query(collection(owner,'auditLogs'),where('target','==','owner'),orderBy('created','desc'),limit(26)))
  assert.ok(history.docs.some(d=>d.id===id))
  const fake=writeBatch(owner)
  audit(fake,randomUUID(),'owner','flags')
  await assertFails(fake.commit())
})
test('Auth emulator, verified registration on restart, logout, reset, change and own deletion with interrupted cleanup',async()=>{
  const base='http://127.0.0.1:9099'
  const app=initializeApp({projectId,apiKey:'demo-frb',appId:'demo-frb'},randomUUID())
  const auth=getAuth(app),db=getFirestore(app)
  connectAuthEmulator(auth,base,{disableWarnings:true})
  connectFirestoreEmulator(db,'127.0.0.1',8080)
  const address=randomUUID()+'@example.org',password=randomUUID()+'Aa1'
  async function code(type){
    const res=await fetch(base+'/emulator/v1/projects/demo-frb/oobCodes')
    return (await res.json()).oobCodes.filter(c=>c.email===address&&c.requestType===type).at(-1).oobCode
  }
  try {
    const {user:identity}=await createUserWithEmailAndPassword(auth,address,password)
    const uid=identity.uid
    await assertFails(apply(db,uid,'student',{email:address}))
    await sendEmailVerification(identity)
    await sendEmailVerification(identity)
    await applyActionCode(auth,await code('VERIFY_EMAIL'))
    await signOut(auth)
    assert.equal(auth.currentUser,null)
    await assertFails(getDocFromServer(user(db,uid)))
    await sendPasswordResetEmail(auth,address)
    const changed=randomUUID()+'Aa2'
    await confirmPasswordReset(auth,await code('PASSWORD_RESET'),changed)
    await assert.rejects(signInWithEmailAndPassword(auth,address,password))
    await signInWithEmailAndPassword(auth,address,changed)
    assert.equal(auth.currentUser.uid,uid)
    assert.equal(auth.currentUser.emailVerified,true)
    await runTransaction(db,async tx=>{
      const ref=user(db,uid)
      assert.equal((await tx.get(ref)).exists(),false)
      const data=form(uid,'student',{email:address})
      tx.set(ref,data)
      notice(tx,db,uid,data.operation,'activate')
    })
    await updatePassword(auth.currentUser,password)
    const removal=writeBatch(db)
    removal.set(user(db,uid),{state:'deleted',updated:now()})
    for(const name of ['registrationRequests','classMemberships','signals']) removal.delete(doc(db,name,uid))
    await removal.commit()
    await signOut(auth)
    await signInWithEmailAndPassword(auth,address,password)
    assert.equal((await getDocFromServer(user(db,uid))).get('state'),'deleted')
    await assertFails(apply(db,uid,'student',{email:address}))
    for(const q of [collection(db,'notifications',uid,'items'),query(collection(db,'announcements'),where('author','==',uid)),
      query(collection(db,'deviceTokens'),where('uid','==',uid))]){
      const docs=await getDocs(query(q,limit(50)))
      for(const d of docs.docs) await deleteDoc(d.ref)
    }
    await deleteUser(auth.currentUser)
    await assert.rejects(signInWithEmailAndPassword(auth,address,password))
  } finally { await deleteApp(app) }
})
test('Synthetic directory: 2000 profiles, aggregate count, 26-row page, 100 concurrent reads',async()=>{
  await env.withSecurityRulesDisabled(async context=>{
    const db=context.firestore()
    for(let start=0;start<2000;start+=400){
      const batch=writeBatch(db)
      for(let j=start;j<start+400;j++)batch.set(user(db,'load'+j),form('load'+j))
      await batch.commit()
    }
  })
  const directory=collection(owner,'users')
  const students=query(directory,where('state','==','active'),where('role','==','student'))
  assert.ok((await getCountFromServer(students)).data().count>=2000)
  const page=await getDocs(query(students,orderBy('__name__'),limit(26)))
  assert.equal(page.size,26)
  const next=await getDocs(query(students,orderBy('__name__'),startAfter(page.docs[24]),limit(26)))
  assert.equal(next.docs[0].id,page.docs[25].id)
  const start=Date.now()
  await Promise.all(Array.from({length:100},async(_,i)=>{
    const uid='load'+i,db=client(uid)
    assert.equal((await getDocFromServer(user(db,uid))).get('role'),'student')
    await getDocFromServer(doc(db,'appConfig/settings'))
  }))
  console.log('100 sessioni, 200 letture in ms',Date.now()-start)
})

test('A stale concurrent approval cannot overwrite the winning transaction',async()=>{
  const uid='concurrent', db=client(uid)
  await apply(db,uid,'representative')
  const grant={role:'representative',state:'active',classes:[a],authorized:true,version:2}
  const results=await Promise.allSettled([decide(uid,'approve',grant),decide(uid,'approve',grant)])
  assert.equal(results.filter(x=>x.status==='fulfilled').length,1)
  const history=await getDocs(query(collection(owner,'auditLogs'),where('target','==',uid)))
  assert.equal(history.size,1)
  const current=(await getDocFromServer(user(db,uid))).data()
  assert.equal(current.version,2)
  await assertFails(setDoc(doc(db,'notifications',uid,'items',randomUUID()),{
    classId:'',action:'approve',title:'Stato dell’account aggiornato',read:false,created:now()
  }))
  await assertFails(getDoc(doc(db,'registrationRequests','owner')))
  await assertFails(updateDoc(doc(db,'appConfig/settings'),{boards:false,updated:now()}))
  await assertFails(updateDoc(user(db,uid),{role:'teacher',material:true,updated:now()}))
  await assertFails(deleteDoc(user(db,uid)))
  await assertFails(post(db,uid,'representative',a,2,{kind:'deadline',due:1}))
  await post(db,uid,'representative',a,2,{kind:'reminder',due:Date.now()+60000})
  const own=await getDocs(query(collection(db,'announcements'),where('author','==',uid),limit(50)))
  assert.equal(own.size,1)
  await assertFails(updateDoc(own.docs[0].ref,{role:'admin'}))
  await assertFails(deleteDoc(own.docs[0].ref))
  await assertFails(getDocs(collection(db,'announcements')))
})

test('Bounded admin search, consent, legacy student declarations and blocked offline updates',async()=>{
  const uid='historical',db=client(uid)
  const previous=form(uid,'student',{classes:[a],privacy:5,last:'Precedente'})
  for (const key of ['authorized','operation','action']) delete previous[key]
  await env.withSecurityRulesDisabled(async context=>{
    const seed=context.firestore()
    await setDoc(user(seed,uid),previous)
    await setDoc(doc(seed,'registrationRequests',uid),previous)
    await setDoc(doc(seed,'classMemberships',uid),{classes:[a],updated:now()})
  })
  await assertFails(board(db,a))
  await assertFails(getDoc(doc(db,'classMemberships',uid)))
  const saved=await getDoc(doc(db,'registrationRequests',uid))
  assert.equal(saved.get('privacy'),5)
  const directory=collection(owner,'users')
  const prefix=query(directory,where('last','>=','Prece'),where('last','<','Prece\uf8ff'),orderBy('last'),limit(26))
  assert.equal((await getDocs(prefix)).docs[0].id,uid)
  await assertFails(getCountFromServer(collection(db,'users')))
  await assertFails(apply(client('invalid'),'invalid','student',{privacy:5}))
  await assertFails(apply(client('teacherEmpty'),'teacherEmpty','teacher',{section:'1A'}))
  await assertFails(apply(client('teacherInvalid'),'teacherInvalid','teacher',{site:'unknown'}))
  await getDocFromServer(user(db,uid))
  await disableNetwork(db)
  const delayed=assertFails(updateDoc(user(db,uid),{last:'Offline',updated:now()}))
  await decide(uid,'suspend',{reason:'Prova',state:'suspended',blockedAt:now()})
  await enableNetwork(db)
  await delayed
  assert.equal((await getDocFromServer(user(owner,uid))).get('last'),'Precedente')
  assert.equal((await getDocFromServer(user(owner,'owner'))).get('role'),'admin')
})
