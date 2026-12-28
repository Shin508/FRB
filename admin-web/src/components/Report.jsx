import { usePortal } from './Session'
import { useState } from 'react'
import { Download } from 'lucide-react'
export default function Report({ title, filters, headers, rows, allRows, total }) {
  const { ask } = usePortal(),
    [format, set] = useState('PDF')
  return (
    <div className="row export">
      <select aria-label="Formato di esportazione" value={format} onChange={(e) => set(e.target.value)}>
        {['PDF', 'CSV', 'Excel'].map((x) => (
          <option key={x}>{x}</option>
        ))}
      </select>
      <button
        disabled={!rows.length}
        onClick={() =>
          ask(
            'Esporta in ' + format,
            <p>
              {title} · {total ?? rows.length} righe. Conserva il file in una posizione protetta. {filters}
            </p>,
            async () => {
              const { exportRows } = await import('../services/exports')
              await exportRows(format, title, filters, headers, allRows ? await allRows() : rows)
              return 'Esportazione preparata.'
            },
          )
        }
      >
        <Download />
        Esporta
      </button>
    </div>
  )
}
