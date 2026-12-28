import test from 'node:test'
import {spawnSync} from 'node:child_process'
import {fileURLToPath} from 'node:url'
import assert from 'node:assert/strict'
import {application, administrator, decide, current, post, audience, classKey, Denied} from './policy.js'
const form = {first:'Ada',last:'Test',requested:'student',site:'Belpasso',section:'3C',track:'Informatica',privacy:5}
const group = 'Belpasso|3C|Informatica'
const other = 'Paternò|3C|Informatica'
const email = 'demo@example.invalid'
// Old pending student documents must remain manageable by the administrator.
const pending = {...application(form,email),role:'none',state:'pending',classes:[]}
const approve = {version:1,action:'approve',classes:[group]}
const user = decide(pending,approve)
const token = {email,email_verified:true,frbRole:'student',frbVersion:2,auth_time:50}
const announcement = {title:'Avviso',body:'Prova',kind:'notice',classId:group}
test('Only students start active, in exactly the class validated by the server',()=>{
  const student=application({...form,role:'teacher',classes:[other],material:true,state:'pending'},email)
  assert.equal(student.state,'active')
  assert.equal(student.version,1)
  assert.equal(student.role,'student')
  assert.deepEqual(student.classes,[group])
  assert.equal(student.material,false)
  for(const request of [{...form,requested:'representative'}, {...form,requested:'teacher',section:'',track:''}]){
    const waiting=application({...request,state:'active',role:'student',classes:[group]},email)
    assert.equal(waiting.state,'pending')
    assert.equal(waiting.role,'none')
    assert.deepEqual(waiting.classes,[])
  }
  for(const state of ['active','pending','suspended','deleted','approved'])
    assert.throws(()=>application(form,email,{...student,state}),Denied)
})

test('Only verified, current identities authorize operations',()=>{
  assert.equal(current(token,user),true)
  for(const patch of [{email_verified:false},{email:'x'},{frbVersion:1},{frbRole:'admin'}])
    assert.equal(current({...token,...patch},user),false)
  assert.equal(current(token,{...user,revoked:51}),false)
  assert.throws(()=>administrator(token,user),Denied)
})
test('Admin cannot be requested, assigned or suspended',()=>{
  assert.throws(()=>application({...form,requested:'admin'},email),Denied)
  assert.throws(()=>decide(user,{...approve,action:'assign',version:2,role:'admin'}),Denied)
  for(const action of ['delete','assign','suspend']) assert.throws(()=>decide({...user,role:'admin'},
    {action,confirm:true,reason:'x',version:2}),Denied)
})
test('Server ignores fabricated privileges and private fields',()=>{
  const data = application({...form,role:'admin',state:'active',material:true,password:'ignored'},email)
  assert.deepEqual(data,application(form,email))
  assert.equal(data.role,'student')
  assert.equal(data.material,false)
  for(const patch of [{privacy:4},{site:''},{section:'9G'},{first:'\n'},{track:'??'},{track:['Informatica']},{section:['3C']},{site:['Belpasso']}])
    assert.throws(()=>application({...form,...patch},email),Denied)
})
test('Rejection and correction require a reason and allow a fresh request',()=>{
  for(const action of ['reject','correction']){
    assert.throws(()=>decide(pending,{action,version:1}),Denied)
    const previous=decide(pending,{action,version:1,reason:'Controllare la sede'})
    const next=application(form,email,previous)
    assert.equal(next.version,3)
    assert.throws(()=>decide(next,approve),Denied)
  }
  assert.throws(()=>application(form,email,user),Denied)
})
test('Suspension invalidates the old token even after reactivation',()=>{
  const stopped=decide(user,{action:'suspend',version:2,reason:'Verifica'})
  assert.equal(current(token,stopped),false)
  assert.equal(current(token,decide(stopped,{action:'restore',version:3})),false)
  assert.throws(()=>audience(stopped,group),Denied)
})
test('Same section on another campus is a different class',()=>{
  assert.throws(()=>audience(user,other),Denied)
  assert.throws(()=>decide(pending,{...approve,classes:[other]}),Denied)
  assert.throws(()=>post(user,announcement),Denied)
  assert.throws(()=>classKey(group+'/x'),Denied)
  const rep=decide(user,{...approve,action:'assign',version:2,role:'representative'})
  assert.equal(post(rep,{...announcement,kind:'collection'}).classId,group)
  assert.throws(()=>post(rep,{...announcement,classId:other}),Denied)
})
test('Teachers can have several authorized classes and no section in the application',()=>{
  const teacher=application({...form,requested:'teacher',section:'',track:'',site:''},email)
  const t=decide(teacher,{...approve,classes:[group,other]})
  audience(t,other)
  const material={...announcement,kind:'material',body:'https://example.org'}
  assert.throws(()=>post(t,material),Denied)
  assert.equal(post({...t,material:true},material).kind,'material')
  assert.throws(()=>post({...t,material:true},{...material,body:'file:///tmp'}),Denied)
})
test('Deletion requires confirmation and leaves no profile data',()=>{
  assert.throws(()=>decide(user,{action:'delete',version:2}),Denied)
  const tombstone=decide(user,{action:'delete',version:2,confirm:true})
  assert.equal(tombstone.email,undefined)
  assert.equal(current(token,tombstone),false)
})

test('Retired worker refuses any connection to production',()=>{
  const result=spawnSync(process.execPath,[fileURLToPath(new URL('./server.js',import.meta.url)),'worker'],
    {env:{GCLOUD_PROJECT:'frb-francesco-redi'},timeout:10000,encoding:'utf8'})
  assert.equal(result.status,2)
  assert.match(result.stderr,/retired/)
})
