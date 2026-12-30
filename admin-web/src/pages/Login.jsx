import { toast } from 'sonner'
import { useEffect, useState } from 'react'
import {
  CircleHelp,
  Eye,
  EyeOff,
  ArrowRight,
  ArrowLeft,
  Mail,
  LockKeyhole,
  ShieldCheck,
  LoaderCircle,
  Info,
} from 'lucide-react'
import Campus from '../assets/Campus'
import { Brand, Theme, Modal, notify } from '../components/Common'
const connect = () => import('../services/firebase')
export default function Login({ enter, reason }) {
  const [visible, show] = useState(false),
    [busy, wait] = useState(false),
    [help, open] = useState(''),
    [forgot, recover] = useState(false),
    [message, say] = useState(reason),
    [ok, success] = useState(false)
  useEffect(() => {
    if (message) notify(message, ok ? 'success' : message === reason ? 'warning' : 'error')
  }, [message, ok, reason])
  async function submit(e) {
    e.preventDefault()
    if (busy) return
    wait(true)
    say('')
    success(false)
    const data = new FormData(e.target)
    try {
      const { login, reset } = await connect()
      const email = data.get('email').trim()
      if (forgot) {
        await reset(email)
        success(true)
        say('Se l’account esiste, riceverai un link per cambiare la password. Controlla anche lo spam.')
      } else {
        const profile = await login(email, data.get('password'))
        toast.dismiss()
        enter(profile)
      }
    } catch (err) {
      try {
        say((await connect()).explain(err))
      } catch {
        say('Impossibile caricare i servizi. Controlla la rete e ricarica la pagina.')
      }
    } finally {
      wait(false)
    }
  }
  return (
    <div className="welcome">
      <header>
        <div className="bound row spread">
          <Brand />
          <nav className="row">
            <button className="quiet" onClick={() => open('Assistenza')}>
              <CircleHelp />
              Assistenza
            </button>
            <Theme />
          </nav>
        </div>
      </header>
      <main className="hero">
        <Campus />
        <div className="bound intro">
          <section className="pitch">
            <div className="eyebrow">
              <span />
              Area riservata
            </div>
            <h1>
              Portale di
              <br />
              <em>Amministrazione</em>
            </h1>
            <p>
              Gestisci utenti, classi e comunicazioni
              <br className="wide" /> dell’app Francesco Redi.
            </p>
          </section>
          <section className="signin">
            <h2>{forgot ? 'Recupera password' : 'Accedi al portale'}</h2>
            <p>
              {forgot ? 'Inserisci l’email del tuo account FRB.' : 'Usa le credenziali del tuo account FRB.'}
            </p>
            <form
              onSubmit={submit}
              onFocus={() => {
                connect().catch(() => {})
              }}
            >
              <label htmlFor="email">Indirizzo email</label>
              <div className="entry">
                <Mail />
                <input
                  id="email"
                  name="email"
                  placeholder="nome@esempio.it"
                  type="email"
                  required
                  autoComplete="username"
                  maxLength="320"
                />
              </div>
              {!forgot && (
                <>
                  <label htmlFor="password">Password</label>
                  <div className="entry">
                    <LockKeyhole />
                    <input
                      id="password"
                      name="password"
                      placeholder="Inserisci la password"
                      type={visible ? 'text' : 'password'}
                      required
                      maxLength="4096"
                      autoComplete="current-password"
                    />
                    <button
                      className="icon"
                      type="button"
                      aria-label={visible ? 'Nascondi password' : 'Mostra password'}
                      onClick={() => show(!visible)}
                    >
                      {visible ? <EyeOff /> : <Eye />}
                    </button>
                  </div>
                </>
              )}
              <button
                className="link recover"
                type="button"
                disabled={busy}
                onClick={() => {
                  recover(!forgot)
                  say('')
                  show(false)
                }}
              >
                {forgot ? (
                  <>
                    <ArrowLeft />
                    Torna all’accesso
                  </>
                ) : (
                  'Password dimenticata?'
                )}
              </button>
              {message && (
                <div role="alert" className={ok ? 'positive' : 'error'}>
                  {message}
                </div>
              )}
              <button className="primary enter" disabled={busy}>
                {busy ? (
                  <>
                    <LoaderCircle className="spin" />
                    Attendi…
                  </>
                ) : (
                  <>
                    {forgot ? 'Invia link di recupero' : 'Accedi'}
                    <ArrowRight />
                  </>
                )}
              </button>
            </form>
            <div className="secure">
              <ShieldCheck />
              <span>Accesso riservato all’amministratore</span>
            </div>
          </section>
        </div>
      </main>
      <footer>
        <div className="bound row spread">
          <span>© {new Date().getFullYear()} FRB · Francesco Redi</span>
          <div className="row">
            <button className="quiet" onClick={() => open('Privacy e sicurezza')}>
              <Info />
              Privacy e sicurezza
            </button>
            <span>Versione 1.2.0</span>
          </div>
        </div>
      </footer>
      {help && (
        <Modal title={help} close={() => open('')}>
          {help === 'Assistenza' ? (
            <>
              <p>
                Usa l’email verificata del proprietario FRB e la stessa password dell’app. Studenti, docenti e
                rappresentanti accedono dall’app iOS.
              </p>
              <p>
                Se hai dimenticato la password, richiedi il link dalla pagina di accesso. Per un blocco del
                proprietario, controlla il profilo e l’identità dalla console del progetto Firebase.
              </p>
            </>
          ) : (
            <>
              <p>
                L’accesso usa Firebase Authentication e Cloud Firestore per verificare l’identità e le
                autorizzazioni. Le credenziali di sessione restano in memoria, il tema viene salvato in questo
                browser.
              </p>
              <p>
                La sessione termina dopo 15 minuti di inattività. Su un dispositivo condiviso evita di salvare
                la password, esci dopo l’uso e rimuovi le esportazioni.
              </p>
            </>
          )}
        </Modal>
      )}
    </div>
  )
}
