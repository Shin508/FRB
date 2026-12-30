import assert from 'node:assert/strict'
import { pathToFileURL } from 'node:url'
import { chromium } from 'playwright'
import { createServer, preview } from 'vite'

const browser = await chromium.launch()
const page = await browser.newPage()
page.setDefaultTimeout(15000)
const host = '127.0.0.1'
const errors = []
page.on('pageerror', (error) => errors.push(error.message))
async function login() {
  await page.getByRole('heading', { name: 'Accedi al portale' }).waitFor()
  await page.locator('#password').focus()
  assert(await page.locator('.brand img').evaluate((logo) => logo.naturalWidth > 0))
  assert.deepEqual(errors, [])
}

try {
  for (const file of ['index.html', 'dist/index.html']) {
    await page.goto(pathToFileURL(file).href)
    await page.getByText('Avvia FRB.cmd').waitFor()
    assert.equal(await page.locator('input').count(), 0)
  }
  console.log('OK · guida per gli HTML aperti come file')
  const server = await preview({ preview: { host, port: 4196 } })
  try {
    const url = server.resolvedUrls.local[0]
    await page.goto(url)
    await login()
    // Serve only the three source entry files, as Live Server would. All other
    // requests use the actual compiled output under a nested directory.
    for (const file of ['index.html', 'scripts/avvio.js', 'public/mark.svg']) {
      await page.route(url + 'sito/' + file, (route) => route.fulfill({ path: file }))
    }
    await page.route(url + 'sito/dist/**', (route) =>
      route.continue({ url: route.request().url().replace('/sito/dist/', '/') }),
    )
    await page.goto(url + 'sito/index.html#scaduta')
    await page.waitForURL(url + 'sito/dist/index.html#scaduta')
    await login()
    await page.locator('.signin').getByText('Sessione terminata.', { exact: false }).waitFor()
    console.log('OK · anteprima, Live Server, sottocartella e frammento')
  } finally {
    await server.close()
  }
  const dev = await createServer({ server: { host, port: 5196 } })
  try {
    await dev.listen()
    await page.goto(dev.resolvedUrls.local[0])
    await login()
    console.log('OK · sorgenti con Vite')
  } finally {
    await dev.close()
  }
} finally {
  await browser.close()
}
