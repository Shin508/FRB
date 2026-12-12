const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const { createHash, randomUUID } = require('node:crypto');
const path = require('node:path');

const source = fs.readFileSync(path.join(__dirname, '../notifications/apps-script/Code.gs'), 'utf8');
const feed = 'https://www.isfrancescoredi.edu.it/circolare/feed/';

function response(status, data) {
  return { getResponseCode: () => status, getContentText: () => JSON.stringify(data) };
}

function setup() {
  const props = new Map();
  const state = {
    getProperty: key => props.get(key) ?? null,
    setProperty: (key, value) => props.set(key, value),
    getProperties: () => Object.fromEntries(props),
    setProperties: changes => Object.entries(changes).forEach(([key, value]) => props.set(key, value)),
    deleteProperty: key => props.delete(key)
  };
  const triggers = new Set();
  const sent = [];
  const scriptProps = new Map();
  const api = {
    feedPages: [[10, 9]],
    history: cursor => response(200, { historyId: cursor }),
    profile: '100',
    ntfy: () => response(200, { id: 'delivered' })
  };
  const ctx = vm.createContext({
    console: { log() {}, error() {} },
    PropertiesService: { getUserProperties: () => state, getScriptProperties: () => ({ getProperty: key => scriptProps.get(key), setProperty: (key, value) => scriptProps.set(key, value), deleteProperty: key => scriptProps.delete(key) }) },
    LockService: { getUserLock: () => ({ waitLock() {}, releaseLock() {} }) },
    Utilities: {
      getUuid: randomUUID, DigestAlgorithm: { SHA_256: 'sha256' }, sleep() {},
      computeDigest: (algo, text) => createHash(algo).update(text).digest(),
      base64EncodeWebSafe: bytes => bytes.toString('base64url')
    },
    ScriptApp: {
      getOAuthToken: () => 'google-test-token',
      getProjectTriggers: () => [...triggers],
      newTrigger: name => ({ timeBased: () => ({ everyMinutes: minutes => ({
        create() {
          assert.equal(minutes, name === 'controllaPostaStefy' ? 1 : 5);
          triggers.add({ getHandlerFunction: () => name });
        }
      }) }) }),
      deleteTrigger: trigger => triggers.delete(trigger)
    },
    Gmail: { Users: {
      getProfile: () => ({ historyId: api.profile }),
      Messages: { list: (_, options) => api.messages(options) }
    } },
    XmlService: { parse(text) {
      const entries = JSON.parse(text).map(n => ({
        getChildText: key => key === 'link' ? 'https://www.isfrancescoredi.edu.it/circolare/' + n + '/' : 'Circolare ' + n
      }));
      return { getRootElement: () => ({ getChild: () => ({ getChildren: () => entries }) }) };
    } },
    UrlFetchApp: { fetch(url, options) {
      if (url.startsWith(feed)) {
        const page = Number(new URL(url).searchParams.get('paged') || 1);
        const items = api.feedPages[page - 1];
        return items ? response(200, items) : response(404, {});
      }
      if (url.startsWith('https://gmail.googleapis.com/')) {
        assert.equal(options.headers.Authorization, 'Bearer google-test-token');
        const query = new URL(url).searchParams;
        assert.equal(query.get('labelId'), 'INBOX');
        assert.equal(query.get('historyTypes'), 'messageAdded');
        return api.history(query.get('startHistoryId'), query.get('pageToken'));
      }
      if (url === 'https://api.day.app/push') return api.bark(JSON.parse(options.payload));
      assert.equal(url, 'https://ntfy.sh/');
      assert.equal(options.headers, undefined);
      const notice = JSON.parse(options.payload);
      const result = api.ntfy(notice);
      if (result.getResponseCode() === 200) sent.push(notice);
      return result;
    } }
  });
  vm.runInContext(source, ctx);
  return { ctx, state, api, triggers, sent, scriptProps };
}

test('ntfy topic stays out of execution logs and is removed on disconnect', () => {
  const { ctx, state, scriptProps } = setup();
  const logs = [];
  ctx.console.log = text => logs.push(text);
  ctx.attivaFRB();
  const topic = state.getProperty('topic');
  assert.equal(scriptProps.get('NTFY_TOPIC'), topic);
  assert.ok(logs.every(text => !text.includes(topic)));
  ctx.disattivaFRB();
  assert.ok(!scriptProps.has('NTFY_TOPIC'));
});

function additions(historyId, messages, nextPageToken) {
  return response(200, { historyId, nextPageToken, history: [{
    messagesAdded: messages.map(([id, labelIds]) => ({ message: { id, labelIds } }))
  }] });
}

test('installation is quiet and repeatable, test delivery and removal use the paired topic', () => {
  const { ctx, triggers, sent, state } = setup();
  ctx.attivaFRB();
  const topic = state.getProperty('topic');
  ctx.attivaFRB();
  assert.equal(triggers.size, 2);
  assert.equal(state.getProperty('topic'), topic);
  assert.equal(sent.length, 0);
  ctx.provaFRB();
  assert.equal(sent[0].topic, topic);
  assert.equal(sent[0].click, 'stefy://oggi');
  triggers.add({ getHandlerFunction: () => 'altro' });
  ctx.disattivaFRB();
  assert.deepEqual([...triggers].map(t => t.getHandlerFunction()), ['altro']);
  assert.throws(() => ctx.provaFRB(), /attivaFRB/);
  ctx.controllaStefy();
  assert.equal(sent.length, 1);
});

test('new mail and multi-page circulars arrive once without a running iPhone client', () => {
  const { ctx, api, sent } = setup();
  ctx.attivaFRB();
  api.feedPages = [[13, 12], [12, 11], [10, 9]];
  api.history = (cursor, page) => {
    if (cursor === '102') return response(200, { historyId: cursor });
    if (page) return additions('102', [['a', ['INBOX']], ['b', ['INBOX']]]);
    return additions('102', [['a', ['INBOX']], ['outgoing', ['SENT']]], 'page2');
  };
  ctx.controllaStefy();
  assert.deepEqual(sent.map(n => [n.title, n.message, n.click]), [
    ['Francesco Redi · Gmail', 'Hai 2 nuove email.', 'stefy://gmail'],
    ['Francesco Redi · 3 nuove circolari', 'Circolare 13', 'stefy://circolari']
  ]);
  ctx.controllaStefy();
  assert.equal(sent.length, 2);
});

test('a failed delivery retries the same source while the other can advance', () => {
  for (const failed of ['stefy://circolari', 'stefy://gmail']) {
    const { ctx, state, api, sent } = setup();
    ctx.attivaFRB();
    api.feedPages = [[11, 10]];
    api.history = cursor => cursor === '100' ? additions('101', [['a', ['INBOX']]]) : response(200, { historyId: cursor });
    const stateKey = failed.endsWith('gmail') ? 'gmail' : 'circolari';
    const original = state.getProperty(stateKey);
    api.ntfy = n => n.click === failed ? response(429, {}) : response(200, { id: 'ok' });
    assert.throws(() => ctx.controllaStefy(), /429/);
    if (failed.endsWith('gmail')) assert.equal(JSON.parse(state.getProperty(stateKey)).pending, 1);
    else assert.equal(state.getProperty(stateKey), original);
    assert.equal(sent.length, 1);
    api.ntfy = () => response(200, { id: 'ok' });
    ctx.controllaStefy();
    assert.equal(sent.length, 2);
    assert.equal(sent[1].click, failed);
    ctx.controllaStefy();
    assert.equal(sent.length, 2);
  }
});

test('expired Gmail history recovers inbox arrivals across pages using the saved timestamp', () => {
  const { ctx, state, api, sent } = setup();
  ctx.attivaFRB();
  const checked = JSON.parse(state.getProperty('gmail')).checked;
  api.profile = '300';
  api.history = () => response(404, {});
  api.messages = options => {
    assert.equal(options.q, 'after:' + checked);
    assert.deepEqual([...options.labelIds], ['INBOX']);
    return options.pageToken ? { messages: [{ id: 'b' }] } : { messages: [{ id: 'a' }], nextPageToken: '2' };
  };
  ctx.controllaStefy();
  assert.equal(sent.length, 1);
  assert.equal(sent[0].message, 'Hai 2 nuove email.');
  assert.equal(JSON.parse(state.getProperty('gmail')).cursor, '300');
});

test('an empty school feed cannot erase the baseline or block mail', () => {
  const { ctx, state, api, sent } = setup();
  ctx.attivaFRB();
  const baseline = state.getProperty('circolari');
  api.feedPages = [[]];
  api.history = () => additions('101', [['a', ['INBOX']]]);
  assert.throws(() => ctx.controllaStefy(), /Feed della scuola vuoto/);
  assert.equal(state.getProperty('circolari'), baseline);
  assert.deepEqual(sent.map(n => n.click), ['stefy://gmail']);
});

test('one-minute inbox poll detects a late inbox label and does not repeat mail across either trigger', () => {
  const { ctx, state, api, sent } = setup();
  ctx.attivaFRB();
  const old = JSON.parse(state.getProperty('gmail'));
  state.setProperty('gmail', JSON.stringify({ cursor: old.cursor, checked: old.checked }));
  api.history = () => additions('102', [['early', ['INBOX']], ['late', []]]);
  api.messages = () => ({ messages: [{ id: 'early' }, { id: 'late' }] });
  ctx.controllaStefy();
  ctx.controllaPostaStefy();
  ctx.controllaPostaStefy();
  ctx.controllaStefy();
  assert.deepEqual(sent.map(n => n.message), ['Hai una nuova email.', 'Hai una nuova email.']);
});

test('a queued notice survives both an archived message and a subsequent Gmail outage', () => {
  const { ctx, state, api, sent } = setup();
  ctx.attivaFRB();
  api.messages = () => ({ messages: [{ id: 'a' }, { id: 'b' }] });
  api.ntfy = () => response(503, {});
  assert.throws(() => ctx.controllaPostaStefy(), /503/);
  assert.equal(JSON.parse(state.getProperty('gmail')).pending, 2);
  api.messages = () => { throw new Error('Gmail offline'); };
  api.ntfy = () => response(200, { id: 'accepted' });
  assert.throws(() => ctx.controllaPostaStefy(), /Gmail offline/);
  assert.deepEqual(sent.map(n => n.message), ['Hai 2 nuove email.']);
  api.messages = () => ({});
  ctx.controllaPostaStefy();
  assert.equal(sent.length, 1);
});

test('switching to Bark delivers a queued email and a circular without sending mail contents or the ntfy topic', () => {
  const { ctx, state, api, scriptProps, sent } = setup();
  ctx.attivaFRB();
  api.messages = () => ({ messages: [{ id: 'private-id' }] });
  api.ntfy = () => response(429, {});
  assert.throws(() => ctx.controllaPostaStefy(), /429/);
  scriptProps.set('BARK_DEVICE_KEY', 'https://api.day.app/phone-key/example?group=demo');
  const requests = [];
  api.bark = payload => { requests.push(payload); return response(200, { code: 200 }); };
  api.feedPages = [[11, 10]];
  ctx.controllaStefy();
  ctx.controllaPostaStefy();
  assert.deepEqual(requests.map(p => [p.url, p.body]), [
    ['stefy://gmail', 'Hai una nuova email.'], ['stefy://circolari', 'Circolare 11']
  ]);
  assert.ok(requests.every(p => p.device_key === 'phone-key' && !p.topic));
  assert.equal(sent.length, 0);
  assert.equal(JSON.parse(state.getProperty('gmail')).pending, 0);
});

test('an invalid Bark setting or a rejected Bark receipt cannot discard the queue', () => {
  const { ctx, state, api, scriptProps } = setup();
  ctx.attivaFRB();
  api.messages = () => ({ messages: [{ id: 'a' }] });
  scriptProps.set('BARK_DEVICE_KEY', 'https://example.org/key');
  assert.throws(() => ctx.controllaPostaStefy(), /BARK_DEVICE_KEY/);
  scriptProps.set('BARK_DEVICE_KEY', 'phone-key');
  api.bark = () => response(200, { code: 400 });
  assert.throws(() => ctx.controllaPostaStefy(), /Bark/);
  assert.equal(JSON.parse(state.getProperty('gmail')).pending, 1);
});
