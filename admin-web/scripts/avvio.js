// Live Server serves the file as-is. Vite replaces this script with the React entry.
if (['127.0.0.1', 'localhost', '[::1]'].includes(location.hostname) && self === top) {
  const message = document.getElementById('avvio')
  message.textContent = 'Apertura del portale locale…'
  const page = new URL('./dist/index.html', location.href)
  fetch(page, { cache: 'no-store' })
    .then(async (response) => {
      if (!response.ok || !(await response.text()).includes('./assets/')) {
        throw Error('Build assente')
      }
      page.hash = location.hash
      location.replace(page)
    })
    .catch(() => {
      message.textContent =
        'Per creare la versione locale, esegui npm.cmd run build nel terminale del sito e ricarica la pagina.'
    })
}
