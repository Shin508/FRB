import { useState } from 'react'
import { usePortal, useLoad } from '../components/Session'
import { currentFlags, saveFlags, pages, users, saveRecord } from '../services/store'
import {
  sites,
  tracks,
  groups,
  campuses,
  display,
  yearStart,
  academic,
  portalDefaults,
  validClass,
  fullName,
} from '../utils/model'
import { ClassPicker, People } from './Directory'
import { Check, Select, Field, Empty, Modal } from '../components/Common'
export default function SchoolPage() {
  const { page, advanced, ask, go } = usePortal()
  const [data, loading] = useLoad(async () => ({
    list: await users(),
    config: await currentFlags(),
    records: advanced ? await pages('school') : [],
  }))
  const [record, edit] = useState(),
    [year, setYear] = useState(''),
    [mode, filter] = useState(''),
    [detail, show] = useState()
  if (!data) return loading
  const { list, config, records } = data
  const active = config?.portal?.year,
    years = records.filter((r) => !r.group),
    all = years.map((r) => r.year).sort(),
    y = year || active || all.at(-1),
    isActive = !active || y === active
  const confirmed = list.filter((u) => u.state === 'active')
  const keys = [...new Set(confirmed.flatMap(groups))]
  const catalogue = records.filter((r) => r.group && r.year === y)
  const isYears = page.id === 'years'
  const types = { sites, tracks, sections: [...new Set(keys.map((k) => k.split('|')[1]))].sort() }
  const matches = (u, k) =>
    page.id === 'sites'
      ? campuses(u).includes(k)
      : page.id === 'tracks'
        ? u.track === k || groups(u).some((g) => g.endsWith('|' + k))
        : page.id === 'sections'
          ? groups(u).some((g) => g.split('|')[1] === k)
          : groups(u).includes(k)
  const items =
    types[page.id] || [...new Set([...catalogue.map((r) => r.group), ...(isActive ? keys : [])])].sort()
  const invalid = confirmed.filter(
    (u) =>
      ['student', 'representative'].includes(u.role) &&
      (!groups(u).length || groups(u).some((g) => !validClass(g))),
  )
  function save(e) {
    e.preventDefault()
    const { group, year, note, archived } = record
    if (records.some((r) => r.id !== record.id && r.group === group && r.year === year)) return
    ask(
      'Conferma organizzazione',
      [year, display(group), archived ? 'Archivia' : 'Salva', note].join(' · '),
      async () => {
        await saveRecord('school', record, { year, group, note, archived })
        edit(null)
      },
      archived
        ? { message: 'La voce non sarà più disponibile nel catalogo attivo.', label: 'Archivia' }
        : undefined,
    )
  }
  function activate(r) {
    ask(
      'Imposta anno attivo',
      'Nuovo catalogo ' + r.year + '. Le assegnazioni restano invariate. Verifica prima post e classi.',
      () =>
        saveFlags(config, {
          maintenance: !!config?.maintenance,
          boards: false,
          portal: { ...portalDefaults, ...config?.portal, year: r.year },
        }),
      {
        message:
          'Il cambio anno disattiva le bacheche per tutta la scuola. Verifica le assegnazioni prima di riaprirle.',
        label: 'Cambia anno',
      },
    )
  }
  const dup =
    record && records.some((r) => r.id !== record.id && r.group === record.group && r.year === record.year)
  return (
    <div className="stack">
      {(isYears || page.id === 'classes') && (
        <section className="panel stack">
          <div className="row wrap spread">
            <h2>{active ? 'Anno attivo · ' + active : 'Anno attivo da impostare'}</h2>
            {advanced && (
              <button
                className="primary"
                disabled={!isYears && !y}
                onClick={() =>
                  edit({ year: isYears ? academic(yearStart()) : y, group: '', note: '', archived: false })
                }
              >
                {isYears ? 'Nuovo anno' : 'Crea classe'}
              </button>
            )}
          </div>
          <p>
            Il catalogo descrive l’organizzazione. Solo le assegnazioni dei profili concedono accesso. Prima
            del cambio anno chiudi le bacheche e verifica i contenuti precedenti. L’attivazione disattiva le
            bacheche.
          </p>
          {isYears ? (
            <button onClick={() => go('students')}>Prepara promozioni dalla selezione studenti</button>
          ) : (
            <>
              <div className="grid2">
                <Select label="Anno scolastico" values={all} value={y || ''} onChange={setYear} />
                <Select
                  label="Verifica"
                  all="Tutte le classi"
                  values={{
                    noRep: 'Senza rappresentanti',
                    noTeacher: 'Senza docenti',
                    archived: 'Archiviate',
                    duplicate: 'Duplicati',
                  }}
                  value={mode}
                  onChange={filter}
                />
              </div>
              <details>
                <summary>Studenti senza classe autorizzata valida · {invalid.length}</summary>
                <People rows={invalid} />
              </details>
            </>
          )}
        </section>
      )}
      <div className="grid2">
        {isYears
          ? years.map((r) => (
              <section className="panel stack" key={r.id}>
                <h2>
                  {r.year} {r.archived ? '· Archiviato' : active === r.year ? '· Attivo' : ''}
                </h2>
                <p>{r.note}</p>
                <div className="row wrap">
                  <button onClick={() => edit(r)}>Modifica</button>
                  {!r.archived && r.year !== active && (
                    <button onClick={() => activate(r)}>Attiva anno</button>
                  )}
                </div>
              </section>
            ))
          : items.map((k) => {
              const c = catalogue.filter((v) => v.group === k),
                row = c[0]
              const members = isActive || types[page.id] ? confirmed.filter((u) => matches(u, k)) : []
              const classes = [...new Set(members.flatMap(groups))].filter(
                (g) => page.id !== 'sites' || g.startsWith(k + '|'),
              )
              const counts = ['student', 'representative', 'teacher'].map(
                (role) => members.filter((u) => u.role === role).length,
              )
              if (
                (mode === 'noRep' && counts[1]) ||
                (mode === 'noTeacher' && counts[2]) ||
                (mode === 'archived' && !row?.archived) ||
                (mode === 'duplicate' && c.length < 2)
              )
                return null
              return (
                <section className="panel stack" key={k}>
                  <h2>
                    {display(k)} {row?.archived && '· Archiviata'}
                  </h2>
                  {page.id === 'sites' && (
                    <p>
                      {classes.length} classi · {[...new Set(classes.map((g) => g.split('|')[2]))].join(', ')}
                    </p>
                  )}
                  {isActive || types[page.id] ? (
                    <>
                      <div className="meter">
                        {counts.map((n, i) => (
                          <div key={i} style={{ width: (100 * n) / (members.length || 1) + '%' }} />
                        ))}
                      </div>
                      <p>
                        {counts[0]} studenti · {counts[1]} rappresentanti · {counts[2]} docenti
                      </p>
                    </>
                  ) : (
                    <p>Anno non attivo. Elenco storico assente.</p>
                  )}
                  <p>{row?.note}</p>
                  <div className="row wrap">
                    <button disabled={!members.length} onClick={() => show({ k, members })}>
                      Profili ({members.length})
                    </button>
                    {page.id === 'classes' && advanced && y && (
                      <button onClick={() => edit(row || { year: y, group: k, note: '', archived: false })}>
                        {row ? 'Modifica' : 'Aggiungi al catalogo'}
                      </button>
                    )}
                  </div>
                </section>
              )
            })}
      </div>
      {detail && (
        <Modal title={display(detail.k)} close={() => show(null)}>
          <People rows={detail.members} />
        </Modal>
      )}
      {record && (
        <Modal title={isYears ? 'Anno scolastico' : 'Classe'} close={() => edit(null)}>
          <form className="stack" onSubmit={save}>
            {isYears ? (
              <Field
                label="Anno iniziale"
                type="number"
                min="2000"
                max="2098"
                required
                disabled={!!record.id}
                value={record.year.slice(0, 4)}
                onChange={(n) => edit({ ...record, year: n ? academic(+n) : '' })}
              />
            ) : (
              <ClassPicker
                value={record.group ? [record.group] : []}
                set={(keys) => edit({ ...record, group: keys[0] || '' })}
              />
            )}
            <Field
              label="Note organizzative"
              maxLength="240"
              value={record.note}
              onChange={(note) => edit({ ...record, note })}
            />
            {(!isYears || record.year !== active) && (
              <Check
                label="Archiviato"
                value={record.archived}
                onChange={(archived) => edit({ ...record, archived })}
              />
            )}
            {dup && <p className="error">Voce già presente in questo anno.</p>}
            <button disabled={!!dup || (!isYears && !record.group)} className="primary">
              Anteprima
            </button>
          </form>
        </Modal>
      )}
      {!(isYears ? years : items).length && <Empty />}
    </div>
  )
}
