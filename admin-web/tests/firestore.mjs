import { existsSync, readFileSync } from 'node:fs'

// Use the checked-out app rules both in FRB/admin-web and in the adjacent SitoFRB workspace.
const bundled = new URL('../../firestore.rules', import.meta.url)
const adjacent = new URL('../../FRB/firestore.rules', import.meta.url)
export const rules = readFileSync(existsSync(bundled) ? bundled : adjacent, 'utf8')
