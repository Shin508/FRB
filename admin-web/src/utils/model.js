export const sites = ['Belpasso', 'Biancavilla', 'Paternò'],
  tracks = ['Informatica', 'Elettronica', 'ITIS', 'IPSIA', 'IPSASR', 'Liceo']
export const roles = {
  student: 'Studente',
  representative: 'Rappresentante',
  teacher: 'Docente',
  admin: 'Amministratore',
  none: 'Da assegnare',
}
export const states = {
  active: 'Attivo',
  pending: 'In attesa',
  suspended: 'Sospeso',
  correction: 'Da correggere',
  rejected: 'Rifiutato',
}
export const actions = {
  eraseStarted: 'Eliminazione avviata',
  erase: 'Dati FRB eliminati',
  eraseLogin: 'Login Firebase eliminato',
  approve: 'Approva',
  assign: 'Salva ruolo e classi',
  reject: 'Rifiuta',
  correction: 'Richiedi correzione',
  suspend: 'Sospendi',
  restore: 'Riattiva',
  revokeRole: 'Revoca ruolo e classi',
  edit: 'Modifica nome',
  publish: 'Pubblicazione in bacheca',
  flags: 'Configurazione',
  bulletin: 'Comunicazione',
  school: 'Organizzazione',
  ticket: 'Assistenza',
}
export const categories = ['Comunicazioni', 'Avvisi', 'Circolari', 'Materiali didattici', 'Eventi e scadenze']
export const topics = [
  'Bug',
  'Accesso',
  'Circolari',
  'Dati personali',
  'Classe',
  'Suggerimento',
  'Assistenza',
  'Cancellazione',
]
export const stages = [
  'Nuova',
  'Presa in carico',
  'In lavorazione',
  'In attesa dell’utente',
  'Risolta',
  'Chiusa',
]
export const priorities = ['Informazione', 'Ordinaria', 'Importante', 'Urgente']
export const portalDefaults = {
  name: 'Francesco Redi',
  welcome: '',
  banner: '',
  website: '',
  contacts: '',
  links: '',
  holidays: '',
  calendar: '',
  minimum: '',
  latest: '',
  updateText: '',
  updateURL: '',
  registration: true,
  teacher: true,
  representative: true,
  news: true,
  urgent: false,
  support: true,
  heading: 'Manutenzione',
  message: 'Il servizio è temporaneamente sospeso.',
  start: 0,
  end: 0,
  restricted: '',
  readOnly: false,
  year: '',
}
export const asDate = (t) => t?.toDate?.() || new Date(t)
export const date = (t) =>
  t ? asDate(t).toLocaleString('it-IT', { dateStyle: 'short', timeStyle: 'short' }) : '—'
export const local = (t, full = true) => {
  if (!t) return ''
  const d = asDate(t)
  return new Date(+d - d.getTimezoneOffset() * 60000).toISOString().slice(0, full ? 16 : 10)
}
export const shift = (d, n) => {
  const a = new Date(d)
  a.setDate(a.getDate() + n)
  return a
}
export const today = () => new Date(new Date().setHours(0, 0, 0, 0))
export const since = (n) => shift(today(), 1 - n)
export const yearStart = () => {
  let d = today()
  return d.getFullYear() - (d.getMonth() < 8 ? 1 : 0)
}
export const academic = (y) => y + '/' + (+y + 1)
export const validClass = (s) => {
  const [site, section, track, extra] = s.split('|')
  return (
    extra === undefined && sites.includes(site) && /^[1-5][A-Z]{1,2}$/.test(section) && tracks.includes(track)
  )
}
export const declared = (u) => [u.site, u.section, u.track].join('|')
export const groups = (u) =>
  u.authorized || ['teacher', 'representative'].includes(u.role) ? u.classes || [] : []
export const campuses = (u) => [
  ...new Set([u.site, ...groups(u).map((k) => k.split('|')[0])].filter(Boolean)),
]
export const display = (k) => k?.split('|').join(' · ')
export const fullName = (u) => u.first + ' ' + u.last
export const initials = (u) => ((u.first?.[0] || '') + (u.last?.[0] || '')).toUpperCase()
export const fold = (s) =>
  String(s || '')
    .trim()
    .normalize('NFD')
    .replace(/[\u0300-\u036f]/g, '')
    .toLowerCase()
export const isURL = (s) => !s || /^https:\/\/[a-z\d.-]+(?:\/[^\s]*)?$/i.test(s)
export const filterUsers = (list, f) =>
  list.filter(
    (u) =>
      states[u.state] &&
      (!f.q || fold([fullName(u), u.last + ' ' + u.first, u.email, u.id].join(' ')).includes(fold(f.q))) &&
      (!f.state || f.state === u.state) &&
      (!f.role || f.role === u.role) &&
      (!f.site || campuses(u).includes(f.site)) &&
      (!f.track || u.track === f.track || groups(u).some((k) => k.endsWith('|' + f.track))) &&
      (!f.group || groups(u).includes(f.group)) &&
      (!f.section || u.section === f.section || groups(u).some((k) => k.split('|')[1] === f.section)) &&
      (!f.from || asDate(u.created) >= f.from) &&
      (!f.until || asDate(u.created) < f.until) &&
      (!f.special || u.requested === 'teacher' || u.requested === 'representative'),
  )
export const consentRoles = {
  student: roles.student,
  teacher: roles.teacher,
  representative: roles.representative,
}
export function decision(u, a, values) {
  const change = { action: a, version: u.version + 1, reason: '' }
  if (['reject', 'correction', 'suspend'].includes(a)) {
    change.reason = values.reason?.trim()
    if (!change.reason) throw Error('Indica una motivazione.')
    change.state = { reject: 'rejected', correction: 'correction', suspend: 'suspended' }[a]
  } else if (a === 'restore') change.state = 'active'
  else if (a === 'edit') {
    change.first = values.first.trim()
    change.last = values.last.trim()
    change.reason = u.reason
  } else if (a === 'revokeRole')
    Object.assign(change, { role: 'student', authorized: false, material: false, classes: [] })
  else if (a === 'approve' || a === 'assign') {
    const role = a === 'approve' ? u.requested : values.role
    const teacher = role === 'teacher',
      classes = values.classes
    if (
      !consentRoles[role] ||
      (!teacher && classes.length !== 1) ||
      classes.length > 30 ||
      classes.some((k) => !validClass(k)) ||
      new Set(classes).size !== classes.length
    )
      throw Error('Verifica le classi selezionate.')
    if (a === 'approve' && !teacher && classes[0] !== declared(u))
      throw Error('La classe deve corrispondere alla richiesta.')
    const [site, section, track] = (teacher ? '||' : classes[0]).split('|')
    Object.assign(change, {
      role,
      site,
      section,
      track,
      classes,
      authorized: true,
      state: 'active',
      material: teacher && !!values.material,
    })
  } else throw Error('Azione sconosciuta')
  return change
}
export function promotion(u, mode) {
  if (mode === 'leave' || mode === 'graduate')
    return { action: 'suspend', reason: mode === 'graduate' ? 'Diploma' : 'Trasferimento' }
  if (mode === 'revoke') return { action: 'revokeRole' }
  const current = groups(u)
  if (!current.length || current.some((k) => !validClass(k)) || u.state !== 'active') return null
  const advance = ['advance', 'advanceRenew'].includes(mode)
  if (advance && current.some((k) => k.split('|')[1].startsWith('5'))) return null
  return {
    action: 'assign',
    classes: advance ? current.map((k) => k.replace(/\|([1-4])/, (_, n) => '|' + (+n + 1))) : current,
    role: u.role === 'representative' && !['renew', 'advanceRenew'].includes(mode) ? 'student' : u.role,
    material: u.material,
  }
}
export const csvCell = (v) => {
  let s = String(v ?? '')
  if (/^[\s\uFEFF]*[=+@\-＝＋＠－]|^[\t\r\n]/u.test(s)) s = "'" + s
  return '"' + s.replaceAll('"', '""') + '"'
}
export const stamp = () => crypto.randomUUID()
export const epoch = (a, b) => a?.seconds === b?.seconds && a?.nanoseconds === b?.nanoseconds
