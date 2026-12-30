import { useState } from 'react'
import { orderBy } from 'firebase/firestore'
import { usePortal, useLoad } from '../components/Session'
import { saveRecord, pages, history } from '../services/store'
import { topics, priorities, stages, date } from '../utils/model'
import { Select, Field, Empty, Modal } from '../components/Common'
import Avatar from '../components/Avatar'
function Editor({ item, close }) {
  const { ask, go } = usePortal()
  const [status, state] = useState(item.status),
    [priority, rank] = useState(item.priority),
    [reply, answer] = useState(''),
    [note, write] = useState('')
  const [data, loading] = useLoad(() =>
    Promise.all(['replies', 'privateNotes'].map((path) => history(path, 'ticket', item.id))),
  )
  return (
    <Modal title={item.topic} close={close}>
      <form
        className="stack"
        onSubmit={(e) => {
          e.preventDefault()
          ask(
            'Aggiorna segnalazione',
            <p>
              {status} · {priority}
              <br />
              {reply}
              <br />
              {note ? 'È inclusa una nota privata.' : ''}
            </p>,
            async () => {
              await saveRecord('ticket', item, { status, priority, reply }, note)
              close()
            },
          )
        }}
      >
        <button className="link" type="button" onClick={() => go('account', { uid: item.uid })}>
          <Avatar user={{ id: item.uid }} /> Profilo · {item.uid}
        </button>
        <p className="multiline">{item.body}</p>
        {item.topic === 'Cancellazione' && (
          <p className="warn">
            Verifica l’identità e apri il profilo per gestire l’eliminazione. Controlla i dati interessati
            prima di procedere.
          </p>
        )}
        <div className="grid2">
          <Select label="Stato" value={status} values={stages} onChange={state} />
          <Select label="Priorità" values={priorities} value={priority} onChange={rank} />
        </div>
        <Field label="Risposta all’utente" area maxLength={2000} value={reply} onChange={answer} />
        <Field
          label="Nota privata · solo amministratore"
          area
          maxLength={2000}
          value={note}
          onChange={write}
        />
        <button className="primary">Salva e rispondi</button>
        {data
          ? data.map((rows, i) => (
              <details key={i}>
                <summary>
                  {i ? 'Note private' : 'Cronologia risposte'} · {rows.length}
                </summary>
                {rows.map((x) => (
                  <p className="multiline" key={x.id}>
                    {date(x.created)} · {x.status} {x.body}
                  </p>
                ))}
              </details>
            ))
          : loading}
      </form>
    </Modal>
  )
}
export default function Tickets() {
  const { page, advanced } = usePortal()
  const [topic, choose] = useState(''),
    [state, filter] = useState(page.filters?.open ? 'open' : ''),
    [item, edit] = useState(null)
  const [data, loading] = useLoad(() => (advanced ? pages('tickets', orderBy('updated', 'desc')) : []))
  if (!data) return loading
  const rows = data.filter(
    (x) =>
      (!page.filters?.ticket || x.id === page.filters.ticket) &&
      (!topic || x.topic === topic) &&
      (!state || (state === 'open' ? stages.indexOf(x.status) < 4 : x.status === state)),
  )
  return (
    <section className="panel stack">
      <div className="grid2">
        <Select label="Categoria" value={topic} values={topics} all="Tutte" onChange={choose} />
        <Select
          label="Stato"
          value={state}
          values={{ open: 'Aperte', ...Object.fromEntries(stages.map((s) => [s, s])) }}
          all="Tutti"
          onChange={filter}
        />
      </div>
      {!rows.length && <Empty />}
      {rows.map((t) => (
        <button className="row spread wrap" key={t.id} onClick={() => edit(t)}>
          <span>
            {t.topic} · {t.priority}
          </span>
          <small>{date(t.updated)}</small>
          <span>{t.status}</span>
        </button>
      ))}
      {item && <Editor item={item} close={() => edit(null)} />}
    </section>
  )
}
