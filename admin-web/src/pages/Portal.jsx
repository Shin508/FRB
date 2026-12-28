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
} from 'lucide-react'
import { auth, db, reauthenticate, explain } from '../services/firebase'
import { read, ref, invalidate, count } from '../services/store'
import { Theme, Brand, Modal, Loading } from '../components/Common'
import { Session } from '../components/Session'
import { categories, initials, fullName } from '../utils/model'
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
    [notice, notify] = useState(''),
    [errors, setErrors] = useState([]),
    [confirmation, confirm] = useState(),
    [busy, wait] = useState(false),
    [failure, fail] = useState(''),
    [advanced, enable] = useState(null)
  const timer = useRef(),
    lastInput = useRef(Date.now())
  function synced() {
    sync(Date.now())
  }
  function report(e) {
    if (e.code === 'unauthenticated') return logout(true)
    setErrors((prev) => [new Date().toLocaleTimeString('it-IT') + ' · ' + explain(e), ...prev].slice(0, 8))
  }
  function toast(s) {
    notify(s)
    clearTimeout(timer.current)
    timer.current = setTimeout(() => notify(''), 5000)
  }
  function refresh() {
    invalidate()
    rev((v) => v + 1)
  }
  function go(id, filters) {
    const entry = entries.find((x) => x.id === id)
    history.pushState(null, '', '#' + id)
    setPage({ ...entry, filters: filters || entry.filters, key: Date.now() })
    drawer(false)
    window.scrollTo(0, 0)
  }
  useEffect(() => {
    const pop = () => {
      setPage(route())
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
    const network = () => status(navigator.onLine)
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
      clearTimeout(timer.current)
      Object.entries(events).forEach(([k, v]) => window.removeEventListener(k, v))
    }
  }, [])
  function ask(title, summary, run) {
    fail('')
    confirm({ title, summary, run })
  }
  async function execute(e) {
    e.preventDefault()
    if (busy) return
    wait(true)
    fail('')
    const input = e.currentTarget.elements.password
    const password = input.value
    input.value = ''
    try {
      await reauthenticate(password)
      const result = await confirmation.run()
      confirm(null)
      toast(typeof result === 'string' ? result : 'Operazione completata.')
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
              aria-label="Riduci menu"
              onClick={() => (mobile ? drawer(false) : collapse(!small))}
            >
              {mobile ? <X /> : <PanelLeftClose />}
            </button>
          </div>
          <nav>
            {menu.map(([title, ...items]) => (
              <section key={title}>
                <h3>{title}</h3>
                {items.map(([id, label, Icon]) => (
                  <button
                    key={id}
                    title={label}
                    aria-current={page.id === id ? 'page' : undefined}
                    onClick={() => go(id)}
                  >
                    <Icon />
                    <span>{label}</span>
                    {id === 'requests' && pending > 0 && <b>{pending}</b>}
                  </button>
                ))}
              </section>
            ))}
          </nav>
          <button onClick={() => logout()} title="Disconnetti">
            <LogOut />
            <span>Disconnetti</span>
          </button>
        </aside>
        <div className="workspace">
          <header className="bar row">
            <button className="icon hamburger" aria-label="Menu" onClick={() => drawer(true)}>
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
            <button className="avatar" title={fullName(profile)} onClick={() => go('profile')}>
              {initials(profile)}
            </button>
          </header>
          <main className="desk">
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
        {notice && (
          <div className="toast" role="status">
            {notice}
          </div>
        )}
        {confirmation && (
          <Modal
            title={confirmation.title}
            close={() => {
              if (!busy) confirm(null)
            }}
          >
            <form className="stack" onSubmit={execute}>
              <div className="review">{confirmation.summary}</div>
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
                <button className="primary" disabled={busy}>
                  {busy ? <LoaderCircle className="spin" /> : 'Conferma'}
                </button>
              </div>
            </form>
          </Modal>
        )}
      </div>
    </Session.Provider>
  )
}
