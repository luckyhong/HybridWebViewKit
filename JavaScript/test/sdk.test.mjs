// Tests the shipped SDK file (not the source) in an isolated context with a fake transport.
// Protocol fixtures are shared with the Swift tests in Tests/HybridWebCoreTests.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const sdkSource = readFileSync(
  new URL('../../Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js', import.meta.url),
  'utf8'
);
const fixtures = JSON.parse(
  readFileSync(new URL('../../Tests/HybridWebCoreTests/Fixtures/BridgeProtocol/inbound.json', import.meta.url), 'utf8')
);

const ok = (id, result) => JSON.stringify({ id, ok: true, result });
const fail = (id, code, message = '') => JSON.stringify({ id, ok: false, error: { code, message } });
// Values created inside the sandbox have their own prototypes; compare plain copies.
const plain = (value) => JSON.parse(JSON.stringify(value));
const tick = () => new Promise((resolve) => setTimeout(resolve, 0));

const grant = { version: '1.0', methods: ['test.echo', 'ui.toast'], events: ['test.changed'] };

/** Native side answering handshakes with `grant` and echoing request parameters. */
function echoNative(message) {
  return message.type === 'handshake' ? ok(message.id, grant) : ok(message.id, message.params ?? null);
}

function install({ native = echoNative, available = true, options, timers = {} } = {}) {
  const sent = [];
  const pageListeners = {};
  const window = {
    addEventListener(type, listener) {
      (pageListeners[type] ||= []).push(listener);
    },
  };
  if (available) {
    window.webkit = {
      messageHandlers: {
        hybridWebBridge: {
          postMessage(text) {
            const message = JSON.parse(text);
            sent.push(message);
            return Promise.resolve().then(() => native(message));
          },
        },
      },
    };
  }
  const context = vm.createContext({
    window,
    setTimeout: timers.setTimeout ?? setTimeout,
    clearTimeout: timers.clearTimeout ?? clearTimeout,
  });
  const source = options ? sdkSource.replace('/*@HYBRIDWEB_OPTIONS@*/{}', JSON.stringify(options)) : sdkSource;
  vm.runInContext(source, context);
  return {
    window,
    HybridWeb: window.HybridWeb,
    sent,
    run: (code) => vm.runInContext(code, context),
    fire: (type, event) => (pageListeners[type] || []).forEach((listener) => listener(event)),
    receive: (message) => window.__hybridWebBridgeReceive(JSON.stringify(message)),
  };
}

test('banner records the SDK and protocol version', () => {
  assert.match(sdkSource.split('\n')[0], /HybridWeb bridge SDK 1\.0\.0 \| protocol=1\.0 \| source-sha256=[0-9a-f]{64}/);
});

test('shakes hands on install with the supported versions', async () => {
  const page = install();
  const info = await page.HybridWeb.ready();
  assert.deepEqual(plain(info), { version: '1.0', methods: ['test.echo', 'ui.toast'], events: ['test.changed'] });
  assert.equal(page.sent.length, 1);
  const handshake = page.sent[0];
  assert.equal(handshake.type, 'handshake');
  assert.deepEqual(plain(handshake.versions), ['1.0']);
  assert.equal(handshake.sdkVersion, '1.0.0');
  assert.equal(page.HybridWeb.has('test.echo'), true);
  assert.equal(page.HybridWeb.has('test.other'), false);
});

test('generated messages match the valid protocol fixtures', async () => {
  const idPattern = /^[A-Za-z0-9_-]{1,64}$/;
  for (const fixture of fixtures.valid) {
    const expected = fixture.expect;
    if (expected.type === 'handshake') {
      const page = install();
      await page.HybridWeb.ready();
      assert.match(page.sent[0].id, idPattern, fixture.name);
      continue;
    }
    const page = install();
    const method = `${expected.namespace}.${expected.method}`;
    await page.HybridWeb.call(method, expected.params === null ? undefined : expected.params);
    const request = page.sent.find((message) => message.type === 'request');
    assert.equal(request.method, method, fixture.name);
    assert.match(request.id, idPattern, fixture.name);
    assert.deepEqual(plain(request.params ?? null), expected.params, fixture.name);
  }
});

test('invalid method names from the fixtures are rejected before posting', async () => {
  const invalidMethods = fixtures.invalid
    .map((fixture) => {
      try {
        return JSON.parse(fixture.raw);
      } catch {
        return null;
      }
    })
    .filter((message) => message && message.type === 'request' && typeof message.method === 'string')
    .map((message) => message.method)
    .filter((method) => ['toast', 'a.b.c', 'UI.toast', '__proto__.x'].includes(method));
  assert.equal(invalidMethods.length, 4);
  const page = install();
  await page.HybridWeb.ready();
  for (const method of invalidMethods) {
    await assert.rejects(page.HybridWeb.call(method), (error) => error.code === 'invalid_params', method);
  }
  assert.equal(page.sent.filter((message) => message.type === 'request').length, 0);
});

test('replies from the outbound fixtures resolve and reject as documented', async () => {
  const byName = Object.fromEntries(fixtures.outbound.map((fixture) => [fixture.name, fixture.wire]));
  const success = install({
    native: (message) =>
      message.type === 'handshake' ? ok(message.id, grant) : JSON.stringify({ ...byName['success response'], id: message.id }),
  });
  assert.deepEqual(plain(await success.HybridWeb.call('test.echo')), byName['success response'].result);

  const failure = install({
    native: (message) =>
      message.type === 'handshake' ? ok(message.id, grant) : JSON.stringify({ ...byName['failure response'], id: message.id }),
  });
  await assert.rejects(failure.HybridWeb.call('test.echo'), (error) => {
    assert.equal(error.name, 'HybridWebError');
    assert.equal(error.code, byName['failure response'].error.code);
    assert.ok(error instanceof failure.HybridWeb.HybridWebError);
    return true;
  });

  const events = install({ native: (message) => ok(message.id, { ...grant, events: ['app.visibility'] }) });
  await events.HybridWeb.ready();
  const received = [];
  events.HybridWeb.on('app.visibility', (data) => received.push(plain(data)));
  events.receive(byName.event);
  assert.deepEqual(received, [byName.event.data]);
});

test('outside the app every call rejects with unsupported', async () => {
  const page = install({ available: false });
  assert.equal(page.HybridWeb.isAvailable, false);
  await assert.rejects(page.HybridWeb.ready(), (error) => error.code === 'unsupported');
  await assert.rejects(page.HybridWeb.call('test.echo'), (error) => error.code === 'unsupported');
  assert.equal(page.window.__hybridWebBridgeReceive, undefined);
});

test('a lost handshake is repeated once and the call retried', async () => {
  let requests = 0;
  const page = install({
    native: (message) => {
      if (message.type === 'handshake') return ok(message.id, grant);
      requests += 1;
      return requests === 1 ? fail(message.id, 'handshake_required') : ok(message.id, 'done');
    },
  });
  assert.equal(await page.HybridWeb.call('test.echo'), 'done');
  assert.deepEqual(
    page.sent.map((message) => message.type),
    ['handshake', 'request', 'handshake', 'request']
  );
});

test('a failed handshake rejects calls and is retried by the next call', async () => {
  let handshakes = 0;
  const page = install({
    native: (message) => {
      if (message.type !== 'handshake') return ok(message.id, 'done');
      handshakes += 1;
      return handshakes <= 1 ? fail(message.id, 'not_authorized') : ok(message.id, grant);
    },
  });
  // The first call shares the handshake started on install.
  await assert.rejects(page.HybridWeb.call('test.echo'), (error) => error.code === 'not_authorized');
  assert.equal(await page.HybridWeb.call('test.echo'), 'done');
  assert.equal(handshakes, 2);
});

test('calls and handshakes time out', async () => {
  const silent = install({ native: (message) => (message.type === 'handshake' ? ok(message.id, grant) : new Promise(() => {})) });
  await assert.rejects(silent.HybridWeb.call('test.echo', null, { timeout: 20 }), (error) => error.code === 'timeout');

  const noHandshake = install({ native: () => new Promise(() => {}), options: { handshakeTimeout: 20 } });
  await assert.rejects(noHandshake.HybridWeb.ready(), (error) => error.code === 'timeout');
});

test('events reach listeners only after the handshake granted them', async () => {
  const page = install();
  const received = [];
  page.HybridWeb.on('test.changed', (data) => received.push(plain(data)));
  page.receive({ type: 'event', name: 'test.changed', data: 'early' });
  await page.HybridWeb.ready();
  page.receive({ type: 'event', name: 'test.changed', data: { value: 1 } });
  page.receive({ type: 'event', name: 'test.undeclared', data: 2 });
  page.window.__hybridWebBridgeReceive('not json');
  assert.deepEqual(received, [{ value: 1 }]);
});

test('a throwing listener does not stop the others, and off removes listeners', async () => {
  const deferred = [];
  const page = install({ timers: { setTimeout: (fn) => deferred.push(fn), clearTimeout() {} } });
  // The fake timers never fire handshake timeouts; answer the handshake directly.
  await page.HybridWeb.ready();
  const received = [];
  page.HybridWeb.on('test.changed', () => {
    throw new Error('listener failure');
  });
  const second = (data) => received.push(data);
  const unsubscribe = page.HybridWeb.on('test.changed', second);
  page.receive({ type: 'event', name: 'test.changed', data: 1 });
  assert.deepEqual(received, [1]);
  assert.equal(deferred.filter((fn) => fn.toString().includes('throw error')).length, 1);
  unsubscribe();
  page.receive({ type: 'event', name: 'test.changed', data: 2 });
  assert.deepEqual(received, [1]);
});

test('a page restored from the back-forward cache shakes hands again', async () => {
  const page = install();
  await page.HybridWeb.ready();
  page.fire('pageshow', { persisted: false });
  page.fire('pageshow', { persisted: true });
  await tick();
  await page.HybridWeb.ready();
  assert.deepEqual(page.sent.map((message) => message.type), ['handshake', 'handshake']);
});

test('parameters that are not JSON are rejected without posting', async () => {
  const page = install();
  await page.HybridWeb.ready();
  const cyclic = {};
  cyclic.self = cyclic;
  await assert.rejects(page.HybridWeb.call('test.echo', cyclic), (error) => error.code === 'invalid_params');
  await assert.rejects(page.HybridWeb.call('test.echo', { n: 10n }), (error) => error.code === 'invalid_params');
  assert.equal(page.sent.length, 1);
});

test('the API is frozen and a second copy keeps the first', () => {
  const page = install();
  const first = page.HybridWeb;
  assert.equal(Object.isFrozen(first), true);
  page.run(sdkSource);
  assert.equal(page.window.HybridWeb, first);
  page.run('window.HybridWeb = null;');
  assert.equal(page.window.HybridWeb, first);
  assert.throws(() => page.run('"use strict"; window.__hybridWebBridgeReceive = null;'));
});

test('malformed replies become internal errors', async () => {
  const page = install({ native: (message) => (message.type === 'handshake' ? ok(message.id, grant) : 'garbage') });
  await assert.rejects(page.HybridWeb.call('test.echo'), (error) => error.code === 'internal_error');
});
