import { createRoot } from 'react-dom/client'
import { lazy, Suspense, useState } from 'react'
import Login from './pages/Login'
import { Loading, Notifications } from './components/Common'

import './styles/layout.css'
const Portal = lazy(() => import('./pages/Portal'))
try {
  document.documentElement.dataset.theme = localStorage.getItem('frb.theme') || 'light'
} catch {}
function App() {
  const [profile, enter] = useState(null)
  if (
    self !== top ||
    !window.isSecureContext ||
    (location.protocol !== 'https:' && !['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname))
  )
    return <p>Apri il portale direttamente tramite HTTPS.</p>
  return profile ? (
    <Suspense fallback={<Loading />}>
      <Portal profile={profile} />
    </Suspense>
  ) : (
    <Login
      enter={enter}
      reason={location.hash === '#scaduta' ? 'Sessione terminata. Accedi nuovamente.' : ''}
    />
  )
}
createRoot(document.getElementById('root')).render(
  <>
    <App />
    <Notifications />
  </>,
)
