import assert from 'node:assert/strict'
import { initializeTestEnvironment, assertFails } from '@firebase/rules-unit-testing'
import {
  Bytes,
  writeBatch,
  doc,
  getDoc,
  setDoc,
  updateDoc,
  deleteDoc,
  query,
  where,
  orderBy,
  getDocs,
  collection,
  serverTimestamp,
  limit,
  setLogLevel,
} from 'firebase/firestore'
import { mkdirSync } from 'node:fs'
import { rules } from './firestore.mjs'
import { chromium, firefox, webkit } from 'playwright'
import { randomUUID } from 'node:crypto'
import { changeEmail } from '../scripts/email.mjs'
import { services, removeLogin } from '../scripts/account.mjs'
const projectId = 'demo-frb'
assert.equal(process.env.FIRESTORE_EMULATOR_HOST, '127.0.0.1:8080')
assert.equal(process.env.FIREBASE_AUTH_EMULATOR_HOST, '127.0.0.1:9099')
const env = await initializeTestEnvironment({ projectId, firestore: { rules } })
setLogLevel('silent')
await env.clearFirestore()
const authURL = 'http://127.0.0.1:9099'
const call = async (path, data) => {
  const res = await fetch(authURL + path, {
    method: 'POST',
    headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify(data),
  })
  assert.equal(res.status, 200)
  return res.json()
}
await fetch(authURL + '/emulator/v1/projects/' + projectId + '/accounts', { method: 'DELETE' })
const password = randomUUID() + 'Aa5!'
const identities = {}
const group = 'Belpasso|3C|Informatica'
const uid = (k) => identities[k].id
const email = (k) => k + '@example.invalid'
const as = (k) =>
  env
    .authenticatedContext(uid(k), {
      email: email(k),
      email_verified: true,
      auth_time: Math.floor(Date.now() / 1000),
      firebase: { sign_in_provider: 'password' },
    })
    .firestore()
const ts = serverTimestamp
for (const k of [
  'owner',
  'student',
  'teacher',
  'representative',
  'pending',
  'candidate',
  'unverified',
  'impostor',
]) {
  const { localId } = await call('/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo-frb', {
    email: email(k),
    password,
    returnSecureToken: true,
  })
  if (k !== 'unverified')
    await call('/identitytoolkit.googleapis.com/v1/accounts:update?key=demo-frb', {
      localId,
      emailVerified: true,
    }).catch(async () => {
      const sign = await call('/identitytoolkit.googleapis.com/v1/accounts:signInWithPassword?key=demo-frb', {
        email: email(k),
        password,
        returnSecureToken: true,
      })
      await call('/identitytoolkit.googleapis.com/v1/accounts:sendOobCode?key=demo-frb', {
        requestType: 'VERIFY_EMAIL',
        idToken: sign.idToken,
      })
      const codes = await (await fetch(authURL + '/emulator/v1/projects/' + projectId + '/oobCodes')).json()
      await call('/identitytoolkit.googleapis.com/v1/accounts:update?key=demo-frb', {
        oobCode: codes.oobCodes.find((c) => c.email === email(k)).oobCode,
      })
    })
  identities[k] = { id: localId }
}
const ticket = randomUUID()
const form = (k, role = 'student') => ({
  first: k[0].toUpperCase() + k.slice(1),
  last: k === 'student' ? 'Prova Èlia' : 'Prova',
  email: email(k),
  site: 'Belpasso',
  section: '3C',
  track: 'Informatica',
  classes: [group],
  requested: role === 'admin' ? 'teacher' : role,
  material: false,
  role,
  authorized: true,
  privacy: 6,
  state: 'active',
  version: 1,
  reason: '',
  updated: ts(),
  created: ts(),
})
await env.withSecurityRulesDisabled(async (context) => {
  const db = context.firestore()
  await setDoc(doc(db, 'appConfig/owner'), { uid: uid('owner') })
  for (const k of Object.keys(identities)) {
    const role = ['impostor', 'owner'].includes(k)
      ? 'admin'
      : ['teacher', 'representative'].includes(k)
        ? k
        : 'student'
    const data = form(k, role)
    if (['candidate', 'pending'].includes(k))
      Object.assign(data, {
        role: 'none',
        requested: k === 'candidate' ? 'teacher' : 'representative',
        state: 'pending',
        classes: [],
        authorized: false,
      })
    await setDoc(doc(db, 'users', uid(k)), data)
  }
  for (let n = 0; n < 27; n++) await setDoc(doc(db, 'users', 'extra' + n), form('extra' + n))
})
const student = as('student'),
  teacher = as('teacher'),
  owner = as('owner')
const t = doc(student, 'tickets', ticket)
const ticketData = {
  uid: uid('student'),
  topic: 'Bug',
  body: 'Prova emulatore',
  created: ts(),
  updated: ts(),
  status: 'Nuova',
  priority: 'Ordinaria',
  revision: ticket,
}
await assertFails(setDoc(t, { ...ticketData, private: 'campo imprevisto' }))
await assertFails(setDoc(t, { ...ticketData, uid: uid('teacher') }))
await assertFails(setDoc(t, { ...ticketData, body: 'x'.repeat(2001) }))
await assertFails(setDoc(t, { ...ticketData, status: 'Risolta' }))
await setDoc(t, ticketData)
const correctionId = randomUUID()
const correction = doc(student, 'tickets', correctionId)
await setDoc(correction, {
  ...ticketData, revision: correctionId, topic: 'Dati personali',
  body: 'Richiesta di modifica del profilo\nCampo: Classe\nNuovo valore: 4B\nMotivazione: Cambio sezione',
})
assert.equal((await getDoc(doc(student, 'users', uid('student')))).get('section'), '3C')
await assertFails(updateDoc(correction, { body: 'Altro', updated: ts() }))
await assertFails(getDoc(doc(teacher, 'tickets', correctionId)))
await assertFails(getDocs(collection(student, 'tickets')))
await assertFails(getDocs(collection(env.unauthenticatedContext().firestore(), 'tickets')))
await assertFails(getDoc(doc(teacher, 'tickets', ticket)))
await assertFails(updateDoc(t, { status: 'Chiusa' }))
await assertFails(setDoc(doc(student, 'school', randomUUID()), {}))
await assertFails(getDocs(collection(student, 'auditLogs')))
console.log('OK · ticket privato, schema e permessi')
mkdirSync('test-results', { recursive: true })
if (process.env.FRB_ALL_BROWSERS === '1') {
  for (const [name, engine, options] of [
    ['webkit', webkit, {}],
    ['firefox', firefox, {}],
    ['chrome', chromium, { channel: 'chrome' }],
    ['edge', chromium, { channel: 'msedge' }],
    [
      'brave',
      chromium,
      { executablePath: 'C:/Program Files/BraveSoftware/Brave-Browser/Application/brave.exe' },
    ],
  ]) {
    const b = await engine.launch(options)
    try {
      const p = await b.newPage({ viewport: { width: 1280, height: 800 } })
      p.setDefaultTimeout(16000)
      p.on('pageerror', (e) => console.log(name, e.message.slice(0, 200)))
      p.on('console', (m) => {
        if (m.type() === 'error' || m.type() === 'warning')
          console.log(name, m.text().split('?')[0].slice(0, 240))
      })
      await p.goto('http://127.0.0.1:5181/')
      await p.locator('#email').fill(email('owner'))
      await p.locator('#password').fill(password)
      await p.getByRole('button', { name: 'Accedi', exact: true }).click()
      await p
        .locator('.metrics')
        .first()
        .waitFor()
        .catch(async (e) => {
          console.log(name, (await p.locator('body').innerText()).slice(-400))
          throw e
        })
      await p.locator('aside').getByText('Gestione utenti').click()
      await p.locator('aside').getByText('Tutti gli utenti').click()
      await p.locator('tbody tr').first().waitFor()
      await p.getByRole('button', { name: 'Disconnetti' }).click()
      await p.locator('#email').waitFor()
      console.log('OK · sessione', name)
    } finally {
      await b.close()
    }
  }
}
const browser = await chromium.launch()
const page = await browser.newPage({ viewport: { width: 1440, height: 940 } })
async function jpeg(color) {
  const data = await page.evaluate((fill) => {
    const canvas = document.createElement('canvas')
    canvas.width = canvas.height = 96
    const context = canvas.getContext('2d')
    context.fillStyle = fill
    context.fillRect(0, 0, 96, 96)
    return canvas.toDataURL('image/jpeg').split(',')[1]
  }, color)
  return Bytes.fromBase64String(data)
}
function setPhoto(db, key, bytes, extra = {}) {
  const version = bytes ? randomUUID() : ''
  const batch = writeBatch(db)
  const photo = doc(db, 'profilePhotos', uid(key))
  batch.update(doc(db, 'users', uid(key)), { photoVersion: version, updated: ts() })
  if (bytes) batch.set(photo, { version, jpeg: bytes, updated: ts(), ...extra })
  else batch.delete(photo)
  return batch.commit()
}
async function shows(selector, bytes) {
  const src = 'data:image/jpeg;base64,' + bytes.toBase64()
  await page.waitForFunction(([selector, src]) => {
    const image = document.querySelector(selector + ' img')
    return image?.src === src && image.naturalWidth === 96
  }, [selector, src])
}
page.setDefaultTimeout(15000)
const errors = []
page.on('pageerror', (e) => {
  errors.push(e.message)
  console.log('Browser', e.message)
})
page.on('console', (m) => {
  if (m.type() === 'error') console.log(m.text().slice(0, 200))
})
const btn = (name, s = page) => s.getByRole('button', { name, exact: true })
const label = (s, root = page) => root.getByLabel(s, { exact: true })
const route = async (name) => {
  const target = page.locator('aside [title="' + name + '"]')
  if (!(await target.isVisible()))
    await target.locator('xpath=ancestor::section').locator('.nav-group').click()
  await target.click()
  await page.getByRole('heading', { name, level: 1, exact: true }).waitFor()
}
const confirm = async () => {
  const d = page.locator('dialog').last()
  await label('Conferma con la tua password', d).fill(password)
  await d.locator('form button:not([type="button"])').last().click()
  await page.locator('input[name=password]').waitFor({ state: 'hidden' })
}
async function login(k) {
  await page.locator('#email').fill(email(k))
  await page.locator('#password').fill(password)
  await btn('Accedi').click()
}
async function person(k) {
  await route('Tutti gli utenti')
  await label('Ricerca').fill(uid(k))
  await page.locator('tbody tr').first().click()
  await page.locator('.account-view').waitFor()
  await page.locator('.account-hero').getByText(email(k)).waitFor()
}
async function action(k, reason = false) {
  await btn(k, page.locator('.account-view')).click()
  if (reason) await label('Motivazione visibile all’utente').fill('Verifica')
  await btn('Continua').click()
  await confirm()
}
try {
  const blue = await jpeg('#0a68aa'), green = await jpeg('#199966')
  const portrait = (db) => doc(db, 'profilePhotos', uid('student'))
  const guest = env.unauthenticatedContext().firestore()
  await assertFails(getDocs(collection(guest, 'profilePhotos')))
  await assertFails(getDoc(portrait(guest)))
  await assertFails(setPhoto(as('pending'), 'pending', blue))
  await assertFails(setPhoto(teacher, 'student', blue))
  await assertFails(setPhoto(student, 'student', 'https://example.invalid'))
  await assertFails(setPhoto(student, 'student', Bytes.fromUint8Array(new Uint8Array(512))))
  await assertFails(setPhoto(student, 'student', blue, { uid: uid('owner') }))
  await assertFails(updateDoc(doc(student, 'users', uid('student')), { photoVersion: randomUUID(), updated: ts() }))
  await setPhoto(student, 'student', green)
  assert((await getDoc(portrait(student))).get('jpeg').isEqual(green))
  assert((await getDoc(portrait(as('student')))).get('jpeg').isEqual(green))
  assert((await getDoc(portrait(owner))).get('jpeg').isEqual(green))
  await assertFails(getDoc(portrait(teacher)))
  await assertFails(getDoc(portrait(as('impostor'))))
  await assertFails(getDocs(collection(owner, 'profilePhotos')))
  await assertFails(setPhoto(owner, 'student', blue))
  await assertFails(setPhoto(student, 'student', Bytes.fromUint8Array(new Uint8Array(65537))))
  await assertFails(setPhoto(student, 'student', green, { updated: 'no' }))
  await assertFails(setPhoto(student, 'student', green, { version: randomUUID() }))
  await assertFails(deleteDoc(portrait(student)))
  await assertFails(updateDoc(portrait(student), { jpeg: blue, updated: ts() }))
  await assertFails(setDoc(doc(student, 'users', uid('student')), { state: 'deleted', updated: ts() }))
  await setPhoto(owner, 'owner', blue)
  console.log('OK · foto per UID, limiti, versione, scritture atomiche e isolamento')
  await page.goto('http://127.0.0.1:5181/')
  for (const k of ['student', 'teacher', 'representative', 'unverified']) {
    await login(k)
    await page.locator('[role=alert]').waitFor()
    assert.match(await page.locator('[role=alert]').innerText(), /riservato/)
    assert.equal(await page.locator('aside').count(), 0)
    console.log('OK · accesso negato', k)
  }
  await login('impostor')
  await page.locator('[role=alert]').waitFor()
  assert.match(await page.locator('[role=alert]').innerText(), /autorizzata/)
  assert.equal(await page.locator('aside').count(), 0)
  console.log('OK · negato altro UID con profilo admin')
  await login('owner')
  await page.locator('.metrics').first().waitFor()
  await shows('.bar .avatar', blue)
  await setPhoto(owner, 'owner', green)
  await shows('.bar .avatar', green)
  await setPhoto(owner, 'owner', null)
  await page.locator('.bar .avatar img').waitFor({ state: 'detached' })
  assert.equal(await page.locator('.bar .avatar').innerText(), 'OP')
  await setPhoto(owner, 'owner', blue)
  await shows('.bar .avatar', blue)
  await page.waitForTimeout(400)
  await page.screenshot({ path: 'test-results/dashboard.png' })
  console.log('OK · dashboard')
  await page.keyboard.press('Control+k')
  const search = label('Cerca impostazioni e funzioni')
  await search.fill('festivita')
  await search.press('Enter')
  await page.locator('.found textarea').waitFor()
  assert.equal(await page.locator('.found textarea').evaluate((x) => document.activeElement === x), true)
  await search.fill('sospendere')
  await search.press('Enter')
  await page.locator('tbody').waitFor()
  await page.context().setOffline(true)
  await page.locator('[data-sonner-toast][data-type=warning]').waitFor()
  await page.context().setOffline(false)
  await page.locator('[data-sonner-toast][data-type=info]').waitFor()
  console.log('OK · ricerca rapida, focus e avvisi di rete')

  for (const name of [
    'Centro notifiche',
    'Attività recenti',
    'Studenti',
    'Rappresentanti',
    'Docenti',
    'Utenti sospesi',
    'Richieste rifiutate',
    'Plessi',
    'Indirizzi di studio',
    'Sezioni',
    'Assegnazioni docenti',
    'Rappresentanti di classe',
    'Avvisi',
    'Circolari',
    'Materiali didattici',
    'Eventi e scadenze',
    'Statistiche utenti',
    'Statistiche per classe',
    'Statistiche per plesso',
    'Report ed esportazioni',
    'Stato dei servizi',
    'Registro attività',
    'Privacy e sicurezza',
    'Impostazioni',
    'Profilo amministratore',
    'Sicurezza account',
  ]) {
    await route(name)
    if (name === 'Profilo amministratore') await shows('main .account-hero .avatar', blue)
    await page.locator('main .panel, main .empty, main .error').first().waitFor()
    assert.equal(await page.locator('main .error').count(), 0, name)
  }
  console.log('OK · navigazione e sezioni amministrative')
  await route('Tutti gli utenti')
  await btn('Successiva').click()
  await page.getByText('Pagina 2 di 2', { exact: false }).waitFor()
  await page.locator('tbody tr').first().waitFor()
  await label('Ricerca').fill('Student Prova')
  await page.locator('tbody tr').getByText('Student Prova', { exact: false }).first().waitFor()
  assert.equal(await page.locator('tbody tr').count(), 1)
  await shows('tbody tr .avatar', green)
  await setPhoto(student, 'student', blue)
  await shows('tbody tr .avatar', blue)
  await setPhoto(student, 'student', null)
  await page.locator('tbody tr .avatar img').waitFor({ state: 'detached' })
  await setPhoto(student, 'student', green)
  await shows('tbody tr .avatar', green)
  console.log('OK · profilo amministratore e directory, modifica e rimozione in diretta')
  for (const format of ['CSV', 'Excel', 'PDF']) {
    await label('Formato di esportazione').selectOption({ label: format })
    await btn('Esporta').click()
    const download = page.waitForEvent('download')
    await confirm()
    const d = await download
    await d.saveAs('test-results/' + d.suggestedFilename())
  }
  console.log('OK · ricerca, pagine e tre esportazioni')
  for (const k of ['pending', 'candidate']) {
    await person(k)
    await action('Approva')
    assert.equal((await getDoc(doc(owner, 'users', uid(k)))).data().state, 'active')
  }
  await person('student')
  await shows('.account-hero .avatar', green)
  const suspension = doc(as('student'), 'suspensionNotices', uid('student'))
  await page.waitForTimeout(350)
  await page.screenshot({ path: 'test-results/account.png', fullPage: true })
  await btn('Sospendi').click()
  await label('Motivazione visibile all’utente').fill('Verifica')
  await btn('Continua').click()
  await page.getByText('Operazione critica').waitFor()
  await page.waitForTimeout(300)
  await page.screenshot({ path: 'test-results/warning.png' })
  await btn('Annulla').click()
  assert.equal((await getDoc(doc(owner, 'users', uid('student')))).data().state, 'active')
  await btn('Continua').click()
  await confirm()
  assert.equal((await getDoc(suspension)).get('reason'), 'Verifica')
  await assertFails(getDoc(portrait(student)))
  await assertFails(setPhoto(student, 'student', blue))
  await person('student')
  await action('Riattiva')
  await assertFails(getDoc(suspension))
  await env.withSecurityRulesDisabled(async (ctx) => {
    assert.equal((await getDoc(doc(ctx.firestore(), 'suspensionNotices', uid('student')))).exists(), false)
  })
  await person('student')
  await btn('Salva ruolo e classi').click()
  await label('Plesso', page.locator('.account-view')).selectOption('Paternò')
  await label('Classe e sezione').fill('4B')
  await btn('Seleziona classe').click()
  await btn('Continua').click()
  await confirm()
  assert.equal((await getDoc(doc(owner, 'users', uid('student')))).data().site, 'Paternò')
  console.log('OK · decisioni, sospensione e cambio classe')
  await route('Segnalazioni')
  await page.locator('button').filter({ hasText: 'Dati personali ·' }).click()
  await page.getByText('Motivazione: Cambio sezione', { exact: false }).waitFor()
  await label('Risposta all’utente').fill('Classe aggiornata')
  await btn('Salva e rispondi').click()
  await confirm()
  assert.equal((await getDoc(doc(owner, 'users', uid('student')))).get('section'), '4B')
  console.log('OK · richiesta privata di modifica profilo nel portale e risposta')
  await page.locator('button').filter({ hasText: 'Bug ·' }).click()
  await label('Risposta all’utente').fill('Risposta')
  await label('Nota privata · solo amministratore').fill('Nota')
  await btn('Salva e rispondi').click()
  await confirm()
  const revision = (await getDoc(doc(owner, 'tickets', ticket))).data().revision
  await new Promise((r) => setTimeout(r, 1100))
  const restored = as('student')
  assert.equal((await getDoc(doc(restored, 'replies', revision))).data().body, 'Risposta')
  await assertFails(getDoc(doc(teacher, 'replies', revision)))
  await assertFails(getDoc(doc(restored, 'privateNotes', revision)))
  assert.equal((await getDoc(doc(owner, 'privateNotes', revision))).data().body, 'Nota')
  console.log('OK · risposte e isolamento delle note')
  await route('Configurazione FRB')
  await label('Banner in Oggi').fill('Prova')
  await btn('Anteprima modifiche').click()
  await confirm()
  assert.equal((await getDoc(doc(restored, 'appConfig/settings'))).data().portal.banner, 'Prova')
  await route('Manutenzione')
  await label('Attiva manutenzione').check()
  await btn('Anteprima modifiche').click()
  await confirm()
  await assertFails(getDoc(doc(restored, 'tickets', ticket)))
  await assertFails(getDoc(portrait(restored)))
  await assertFails(setPhoto(restored, 'student', blue))
  await label('Attiva manutenzione').uncheck()
  await btn('Anteprima modifiche').click()
  await confirm()
  console.log('OK · configurazione e manutenzione')
  await route('Comunicazioni')
  await btn('Nuova comunicazione').click()
  await label('Titolo').fill('Verifica')
  await label('Testo').fill('Documento riservato')
  await label('Destinatari').selectOption('student')
  await label('Visibilità').selectOption('published')
  await btn('Anteprima').click()
  await confirm()
  const inbox = query(
    collection(restored, 'dispatch'),
    where('status', '==', 'published'),
    where('audience', 'in', [
      'all',
      'student',
      'uid:' + uid('student'),
      'Paternò',
      'Paternò|4B|Informatica',
      'Informatica',
    ]),
    orderBy('start', 'desc'),
    limit(50),
  )
  const mail = (await getDocs(inbox)).docs[0]
  assert.equal((await getDoc(doc(restored, 'bulletins', mail.id))).data().title, 'Verifica')
  await assertFails(getDoc(doc(teacher, 'bulletins', mail.id)))
  await assertFails(deleteDoc(doc(owner, 'auditLogs', mail.data().revision)))
  console.log('OK · destinatari e registro')
  await route('Anni scolastici')
  await btn('Nuovo anno').click()
  await btn('Anteprima').click()
  await confirm()
  await btn('Attiva anno').click()
  await confirm()
  await route('Classi')
  await btn('Crea classe').click()
  await label('Classe e sezione').fill('3C')
  await btn('Seleziona classe').click()
  await btn('Anteprima').click()
  await confirm()
  await route('Statistiche generali')
  await page.locator('canvas').first().waitFor()
  console.log('OK · scuola e grafici')
  await route('Tutti gli utenti')
  await label('Ricerca').fill(uid('student'))
  await label('Seleziona Student Prova Èlia').check()
  await btn('Gestisci selezione (1)').click()
  await btn('Prepara promozioni').click()
  await btn('Applica modifiche').click()
  await confirm()
  assert.equal((await getDoc(doc(owner, 'users', uid('student')))).data().section, '5B')
  await btn('Ripristina modifiche').click()
  await confirm()
  assert.equal((await getDoc(doc(owner, 'users', uid('student')))).data().section, '4B')
  console.log('OK · promozione assistita e ripristino')
  await route('Statistiche generali')
  await person('owner')
  assert.equal(await btn('Elimina account').count(), 0)
  await person('student')
  await btn('Scrivi comunicazione privata').click()
  assert.equal(await label('UID del destinatario').inputValue(), uid('student'))
  await label('Titolo').fill('Solo per te')
  await label('Testo').fill('Comunicazione privata')
  await label('Visibilità').selectOption('published')
  await btn('Anteprima').click()
  await confirm()
  await person('student')
  await page.setViewportSize({ width: 390, height: 844 })
  await page.waitForTimeout(300)
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  await page.screenshot({ path: 'test-results/account-phone.png', fullPage: true })
  await page.setViewportSize({ width: 1440, height: 940 })
  const local = services(true)
  try {
    await assert.rejects(removeLogin(local, uid('owner'), async () => true))
    await assert.rejects(removeLogin(local, uid('student'), async () => true))
    for (let i = 0; i < 6; i++) await local.db.doc('deviceTokens/token' + i).set({ uid: uid('student') })
    await local.db.doc('announcements/one').set({ author: uid('student'), classId: group })
    await action('Sospendi', true)
    await page.locator('.account-view .tag.suspended').waitFor()
    await btn('Elimina account').click()
    await label('Per procedere scrivi ' + email('student')).fill('errato')
    await label('Conferma con la tua password').fill(password)
    await btn('Elimina definitivamente').click()
    assert.equal((await local.db.doc('users/' + uid('student')).get()).get('state'), 'suspended')
    await label('Per procedere scrivi ' + email('student')).fill(email('student'))
    await page.waitForTimeout(300)
    await page.screenshot({ path: 'test-results/delete.png' })
    await confirm()
    const gone = await local.db.doc('users/' + uid('student')).get()
    assert.equal(gone.get('state'), 'deleted')
    assert.equal(gone.get('removal'), 'auth')
    assert.equal((await local.db.doc('profilePhotos/' + uid('student')).get()).exists, false)
    assert.equal((await local.db.doc('suspensionNotices/' + uid('student')).get()).exists, false)
    assert.equal((await local.db.collection('deviceTokens').get()).size, 0)
    assert.equal((await local.db.doc('announcements/one').get()).exists, false)
    await page.getByText('Dati FRB eliminati', { exact: true }).waitFor()
    await assert.rejects(removeLogin(local, uid('student'), async () => false))
    assert.equal((await local.auth.getUser(uid('student'))).email, email('student'))
    await removeLogin(local, uid('student'), async (value) => value === email('student'))
    assert.deepEqual(Object.keys((await gone.ref.get()).data()).sort(), ['state', 'updated'])
    await assert.rejects(local.auth.getUser(uid('student')), (e) => e.code === 'auth/user-not-found')
    assert.equal((await local.db.doc('tickets/' + ticket).get()).exists, false)
    assert.equal((await local.db.doc('replies/' + revision).get()).exists, false)
    assert.equal((await local.db.doc('privateNotes/' + revision).get()).exists, false)
    assert.equal((await local.db.collection('notifications/' + uid('student') + '/items').get()).size, 0)
    assert.equal(
      (
        await local.db
          .collection('bulletins')
          .where('audience', '==', 'uid:' + uid('student'))
          .get()
      ).size,
      0,
    )
    assert.equal((await local.db.doc('bulletins/' + mail.id).get()).exists, true)
    assert.equal((await local.db.collection('auditLogs').where('action', '==', 'erase').get()).size, 1)
    assert.equal((await local.auth.getUser(uid('owner'))).uid, uid('owner'))
    console.log('OK · destinazione, protezioni, eliminazione dati FRB e login separato')
    const second = local.db.doc('users/' + uid('teacher'))
    const op = randomUUID()
    await second.set({ state: 'deleted', removal: 'cleanup', operation: op, updated: new Date() })
    await assert.rejects(removeLogin(local, uid('teacher'), async () => true))
    await route('Eliminazioni in sospeso')
    await btn('Completa eliminazione').click()
    await label('Per procedere scrivi ' + uid('teacher')).fill(uid('teacher'))
    await confirm()
    assert.equal((await second.get()).get('removal'), 'auth')
    await removeLogin(local, uid('teacher'), async () => true)
    await assert.rejects(removeLogin(local, uid('teacher'), async () => true))
    console.log('OK · ripresa e blocco doppia eliminazione')
    const who = uid('representative'), next = 'nuova@example.org'
    const request = randomUUID()
    await setDoc(doc(as('representative'), 'tickets', request), {
      ...ticketData, uid: who, topic: 'Dati personali', revision: request,
      body: 'Richiesta di modifica del profilo\nCampo: Email\nNuovo valore: nuova@example.org\nMotivazione: Nuova casella',
    })
    await assert.rejects(changeEmail(local, who, next, async () => true))
    await route('Segnalazioni')
    await page.locator('button').filter({ hasText: 'Dati personali ·' }).click()
    await label('Stato', page.locator('dialog').last()).selectOption('Presa in carico')
    await label('Risposta all’utente').fill('Identità controllata')
    await btn('Salva e rispondi').click()
    await confirm()
    await assert.rejects(changeEmail(local, uid('owner'), next, async () => true))
    await assert.rejects(changeEmail(local, who, 'diversa@example.org', async () => true))
    await assert.rejects(changeEmail(local, who, next, async () => false))
    assert.equal((await local.auth.getUser(who)).email, email('representative'))
    await changeEmail(local, who, next, async (old) => old === email('representative'))
    assert.equal((await local.auth.getUser(who)).email, next)
    assert.equal((await local.auth.getUser(who)).emailVerified, false)
    assert.equal((await local.db.doc('users/' + who).get()).get('email'), next)
    assert.equal((await local.db.doc('tickets/' + request).get()).get('status'), 'Risolta')
    await assertFails(getDoc(doc(as('representative'), 'users', who)))
    await assert.rejects(changeEmail(local, who, next, async () => true))
    console.log('OK · email su richiesta, conferma, sessione precedente negata e casella da verificare')
  } finally {
    await local.db.terminate()
  }
  await route('Statistiche generali')
  await page.setViewportSize({ width: 390, height: 844 })
  await page.emulateMedia({ reducedMotion: 'reduce' })
  await page.locator('.chart').first().waitFor()
  await page.screenshot({ path: 'test-results/phone.png' })
  assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
  await btn('Menu').click()
  await btn('Disconnetti').click()
  await page.locator('#email').waitFor()
  await login('owner')
  await page.locator('.metrics').first().waitFor()
  await page.clock.install()
  await page.clock.fastForward(901000)
  await page.locator('#email').waitFor()
  assert.equal(errors.length, 0)
  console.log('OK · logout e scadenza')
} catch (e) {
  console.log((await page.locator('body').innerText()).slice(-600))
  await page.screenshot({ path: 'test-results/failure.png' })
  throw e
} finally {
  await browser.close()
  await env.cleanup()
}
