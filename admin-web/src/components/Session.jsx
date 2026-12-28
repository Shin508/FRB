import { createContext, useContext, useEffect, useState } from 'react'
import { explain } from '../services/firebase'
import { Loading } from './Common'
export const Session = createContext(null)
export const usePortal = () => useContext(Session)
export function useLoad(fetch, deps = [], retain = false) {
  const { revision, synced, report } = usePortal()
  const [state, set] = useState({})
  useEffect(() => {
    let active = true
    if (!retain) set({})
    Promise.resolve()
      .then(fetch)
      .then((data) => {
        if (active) {
          set({ data })
          synced()
        }
      })
      .catch((error) => {
        if (active) {
          set({ error: explain(error) })
          report(error)
        }
      })
    return () => {
      active = false
    }
  }, [revision, ...deps])
  return [
    state.data,
    state.error ? (
      <p role="alert" className="error">
        {state.error}
      </p>
    ) : (
      <Loading />
    ),
  ]
}
