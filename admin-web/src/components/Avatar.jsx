import { useEffect, useRef, useState } from 'react'
import { onSnapshot } from 'firebase/firestore'
import { ref } from '../services/store'
import { initials } from '../utils/model'

// Inspect the JPEG frame before handing the bytes to the browser decoder.
function source(jpeg) {
  const b = jpeg?.toUint8Array?.()
  if (!b || b.length < 128 || b.length > 65536 || b[0] !== 255 || b[1] !== 216) return null
  const word = (i) => 256 * b[i] + b[i + 1]
  for (let i = 2; i + 9 < b.length && b[i] === 255; ) {
    const tag = b[i + 1], size = word(i + 2)
    if (size < 2 || i + 2 + size > b.length || tag === 218) return null
    if (tag === 192 || tag === 194) {
      const side = word(i + 5)
      return side > 0 && side <= 512 && side === word(i + 7) ? 'data:image/jpeg;base64,' + jpeg.toBase64() : null
    }
    i += size + 2
  }
  return null
}

export default function Avatar({ user, onClick, title }) {
  const node = useRef(null)
  const [photo, setPhoto] = useState(null)
  const uid = user.id
  useEffect(() => {
    if (!uid || uid.includes('/')) return
    let stop
    const observer = new IntersectionObserver(([entry]) => {
      if (entry.isIntersecting && !stop) {
        stop = onSnapshot(
          ref('profilePhotos', uid),
          { includeMetadataChanges: true },
          (snap) => {
            if (!snap.metadata.fromCache && !snap.metadata.hasPendingWrites)
              setPhoto({ uid, src: source(snap.data()?.jpeg) })
          },
          () => setPhoto(null),
        )
      } else if (!entry.isIntersecting && stop) {
        stop()
        stop = null
        setPhoto(null)
      }
    }, { rootMargin: '100px' })
    observer.observe(node.current)
    return () => {
      observer.disconnect()
      stop?.()
    }
  }, [uid])
  const Tag = onClick ? 'button' : 'span'
  return (
    <Tag className="avatar" ref={node} onClick={onClick} title={title} aria-label={title} aria-hidden={!onClick}>
      {photo?.uid === uid && photo.src ? (
        <img src={photo.src} alt="" onError={() => setPhoto(null)} />
      ) : initials(user) || '•'}
    </Tag>
  )
}
