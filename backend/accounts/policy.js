// Pure policy. Server values (UID, email, roles, membership and dates) never come from the form.
export class Denied extends Error {
  constructor(status = 403) { super('Request refused'); this.status = status }
}
export function check(value, code = 400) {
  if (!value) throw new Denied(code)
}
export function line(value, max = 80) {
  check(typeof value === 'string' && !/[\p{Cc}\p{Cf}]/u.test(value))
  const s = value.trim().normalize('NFC')
  check(s && s.length <= max)
  return s
}
const roles = ['student', 'representative', 'teacher']
const sites = ['Belpasso', 'Biancavilla', 'Paternò']
const courses = ['Informatica', 'Elettronica', 'ITIS', 'IPSIA', 'IPSASR', 'Liceo']

export function classKey(value) {
  check(typeof value === 'string')
  const [site, section, track, ...rest] = value.split('|')
  check(!rest.length && sites.includes(site) && /^[1-5][A-Z]{1,2}$/.test(section) && courses.includes(track))
  return value
}
export function application(input, email, previous) {
  check(!previous || ['rejected','correction'].includes(previous.state), 409)
  const {requested, site, section, track} = input
  check(roles.includes(requested) && input.privacy === 5 && !!email)
  let group
  if (requested !== 'teacher') {
    check([site, section, track].every(value => typeof value === 'string'))
    group = classKey([site, section, track].join('|'))
  }
  else check(!section && !track && (!site || sites.includes(site)))
  const student = requested === 'student'
  return {
    first: line(input.first), last: line(input.last), email, requested,
    site: site || '', section: section || '', track: track || '', privacy: 5,
    role: student ? 'student' : 'none', state: student ? 'active' : 'pending',
    reason: '', classes: student ? [group] : [], material: false,
    version: (previous?.version || 0) + 1
  }
}
export function current(token, user) {
  return !!user && user.state === 'active' && user.email === token.email &&
    token.email_verified === true && token.frbRole === user.role && token.frbVersion === user.version &&
    (!user.revoked || token.auth_time > user.revoked)
}
export function administrator(token, user) {
  check(current(token, user) && user.role === 'admin', 403)
}
export function decide(user, input) {
  check(user && user.role !== 'admin' && user.state !== 'deleted', 403)
  check(user.version === input.version, 409)
  const next = {...user, version: user.version + 1, reason: ''}
  switch (input.action) {
    case 'reject':
    case 'correction':
      check(user.state === 'pending', 409)
      next.reason = line(input.reason, 240)
      next.state = input.action === 'reject' ? 'rejected' : 'correction'
      break
    case 'approve':
    case 'assign': {
      check(user.state === (input.action === 'approve' ? 'pending' : 'active'), 409)
      const role = input.action === 'approve' ? user.requested : input.role
      check(roles.includes(role) && Array.isArray(input.classes) && input.classes.length <= 30)
      const groups = [...new Set(input.classes.map(classKey))]
      if (role !== 'teacher') {
        check(groups.length === 1)
        if (input.action === 'approve') check(groups[0] === [user.site,user.section,user.track].join('|'))
        ;[next.site, next.section, next.track] = groups[0].split('|')
      } else {
        next.section = next.track = ''
      }
      Object.assign(next, {role, classes:groups, material:role === 'teacher' && input.material === true, state:'active'})
      break
    }
    case 'suspend':
      check(user.state === 'active', 409)
      next.state = 'suspended'
      next.reason = line(input.reason, 240)
      break
    case 'restore':
      check(user.state === 'suspended', 409)
      next.state = 'active'
      break
    case 'delete':
      check(input.confirm === true)
      return {state:'deleted',role:'none',classes:[],version:next.version}
    default: throw new Denied(400)
  }
  return next
}
export function audience(user, group) {
  check(user?.state === 'active' && user.classes.includes(classKey(group)), 403)
}
export function post(user, input) {
  const {classId, kind} = input
  if (user.role === 'admin') {
    check(classId === 'all' || sites.includes(classId))
    check(kind === 'notice')
  } else {
    audience(user, classId)
    const allowed = user.role === 'representative' ? ['notice','collection','deadline','reminder'] :
      user.role === 'teacher' ? (user.material ? ['notice','material'] : ['notice']) : []
    check(allowed.includes(kind), 403)
  }
  const body = line(input.body, 1200)
  if (kind === 'material') {
    let url
    try { url = new URL(body) } catch { throw new Denied(400) }
    check(url.protocol === 'https:' && !url.username && !url.password)
  }
  const due = input.due || 0
  if (kind === 'deadline' || kind === 'reminder') check(Number.isSafeInteger(due) && due > Date.now())
  else check(due === 0)
  return {classId, kind, body, due, title:line(input.title,120), role:user.role}
}
