import { toast as notifications } from 'sonner'
import { useEffect, useRef, useState, lazy, Suspense } from 'react'
import { onIdTokenChanged, signOut } from 'firebase/auth'
import { collection, query, where, limit, onSnapshot } from 'firebase/firestore'
import {
  LayoutDashboard,
  Bell,
  History,
  Users,
  GraduationCap,
  ContactRound,
  BookOpen,
  UserRoundCheck,
  UserRoundX,
  Ban,
  School,
  MapPin,
  CalendarDays,
  Megaphone,
  FileText,
  Clock,
  ChartColumn,
  ChartPie,
  FileDown,
  SlidersHorizontal,
  Activity,
  NotebookText,
  MessagesSquare,
  ShieldCheck,
  Wrench,
  Settings,
  User,
  KeyRound,
  LogOut,
  Menu,
  Search,
  PanelLeftClose,
  RefreshCw,
  X,
  BookMarked,
  Layers,
  LoaderCircle,
  ChevronDown,
  ShieldAlert,
} from 'lucide-react'
import { auth, db, reauthenticate, explain } from '../services/firebase'
import { read, ref, invalidate, count } from '../services/store'
import { Theme, Brand, Modal, Loading, notify as toast } from '../components/Common'
import { Session } from '../components/Session'
import { categories, fullName, fold } from '../utils/model'
import Avatar from '../components/Avatar'
import '../styles/portal.css'
const Dashboard = lazy(() => import('./Dashboard')),
  Directory = lazy(() => import('./Directory')),
  SchoolPage = lazy(() => import('./School')),
  News = lazy(() => import('./News')),
  Analytics = lazy(() => import('./Analytics')),
  System = lazy(() => import('./System')),
  Tickets = lazy(() => import('./Tickets'))
const menu = [
  [
    'Panoramica',
    ['home', 'Dashboard', LayoutDashboard],
    ['alerts', 'Centro notifiche', Bell],
    ['recent', 'Attività recenti', History],
  ],
  [
    'Gestione utenti',
    ['users', 'Tutti gli utenti', Users],
    ['requests', 'Richieste di registrazione', UserRoundCheck, { state: 'pending' }],
    ['students', 'Studenti', GraduationCap, { role: 'student' }],
    ['reps', 'Rappresentanti', ContactRound, { role: 'representative' }],
    ['teachers', 'Docenti', BookOpen, { role: 'teacher' }],
    ['suspended', 'Utenti sospesi', Ban, { state: 'suspended' }],
    ['rejected', 'Richieste rifiutate', UserRoundX, { state: 'rejected' }],
    ['cleanup', 'Eliminazioni in sospeso', ShieldAlert],
  ],
  [
    'Organizzazione scolastica',
    ['sites', 'Plessi', MapPin],
    ['tracks', 'Indirizzi di studio', BookMarked],
    ['classes', 'Classi', School],
    ['sections', 'Sezioni', Layers],
    ['teaching', 'Assegnazioni docenti', BookOpen, { role: 'teacher' }],
    ['elected', 'Rappresentanti di classe', ContactRound, { role: 'representative' }],
    ['years', 'Anni scolastici', CalendarDays],
  ],
  [
    'Contenuti',
    ...categories.map((s, i) => ['news' + i, s, [Megaphone, Bell, FileText, BookMarked, Clock][i]]),
  ],
  [
    'Analisi',
    ['stats', 'Statistiche generali', ChartPie],
    ['userStats', 'Statistiche utenti', Users],
    ['siteStats', 'Statistiche per plesso', MapPin],
    ['classStats', 'Statistiche per classe', ChartColumn],
    ['reports', 'Report ed esportazioni', FileDown],
  ],
  [
    'Sistema',
    ['config', 'Configurazione FRB', SlidersHorizontal],
    ['health', 'Stato dei servizi', Activity],
    ['logs', 'Registro attività', NotebookText],
    ['tickets', 'Segnalazioni', MessagesSquare],
    ['privacy', 'Privacy e sicurezza', ShieldCheck],
    ['maintenance', 'Manutenzione', Wrench],
    ['settings', 'Impostazioni', Settings],
  ],
  ['Account', ['profile', 'Profilo amministratore', User], ['security', 'Sicurezza account', KeyRound]],
]
const entries = menu.flatMap(([group, ...items], i) =>
  items.map(([id, title, icon, filters]) => ({ id, title, icon, filters, group, i })),
)
const shortcuts = [
  [
    'users',
    'Gestisci account',
    'sospendere sospensione bloccare elimina eliminare cancellare cancellazione modifica nome cognome classe password recupero revocare permessi ruolo materiali',
  ],
  ['requests', 'Approva o rifiuta iscrizioni', 'registrazioni correzioni'],
  ['reports', 'Esporta dati', 'pdf csv excel scarica'],
  ['news0', 'Nuova comunicazione', 'scrivere messaggio inviare pubblicare destinatari'],
  ['tickets', 'Rispondi alle segnalazioni', 'assistenza ticket supporto richieste'],
  ['security', 'Recupero password e revoca sessioni', 'logout dispositivi accesso'],
  ['maintenance', 'Sola lettura', 'blocco scrittura'],
  ['config', 'Bacheche e avvisi iOS', 'attiva disattiva'],
  ['config', 'Registrazioni di profili', 'iscrizioni studenti'],
  ['config', 'Richieste docente', 'iscrizioni insegnanti'],
  ['config', 'Richieste rappresentante', 'iscrizioni'],
  ['config', 'Nuove segnalazioni', 'assistenza'],
  ['config', 'Comunicazioni', 'abilita disabilita'],
  ['config', 'Controlla urgenze', 'urgente avvisi'],
  ['config', 'Banner in Oggi', 'immagine avviso home'],
  ['config', 'Benvenuto', 'saluto'],
  ['config', 'Nome visualizzato', 'scuola'],
  ['config', 'Sito scolastico', 'url scuola'],
  ['config', 'Contatti', 'telefono email scuola'],
  ['config', 'Link utili', 'collegamenti'],
  ['config', 'Festività', 'vacanze'],
  ['config', 'Calendario scolastico', 'date'],
  ['config', 'Versione minima', 'aggiornamento app'],
  ['config', 'Ultima versione', 'aggiornamento app build'],
  ['config', 'Messaggio aggiornamento', 'aggiornare app'],
  ['config', 'Aggiornamento HTTPS', 'url download ipa'],
  ['config', 'Storico configurazioni', 'ripristina'],
  ['maintenance', 'Inizio', 'orario manutenzione'],
  ['maintenance', 'Fine', 'orario manutenzione'],
  ['maintenance', 'Funzioni indisponibili', 'descrizione manutenzione'],
  ['maintenance', 'Titolo', 'manutenzione'],
  ['maintenance', 'Messaggio', 'manutenzione'],
  ['years', 'Nuovo anno scolastico', 'cambio anno catalogo'],
  ['users', 'Passaggio di classe', 'promozione promuovi trasferimento diploma selezione multipla'],
  ['cleanup', 'Rimozione del login', 'pulizia eliminazione login firebase liberare email'],
]
const groups = [LayoutDashboard, Users, School, Megaphone, ChartColumn, Settings, User]
function Navigation({ page, go, pending, small, expand, mobile, close }) {
  const [opened, open] = useState(page.i)
  const [query, search] = useState('')
  const field = useRef()
  function focusSearch() {
    expand()
    requestAnimationFrame(() => {
      field.current?.focus()
      field.current?.select()
    })
  }
  useEffect(() => {
    open(page.i)
    search('')
  }, [page])
  useEffect(() => {
    function keyboard(e) {
      if (document.querySelector('dialog[open]')) return
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k') {
        e.preventDefault()
        focusSearch()
      } else if (e.key === 'Escape') {
        if (query) {
          search('')
          field.current.focus()
        } else if (mobile) close()
      }
    }
    window.addEventListener('keydown', keyboard)
    return () => window.removeEventListener('keydown', keyboard)
  })
  const words = fold(query).split(/\s+/)
  const hits = fold(query)
    ? [
        ...entries.map(({ id, title, group, icon }) => ({ id, title, group, icon })),
        ...shortcuts.map(([id, title, keywords]) => {
          const page = entries.find((x) => x.id === id)
          return { id, title, group: page.title, icon: page.icon, keywords, focus: title }
        }),
      ].filter((x) => words.every((w) => fold([x.title, x.group, x.keywords].join(' ')).includes(w)))
    : null
  function select(hit) {
    go(hit.id, undefined, hit.focus)
  }
  return (
    <>
      <div className="nav-find">
        <button title="Cerca funzioni" aria-label="Cerca funzioni" className="icon" onClick={focusSearch}>
          <Search />
        </button>
        <input
          ref={field}
          aria-label="Cerca impostazioni e funzioni"
          placeholder="Cerca funzioni…"
          value={query}
          onChange={(e) => search(e.target.value)}
          onKeyDown={(e) => {
            if (e.key === 'Enter' && hits?.length) select(hits[0])
          }}
        />
        {query ? (
          <button
            className="icon"
            aria-label="Cancella ricerca"
            onClick={() => {
              search('')
              field.current.focus()
            }}
          >
            <X />
          </button>
        ) : (
          <kbd>Ctrl K</kbd>
        )}
      </div>
      <nav aria-label="Navigazione principale">
        {hits ? (
          <>
            <p role="status">{hits.length ? hits.length + ' risultati' : 'Nessuna funzione trovata'}</p>
            {hits.map(({ icon: Icon, ...hit }) => (
              <button key={hit.id + hit.title} onClick={() => select(hit)}>
                <Icon />
                <span>
                  {hit.title}
                  <small>{hit.group}</small>
                </span>
              </button>
            ))}
          </>
        ) : (
          menu.map(([title, ...items], i) => {
            const Icon = groups[i],
              active = opened === i
            return (
              <section key={title}>
                <button
                  aria-expanded={active}
                  aria-controls={'group-' + i}
                  className={'nav-group ' + (page.i === i ? 'current' : '')}
                  title={title}
                  aria-label={title}
                  onClick={() => {
                    if (small) expand()
                    open(active && !small ? -1 : i)
                  }}
                >
                  <Icon />
                  <span>{title}</span>
                  {i === 1 && !active && pending > 0 && <b>{pending}</b>}
                  <ChevronDown className="caret" />
                </button>
                <div id={'group-' + i} className="nav-items" hidden={!active}>
                  {items.map(([id, label, Item]) => (
                    <button
                      key={id}
                      title={label}
                      aria-label={label}
                      aria-current={
                        page.id === id || (page.id === 'account' && id === 'users') ? 'page' : undefined
                      }
                      onClick={() => go(id)}
                    >
                      <Item />
                      <span>{label}</span>
                      {id === 'requests' && pending > 0 && <b>{pending}</b>}
                    </button>
                  ))}
                </div>
              </section>
            )
          })
        )}
      </nav>
    </>
  )
}
const account = { id: 'account', i: 1, title: 'Gestione account', group: 'Gestione utenti' }
const route = () => entries.find((e) => e.id === location.hash.slice(1)) || entries[0]
let leaving = false
const logout = async (expired = false) => {
  if (leaving) return
  leaving = true
  document.getElementById('root').hidden = true
  await signOut(auth).catch(() => {})
  history.replaceState(null, '', location.pathname + location.search + (expired ? '#scaduta' : ''))
  location.reload()
}
export default function Portal({ profile }) {
  const [page, setPage] = useState(route),
    [small, collapse] = useState(false),
    [mobile, drawer] = useState(false),
    [pending, setPending] = useState(0),
    [online, status] = useState(navigator.onLine),
    [clock, tick] = useState(Date.now()),
    [revision, rev] = useState(0),
    [last, sync] = useState(Date.now()),
    [errors, setErrors] = useState([]),
    [confirmation, confirm] = useState(),
    [busy, wait] = useState(false),
    [failure, fail] = useState(''),
    [advanced, enable] = useState(null)
  const routes = useRef(new Map()),
    lastInput = useRef(Date.now())
  function synced() {
    sync(Date.now())
  }
  function report(e) {
    if (e.code === 'unauthenticated') return logout(true)
    toast(explain(e), 'error')
    setErrors((prev) => [new Date().toLocaleTimeString('it-IT') + ' · ' + explain(e), ...prev].slice(0, 8))
  }
  function refresh() {
    invalidate()
    rev((v) => v + 1)
  }
  function go(id, filters, focus) {
    const entry = id === 'account' ? account : entries.find((x) => x.id === id)
    if (!entry) return
    const key = crypto.randomUUID()
    const next = { ...entry, filters: filters || entry.filters, key, focus }
    if (routes.current.size >= 60) routes.current.delete(routes.current.keys().next().value)
    routes.current.set(key, next)
    history.pushState({ key }, '', '#' + id)
    setPage(next)
    drawer(false)
    window.scrollTo(0, 0)
  }
  useEffect(() => {
    const pop = () => {
      if (!document.querySelector('dialog [aria-busy=true]')) confirm(null)
      setPage(routes.current.get(history.state?.key) || route())
      drawer(false)
    }
    const idle = () => {
      if (Date.now() - lastInput.current >= 900000) {
        logout(true)
        return true
      }
    }
    const active = () => {
      if (!idle()) lastInput.current = Date.now()
    }
    const network = () => {
      status(navigator.onLine)
      if (!navigator.onLine) toast('Connessione assente. Attendi prima di salvare.', 'warning')
      else toast('Connessione ripristinata.', 'info')
    }
    const clockTimer = setInterval(() => {
      idle()
      tick(Date.now())
    }, 5000)
    const hide = () => {
      document.getElementById('root').hidden = true
    }
    const restore = (event) => {
      if (event.persisted) {
        logout(true)
      } else idle()
    }
    const events = {
      pagehide: hide,
      popstate: pop,
      keydown: active,
      pointerdown: active,
      scroll: active,
      focus: idle,
      online: network,
      offline: network,
      pageshow: restore,
    }
    Object.entries(events).forEach(([k, v]) => window.addEventListener(k, v))
    const token = onIdTokenChanged(auth, (u) => {
      if (!u || !u.emailVerified || u.uid !== profile.id) logout(true)
    })
    const me = onSnapshot(
      ref('users', profile.id),
      (snap) => {
        if (!snap.metadata.fromCache && (snap.data()?.state !== 'active' || snap.data()?.role !== 'admin'))
          logout(true)
      },
      () => logout(true),
    )
    const filter = where('state', '==', 'pending')
    let seq = 0
    const queue = onSnapshot(
      query(collection(db, 'users'), filter, limit(26)),
      { includeMetadataChanges: true },
      async (snap) => {
        if (snap.metadata.fromCache) {
          status(false)
          return
        }
        status(true)
        synced()
        const n = ++seq
        try {
          const total = snap.size < 26 ? snap.size : await count('users', filter)
          if (seq === n) setPending(total)
        } catch (e) {
          report(e)
        }
      },
      () => logout(true),
    )
    read('school', 'capabilities')
      .then(() => {
        db.supportsPortal = true
        enable(true)
      })
      .catch((e) => {
        enable(false)
        if (e.code !== 'permission-denied') report(e)
      })
    return () => {
      token()
      me()
      queue()
      clearInterval(clockTimer)
      Object.entries(events).forEach(([k, v]) => window.removeEventListener(k, v))
    }
  }, [])
  function ask(title, summary, run, risk) {
    notifications.dismiss()
    fail('')
    confirm({ title, summary, run, risk })
  }
  async function execute(e) {
    e.preventDefault()
    if (
      busy ||
      (confirmation.risk?.verify && e.currentTarget.elements.verify.value !== confirmation.risk.verify)
    )
      return
    wait(true)
    fail('')
    const input = e.currentTarget.elements.password
    const password = input.value
    input.value = ''
    try {
      await reauthenticate(password)
      const result = await confirmation.run()
      confirm(null)
      if (result?.warning) toast(result.warning, 'warning')
      else toast(typeof result === 'string' ? result : 'Operazione completata.')
      refresh()
    } catch (e) {
      fail(explain(e))
      report(e)
    } finally {
      wait(false)
    }
  }
  const Page =
    page.id === 'tickets'
      ? Tickets
      : page.i === 1 || page.id === 'teaching' || page.id === 'elected'
        ? Directory
        : [Dashboard, Directory, SchoolPage, News, Analytics, System, System][page.i]
  const context = {
    profile,
    go,
    page,
    pending,
    refresh,
    revision,
    synced,
    report,
    toast,
    ask,
    last,
    errors,
    online,
    advanced,
    logout,
  }
  return (
    <Session.Provider value={context}>
      <div className={'shell ' + (small ? 'compact ' : '') + (mobile ? 'opened' : '')}>
        {mobile && <button className="veil" aria-label="Chiudi menu" onClick={() => drawer(false)} />}
        <aside>
          <div className="row spread">
            <Brand />
            <button
              className="icon"
              aria-label={mobile ? 'Chiudi navigazione' : small ? 'Espandi menu' : 'Riduci menu'}
              onClick={() => (mobile ? drawer(false) : collapse(!small))}
            >
              {mobile ? <X /> : <PanelLeftClose />}
            </button>
          </div>
          <Navigation
            page={page}
            go={go}
            pending={pending}
            small={small}
            mobile={mobile}
            close={() => drawer(false)}
            expand={() => {
              collapse(false)
              if (matchMedia('(max-width: 1000px)').matches) drawer(true)
            }}
          />
          <button onClick={() => logout()} title="Disconnetti">
            <LogOut />
            <span>Disconnetti</span>
          </button>
        </aside>
        <div className="workspace">
          <header className="bar row">
            <button
              className="icon hamburger"
              aria-label="Menu"
              onClick={() => {
                collapse(false)
                drawer(true)
              }}
            >
              <Menu />
            </button>
            <form
              className="row"
              onSubmit={(e) => {
                e.preventDefault()
                go('users', { q: e.target.elements.q.value.trim() })
                e.target.reset()
              }}
            >
              <Search />
              <input name="q" aria-label="Ricerca globale" placeholder="Cerca per nome, email o UID" />
            </form>
            <time>
              {new Date(clock).toLocaleString('it-IT', { dateStyle: 'medium', timeStyle: 'short' })}
            </time>
            <div className={'connection ' + (online ? '' : 'off')}>
              <i />
              {online ? 'Online' : 'Offline'}
            </div>
            <Theme />
            <button className="icon bell" title="Notifiche" onClick={() => go('alerts')}>
              <Bell />
              {pending > 0 && <b>{pending}</b>}
            </button>
            <Avatar user={profile} title={fullName(profile)} onClick={() => go('profile')} />
          </header>
          <main key={page.key || page.id} className="desk">
            <div className="row spread title">
              <div>
                <p>
                  {page.group} <span> / </span> {page.title}
                </p>
                <h1>{page.title}</h1>
              </div>
              <button title="Aggiorna dati" onClick={refresh}>
                <RefreshCw />
                <span>Aggiorna</span>
              </button>
            </div>
            {advanced === false && (
              <p className="warn">
                Regole FRB di base. Per configurazione avanzata, assistenza e comunicazioni mirate occorre
                pubblicare le regole del portale.
              </p>
            )}
            <Suspense fallback={<Loading />}>
              {advanced === null ? <Loading /> : <Page key={page.id + String(page.key)} />}
            </Suspense>
          </main>
        </div>
        {confirmation && (
          <Modal
            title={confirmation.title}
            danger={!!confirmation.risk}
            busy={busy}
            close={() => {
              if (!busy) confirm(null)
            }}
          >
            <form className="stack" aria-busy={busy} onSubmit={execute}>
              {confirmation.risk && (
                <div className="danger-banner">
                  <ShieldAlert />
                  <div>
                    <strong>
                      {confirmation.risk.verify ? 'Azione irreversibile' : 'Operazione critica'}
                    </strong>
                    <p>{confirmation.risk.message}</p>
                  </div>
                </div>
              )}
              <div className="review">{confirmation.summary}</div>
              {confirmation.risk?.verify && (
                <label>
                  Per procedere scrivi {confirmation.risk.verify}
                  <input
                    required
                    autoComplete="off"
                    name="verify"
                    spellCheck="false"
                    onChange={(e) =>
                      e.target.setCustomValidity(
                        e.target.value === confirmation.risk.verify
                          ? ''
                          : 'Ricopia esattamente il testo richiesto.',
                      )
                    }
                  />
                </label>
              )}
              <label>
                Conferma con la tua password
                <input name="password" type="password" required autoComplete="current-password" />
              </label>
              {failure && (
                <p className="error" role="alert">
                  {failure}
                </p>
              )}
              <div className="row">
                <button type="button" disabled={busy} onClick={() => confirm(null)}>
                  Annulla
                </button>
                <button className={confirmation.risk ? 'danger-button' : 'primary'} disabled={busy}>
                  {busy ? <LoaderCircle className="spin" /> : confirmation.risk?.label || 'Conferma'}
                </button>
              </div>
            </form>
          </Modal>
        )}
      </div>
    </Session.Provider>
  )
}
