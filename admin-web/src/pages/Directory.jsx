import { useState, useMemo } from 'react'
import { ArrowUpDown, ChevronLeft, ChevronRight, Settings2, X } from 'lucide-react'
import { usePortal, useLoad } from '../components/Session'
import { Select, Check, Field, Empty, Modal } from '../components/Common'
import Report from '../components/Report'
import {
  roles,
  states,
  fullName,
  initials,
  date,
  asDate,
  actions,
  sites,
  tracks,
  groups,
  campuses,
  display,
  declared,
  validClass,
  consentRoles,
  filterUsers,
  stamp,
  promotion,
} from '../utils/model'
import { decide, users, directoryPage, history, read, currentFlags } from '../services/store'
import { reset, PortalError } from '../services/firebase'
const cols = {
  name: 'Nominativo',
  email: 'Email',
  role: 'Ruolo',
  site: 'Plesso',
  track: 'Indirizzo',
  section: 'Classe',
  state: 'Stato',
  created: 'Registrazione',
  updated: 'Modifica profilo',
  id: 'UID',
  requested: 'Richiesta',
  last: 'Cognome',
  year: 'Anno',
  letter: 'Sezione',
  age: 'Attesa',
  verification: 'Verifica',
  access: 'Classi autorizzate',
}
function cell(u, k) {
  switch (k) {
    case 'name':
      return fullName(u)
    case 'role':
      return roles[u.role]
    case 'requested':
      return roles[u.requested]
    case 'site':
      return campuses(u).join(', ')
    case 'access':
      return groups(u).map(display).join(', ')
    case 'state':
      return states[u.state]
    case 'created':
    case 'updated':
      return date(u[k])
    case 'year':
      return u.section?.[0]
    case 'letter':
      return u.section?.slice(1)
    case 'age':
      return u.state === 'pending'
        ? Math.max(0, Math.floor((Date.now() - asDate(u.updated)) / 3600000)) + ' h'
        : ''
    case 'verification':
      return u.privacy === 6 ? 'Email verificata all’invio' : 'Da verificare in Auth'
    default:
      return u[k]
  }
}
export function Status({ value }) {
  return <span className={'tag ' + value}>{states[value] || value}</span>
}
export function People({ rows }) {
  const { go } = usePortal()
  return rows.length ? (
    rows.map((u) => (
      <button className="person" key={u.id} onClick={() => go('users', { q: u.id })}>
        <span className="avatar">{initials(u)}</span>
        <span>
          {fullName(u)}
          <small>
            {roles[u.role === 'none' ? u.requested : u.role]} · {date(u.created)}
          </small>
        </span>
        <ChevronRight />
      </button>
    ))
  ) : (
    <Empty />
  )
}
export function ClassPicker({ value, set, multiple = false }) {
  const [s, site] = useState(sites[0]),
    [t, track] = useState(tracks[0]),
    [c, section] = useState('')
  const key = [s, c, t].join('|')
  return (
    <div className="stack">
      <div className="grid3">
        <Select label="Plesso" values={sites} value={s} onChange={site} />
        <Field
          label="Classe e sezione"
          value={c}
          placeholder="3A"
          maxLength="3"
          onChange={(x) => section(x.trim().toUpperCase())}
        />
        <Select label="Indirizzo" values={tracks} value={t} onChange={track} />
      </div>
      <button
        type="button"
        disabled={!validClass(key) || value.includes(key) || value.length >= 30}
        onClick={() => {
          set(multiple ? [...value, key] : [key])
          section('')
        }}
      >
        {multiple ? 'Aggiungi classe' : 'Seleziona classe'}
      </button>
      <div className="row wrap">
        {value.map((k) => (
          <button type="button" key={k} onClick={() => set(value.filter((x) => x !== k))}>
            {display(k)}
            <X />
          </button>
        ))}
      </div>
    </div>
  )
}
function UserCard({ id, close }) {
  const { advanced, ask, go } = usePortal()
  const [data, loading] = useLoad(async () => {
    const u = await read('users', id)
    return {
      u,
      logs: await history('auditLogs', 'target', id),
      tickets: advanced ? await history('tickets', 'uid', id) : [],
    }
  }, [id])
  const [action, choose] = useState(''),
    [v, set] = useState({})
  if (!data)
    return (
      <Modal title="Scheda personale" close={close}>
        {loading}
      </Modal>
    )
  const { u, logs, tickets } = data
  if (!u?.email) return <Modal title="Profilo non disponibile" close={close} />
  const pending = u.state === 'pending',
    isOwner = u.role === 'admin',
    role = pending ? u.requested : v.role,
    teacher = role === 'teacher'
  function open(k) {
    choose(k)
    set({
      role: u.role,
      first: u.first,
      last: u.last,
      material: u.material,
      classes: pending && u.requested !== 'teacher' ? [declared(u)] : groups(u),
    })
  }
  function change(k) {
    return (x) => set({ ...v, [k]: x })
  }
  const choices = pending
    ? ['approve', 'reject', 'correction']
    : u.state === 'active'
      ? ['assign', 'revokeRole', 'suspend']
      : u.state === 'suspended'
        ? ['restore']
        : []
  if (advanced) choices.push('edit')
  return (
    <Modal title={fullName(u)} close={close}>
      <div className="stack">
        <div className="row wrap">
          <Status value={u.state} />
          {roles[u.role]} · {u.email}
        </div>
        <details open={!action}>
          <summary>Dati e autorizzazioni</summary>
          <dl>
            {[
              'id',
              'created',
              'updated',
              'verification',
              'requested',
              'site',
              'track',
              'section',
              'access',
            ].map((k) => (
              <div key={k}>
                <dt>{cols[k]}</dt>
                <dd>{cell(u, k) || '—'}</dd>
              </div>
            ))}
          </dl>
          <p>{u.material ? 'Materiali autorizzati' : 'Pubblicazione materiali disabilitata'}</p>
          <p>{u.reason}</p>
        </details>
        {!isOwner && (
          <>
            <div className="row wrap">
              {choices.map((k) => (
                <button key={k} className={action === k ? 'primary' : ''} onClick={() => open(k)}>
                  {actions[k]}
                </button>
              ))}
            </div>
            {action && (
              <form
                className="stack inset"
                onSubmit={(e) => {
                  e.preventDefault()
                  ask(
                    actions[action],
                    <p>
                      {fullName(u)} · {u.email}
                      <br />
                      {['assign', 'approve'].includes(action)
                        ? [
                            roles[role],
                            ...v.classes.map(display),
                            teacher && v.material ? 'Materiali abilitati' : '',
                          ]
                            .filter(Boolean)
                            .join(' · ')
                        : action === 'edit'
                          ? fullName(v)
                          : v.reason}
                    </p>,
                    async () => {
                      await decide(u, action, v)
                      close()
                    },
                  )
                }}
              >
                {action === 'edit' && (
                  <div className="grid2">
                    <Field label="Nome" required maxLength={80} value={v.first} onChange={change('first')} />
                    <Field label="Cognome" required maxLength={80} value={v.last} onChange={change('last')} />
                  </div>
                )}
                {action === 'assign' && (
                  <Select
                    label="Ruolo"
                    values={consentRoles}
                    value={role}
                    onChange={(role) => set({ ...v, role, classes: [], material: false })}
                  />
                )}
                {(action === 'assign' || action === 'approve') && (
                  <>
                    <p>Verifica l’identità e l’appartenenza prima di concedere accesso.</p>
                    {pending && !teacher ? (
                      <strong>{display(declared(u))}</strong>
                    ) : (
                      <ClassPicker value={v.classes} set={change('classes')} multiple={teacher} />
                    )}
                    {teacher && (
                      <Check
                        label="Autorizza link ai materiali"
                        value={v.material}
                        onChange={change('material')}
                      />
                    )}
                  </>
                )}
                {['reject', 'correction', 'suspend'].includes(action) && (
                  <Field
                    label="Motivazione visibile all’utente"
                    value={v.reason}
                    onChange={change('reason')}
                    required
                    maxLength={240}
                  />
                )}
                <button
                  className="primary"
                  disabled={['assign', 'approve'].includes(action) && !teacher && !v.classes.length}
                >
                  Continua
                </button>
              </form>
            )}
            <button
              onClick={() => ask('Recupero password', 'Invia un link a ' + u.email, () => reset(u.email))}
            >
              Invia recupero password
            </button>
          </>
        )}
        <details>
          <summary>Storico decisioni · {logs.length}</summary>
          {logs.map((l) => (
            <p key={l.id}>
              {date(l.created)} · {actions[l.action] || l.action} · {l.reason}
            </p>
          ))}
        </details>
        {advanced && (
          <details>
            <summary>Segnalazioni · {tickets.length}</summary>
            {tickets.map((t) => (
              <button key={t.id} onClick={() => go('tickets', { ticket: t.id })}>
                {t.topic} · {t.status}
              </button>
            ))}
          </details>
        )}
        <p>
          Ultimo accesso e ricevute personali non sono disponibili. Le richieste di cancellazione si
          gestiscono da Segnalazioni.
        </p>
      </div>
    </Modal>
  )
}
export default function Directory() {
  const { page, advanced, revision, pending } = usePortal()
  const [f, set] = useState(page.filters || {}),
    [sort, order] = useState(['created', -1]),
    [p, move] = useState(0),
    [chosen, pick] = useState([]),
    [user, show] = useState(),
    [bulk, plan] = useState(false)
  const [visible, toggle] = useState(
    page.id === 'requests'
      ? ['name', 'email', 'requested', 'site', 'section', 'updated', 'age', 'verification', 'state']
      : ['name', 'email', 'role', 'site', 'section', 'state', 'created'],
  )
  const simple =
    sort[0] === 'created' &&
    sort[1] === -1 &&
    Object.keys(f).every((k) => k === 'state' || !f[k]) &&
    (!f.state || advanced)
  const pageKey = simple ? f.state || 'all' : 'search'
  const cache = useMemo(() => ({}), [revision, pageKey, f.state === 'pending' ? pending : null])
  const [result, loading] = useLoad(
    async () => (simple ? directoryPage(cache, f.state, p) : { list: await users() }),
    [cache, simple ? p : 0],
    true,
  )
  const list = result?.list
  if (!list) return loading
  const [key, dir] = sort,
    filtered = filterUsers(list, f).sort(
      (a, b) =>
        dir *
        (['created', 'updated'].includes(key)
          ? asDate(a[key]) - asDate(b[key])
          : String(cell(a, key) || '').localeCompare(String(cell(b, key) || ''), 'it', { numeric: true })),
    )
  const total = simple ? (result.total ?? filtered.length) : filtered.length
  const n = Math.max(1, Math.ceil(total / 25)),
    index = Math.min(p, n - 1),
    rows = filtered.slice(index * 25, index * 25 + 25)
  const field = (k) => (v) => {
    set({ ...f, [k]: v })
    move(0)
    pick([])
  }
  const selected = filtered.filter((u) => chosen.includes(u.id))
  const exported = selected.length ? selected : filtered
  const selectable = rows.filter((u) => u.role !== 'admin' && u.state === 'active').map((u) => u.id)
  const summary = Object.entries(f)
    .filter(([, v]) => v)
    .map(([k, v]) => (v instanceof Date ? date(v) : roles[v] || states[v] || display(String(v))))
    .join(' · ')
  return (
    <section className="panel stack">
      <div className="row wrap spread">
        <h2>{total} profili</h2>
        <Report
          title={page.title}
          total={selected.length || total}
          allRows={
            simple && !selected.length && total > filtered.length
              ? async () =>
                  filterUsers(await users(true), f)
                    .sort((a, b) => asDate(b.created) - asDate(a.created))
                    .map((u) => visible.map((k) => cell(u, k) || '—'))
              : null
          }
          headers={visible.map((k) => cols[k])}
          rows={exported.map((u) => visible.map((k) => cell(u, k) || '—'))}
          filters={summary + (chosen.length ? ' · Selezione' : '')}
        />
      </div>
      <div className="filters">
        <Field label="Ricerca" value={f.q} placeholder="Nome, email o UID" onChange={field('q')} />
        {Object.entries({ role: roles, state: states, site: sites, track: tracks }).map(([k, values]) => (
          <Select
            label={cols[k]}
            all="Tutti"
            values={values}
            key={k}
            value={f[k] || ''}
            onChange={field(k)}
          />
        ))}
        <Field
          label="Classe"
          placeholder="3A"
          value={f.section}
          onChange={(s) => field('section')(s.toUpperCase())}
        />
      </div>
      <div className="row wrap spread">
        <button
          className="link"
          onClick={() => {
            set({})
            move(0)
            pick([])
          }}
        >
          Azzera filtri
        </button>
        {(f.group || f.from || f.special) && <small>{summary}</small>}
        {selected.length > 0 && (
          <button onClick={() => plan(selected)}>Gestisci selezione ({selected.length})</button>
        )}
        <details>
          <summary>
            <Settings2 /> Colonne
          </summary>
          <div className="row wrap inset">
            {Object.entries(cols)
              .filter(([k]) => k !== 'name')
              .map(([k, l]) => (
                <Check
                  key={k}
                  label={l}
                  value={visible.includes(k)}
                  onChange={(on) => toggle(on ? [...visible, k] : visible.filter((x) => x !== k))}
                />
              ))}
          </div>
        </details>
      </div>
      <div className="table">
        <table>
          <thead>
            <tr>
              <th>
                <input
                  type="checkbox"
                  aria-label="Seleziona pagina"
                  disabled={!selectable.length}
                  checked={!!selectable.length && selectable.every((id) => chosen.includes(id))}
                  onChange={(e) =>
                    pick(
                      e.target.checked
                        ? [...new Set([...chosen, ...selectable])]
                        : chosen.filter((id) => !selectable.includes(id)),
                    )
                  }
                />
              </th>
              {visible.map((k) => (
                <th key={k}>
                  <button
                    className="quiet"
                    onClick={() => {
                      order([k, key === k ? -dir : 1])
                      move(0)
                    }}
                  >
                    {cols[k]}
                    <ArrowUpDown />
                  </button>
                </th>
              ))}
            </tr>
          </thead>
          <tbody>
            {rows.map((u) => (
              <tr key={u.id} onClick={() => show(u.id)}>
                <td onClick={(e) => e.stopPropagation()}>
                  {selectable.includes(u.id) && (
                    <input
                      aria-label={'Seleziona ' + fullName(u)}
                      type="checkbox"
                      checked={chosen.includes(u.id)}
                      onChange={(e) =>
                        pick(e.target.checked ? [...chosen, u.id] : chosen.filter((id) => id !== u.id))
                      }
                    />
                  )}
                </td>
                {visible.map((k) => (
                  <td key={k}>
                    {k === 'name' ? (
                      <button className="quiet">
                        <span className="avatar">{initials(u)}</span>
                        {fullName(u)}
                      </button>
                    ) : k === 'state' ? (
                      <Status value={u.state} />
                    ) : (
                      cell(u, k) || '—'
                    )}
                  </td>
                ))}
              </tr>
            ))}
          </tbody>
        </table>
      </div>
      {!rows.length && (total ? loading : <Empty />)}
      <div className="row spread">
        <small>
          Pagina {index + 1} di {n} · 25 per pagina
        </small>
        <div className="row">
          <button title="Precedente" disabled={!index} onClick={() => move(index - 1)}>
            <ChevronLeft />
          </button>
          <button title="Successiva" disabled={index >= n - 1} onClick={() => move(index + 1)}>
            <ChevronRight />
          </button>
        </div>
      </div>
      {user && <UserCard id={user} close={() => show(null)} />}
      {bulk && (
        <Bulk
          selected={bulk}
          close={() => {
            plan(false)
            pick([])
          }}
          advanced={advanced}
        />
      )}
    </section>
  )
}
function Bulk({ selected, close, advanced }) {
  const { ask } = usePortal(),
    [modes, set] = useState({}),
    [destination, target] = useState([]),
    [result, done] = useState([])
  const plan = selected.map((u) => {
    const mode = modes[u.id] || 'skip'
    const data =
      mode === 'transfer'
        ? destination.length && groups(u).length
          ? { action: 'assign', classes: destination, role: u.role, material: u.material }
          : null
        : mode !== 'skip'
          ? promotion(u, mode)
          : null
    return { u, mode, data }
  })
  const changes = plan.filter((p) => p.data),
    errors = plan.filter((p) => !p.data && p.mode !== 'skip')
  async function apply(items) {
    const batch = stamp(),
      results = []
    for (const { u, data } of items) {
      try {
        const operation = await decide(u, data.action, data, batch)
        results.push({ u, operation })
      } catch {
        results.push({ u, error: true })
        break
      }
    }
    done(results)
    return results.some((r) => r.error)
      ? 'Operazione interrotta. Controlla gli esiti.'
      : 'Operazione completata.'
  }
  return (
    <Modal title="Passaggio di classe" close={close}>
      <div className="stack">
        <p>
          Chiudi le bacheche e salva un report prima del passaggio. Per i trasferimenti imposta la
          destinazione. La promozione revoca il mandato. Le quinte richiedono una scelta esplicita.
        </p>
        {result.length ? (
          <>
            <p>
              Esiti elaborati · {result.length} di {changes.length}
            </p>
            {result.map((r) => (
              <p key={r.u.id}>
                {fullName(r.u)} · {r.error ? 'Interrotto' : 'Salvato'}
              </p>
            ))}
            <button
              onClick={() =>
                ask(
                  'Ripristino',
                  'Ripristina solo i profili ancora invariati. Le notifiche e il registro resteranno disponibili.',
                  async () => {
                    let restored = 0
                    for (const { u, operation } of result.filter((r) => !r.error)) {
                      const now = await read('users', u.id)
                      if (!now || now.operation !== operation || now.version !== u.version + 1) continue
                      await decide(
                        now,
                        now.state === 'suspended'
                          ? 'restore'
                          : groups(u).length || u.role === 'teacher'
                            ? 'assign'
                            : 'revokeRole',
                        u,
                      )
                      restored++
                    }
                    close()
                    return 'Profili ripristinati · ' + restored
                  },
                )
              }
            >
              Ripristina modifiche
            </button>
          </>
        ) : (
          <>
            <ClassPicker value={destination} set={target} />
            <button
              onClick={() =>
                set(
                  Object.fromEntries(selected.map((u) => [u.id, u.role === 'teacher' ? 'skip' : 'advance'])),
                )
              }
            >
              Prepara promozioni
            </button>
            {plan.map(({ u, mode, data }) => (
              <div className="inset" key={u.id}>
                <Select
                  label={fullName(u) + ' · ' + groups(u).map(display).join(', ')}
                  values={{
                    skip: 'Escludi',
                    advance: 'Promuovi',
                    advanceRenew: 'Promuovi e rinnova mandato',
                    repeat: 'Ripetente / conferma classe',
                    renew: 'Rinnova mandato o assegnazione',
                    revoke: 'Revoca incarico e accessi',
                    graduate: 'Diplomato · sospendi',
                    leave: 'Trasferito · sospendi',
                    transfer: 'Assegna destinazione',
                  }}
                  value={mode}
                  onChange={(v) => set({ ...modes, [u.id]: v })}
                />
                {mode !== 'skip' && (
                  <p>
                    {data
                      ? [actions[data.action], roles[data.role], ...(data.classes?.map(display) || [])].join(
                          ' · ',
                        )
                      : 'Anomalia · verifica classe e destinazione'}
                  </p>
                )}
              </div>
            ))}
            <p>
              {changes.length} modifiche · {errors.length} anomalie. Il ripristino assistito resta disponibile
              fino alla chiusura del riepilogo. Dopo, usa il report iniziale e il registro.
            </p>
            <button
              className="primary"
              disabled={!advanced || !changes.length || !!errors.length}
              onClick={() =>
                ask(
                  'Conferma operazione',
                  'Confermi le ' +
                    changes.length +
                    ' operazioni mostrate? In caso di conflitto il processo si ferma.',
                  async () => {
                    if ((await currentFlags())?.boards) throw new PortalError('Disattiva prima le bacheche.')
                    return apply(changes)
                  },
                )
              }
            >
              Applica modifiche
            </button>
          </>
        )}
      </div>
    </Modal>
  )
}
