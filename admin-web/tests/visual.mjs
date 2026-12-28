import { chromium, webkit, firefox } from 'playwright'
import { preview } from 'vite'
import { mkdirSync } from 'node:fs'
import assert from 'node:assert/strict'
mkdirSync('test-results', { recursive: true })
const server = await preview({ preview: { host: '127.0.0.1', port: 4197, strictPort: true } })
try {
  for (const [name, engine, channel] of [
    ['chromium', chromium],
    ['firefox', firefox],
    ['webkit', webkit],
    ['edge', chromium, 'msedge'],
    ['chrome', chromium, 'chrome'],
    ['brave', chromium, 'brave'],
  ]) {
    let browser
    try {
      browser = await engine.launch(
        channel === 'brave'
          ? { executablePath: 'C:/Program Files/BraveSoftware/Brave-Browser/Application/brave.exe' }
          : { channel },
      )
    } catch (e) {
      if (!channel) throw e
      console.log(name, 'assente')
      continue
    }
    try {
      const page = await browser.newPage()
      page.on('pageerror', (e) => console.log(e.message))
      page.on('console', (m) => {
        if (m.type() === 'error') console.log(m.text().slice(0, 200))
      })
      await page.goto('http://127.0.0.1:4197/')
      await page.getByText('Accedi al portale').waitFor({ timeout: 8000 })
      for (const [width, height] of [
        [1440, 900],
        [1280, 720],
        [820, 1180],
        [390, 844],
        [320, 650],
      ]) {
        await page.setViewportSize({ width, height })
        await page.evaluate(() => document.fonts.ready)
        assert(await page.evaluate(() => document.documentElement.scrollWidth <= innerWidth))
        if (name === 'chromium')
          await page.screenshot({ path: 'test-results/login-' + width + '.png', fullPage: true })
      }
      await page.getByLabel('Mostra password').click()
      assert.equal(await page.locator('#password').getAttribute('type'), 'text')
      await page.getByText('Password dimenticata?').click()
      await page.getByText('Torna all’accesso').click()
      await page.getByTitle('Tema scuro').click()
      await page.getByText('Assistenza', { exact: true }).click()
      await page.locator('dialog').waitFor()
      console.log(name, 'OK')
    } finally {
      await browser.close()
    }
  }
} finally {
  await server.close()
}
