import { where } from 'firebase/firestore'
import { useState, useMemo, useEffect, useRef } from 'react'
import {
  ArrowUpDown,
  ChevronLeft,
  ChevronRight,
  Settings2,
  X,
  ShieldAlert,
  Copy,
  Send,
  KeyRound,
  UserRoundCog,
  History,
  MessagesSquare,
  Trash2,
} from 'lucide-react'
import { usePortal, useLoad } from '../components/Session'
import { Select, Check, Field, Empty, Modal } from '../components/Common'
import Report from '../components/Report'
import Avatar from '../components/Avatar'
import {
  roles,
  states,
  fullName,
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
import {
  decide,
  users,
  directoryPage,
  history,
  read,
  currentFlags,
  eraseAccount,
  pages,
} from '../services/store'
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
      return [6, 7].includes(u.privacy) ? 'Email verificata all’invio' : 'Da verificare in Auth'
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
      <button className="person" key={u.id} onClick={() => go('account', { uid: u.id })}>
        <Avatar user={u} />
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
function Removal({ u }) {
  const { ask, go } = usePortal()
  const resume = u.removal === 'cleanup'
  const label = resume ? 'Completa eliminazione' : 'Elimina account'
  return (
    <button
      className="danger-button"
      onClick={() =>
        ask(
          label,
          <div>
            <strong className="row">{!resume && <Avatar user={u} />}{resume ? 'UID ' + u.id : fullName(u) + ' · ' + u.email}</strong>
            <p>
              Si eliminano profilo, foto, notifiche, messaggi personali, post, segnalazioni e relative note. Restano
              registro, blocco dell’UID, backup e copie sui dispositivi.
            </p>
            <p>
              Il login Firebase rimane separato. Per liberare l’email, rimuovilo dal PC dopo questa
              operazione.
            </p>
          </div>,
          async () => {
            const result = await eraseAccount(u)
            go('cleanup')
            return result
          },
          {
            verify: resume ? u.id : u.email,
            label: resume ? 'Completa eliminazione' : 'Elimina definitivamente',
            message:
              'L’account perderà l’accesso. I dati eliminati non potranno essere recuperati dal portale. Controlla con attenzione il destinatario.',
          },
        )
      }
    >
      <Trash2 />
      {label}
    </button>
  )
}
function Cleanup() {
  const { toast } = usePortal()
  const [rows, loading] = useLoad(async () =>
    (await pages('users', where('state', '==', 'deleted'))).filter((row) => row.removal),
  )
  if (!rows) return loading
  return (
    <div className="panel stack">
      <p>
        Se la pulizia dei dati FRB si è interrotta, completala da qui. L’accesso ai servizi è già bloccato.
      </p>
      {rows.some((u) => u.removal === 'auth') && (
        <div className="inset stack">
          <h2>Rimuovi anche il login Firebase</h2>
          <p>
            Per liberare l’email, copia l’UID e apri <strong>Elimina account FRB.cmd</strong> nella cartella
            SitoFRB del PC autorizzato. Incolla l’UID, controlla il destinatario, conferma e aggiorna questa
            pagina.
          </p>
        </div>
      )}
      {!rows.length && <Empty>Nessuna eliminazione in sospeso.</Empty>}
      {rows.map((u) => (
        <div key={u.id} className="row spread wrap inset">
          <span>
            {u.id} · {date(u.updated)}
          </span>
          {u.removal === 'auth' ? (
            <>
              <span>Dati FRB eliminati</span>
              <button
                onClick={async () => {
                  try {
                    await navigator.clipboard.writeText(u.id)
                    toast('UID copiato.')
                  } catch {
                    toast('Seleziona e copia l’UID manualmente.', 'warning')
                  }
                }}
              >
                <Copy />
                Copia UID
              </button>
            </>
          ) : (
            <Removal u={u} />
          )}
        </div>
      ))}
    </div>
  )
}
function UserCard({ id, close }) {
  const { advanced, ask, go, toast, profile } = usePortal()
  const editor = useRef()
  const [action, choose] = useState('')
  useEffect(() => {
    if (action) {
      editor.current?.scrollIntoView({ block: 'center' })
      editor.current?.querySelector('input,select')?.focus({ preventScroll: true })
    }
  }, [action])
  const [data, loading] = useLoad(async () => {
    const u = await read('users', id)
    return {
      u,
      logs: await history('auditLogs', 'target', id),
      tickets: advanced ? await history('tickets', 'uid', id) : [],
    }
  }, [id])
  const [v, set] = useState({})
  if (!data) return loading
  const { u, logs, tickets } = data
  if (!u?.email)
    return (
      <section className="panel stack">
        <p>Profilo non disponibile.</p>
        <button onClick={close}>Torna agli utenti</button>
      </section>
    )
  const pending = u.state === 'pending',
    isOwner = u.role === 'admin' || profile.id === u.id,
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
    <div className="stack account-view">
      <div className="row spread wrap">
        <button className="link" onClick={close}>
          <ChevronLeft />
          Torna agli utenti
        </button>
        <Report
          title="Scheda account"
          headers={Object.values(cols)}
          rows={[Object.keys(cols).map((k) => cell(u, k) || '—')]}
        />
      </div>
      <section className="panel account-hero row wrap">
        <Avatar user={u} />
        <div>
          <h2>{fullName(u)}</h2>
          <p>{u.email}</p>
        </div>
        <Status value={u.state} />
        <button
          onClick={async () => {
            try {
              await navigator.clipboard.writeText(u.id)
              toast('UID copiato.')
            } catch {
              toast('Copia manualmente l’UID dai dati del profilo.', 'warning')
            }
          }}
        >
          <Copy />
          Copia UID
        </button>
      </section>
      <div className="account-grid">
        <section className="panel stack account-data">
          <h2>Dati e autorizzazioni</h2>
          <dl>
            <div>
              <dt>Ruolo attuale</dt>
              <dd>{roles[u.role]}</dd>
            </div>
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
          {u.reason && <p className="warn">{u.reason}</p>}
        </section>
        <div className="stack">
          <section className="panel stack">
            <h2 className="row">
              <UserRoundCog />
              Gestisci profilo
            </h2>
            {isOwner && (
              <>
                <p>Il profilo amministratore è protetto dalle operazioni sugli altri utenti.</p>
                {profile.id === u.id && <button onClick={() => go('profile')}>Profilo amministratore</button>}
              </>
            )}
            {!isOwner && (
              <>
                <div className="row wrap">
                  {choices
                    .filter((k) => !['suspend', 'revokeRole'].includes(k))
                    .map((k) => (
                      <button key={k} className={action === k ? 'primary' : ''} onClick={() => open(k)}>
                        {actions[k]}
                      </button>
                    ))}
                </div>
                {action && (
                  <form
                    ref={editor}
                    className="stack inset"
                    onSubmit={(e) => {
                      e.preventDefault()
                      const warnings = {
                        suspend:
                          'Bloccherai subito i servizi FRB e le sessioni attive. Il motivo sarà visibile alla persona. Per rientrare serviranno riattivazione e nuovo accesso.',
                        revokeRole:
                          'La persona perderà il ruolo, le classi e i permessi di pubblicazione. Conserverà solo l’accesso base.',
                        reject:
                          'La richiesta verrà rifiutata. L’utente vedrà il motivo e dovrà presentare di nuovo la domanda.',
                        assign:
                          'Cambierai i permessi di accesso alle classi. Le assegnazioni precedenti verranno sostituite.',
                        approve:
                          'Concederai accesso ai dati delle classi indicate. Verifica identità e appartenenza.',
                        restore: 'La persona potrà tornare ad accedere a FRB con i permessi mantenuti.',
                      }
                      ask(
                        actions[action],
                        <p>
                          <Avatar user={u} /> {fullName(u)} · {u.email}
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
                          choose('')
                          return {
                            suspend: 'Account sospeso. Accesso ai servizi bloccato.',
                            restore: 'Account riattivato.',
                            edit: 'Nome e cognome aggiornati.',
                            approve: 'Richiesta approvata.',
                            assign: 'Ruolo e classi aggiornati.',
                            revokeRole: 'Ruolo e classi revocati.',
                            reject: 'Richiesta rifiutata.',
                            correction: 'Richiesta di correzione inviata.',
                          }[action]
                        },
                        warnings[action] ? { message: warnings[action], label: actions[action] } : undefined,
                      )
                    }}
                  >
                    <div className="row spread">
                      <h3>{actions[action]}</h3>
                      <button
                        type="button"
                        className="icon"
                        aria-label="Annulla modifica"
                        onClick={() => choose('')}
                      >
                        <X />
                      </button>
                    </div>
                    {action === 'edit' && (
                      <div className="grid2">
                        <Field
                          label="Nome"
                          required
                          maxLength={80}
                          value={v.first}
                          onChange={change('first')}
                        />
                        <Field
                          label="Cognome"
                          required
                          maxLength={80}
                          value={v.last}
                          onChange={change('last')}
                        />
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
                {advanced && (
                  <button onClick={() => go('news0', { recipient: { id: u.id, name: fullName(u) } })}>
                    <Send />
                    Scrivi comunicazione privata
                  </button>
                )}
                <button
                  onClick={() => ask('Recupero password', 'Invia un link a ' + u.email, () => reset(u.email))}
                >
                  <KeyRound />
                  Invia recupero password
                </button>
              </>
            )}
          </section>
          {!isOwner && (
            <section className="panel stack account-critical">
              <h2 className="row">
                <ShieldAlert />
                Operazioni critiche
              </h2>
              <p>Controlla il destinatario prima di procedere. Ogni azione richiede la tua password.</p>
              <div className="row wrap">
                {choices
                  .filter((k) => ['suspend', 'revokeRole'].includes(k))
                  .map((k) => (
                    <button key={k} className="critical" onClick={() => open(k)}>
                      {actions[k]}
                    </button>
                  ))}
                <Removal u={u} />
              </div>
            </section>
          )}
        </div>
      </div>
      <div className="account-grid">
        <section className="panel stack">
          <h2 className="row">
            <History />
            Storico decisioni · {logs.length}
          </h2>
          {!logs.length && <Empty>Nessuna decisione registrata.</Empty>}
          {logs.map((l) => (
            <div className="event" key={l.id}>
              <strong>{actions[l.action] || l.action}</strong> <small>{date(l.created)}</small>
              <p>
                {roles[l.before]} {l.after && l.before !== l.after && '→ ' + roles[l.after]} {l.reason}
              </p>
            </div>
          ))}
        </section>
        {advanced && (
          <section className="panel stack">
            <h2 className="row">
              <MessagesSquare />
              Segnalazioni · {tickets.length}
            </h2>
            {!tickets.length && <Empty>Nessuna segnalazione.</Empty>}
            {tickets.map((t) => (
              <button key={t.id} className="row spread wrap" onClick={() => go('tickets', { ticket: t.id })}>
                {t.topic} · {t.status}
                <ChevronRight />
              </button>
            ))}
          </section>
        )}
      </div>
    </div>
  )
}
export default function Directory() {
  const { page, go } = usePortal()
  if (page.id === 'cleanup') return <Cleanup />
  if (page.id === 'account') return <UserCard id={page.filters.uid} close={() => go('users')} />
  return <UserList />
}
function UserList() {
  const { page, advanced, revision, pending, go } = usePortal()
  const [f, set] = useState(page.filters || {}),
    [sort, order] = useState(['created', -1]),
    [p, move] = useState(0),
    [chosen, pick] = useState([]),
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
              <tr key={u.id} onClick={() => go('account', { uid: u.id })}>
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
                        <Avatar user={u} />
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
      ? { warning: 'Operazione interrotta. Controlla gli esiti.' }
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
              <p key={r.u.id} className="row">
                <Avatar user={r.u} />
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
                  {
                    message:
                      'Ruoli e classi torneranno alla situazione precedente solo per gli account invariati.',
                    label: 'Ripristina',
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
                <Avatar user={u} />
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
                  {
                    message:
                      'Questa operazione cambia i permessi di più profili e può sospendere gli accessi. Controlla ogni riga prima di continuare.',
                    label: 'Applica modifiche',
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
