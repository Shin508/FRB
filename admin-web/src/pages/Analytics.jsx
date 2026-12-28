import { useState, useRef } from 'react'
import { orderBy } from 'firebase/firestore'
import 'chart.js/auto'
import { Chart } from 'react-chartjs-2'
import { usePortal, useLoad } from '../components/Session'
import { Field, Select } from '../components/Common'
import { users, pages } from '../services/store'
import {
  states,
  roles,
  sites,
  groups,
  campuses,
  asDate,
  since,
  yearStart,
  today,
  shift,
  local,
  display,
} from '../utils/model'
import Report from '../components/Report'
const palette = ['#1763cd', '#ed9129', '#1fa67b', '#9c75e3', '#e05a61', '#59b5e5']
function Plot({ title, labels, values, second, type = 'bar' }) {
  const ref = useRef()
  const chart = {
    labels,
    datasets: [
      {
        data: values,
        label: second ? 'Periodo scelto' : title,
        borderColor: palette[0],
        backgroundColor: type === 'line' ? 'rgba(26,104,219,.1)' : palette,
        fill: type === 'line',
        tension: 0.25,
        borderWidth: type === 'line' ? 2 : 0,
      },
      ...(second
        ? [{ label: 'Periodo precedente', data: second, borderColor: palette[1], tension: 0.25 }]
        : []),
    ],
  }
  const save = () => {
    const a = document.createElement('a')
    a.download = 'FRB-' + title + '.png'
    a.href = ref.current.toBase64Image()
    a.click()
  }
  return (
    <section className="panel stack">
      <div className="row spread">
        <h2>{title}</h2>
        <button className="link" onClick={save}>
          PNG
        </button>
      </div>
      <div className="chart">
        <Chart
          type={type}
          data={chart}
          ref={ref}
          options={{
            maintainAspectRatio: false,
            animation: false,
            plugins: {
              legend: {
                display: type === 'doughnut' || !!second,
                position: 'bottom',
                labels: { color: '#7187a4' },
              },
            },
            scales: type === 'doughnut' ? {} : { y: { beginAtZero: true, ticks: { precision: 0 } } },
          }}
        />
      </div>
      <details>
        <summary>Tabella dati</summary>
        {labels.map((l, i) => (
          <p key={i}>
            {l} · {values[i]} {second && ' / ' + second[i]}
          </p>
        ))}
      </details>
    </section>
  )
}
const day = (d) => local(d, false),
  parse = (d) => new Date(d + 'T00:00:00')
export default function Analytics() {
  const { go, page } = usePortal()
  const [period, choose] = useState('30'),
    [from, start] = useState(day(since(30))),
    [to, end] = useState(day(today())),
    [step, group] = useState('day')
  const [data, loading] = useLoad(async () => [await users(), await pages('auditLogs', orderBy('created'))])
  if (!data) return loading
  const [list, logs] = data
  const a =
      period === 'custom'
        ? parse(from)
        : period === 'year'
          ? new Date(yearStart(), 8, 1)
          : since(Number(period)),
    b = period === 'custom' ? shift(parse(to), 1) : shift(today(), 1)
  const valid = a < b && b - a < 366 * 5 * 86400000
  const within = (v) => asDate(v) >= a && asDate(v) < b,
    selected = list.filter((x) => within(x.created))
  let intervals = [],
    cursor = a
  while (valid && cursor < b) {
    let next =
      step === 'month'
        ? new Date(cursor.getFullYear(), cursor.getMonth() + 1, 1)
        : shift(cursor, step === 'week' ? 7 : 1)
    intervals.push([cursor, next > b ? b : next])
    cursor = next
  }
  const buckets = intervals.map(([s]) =>
    s.toLocaleDateString('it-IT', {
      month: 'short',
      year: step === 'month' ? 'numeric' : undefined,
      day: step !== 'month' ? 'numeric' : undefined,
    }),
  )
  const total = (s, e) => list.filter((u) => asDate(u.created) >= s && asDate(u.created) < e).length
  const deltaDays = Math.round((b - a) / 86400000)
  const counts = intervals.map(([s, e]) => total(s, e)),
    prev = intervals.map(([s, e]) => total(shift(s, -deltaDays), shift(e, -deltaDays)))
  let base = list.filter((u) => asDate(u.created) < a).length
  const cumulative = counts.map((n) => (base += n))
  const special = selected.filter((u) => ['teacher', 'representative'].includes(u.requested))
  const decisions = logs.filter((l) => within(l.created) && ['approve', 'reject'].includes(l.action))
  const byId = new Map(list.map((u) => [u.id, u]))
  const durations = decisions
    .map((l) => +asDate(l.created) - +asDate(byId.get(l.target)?.created))
    .filter((n) => Number.isFinite(n) && n >= 0)
  const distribution = (o, field) => ({
    labels: Object.values(o),
    values: Object.keys(o).map((k) => selected.filter((u) => u[field] === k).length),
  })
  const charts = [
    { title: 'Registrazioni', labels: buckets, values: counts, second: prev, type: 'line' },
    {
      title: 'Ruoli attuali',
      ...distribution(Object.fromEntries(Object.entries(roles).filter(([k]) => k !== 'none')), 'role'),
      type: 'doughnut',
    },
    {
      title: 'Plessi',
      labels: sites,
      values: sites.map((k) => selected.filter((u) => campuses(u).includes(k)).length),
    },
    {
      title: 'Anni di corso',
      labels: ['Prime', 'Seconde', 'Terze', 'Quarte', 'Quinte'],
      values: [1, 2, 3, 4, 5].map((n) => selected.filter((u) => u.section?.startsWith(String(n))).length),
    },
    { title: 'Stato degli account', ...distribution(states, 'state'), type: 'doughnut' },
    { title: 'Crescita cumulativa', labels: buckets, values: cumulative, type: 'line' },
    {
      title: 'Richieste e decisioni',
      labels: ['Iscrizioni con richiesta', 'Approvazioni', 'Rifiuti'],
      values: [
        special.length,
        ...['approve', 'reject'].map((s) => decisions.filter((l) => l.action === s).length),
      ],
    },
    {
      title: 'Classi autorizzate',
      labels: [...new Set(selected.flatMap(groups))].map(display),
      values: [...new Set(selected.flatMap(groups))].map(
        (k) => selected.filter((u) => groups(u).includes(k)).length,
      ),
    },
  ]
  const subset = { siteStats: [2], classStats: [3, 7], userStats: [0, 1, 4, 5, 6] }[page.id]
  const plots = charts.filter((_, i) => !subset || subset.includes(i))
  return (
    <div className="stack">
      <section className="panel stack">
        <div className="filters">
          <Select
            label="Periodo"
            values={{
              1: 'Oggi',
              7: 'Ultimi 7 giorni',
              30: 'Ultimi 30 giorni',
              90: 'Ultimi 90 giorni',
              year: 'Anno scolastico',
              custom: 'Personalizzato',
            }}
            value={period}
            onChange={choose}
          />
          {period === 'custom' && (
            <>
              <Field label="Dal" type="date" value={from} onChange={start} />
              <Field label="Al" type="date" value={to} onChange={end} />
            </>
          )}
          <Select
            label="Intervallo"
            values={{ day: 'Giornaliero', week: 'Settimanale', month: 'Mensile' }}
            value={step}
            onChange={group}
          />
        </div>
        {valid ? (
          <>
            <div className="row wrap spread">
              <h2>{selected.length} registrazioni nel periodo</h2>
              <Report
                title="Statistiche FRB"
                filters={day(a) + ' — ' + day(shift(b, -1))}
                headers={['Indicatore', 'Voce', 'Valore', 'Precedente']}
                rows={plots.flatMap((c) =>
                  c.labels.map((l, i) => [c.title, l, c.values[i], c.second?.[i] ?? '']),
                )}
              />
            </div>
            <p>
              Profili ancora presenti, raggruppati per registrazione e stato attuale. Un docente può
              appartenere a più plessi. I dati precedenti coprono lo stesso numero di giorni. Le decisioni
              seguono la data del registro.
            </p>
            <p>
              Tempo medio dalla prima registrazione alla decisione{' '}
              {durations.length
                ? (durations.reduce((n, x) => n + x, 0) / durations.length / 3600000).toFixed(1) + ' ore'
                : 'non disponibile'}
              . Non sono misurati accessi, abitudini o versioni installate.
            </p>
          </>
        ) : (
          <p className="error">Scegli un intervallo valido entro cinque anni.</p>
        )}
        {page.id === 'reports' && (
          <div className="row wrap">
            {[
              ['users', 'Utenti per plesso o classe'],
              ['teachers', 'Docenti'],
              ['students', 'Studenti'],
              ['reps', 'Rappresentanti'],
              ['requests', 'Richieste'],
              ['logs', 'Registro'],
            ].map(([id, l]) => (
              <button key={id} onClick={() => go(id, id === 'requests' ? { special: true } : undefined)}>
                {l}
              </button>
            ))}
          </div>
        )}
      </section>
      {valid && (
        <div className="grid2">
          {plots.map((c) => (
            <Plot {...c} key={c.title} />
          ))}
        </div>
      )}
    </div>
  )
}
