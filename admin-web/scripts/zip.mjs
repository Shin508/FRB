import { readFileSync, readdirSync, writeFileSync, statSync } from 'node:fs'
import { zipSync, unzipSync } from 'fflate'
const packages = JSON.parse(readFileSync('package-lock.json', 'utf8')).packages
const licenses = new Set()
for (const [path, pkg] of Object.entries(packages)) {
  if (!path || pkg.dev) continue
  let files = []
  try {
    files = readdirSync(path).filter((x) => /^licen[cs]e(\.txt|\.md)?$|^notice(\.txt|\.md)?$/i.test(x))
  } catch {
    continue
  }
  for (const file of files)
    if (!statSync(path + '/' + file).isDirectory())
      licenses.add(
        path.split('node_modules/').at(-1) +
          ' ' +
          pkg.version +
          '\n' +
          readFileSync(path + '/' + file, 'utf8'),
      )
}
writeFileSync('dist/LICENZE.txt', [...licenses].join('\n\n'))
const entries = {}
for (const path of readdirSync('dist', { recursive: true })) {
  const file = 'dist/' + path
  if (statSync(file).isDirectory()) continue
  const bytes = readFileSync(file)
  if (
    bytes.length > 9_900_000 ||
    /\.map$|\.json$|\.env|\.plist$/.test(path) ||
    /BEGIN PRIVATE KEY|firebase-adminsdk|demo-frb|127\.0\.0\.1:9099/.test(bytes.toString())
  )
    throw Error(path)
  entries[path.replaceAll('\\', '/')] = bytes
}
const archive = zipSync(entries, { level: 9 })
const unpacked = unzipSync(archive)
const html = unpacked['index.html'] && new TextDecoder().decode(unpacked['index.html'])
if (!html || /scripts\/avvio|src\/main\.jsx|\.\/public\//.test(html)) throw Error('HTML non compilato')
for (const ext of ['js', 'css']) {
  const asset = [...html.matchAll(/(?:src|href)="\.\/(assets\/[^"]+)"/g)]
    .map((match) => match[1])
    .find((file) => file.endsWith('.' + ext))
  if (!unpacked[asset]) throw Error('Risorsa iniziale mancante: ' + ext)
}
for (const name of ['index.html', '404.html', '.htaccess', 'mark.svg', ...Object.keys(entries)])
  if (!entries[name]?.equals(unpacked[name])) throw Error(name)
if (archive.length > 9_900_000) throw Error('Archivio troppo grande')
writeFileSync('FRB-Admin-Web.zip', archive)
console.log(Object.keys(entries).length, 'file,', archive.length, 'byte')
