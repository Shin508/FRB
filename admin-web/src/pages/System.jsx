import { useState, useEffect, useRef } from 'react'
import { doc, updateDoc, serverTimestamp } from 'firebase/firestore'
import { useLoad, usePortal } from '../components/Session'
import { saveFlags, recent, currentFlags, count } from '../services/store'
import { auth, db, reset } from '../services/firebase'
import { Check, Field } from '../components/Common'
import { Registry } from './Dashboard'
import { date, local, portalDefaults, isURL, fullName } from '../utils/model'
import Avatar from '../components/Avatar'
const consoleURL = 'https://console.firebase.google.com/project/frb-francesco-redi/'
const texts = {
  name: ['Nome visualizzato', 80],
  welcome: ['Benvenuto', 240],
  banner: ['Banner in Oggi', 500],
  website: ['Sito scolastico HTTPS', 600],
  contacts: ['Contatti', 500],
  links: ['Link utili HTTPS · uno per riga', 1200],
  holidays: ['Festività', 1200],
  calendar: ['Calendario scolastico', 1200],
  minimum: ['Versione minima consigliata', 20],
  latest: ['Ultima versione', 20],
  updateText: ['Messaggio aggiornamento', 400],
  updateURL: ['Aggiornamento HTTPS', 600],
}
const flags = {
  registration: 'Registrazioni di profili',
  teacher: 'Richieste docente',
  representative: 'Richieste rappresentante',
  news: 'Comunicazioni',
  urgent: 'Controlla urgenze all’apertura · letture extra',
  support: 'Nuove segnalazioni',
}
const maintenanceFields = {
  heading: ['Titolo', 100],
  message: ['Messaggio', 500],
  restricted: ['Funzioni indisponibili · descrizione', 300],
}
function SettingsForm({ initial, history }) {
  const { page, ask, advanced } = usePortal()
  const form = useRef()
  useEffect(() => {
    if (!page.focus) return
    const row = [...form.current.querySelectorAll('label,h2')].find((el) =>
      el.textContent.trim().startsWith(page.focus),
    )
    if (row) {
      row.scrollIntoView({ block: 'center' })
      row.querySelector('input,textarea')?.focus({ preventScroll: true })
      row.classList.add('found')
    }
  }, [page])
  const paused = page.id === 'maintenance'
  const [p, set] = useState({ ...portalDefaults, ...initial?.portal }),
    [maintenance, pause] = useState(!!initial?.maintenance),
    [boards, board] = useState(!!initial?.boards)
  const fields = paused ? maintenanceFields : texts
  function preview(data, title = 'Conferma configurazione') {
    const rows = Object.entries({ ...data.portal, boards: data.boards, maintenance: data.maintenance })
    ask(
      title,
      <dl>
        {rows.map(([k, v]) => (
          <div key={k}>
            <dt>
              {texts[k]?.[0] ||
                maintenanceFields[k]?.[0] ||
                flags[k] ||
                {
                  start: 'Inizio',
                  end: 'Fine',
                  year: 'Anno',
                  readOnly: 'Sola lettura',
                  boards: 'Bacheche',
                  maintenance: 'Manutenzione',
                }[k]}
            </dt>
            <dd>
              {typeof v === 'boolean' ? (v ? 'Sì' : 'No') : ['start', 'end'].includes(k) ? date(v) : v || '—'}
            </dd>
          </div>
        ))}
      </dl>,
      () => saveFlags(initial, data),
      data.maintenance ||
        data.portal?.readOnly ||
        title.startsWith('Ripristina') ||
        (!data.boards && initial?.boards) ||
        data.portal?.registration === false
        ? {
            message: data.maintenance
              ? 'La manutenzione può interrompere i servizi per tutta la scuola. Controlla con attenzione le date e la modalità di accesso.'
              : 'Cambierai la configurazione per tutta la scuola. Verifica gli accessi, le iscrizioni e i servizi prima di procedere.',
            label: 'Applica configurazione',
          }
        : undefined,
    )
  }
  const bad =
    !isURL(p.website) ||
    !isURL(p.updateURL) ||
    p.links.split('\n').some((x) => !isURL(x)) ||
    !!(p.end && p.end <= p.start)
  return (
    <div ref={form} className="stack">
      <form
        className="panel stack"
        onSubmit={(e) => {
          e.preventDefault()
          preview({ maintenance, boards, ...(advanced && { portal: p }) })
        }}
      >
        <div className="row spread wrap">
          <h2>{paused ? 'Disponibilità dei servizi' : 'Preferenze dell’app'}</h2>
          <small>Ultima modifica · {date(initial?.updated)}</small>
        </div>
        {paused ? (
          <>
            <Check label="Attiva manutenzione" value={maintenance} onChange={pause} />
            <p>
              Il proprietario mantiene l’accesso. L’intervallo vuoto ha effetto immediato e durata indefinita.
            </p>
          </>
        ) : (
          <Check label="Bacheche e avvisi iOS" value={boards} onChange={board} />
        )}
        {advanced && (
          <>
            {paused ? (
              <>
                <div className="grid2">
                  {['start', 'end'].map((k) => (
                    <Field
                      key={k}
                      type="datetime-local"
                      label={k === 'start' ? 'Inizio' : 'Fine'}
                      value={local(p[k])}
                      onChange={(v) => set({ ...p, [k]: v ? +new Date(v) : 0 })}
                    />
                  ))}
                </div>
                <Check
                  label="Sola lettura dei servizi scolastici online"
                  value={p.readOnly}
                  onChange={(v) => set({ ...p, readOnly: v })}
                />
              </>
            ) : (
              <>
                <p>
                  Impostazioni per l’app aggiornata. Le versioni sono informative. La sospensione delle
                  iscrizioni agisce sul profilo Firestore dopo la verifica email.
                </p>
                {p.urgent && (
                  <p className="warn">
                    Con 2.000 utenti attivi, anche una verifica senza risultati per persona può portare la
                    stima oltre 50.000 letture al giorno. Controlla le quote prima di attivarla.
                  </p>
                )}
                <div className="grid2">
                  {Object.entries(flags).map(([k, label]) => (
                    <Check key={k} label={label} value={p[k]} onChange={(v) => set({ ...p, [k]: v })} />
                  ))}
                </div>
              </>
            )}
            <div className="grid2">
              {Object.entries(fields).map(([k, [label, max]]) => (
                <Field
                  key={k}
                  label={label}
                  maxLength={max}
                  required={['heading', 'name'].includes(k)}
                  area={max >= 400 && !['website', 'updateURL'].includes(k)}
                  value={p[k]}
                  onChange={(v) => set({ ...p, [k]: v })}
                />
              ))}
            </div>
          </>
        )}
        {bad && <p className="error">Controlla i link HTTPS e l’intervallo di manutenzione.</p>}
        <button className="primary" disabled={bad}>
          Anteprima modifiche
        </button>
      </form>
      {advanced && (
        <section className="panel stack">
          <h2>Storico configurazioni</h2>
          <p>
            Ultime 30 versioni salvate dal portale. Il ripristino comprende anche bacheche e manutenzione.
          </p>
          {history.map((h) => (
            <div key={h.id} className="row spread wrap">
              {date(h.updated)}
              <button
                onClick={() =>
                  preview(
                    { portal: h.portal, maintenance: h.maintenance, boards: h.boards },
                    'Ripristina configurazione',
                  )
                }
              >
                Ripristina
              </button>
            </div>
          ))}
        </section>
      )}
    </div>
  )
}
function Settings() {
  const { advanced } = usePortal()
  const [data, loading] = useLoad(async () => [
    await currentFlags(),
    advanced ? await recent('configHistory', 30, 'updated') : [],
  ])
  return data ? <SettingsForm initial={data[0]} history={data[1]} /> : loading
}
function Health() {
  const { last, errors, online, advanced } = usePortal()
  const [data, loading] = useLoad(async () => {
    const keys = ['users', 'auditLogs', ...(advanced ? ['tickets', 'bulletins', 'school', 'replies'] : [])]
    return [await currentFlags(), await Promise.all(keys.map(async (k) => [k, await count(k)]))]
  })
  if (!data) return loading
  return (
    <section className="stack panel">
      <h2>Servizi Firebase</h2>
      <p className={online ? 'positive' : 'warn'}>
        {online ? 'Connesso' : 'Offline'} · Auth verificata · Ultima lettura Firestore {date(last)}
      </p>
      <p>Portale 1.2.0 · Versione app indicata {data[0]?.portal?.latest || 'non configurata'}</p>
      <dl>
        {data[1].map(([k, n]) => (
          <div key={k}>
            <dt>{k}</dt>
            <dd>{n} documenti</dd>
          </div>
        ))}
      </dl>
      <p>
        I conteggi includono eventuali segnaposto. I consumi ufficiali e gli accessi per dispositivo non sono
        disponibili dal client.
      </p>
      <a href={consoleURL + 'firestore/databases/-default-/usage'} target="_blank" rel="noreferrer">
        Consumi nella console Firestore
      </a>
      <p>
        Stima giornaliera, uso ordinario a 2.000 utenti · circa 42.200 letture e 2.100 scritture prima di
        eventuali avvisi urgenti. Verifica le ipotesi nella guida.
      </p>
      <h3>Errori della sessione</h3>
      {errors.length ? errors.map((e, i) => <p key={i}>{e}</p>) : <p>Nessun errore registrato.</p>}
    </section>
  )
}
function Account() {
  const { profile, ask, logout } = usePortal()
  const [first, name] = useState(profile.first),
    [last, surname] = useState(profile.last)
  return (
    <section className="panel stack">
      <div className="row wrap account-hero">
        <Avatar user={profile} />
        <div>
          <h2>{fullName(profile)}</h2>
          <p>{profile.email} · Proprietario</p>
        </div>
      </div>
      <p>Per cambiare la foto, apri Il mio profilo nell’app FRB e salva le modifiche.</p>
      <p>UID · {profile.id}</p>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault()
          ask('Modifica profilo', first + ' ' + last, async () => {
            await updateDoc(doc(db, 'users', profile.id), {
              first: first.trim(),
              last: last.trim(),
              updated: serverTimestamp(),
            })
            await logout()
          })
        }}
      >
        <div className="grid2">
          <Field label="Nome" required maxLength={80} value={first} onChange={name} />
          <Field label="Cognome" required maxLength={80} value={last} onChange={surname} />
        </div>
        <button>Salva ed esci</button>
      </form>
      <button
        onClick={() =>
          ask('Reimposta password', 'Invia un link a ' + profile.email, () => reset(profile.email))
        }
      >
        Invia link di recupero
      </button>
      <button
        onClick={() =>
          ask(
            'Revoca sessioni FRB',
            'Sarà necessario accedere nuovamente su tutti i dispositivi.',
            async () => {
              await updateDoc(doc(db, 'users', profile.id), {
                blockedAt: serverTimestamp(),
                updated: serverTimestamp(),
              })
              await logout()
            },
            {
              message: 'Le sessioni correnti perderanno l’accesso ai dati, compresa questa.',
              label: 'Revoca ed esci',
            },
          )
        }
      >
        Revoca accesso ai dati sulle altre sessioni ed esci
      </button>
    </section>
  )
}
export default function System() {
  const { page, go } = usePortal()
  if (page.id === 'logs') return <Registry />
  if (['maintenance', 'config'].includes(page.id)) return <Settings />
  if (page.id === 'health') return <Health />
  if (['profile', 'security'].includes(page.id)) return <Account />
  return (
    <section className="panel stack">
      <h2>Protezione dell’area riservata</h2>
      <p>
        Le foto profilo sono visibili al titolare dell’account e all’amministratore.
        Il portale le legge da Firestore e le esclude dai report.
      </p>
      <p>
        Sessione in memoria con uscita dopo 15 minuti di inattività. Su un dispositivo condiviso chiudi la
        sessione e rimuovi i report locali. Il tema resta sul dispositivo.
      </p>
      <p>
        Apri Gestione utenti → Tutti gli utenti, scegli una persona e controlla la sezione Operazioni
        critiche. Prima di procedere verifica l’identità e l’UID.
      </p>
      <a href={consoleURL + 'authentication/users'} target="_blank" rel="noreferrer">
        Gestisci identità nella console Firebase
      </a>
      <button onClick={() => go('config')}>Configurazione applicazione</button>
      <button onClick={() => go('security')}>Sicurezza account</button>
    </section>
  )
}
