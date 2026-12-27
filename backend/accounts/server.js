import http from 'node:http'
import {initializeApp} from 'firebase-admin/app'
import {getAuth} from 'firebase-admin/auth'
import {getAppCheck} from 'firebase-admin/app-check'
import {getFirestore} from 'firebase-admin/firestore'
import {getMessaging} from 'firebase-admin/messaging'
import {accounts} from './service.js'
import {relay} from './relay.js'
import {Denied,check} from './policy.js'

const env = process.env
const demo = env.GCLOUD_PROJECT === 'demo-frb'
if (demo) {
  check(env.FIREBASE_AUTH_EMULATOR_HOST === '127.0.0.1:9099' && env.FIRESTORE_EMULATOR_HOST === '127.0.0.1:8080')
} else {
  check(env.GCLOUD_PROJECT === 'frb-francesco-redi' && !env.FIREBASE_AUTH_EMULATOR_HOST && !env.FIRESTORE_EMULATOR_HOST)
}
initializeApp({projectId:env.GCLOUD_PROJECT})
const auth = getAuth(), db = getFirestore()
const service = accounts({db,auth,messaging:!demo && env.FRB_FCM === '1' ? getMessaging():null})
if (['owner','owner-candidate','owner-pending'].includes(process.argv[2])) {
  try {
    if (process.argv[2] === 'owner-candidate') {
      console.log(JSON.stringify(await service.ownerCandidate()))
    } else {
      await service.bootstrap(env.FRB_OWNER_UID,env.FRB_OWNER_EMAIL,{onlyPending:process.argv[2]==='owner-pending'})
      console.log('Owner verified')
    }
    process.exit(0)
  } catch (error) {
    console.error(error instanceof Denied ? 'Account or request not eligible' : 'Owner check unavailable')
    process.exit(1)
  }
}
if (process.argv[2] === 'cleanup') {
  for await (const d of db.collection('users').where('state','==','deleted').stream()) await service.purge(d.id)
  for (const [collection,days] of [['auditLogs',180],['deviceTokens',90],['items',90],['announcements',90]]) {
    const source = collection === 'items' ? db.collectionGroup(collection) : db.collection(collection)
    for await (const d of source.where('created','<',new Date(Date.now()-days*86400000)).stream())
      await d.ref.delete({lastUpdateTime:d.updateTime})
  }
  process.exit(0)
}
async function verifyConnection() {
  await db.doc('appConfig/settings').get()
  await auth.getUser('frb-connectivity-check').catch(e=>{
    if (e.code !== 'auth/user-not-found') throw e
  })
}
if (['worker','check'].includes(process.argv[2])) {
  try {
    await verifyConnection()
    console.log('FRB Auth and Firestore reachable')
  } catch {
    console.error('FRB cannot reach Auth or Firestore. Check credentials, project, permissions and network.')
    process.exit(1)
  }
  if (process.argv[2] === 'check') process.exit(0)
  const stop = relay({db,auth,service}).start()
  console.log('FRB worker started. Student auto-activation. No inbound port.')
  const shutdown = async ()=>{ await stop(); await db.terminate(); process.exit(0) }
  process.once('SIGINT',shutdown)
  process.once('SIGTERM',shutdown)
} else {
const counters = new Map()
setInterval(()=>counters.clear(),60000).unref()
function limit(key, ceiling) {
  const count = (counters.get(key)||0)+1
  check(count <= ceiling,429)
  counters.set(key,count)
}
http.createServer(async(req,res)=>{
  res.setHeader('content-type','application/json')
  res.setHeader('cache-control','no-store')
  try {
    check(req.method === 'POST' && /^\/v1\/[a-z]+$/.test(req.url),404)
    check(req.headers['content-type'] === 'application/json',415)
    limit('addr:'+req.socket.remoteAddress,600)
    const header = req.headers.authorization || ''
    check(header.startsWith('Bearer '),401)
    const token = await auth.verifyIdToken(header.slice(7),true).catch(()=>{throw new Denied(401)})
    check(token.email_verified === true && token.firebase?.sign_in_provider === 'password',403)
    if (!demo && env.FRB_APP_ID) {
      const attestation = await getAppCheck().verifyToken(req.headers['x-firebase-appcheck'] || '')
        .catch(()=>{throw new Denied(403)})
      check(attestation.appId === env.FRB_APP_ID,403)
    }
    limit('uid:'+token.uid,90)
    const command = req.url.slice(4)
    if (['decision','publish','apply','device'].includes(command)) limit(command+':'+token.uid,15)
    const chunks=[]
    let size=0
    for await (const chunk of req) {
      size+=chunk.length
      check(size<=16384,413)
      chunks.push(chunk)
    }
    let input
    try { input=JSON.parse(Buffer.concat(chunks).toString()) } catch { throw new Denied(400) }
    check(input && typeof input === 'object' && !Array.isArray(input))
    if (command === 'watch') return service.watch(token.uid,input.revision,res)
    res.end(JSON.stringify(await service.handle(token,command,input)))
  } catch (e) {
    res.statusCode=e instanceof Denied?e.status:503
    res.end('{}')
  }
}).listen(Number(env.PORT||8787),'127.0.0.1',()=>console.log('FRB accounts listening on loopback'))
}
