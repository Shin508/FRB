import { Toaster, toast } from 'sonner'
import { createPortal } from 'react-dom'
import { useEffect, useRef, useState } from 'react'
import { Moon, Sun, X, LoaderCircle } from 'lucide-react'
export function notify(message, type = 'success') {
  const title = {
    success: 'Fatto',
    error: 'Operazione non riuscita',
    warning: 'Attenzione',
    info: 'Informazione',
  }
  toast[type](title[type], {
    id: type + message,
    description: message,
    duration: type === 'error' ? 8500 : 4800,
  })
}
// Native modal dialogs make the rest of the document inert, including live regions.
export function Notifications() {
  const [host] = useState(() => document.createElement('div'))
  const [theme, setTheme] = useState(document.documentElement.dataset.theme)
  useEffect(() => {
    function relocate() {
      const parent = [...document.querySelectorAll('dialog[open]')].at(-1) || document.body
      if (host.parentNode !== parent) parent.appendChild(host)
      setTheme(document.documentElement.dataset.theme)
    }
    const observer = new MutationObserver(relocate)
    observer.observe(document.documentElement, {
      subtree: true,
      childList: true,
      attributeFilter: ['open', 'data-theme'],
    })
    relocate()
    return () => {
      observer.disconnect()
      host.remove()
    }
  }, [host])
  return createPortal(
    <Toaster
      theme={theme}
      richColors
      closeButton
      position="bottom-right"
      visibleToasts={3}
      containerAriaLabel="Notifiche"
      toastOptions={{ closeButtonAriaLabel: 'Chiudi notifica' }}
    />,
    host,
  )
}
export function Theme() {
  const [dark, setDark] = useState(document.documentElement.dataset.theme === 'dark')
  function toggle() {
    const theme = dark ? 'light' : 'dark'
    setDark(!dark)
    document.documentElement.dataset.theme = theme
    try {
      localStorage.setItem('frb.theme', theme)
    } catch {}
  }
  return (
    <button
      className="icon"
      title={dark ? 'Tema chiaro' : 'Tema scuro'}
      aria-label={dark ? 'Tema chiaro' : 'Tema scuro'}
      onClick={toggle}
    >
      {dark ? <Sun /> : <Moon />}
    </button>
  )
}
export function Brand() {
  return (
    <div className="brand">
      <img width="46" height="46" src="./mark.svg" alt="" />
      <b>FRB</b>
      <span>Francesco Redi</span>
    </div>
  )
}
export function Modal({ title, children, close, danger = false, busy = false }) {
  const ref = useRef()
  useEffect(() => {
    const d = ref.current
    d.showModal()
    return () => d.close()
  }, [])
  return (
    <dialog
      className={danger ? 'danger-modal' : undefined}
      aria-label={title}
      ref={ref}
      onCancel={(e) => {
        e.preventDefault()
        close()
      }}
    >
      <div className="row spread">
        <h2>{title}</h2>
        <button aria-label="Chiudi" disabled={busy} className="icon" onClick={close}>
          <X />
        </button>
      </div>
      {children}
    </dialog>
  )
}
export function Loading() {
  return (
    <p role="status" className="row">
      <LoaderCircle className="spin" />
      Caricamento…
    </p>
  )
}
export function Select({ label, values, value, onChange, all, required = false }) {
  return (
    <label>
      {label}
      <select aria-label={label} required={required} value={value} onChange={(e) => onChange(e.target.value)}>
        {all && <option value="">{all}</option>}
        {Object.entries(Array.isArray(values) ? Object.fromEntries(values.map((v) => [v, v])) : values).map(
          ([v, l]) => (
            <option key={v} value={v}>
              {l}
            </option>
          ),
        )}
      </select>
    </label>
  )
}
export function Field({ label, value, onChange, area, ...props }) {
  const Input = area ? 'textarea' : 'input'
  return (
    <label>
      {label}
      <Input value={value ?? ''} onChange={(e) => onChange(e.target.value)} {...props} />
    </label>
  )
}
export function Check({ label, value, onChange }) {
  return (
    <label className="row">
      <input type="checkbox" checked={!!value} onChange={(e) => onChange(e.target.checked)} />
      {label}
    </label>
  )
}
export function Empty({ children }) {
  return <p className="empty">{children || 'Nessun risultato.'}</p>
}
