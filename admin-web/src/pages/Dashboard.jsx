import { useEffect, useState } from 'react'
import { Line } from 'react-chartjs-2'
import 'chart.js/auto'
import { where, limit, orderBy } from 'firebase/firestore'
import {
  Users,
  UserRoundCheck,
  GraduationCap,
  School,
  MapPin,
  CalendarDays,
  Ban,
  ContactRound,
  BookOpen,
  MessagesSquare,
  Megaphone,
  ShieldCheck,
  ArrowUpRight,
  CheckCircle2,
  SlidersHorizontal,
} from 'lucide-react'
import { usePortal, useLoad } from '../components/Session'
import { count, recent, scan, currentFlags, pages } from '../services/store'
import { actions, date, since, stages, shift, roles } from '../utils/model'
import { Empty } from '../components/Common'
import Report from '../components/Report'
import { People } from './Directory'
export function Log({ logs, full = false }) {
  const { go } = usePortal()
  const headers = [
    'Quando',
    'Azione',
    'Destinatario',
    'Da',
    'A',
    'Origine',
    'Esito',
    'Amministratore',
    'ID operazione',
    'Motivo',
    'Lotto',
  ]
  const fields = (l) => [
    date(l.created),
    actions[l.action] || l.action,
    l.subject || l.target,
    roles[l.before] || l.before,
    roles[l.after] || l.after,
    l.source || '—',
    l.outcome,
    l.actor,
    l.id,
    l.reason,
    l.batch,
  ]
  const [n, set] = useState(25)
  return (
    <section className="panel stack">
      <div className="row spread wrap">
        <h2>Ultime operazioni</h2>
        {full ? (
          <Report title="Registro amministrativo" rows={logs.map(fields)} headers={headers} />
        ) : (
          <button className="link" onClick={() => go('logs')}>
            Registro
          </button>
        )}
      </div>
      {!logs.length ? (
        <Empty />
      ) : full ? (
        <>
          <p>Eventi confermati dal client. Origine e motivazione sono disponibili solo dove registrate.</p>
          <div className="table">
            <table>
              <thead>
                <tr>
                  {headers.map((h) => (
                    <th key={h}>{h}</th>
                  ))}
                </tr>
              </thead>
              <tbody>
                {logs.slice(0, n).map((l) => (
                  <tr key={l.id}>
                    {fields(l).map((v, i) => (
                      <td key={i}>{v || '—'}</td>
                    ))}
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
          {logs.length > n && <button onClick={() => set(n + 50)}>Mostra altri eventi</button>}
        </>
      ) : (
        logs.map((l) => (
          <div key={l.id} className="row spread">
            <span>{actions[l.action] || l.action}</span>
            <small>{date(l.created)}</small>
          </div>
        ))
      )}
    </section>
  )
}
export function Registry() {
  const [logs, loading] = useLoad(() => pages('auditLogs', orderBy('created', 'desc')))
  return logs ? <Log logs={logs} full /> : loading
}
const delta = (a, b) =>
  b
    ? (((a - b) / b) * 100).toLocaleString('it-IT', { maximumFractionDigits: 1, signDisplay: 'always' }) + '%'
    : null
export default function Dashboard() {
  const { page, go, pending, advanced, refresh } = usePortal()
  useEffect(() => {
    const timer = setInterval(() => {
      if (!document.hidden) refresh()
    }, 300000)
    return () => clearInterval(timer)
  }, [])
  const [data, loading] = useLoad(async () => {
    const sum = (field, value) => count('users', where(field, '==', value))
    const metrics =
      page.id !== 'home'
        ? []
        : await Promise.all([
            count('users', orderBy('created')),
            sum('role', 'student'),
            sum('role', 'representative'),
            sum('role', 'teacher'),
            sum('state', 'active'),
            sum('state', 'suspended'),
            ...[1, 7, 30].flatMap((n) => [
              count('users', where('created', '>=', since(n))),
              count('users', where('created', '>=', shift(since(n), -n)), where('created', '<', since(n))),
            ]),
          ])
    const [newest, requests, logs, settings, school, support, news, trend] = await Promise.all([
      recent('users', 5),
      scan(
        'users',
        where('state', '==', 'pending'),
        ...(advanced ? [orderBy('created', 'desc')] : []),
        limit(5),
      ),
      recent('auditLogs', page.id === 'recent' ? 30 : 5),
      currentFlags(),
      advanced ? pages('school') : [],
      advanced ? count('tickets', where('status', 'in', stages.slice(0, 4))) : null,
      advanced ? count('bulletins', where('status', '==', 'published')) : null,
      page.id === 'home'
        ? Promise.all(
            [7, 6, 5, 4, 3, 2, 1].map((n) =>
              count('users', where('created', '>=', since(n)), where('created', '<', shift(since(n), 1))),
            ),
          )
        : [],
    ])
    return {
      metrics,
      newest,
      requests,
      logs,
      settings,
      classes: school.filter((x) => x.group && !x.archived && x.year === settings?.portal?.year).length,
      support,
      news,
      trend,
    }
  }, [advanced, pending])
  if (!data) return loading
  const { metrics: m, newest, requests, logs, settings, classes, support, news } = data
  const cards = [
    ['Utenti totali', m[0], Users, 'users'],
    ['In attesa', pending, UserRoundCheck, 'requests'],
    ['Account attivi', m[4], ShieldCheck, 'users', { state: 'active' }],
    ['Sospesi', m[5], Ban, 'suspended'],
    ['Studenti', m[1], GraduationCap, 'students'],
    ['Rappresentanti', m[2], ContactRound, 'reps'],
    ['Docenti', m[3], BookOpen, 'teachers'],
    ['Plessi', 3, MapPin, 'sites'],
    ...[1, 7, 30].map((n, i) => [
      i ? 'Ultimi ' + n + ' giorni' : 'Iscritti oggi',
      m[6 + i * 2],
      CalendarDays,
      'users',
      { from: since(n) },
      delta(m[6 + i * 2], m[7 + i * 2]),
    ]),
    ['Classi a catalogo', settings?.portal?.year ? classes : null, School, 'classes'],
    ['Segnalazioni aperte', support, MessagesSquare, 'tickets', { open: true }],
    ['Pubblicate', news, Megaphone, 'news0', { published: true }],
  ]
  if (page.id === 'recent') return <Log logs={logs} full />
  const renderCard = ([name, value, Icon, id, f, change]) => (
    <button key={name} onClick={() => go(id, f)}>
      <span className="row spread">
        <Icon />
        {name}
        <ArrowUpRight />
      </span>
      <strong>{value ?? '—'}</strong>
      {change && <small>{change} sul periodo precedente</small>}
    </button>
  )
  return (
    <div className="stack">
      {advanced && !settings?.portal && (
        <button className="setup" onClick={() => go('config')}>
          <SlidersHorizontal />
          Prima attivazione · Rivedi e salva la configurazione per abilitare i nuovi servizi su iOS
          <ArrowUpRight />
        </button>
      )}
      {settings?.maintenance && (
        <button className="warn" onClick={() => go('maintenance')}>
          Manutenzione configurata · Verifica intervallo
        </button>
      )}
      {page.id === 'home' && (
        <>
          <div className="metrics">{cards.slice(0, 4).map(renderCard)}</div>
          <div className="trends">
            <section className="panel stack">
              <div className="row spread wrap">
                <div>
                  <h2>Nuove registrazioni</h2>
                  <small>Ultimi 7 giorni</small>
                </div>
                <button className="link" onClick={() => go('stats')}>
                  Tutte le statistiche <ArrowUpRight />
                </button>
              </div>
              <div style={{ height: 195 }}>
                <Line
                  data={{
                    labels: [7, 6, 5, 4, 3, 2, 1].map((n) =>
                      since(n).toLocaleDateString('it-IT', { weekday: 'short', day: 'numeric' }),
                    ),
                    datasets: [
                      {
                        label: 'Iscrizioni',
                        data: data.trend,
                        fill: true,
                        backgroundColor: 'rgba(28,114,244,.10)',
                        borderColor: '#176ce1',
                        pointBackgroundColor: '#176ce1',
                        pointBorderColor: '#fff',
                        pointBorderWidth: 2,
                        pointRadius: 4,
                        tension: 0.25,
                      },
                    ],
                  }}
                  options={{
                    maintainAspectRatio: false,
                    animation: false,
                    plugins: { legend: { display: false } },
                    scales: {
                      x: { grid: { display: false } },
                      y: { beginAtZero: true, ticks: { precision: 0, maxTicksLimit: 5 } },
                    },
                  }}
                />
              </div>
            </section>
            <section className="panel stack">
              <h2>Distribuzione dei ruoli</h2>
              {cards.slice(4, 7).map(([name, value, Icon, id]) => (
                <button className="distribution" key={id} onClick={() => go(id)}>
                  <span className="row spread">
                    <Icon />
                    {name}
                    <strong>{value}</strong>
                  </span>
                  <span className="meter">
                    <span style={{ width: (100 * value) / (m[0] || 1) + '%' }} />
                  </span>
                </button>
              ))}
            </section>
          </div>
        </>
      )}
      <div className="grid2">
        <section className="panel stack">
          <div className="row spread">
            <h2>Richieste in attesa</h2>
            <button className="link" onClick={() => go('requests')}>
              Tutte ({pending})
            </button>
          </div>
          <People rows={requests.sort((a, b) => b.updated.toMillis() - a.updated.toMillis()).slice(0, 5)} />
        </section>
        <section className="panel stack">
          <h2>Ultime registrazioni</h2>
          <People rows={newest} />
        </section>
        <Log logs={logs} />
        <section className="panel stack">
          <h2>Accesso rapido</h2>
          <button onClick={() => go('news0')}>
            <Megaphone />
            Comunicazioni
          </button>
          <button onClick={() => go('tickets')}>
            <MessagesSquare />
            Segnalazioni {support ?? ''}
          </button>
          <button onClick={() => go('health')}>
            <CheckCircle2 />
            Stato Firebase
          </button>
          <button onClick={() => go('classes')}>Verifica anomalie delle classi</button>
        </section>
      </div>
      {page.id === 'home' && <div className="metrics more">{cards.slice(7).map(renderCard)}</div>}
    </div>
  )
}
