import { useState } from 'react'
import { orderBy, where, limit } from 'firebase/firestore'
import { usePortal, useLoad } from '../components/Session'
import { currentFlags, saveRecord, publishLegacy, pages, scan } from '../services/store'
import {
  categories,
  priorities,
  tracks,
  sites,
  isURL,
  date,
  local,
  display,
  validClass,
} from '../utils/model'
import { Select, Check, Field, Empty, Modal } from '../components/Common'
import { ClassPicker } from './Directory'
import Avatar from '../components/Avatar'
const visibility = { draft: 'Bozza', published: 'Pubblicata', archived: 'Archiviata', removed: 'Rimossa' }
const audiences = {
  all: 'Tutti',
  student: 'Studenti',
  teacher: 'Docenti',
  representative: 'Rappresentanti',
  ...Object.fromEntries([...sites, ...tracks].map((x) => [x, x])),
  group: 'Classe',
  user: 'Singolo UID',
}
function Preview({ item: b }) {
  return (
    <div className="stack">
      <small>
        {b.category} · {b.priority} · {audiences[b.audience] || display(b.audience)}
      </small>
      <h3>{b.title}</h3>
      <p className="multiline">{b.body}</p>
      <p>{b.url}</p>
      <small>
        {b.start ? date(b.start) : 'Subito'} — {b.end ? date(b.end) : 'Senza scadenza'} ·{' '}
        {visibility[b.status]}
      </small>
    </div>
  )
}
export default function News() {
  const { page, ask, advanced, profile } = usePortal()
  const category = categories[Number(page.id.slice(-1))]
  const [data, loading] = useLoad(async () => ({
    items: advanced ? await pages('bulletins', orderBy('updated', 'desc')) : [],
    flags: await currentFlags(),
    legacy: await scan('announcements', where('author', '==', profile.id), limit(50)),
  }))
  const direct = page.filters?.recipient
  const [item, edit] = useState(() =>
      direct && advanced
        ? {
            title: '',
            body: '',
            category,
            priority: 'Ordinaria',
            url: '',
            pinned: false,
            audience: 'uid:' + direct.id,
            status: 'draft',
            start: 0,
            end: 0,
          }
        : null,
    ),
    [legacy, setLegacy] = useState(false)
  if (!data) return loading
  const { items, flags } = data
  const list = items.filter((x) =>
    page.filters?.published
      ? x.status === 'published'
      : category === categories[0]
        ? x.status !== 'removed'
        : x.category === category && x.status !== 'removed',
  )
  const v = item || {},
    change = (k) => (value) => edit({ ...v, [k]: value })
  const to = v.audience?.startsWith('uid:') ? 'user' : v.audience?.includes('|') ? 'group' : v.audience
  function open(v = null, old = false) {
    setLegacy(old)
    edit(
      v || {
        title: '',
        body: '',
        category,
        priority: 'Ordinaria',
        url: '',
        pinned: false,
        audience: 'all',
        status: old ? 'published' : 'draft',
        start: 0,
        end: 0,
      },
    )
  }
  function save(e) {
    e.preventDefault()
    const { title, body, url, pinned, start, end, status, audience, priority, category } = v
    const fields = {
      title: title.trim(),
      body: body.trim(),
      url,
      pinned,
      start,
      end,
      status,
      audience,
      priority,
      category,
    }
    if (status === 'removed')
      Object.assign(fields, { title: 'Rimossa', body: 'Rimossa', url: '', audience: 'all', pinned: false })
    ask(
      legacy ? 'Pubblica in bacheca' : visibility[status] + ' · Conferma',
      <Preview item={fields} />,
      async () => {
        if (legacy) await publishLegacy(fields.title, fields.body, audience, profile)
        else await saveRecord('bulletin', v, fields)
        edit(null)
      },
      status === 'removed'
        ? {
            message: 'Il testo e il collegamento saranno cancellati. Resterà solo un segnaposto.',
            label: 'Rimuovi testo',
          }
        : status === 'published' && audience === 'all'
          ? {
              message: 'Questa comunicazione sarà visibile a tutta la scuola nel periodo selezionato.',
              label: 'Pubblica per tutti',
            }
          : undefined,
    )
  }
  return (
    <div className="stack">
      <section className="panel stack">
        <div className="row wrap spread">
          <h2>
            {page.filters?.published ? 'Pubblicate' : category} · {list.length}
          </h2>
          <div className="row wrap">
            {flags?.boards && <button onClick={() => open(null, true)}>Bacheca iOS 2.1</button>}
            {advanced && (
              <button className="primary" onClick={() => open()}>
                Nuova comunicazione
              </button>
            )}
          </div>
        </div>
        {advanced && !flags?.portal && (
          <p className="warn">Per mostrare i nuovi servizi in Scuola, salva prima la Configurazione FRB.</p>
        )}
        <p>
          Avvisi interni, senza push APNs. Per bacheche e versioni precedenti abilita le bacheche nella
          configurazione. Evita dati personali nei testi.
        </p>
        {!list.length && <Empty />}
        {list.map((x) => (
          <div className="inset stack" key={x.id}>
            <Preview item={x} />
            <button onClick={() => open(x)}>Gestisci</button>
          </div>
        ))}
        <details>
          <summary>Pubblicazioni in bacheca · fino a 50</summary>
          {data.legacy.map((x) => (
            <p key={x.id}>
              {date(x.created)} · {x.title} · {x.classId}
            </p>
          ))}
        </details>
      </section>
      {item && (
        <Modal title={legacy ? 'Bacheca iOS' : 'Comunicazione'} close={() => edit(null)}>
          <form className="stack" onSubmit={save}>
            <Field label="Titolo" required maxLength={120} value={v.title} onChange={change('title')} />
            <Field
              label="Testo"
              area={!legacy}
              required
              maxLength={legacy ? 1200 : 4000}
              value={v.body}
              onChange={change('body')}
            />
            {direct && v.audience === 'uid:' + direct.id && (
              <p className="positive row"><Avatar user={direct} />Solo per {direct.name}</p>
            )}
            <Select
              label="Destinatari"
              values={legacy ? { all: 'Tutti', ...Object.fromEntries(sites.map((s) => [s, s])) } : audiences}
              value={to}
              onChange={(x) => change('audience')(x === 'group' ? '||' : x === 'user' ? 'uid:' : x)}
            />
            {to === 'group' && (
              <ClassPicker
                value={validClass(v.audience) ? [v.audience] : []}
                set={(a) => change('audience')(a[0] || '||')}
              />
            )}
            {to === 'user' && (
              <Field
                label="UID del destinatario"
                required
                pattern={'[a-zA-Z0-9_\\-]{1,128}'}
                value={v.audience.slice(4)}
                onChange={(id) => change('audience')('uid:' + id)}
              />
            )}
            {!legacy && (
              <>
                <div className="grid2">
                  <Select
                    label="Categoria"
                    values={categories}
                    value={v.category}
                    onChange={change('category')}
                  />
                  <Select
                    label="Priorità"
                    values={priorities}
                    value={v.priority}
                    onChange={change('priority')}
                  />
                </div>
                <Field
                  type="url"
                  label="Link HTTPS o allegato esterno"
                  maxLength={600}
                  value={v.url}
                  onChange={change('url')}
                />
                <div className="grid2">
                  {['start', 'end'].map((k) => (
                    <Field
                      type="datetime-local"
                      key={k}
                      label={k === 'start' ? 'Pubblica dal' : 'Scadenza'}
                      value={local(v[k])}
                      onChange={(s) => change(k)(s ? +new Date(s) : 0)}
                    />
                  ))}
                </div>
                <Check label="Fissa in evidenza" value={v.pinned} onChange={change('pinned')} />
                <Select label="Visibilità" values={visibility} value={v.status} onChange={change('status')} />
                {v.status === 'removed' && (
                  <p className="warn">Il testo sarà eliminato e resterà un segnaposto.</p>
                )}
              </>
            )}
            <button
              className="primary"
              disabled={
                !isURL(v.url) ||
                !!(v.end && v.end <= v.start) ||
                (to === 'group' && !validClass(v.audience)) ||
                !v.title.trim() ||
                !v.body.trim()
              }
            >
              Anteprima
            </button>
          </form>
        </Modal>
      )}
    </div>
  )
}
