import test from 'node:test'
import assert from 'node:assert/strict'
import {
  csvCell,
  filterUsers,
  groups,
  promotion,
  decision,
  validClass,
  isURL,
  epoch,
  local,
} from '../src/utils/model.js'
const key = 'Belpasso|3C|Informatica'
const u = {
  first: 'Èva',
  last: 'Test',
  email: 'eva@example.invalid',
  id: 'uid-1',
  site: 'Belpasso',
  track: 'Informatica',
  section: '3C',
  classes: [key],
  state: 'active',
  role: 'student',
  version: 3,
  authorized: true,
}
test('ricerca combinata su UID, maiuscole, ordine e accenti', () => {
  for (const q of ['UID-1', 'EVA TEST', 'test eva', '@example'])
    assert.equal(filterUsers([u], { q, site: 'Belpasso', role: 'student' }).length, 1)
  assert.equal(filterUsers([u], { site: 'Paternò' }).length, 0)
  assert.equal(filterUsers([{ state: 'deleted' }], {}).length, 0)
})
test('concessioni e classe dichiarata sono distinte', () => {
  assert.equal(groups({ ...u, authorized: false }).length, 0)
  assert(validClass(key))
  assert(!validClass('Belpasso|7C|Informatica'))
  assert.throws(() => decision(u, 'approve', { classes: ['Paternò|3C|Informatica'] }))
  assert.throws(() => decision(u, 'assign', { role: 'teacher', classes: [key, key] }))
  assert.throws(() => decision(u, 'assign', { role: 'admin', classes: [key] }))
})
test('cambio incarico e versione', () => {
  const v = decision(u, 'assign', { role: 'teacher', classes: [key], material: true })
  assert.equal(v.site, '')
  assert.equal(v.version, 4)
  assert.equal(decision(u, 'revokeRole', {}).authorized, false)
  assert.throws(() => decision(u, 'reject', { reason: ' ' }))
})
test('quinte, trasferimenti e rinnovi espliciti', () => {
  assert.equal(promotion(u, 'advance').classes[0], 'Belpasso|4C|Informatica')
  assert.equal(promotion({ ...u, classes: ['Belpasso|5C|Informatica'] }, 'advance'), null)
  assert.equal(promotion({ ...u, role: 'representative' }, 'advance').role, 'student')
  assert.equal(promotion({ ...u, role: 'representative' }, 'renew').role, 'representative')
  assert.equal(promotion(u, 'graduate').action, 'suspend')
})
test('CSV protegge formule e virgolette', () => {
  for (const v of ['=1+1', '+1', ' -2', '\tlink', '\r1', '@test', '＝7']) assert.equal(csvCell(v)[1], "'")
  assert.equal(csvCell('a;"b"'), '"a;""b"""')
})
test('collegamenti, finestre e versioni temporali', () => {
  assert(isURL('https://example.org/doc'))
  for (const s of ['javascript:x', 'http://example.org', 'https://x@y.it']) assert(!isURL(s))
  assert(!epoch({ seconds: 1, nanoseconds: 1 }, { seconds: 1, nanoseconds: 2 }))
  assert.equal(local(0), '')
})
