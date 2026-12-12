// Progetto Apps Script personale, eseguito dall'account Gmail da monitorare.
const feedScuola = 'https://www.isfrancescoredi.edu.it/circolare/feed/';

function attivaFRB() {
  conBlocco_(state => {
    let topic = state.getProperty('topic');
    if (!topic) {
      topic = 'stefy-' + Utilities.getUuid();
      state.setProperty('topic', topic);
    }
    if (chiaveBark_()) console.log('Bark configurato. Esegui provaFRB per verificare la consegna.');
    else {
      PropertiesService.getScriptProperties().setProperty('NTFY_TOPIC', topic);
      console.log('Copia NTFY_TOPIC dalle proprietà del progetto personale. Non condividerlo.');
    }
    const installed = new Set(ScriptApp.getProjectTriggers().map(trigger => trigger.getHandlerFunction()));
    if (!installed.has('controllaStefy')) ScriptApp.newTrigger('controllaStefy').timeBased().everyMinutes(5).create();
    if (!installed.has('controllaPostaStefy')) ScriptApp.newTrigger('controllaPostaStefy').timeBased().everyMinutes(1).create();
    controllaCanali_(state, topic);
  });
}

function provaFRB() {
  const topic = PropertiesService.getUserProperties().getProperty('topic');
  if (!topic) throw new Error('Esegui prima attivaFRB.');
  pubblica_(topic, 'Francesco Redi · Prova', 'La notifica è partita da Google. Tocca per aprire Francesco Redi.', 'stefy://oggi');
}

function disattivaFRB() {
  conBlocco_(state => {
    for (const trigger of ScriptApp.getProjectTriggers()) {
      if (['controllaStefy', 'controllaPostaStefy'].includes(trigger.getHandlerFunction())) ScriptApp.deleteTrigger(trigger);
    }
    PropertiesService.getScriptProperties().deleteProperty('NTFY_TOPIC');
    for (const key of ['topic', 'circolari', 'gmail']) state.deleteProperty(key);
    for (const key of Object.keys(state.getProperties())) {
      if (key.startsWith('mailSeen.')) state.deleteProperty(key);
    }
  });
}

function controllaStefy() {
  conBlocco_(state => {
    const topic = state.getProperty('topic');
    if (topic) controllaCanali_(state, topic);
  });
}

// Il controllo breve usa direttamente l'elenco della posta in arrivo.
// La cronologia ogni cinque minuti copre anche gli arrivi archiviati fra i controlli.
function controllaPostaStefy() {
  conBlocco_(state => {
    const topic = state.getProperty('topic');
    if (topic) controllaGmail_(state, topic, true);
  });
}

function conBlocco_(work) {
  const lock = LockService.getUserLock();
  lock.waitLock(20000);
  try { work(PropertiesService.getUserProperties()); }
  finally { lock.releaseLock(); }
}

function controllaCanali_(state, topic) {
  // Gli errori di una fonte non bloccano l'altra.
  const errors = [];
  for (const [name, check] of [['Gmail', controllaGmail_], ['Circolari', controllaCircolari_]]) {
    try { check(state, topic); }
    catch (error) { errors.push(name + ' — ' + error.message); }
  }
  if (errors.length) {
    console.error(errors.join('\n'));
    throw new Error(errors.join('\n'));
  }
}

function chiaveBark_() {
  const configured = (PropertiesService.getScriptProperties().getProperty('BARK_DEVICE_KEY') || '').trim();
  if (!configured) return '';
  const key = configured.match(/^[A-Za-z0-9_-]+$/)
    || configured.match(/^https:\/\/api\.day\.app\/([A-Za-z0-9_-]+)(?:[/?#].*)?$/);
  if (!key) throw new Error('BARK_DEVICE_KEY deve contenere la chiave o un URL personale di api.day.app.');
  return key[1] || key[0];
}

function pubblica_(topic, title, message, click) {
  const key = chiaveBark_();
  const provider = key ? 'Bark' : 'ntfy';
  const url = key ? 'https://api.day.app/push' : 'https://ntfy.sh/';
  const payload = key ? { device_key: key, title, body: message, url: click, group: 'Francesco Redi' }
    : { topic, title, message, click };
  const response = UrlFetchApp.fetch(url, {
    method: 'post', contentType: 'application/json', followRedirects: false, muteHttpExceptions: true,
    payload: JSON.stringify(payload)
  });
  const status = response.getResponseCode();
  if (status !== 200) throw new Error('Invio a ' + provider + ' fallito (HTTP ' + status + ').');
  const receipt = JSON.parse(response.getContentText());
  if (key ? receipt.code !== 200 : !receipt.id) throw new Error(provider + ' non ha confermato la consegna.');
  console.log(title + ' · avviso accettato da ' + provider);
}

function paginaCircolari_(page) {
  const url = page === 1 ? feedScuola : feedScuola + '?paged=' + page;
  const response = UrlFetchApp.fetch(url, { muteHttpExceptions: true });
  const status = response.getResponseCode();
  if (status === 404 && page > 1) return [];
  if (status !== 200) throw new Error('Feed della scuola, HTTP ' + status);
  const channel = XmlService.parse(response.getContentText()).getRootElement().getChild('channel');
  if (!channel) throw new Error('Feed della scuola non riconosciuto.');
  return channel.getChildren('item').map(item => {
    const link = (item.getChildText('link') || '').trim();
    if (!/^https:\/\/www\.isfrancescoredi\.edu\.it\/circolare\/[^/?#]+\/?$/.test(link)) {
      throw new Error('Collegamento circolare non riconosciuto.');
    }
    // L'URL può essere molto lungo. Le impronte occupano spazio limitato nelle proprietà Google.
    const digest = Utilities.computeDigest(Utilities.DigestAlgorithm.SHA_256, link);
    return { id: Utilities.base64EncodeWebSafe(digest), title: (item.getChildText('title') || '').trim() };
  });
}

function controllaCircolari_(state, topic) {
  const known = new Set(JSON.parse(state.getProperty('circolari') || '[]'));
  const fresh = new Map();
  let page = 1;
  while (true) {
    const items = paginaCircolari_(page);
    if (!items.length && page === 1) throw new Error('Feed della scuola vuoto.');
    const previousCount = fresh.size;
    for (const item of items) {
      if (!known.has(item.id)) fresh.set(item.id, item.title);
    }
    if (!known.size || !items.length || items.some(item => known.has(item.id))) break;
    if (fresh.size === previousCount) throw new Error('La scuola ha ripetuto una pagina del feed.');
    page++;
    Utilities.sleep(2000);
  }
  if (!fresh.size) return;
  if (known.size) {
    const latest = fresh.values().next().value || 'Apri le circolari in Francesco Redi.';
    const title = fresh.size === 1 ? 'Francesco Redi · Nuova circolare' : 'Francesco Redi · ' + fresh.size + ' nuove circolari';
    pubblica_(topic, title, latest.slice(0, 400), 'stefy://circolari');
  }
  state.setProperty('circolari', JSON.stringify([...fresh.keys(), ...known].slice(0, 100)));
}

function controllaGmail_(state, topic, inboxOnly = false) {
  const saved = state.getProperty('gmail');
  const checked = Math.floor(Date.now() / 1000);
  if (!saved) {
    const cursor = Gmail.Users.getProfile('me', { fields: 'historyId' }).historyId;
    if (!cursor) throw new Error('Cronologia Gmail incompleta.');
    state.setProperty('gmail', JSON.stringify({ cursor, checked, started: checked, inboxChecked: checked }));
    return;
  }
  const mail = JSON.parse(saved);
  // Conserva il punto raggiunto anche quando si aggiorna un progetto già attivo.
  mail.started = mail.started || mail.checked;
  mail.inboxChecked = mail.inboxChecked || mail.checked;
  const overlap = 15 * 60;
  const ids = new Set();
  let detectionError;
  try {
    if (inboxOnly) {
      leggiPostaDa_(Math.max(mail.started, mail.inboxChecked - overlap), ids);
      mail.inboxChecked = checked;
    } else {
      const cursor = leggiCronologia_(mail, ids);
      if (!cursor) throw new Error('Cronologia Gmail incompleta.');
      mail.cursor = cursor;
      mail.checked = checked;
    }
    const props = state.getProperties();
    const changes = {};
    for (const id of ids) {
      const key = 'mailSeen.' + id;
      if (!props[key]) mail.pending = (mail.pending || 0) + 1;
      changes[key] = String(checked);
    }
    // Un unico salvataggio sotto lock collega ID già contati, coda e cursori.
    changes.gmail = JSON.stringify(mail);
    state.setProperties(changes);
    const expireBefore = Math.min(mail.checked, mail.inboxChecked - overlap);
    for (const [key, seen] of Object.entries(props)) {
      if (key.startsWith('mailSeen.') && !(key in changes) && Number(seen) < expireBefore) state.deleteProperty(key);
    }
  } catch (error) {
    detectionError = error;
    console.error('Controllo Gmail: ' + error.message);
  }
  // Anche quando Google non risponde, ritenta ciò che è già nella coda persistente.
  const queue = JSON.parse(state.getProperty('gmail'));
  if (queue.pending) {
    const message = queue.pending === 1 ? 'Hai una nuova email.' : 'Hai ' + queue.pending + ' nuove email.';
    pubblica_(topic, 'Francesco Redi · Gmail', message, 'stefy://gmail');
    queue.pending = 0;
    state.setProperty('gmail', JSON.stringify(queue));
  }
  if (detectionError) throw detectionError;
}

function leggiCronologia_(previous, ids) {
  const url = 'https://gmail.googleapis.com/gmail/v1/users/me/history?historyTypes=messageAdded&labelId=INBOX'
    + '&fields=' + encodeURIComponent('nextPageToken,historyId,history/messagesAdded/message(id,labelIds)')
    + '&startHistoryId=' + encodeURIComponent(previous.cursor);
  const token = ScriptApp.getOAuthToken();
  let pageToken, cursor;
  do {
    const response = UrlFetchApp.fetch(url + (pageToken ? '&pageToken=' + encodeURIComponent(pageToken) : ''), {
      headers: { Authorization: 'Bearer ' + token }, followRedirects: false, muteHttpExceptions: true
    });
    if (response.getResponseCode() === 404) return recuperaPosta_(previous.checked, ids);
    if (response.getResponseCode() !== 200) throw new Error('Cronologia Gmail, HTTP ' + response.getResponseCode());
    const data = JSON.parse(response.getContentText());
    for (const event of data.history || []) {
      for (const { message } of event.messagesAdded || []) {
        if (!message.labelIds || message.labelIds.includes('INBOX')) ids.add(message.id);
      }
    }
    cursor = data.historyId;
    pageToken = data.nextPageToken;
  } while (pageToken);
  return cursor;
}

// Con una cronologia scaduta, recupera gli arrivi ancora in Posta in arrivo.
function recuperaPosta_(checked, ids) {
  const cursor = Gmail.Users.getProfile('me', { fields: 'historyId' }).historyId;
  leggiPostaDa_(checked, ids);
  return cursor;
}

function leggiPostaDa_(checked, ids) {
  const query = { labelIds: ['INBOX'], q: 'after:' + checked, fields: 'nextPageToken,messages/id', maxResults: 500 };
  do {
    const listing = Gmail.Users.Messages.list('me', query);
    for (const message of listing.messages || []) ids.add(message.id);
    if (!listing.nextPageToken) return;
    query.pageToken = listing.nextPageToken;
  } while (true);
}
