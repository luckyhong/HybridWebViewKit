// Tests the browser mock together with the shipped SDK file (not the source), each in a fresh vm context.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import vm from 'node:vm';
import { readFileSync } from 'node:fs';

const mockSource = readFileSync(new URL('../mock/hybridweb-mock.js', import.meta.url), 'utf8');
const sdkSource = readFileSync(
  new URL('../../Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js', import.meta.url),
  'utf8'
);

// Values created inside the sandbox have their own prototypes; compare plain copies.
const plain = (value) => JSON.parse(JSON.stringify(value));

/**
 * A fresh page: a `vm` context with `window`, a `location` and a recording console, with the mock loaded
 * but not installed.
 */
function page({ url = 'http://localhost:8080/', webkit } = {}) {
  const location = new URL(url);
  const logs = { warn: [], info: [] };
  const window = { location };
  if (webkit) {
    window.webkit = webkit;
  }
  const context = vm.createContext({
    window,
    setTimeout,
    clearTimeout,
    console: {
      warn: (...args) => logs.warn.push(args),
      info: (...args) => logs.info.push(args),
    },
  });
  vm.runInContext(mockSource, context);
  return {
    window,
    logs,
    HybridWebMock: window.HybridWebMock,
    install: (options) => window.HybridWebMock.install(options),
    loadSdk: () => vm.runInContext(sdkSource, context),
    get HybridWeb() {
      return window.HybridWeb;
    },
  };
}

/** A page with the mock installed (with `options`) and the SDK loaded. */
function ready(options) {
  const p = page();
  const mock = p.install(options);
  p.loadSdk();
  return { ...p, mock };
}

// MARK: - Install gate

test('loading the mock file alone does nothing', () => {
  const p = page();
  p.loadSdk();
  assert.equal(p.window.webkit, undefined);
  assert.equal(p.HybridWeb.isAvailable, false);
  assert.equal(p.window.webkit, undefined);
});

test('development hosts are allowed', () => {
  for (const url of [
    'http://localhost:3000/',
    'http://127.0.0.1:3000/',
    'http://[::1]:3000/',
    'http://foo.localhost/',
    'http://app.test/',
    'file:///tmp/index.html',
  ]) {
    const p = page({ url });
    assert.equal(p.install().installed, true, url);
  }
});

test('other hosts are refused with a warning', () => {
  const p = page({ url: 'https://example.com/' });
  const mock = p.install();
  assert.equal(mock.installed, false);
  assert.equal(p.logs.warn.length, 1);
  assert.equal(p.window.webkit, undefined);
});

test('allowedHosts allows a host by exact name only', () => {
  assert.equal(page({ url: 'https://example.com/' }).install({ allowedHosts: ['example.com'] }).installed, true);
  assert.equal(page({ url: 'https://sub.example.com/' }).install({ allowedHosts: ['example.com'] }).installed, false);
  assert.equal(page({ url: 'https://example.com.invalid/' }).install({ allowedHosts: ['example.com'] }).installed, false);
});

test('a page without location is refused', () => {
  const p = page();
  delete p.window.location;
  assert.equal(p.install().installed, false);
  assert.equal(p.logs.warn.length, 1);
});

test('any webkit.messageHandlers refuses the install, even without hybridWebBridge', () => {
  const p = page({ webkit: { messageHandlers: {} } });
  const mock = p.install();
  assert.equal(mock.installed, false);
  assert.equal(p.logs.warn.length, 1);
  assert.deepEqual(Object.keys(p.window.webkit.messageHandlers), []);
  p.loadSdk();
  assert.equal(p.HybridWeb.isAvailable, false);
});

test('installing after the SDK was loaded throws', () => {
  const p = page();
  p.loadSdk();
  assert.throws(() => p.install(), /load and install the mock before the SDK/);
  assert.equal(p.window.webkit, undefined);
});

test('a second install is refused and the first controller keeps working', async () => {
  const p = page();
  const first = p.install({ methods: { 'test.echo': (params) => params } });
  const second = p.install();
  assert.equal(second.installed, false);
  assert.equal(first.installed, true);
  p.loadSdk();
  assert.deepEqual(plain(await p.HybridWeb.call('test.echo', { a: 1 })), { a: 1 });
  assert.equal(first.calls.length, 1);
});

test('the mock does not define the event receiver, the SDK does', () => {
  const p = page();
  assert.equal('__hybridWebBridgeReceive' in p.window, false);
  p.install();
  assert.equal('__hybridWebBridgeReceive' in p.window, false);
  p.loadSdk();
  assert.equal(typeof p.window.__hybridWebBridgeReceive, 'function');
  assert.equal(p.HybridWeb.isAvailable, true);
});

test('install announces itself once', () => {
  const p = page();
  p.install();
  assert.equal(p.logs.info.length, 1);
  assert.match(p.logs.info[0][0], /\[HybridWebMock\] active/);
});

// MARK: - Handshake

test('the handshake lists registered methods except denied ones, sorted', async () => {
  const p = page();
  p.install({ events: ['test.b', 'test.a'] })
    .handle('test.zeta', () => null)
    .handle('test.alpha', () => null)
    .fail('test.failing', 'rejected_by_host')
    .deny('test.denied');
  p.loadSdk();
  const info = await p.HybridWeb.ready();
  assert.deepEqual(plain(info), {
    version: '1.0',
    methods: ['test.alpha', 'test.failing', 'test.zeta'],
    events: ['test.a', 'test.b'],
  });
});

test('a native version without a common major with the SDK fails the handshake', async () => {
  const { HybridWeb } = ready({ version: '9.0' });
  await assert.rejects(HybridWeb.call('test.echo'), (error) => error.code === 'version_mismatch');
});

test('the smaller highest minor is the negotiated version', async () => {
  const { HybridWeb } = ready({ version: '1.5' });
  assert.equal((await HybridWeb.ready()).version, '1.0');
});

test('handshakeError fails the handshake with that code', async () => {
  const { HybridWeb } = ready({ handshakeError: 'not_authorized' });
  await assert.rejects(HybridWeb.ready(), (error) => error.code === 'not_authorized');
});

test('an invalid version is a programming error', () => {
  assert.throws(() => page().install({ version: 'one' }), /version/);
});

// MARK: - Reply semantics

test('denied methods answer not_authorized', async () => {
  const p = ready();
  p.mock.deny('test.secret');
  await assert.rejects(p.HybridWeb.call('test.secret'), (error) => error.code === 'not_authorized');
});

test('unregistered methods answer method_not_found', async () => {
  const { HybridWeb } = ready();
  await assert.rejects(HybridWeb.call('test.unknown'), (error) => error.code === 'method_not_found');
});

test('fail answers the configured error with message and details', async () => {
  const p = ready();
  p.mock.fail('test.nope', 'permission_denied', 'no', { a: 1 });
  await assert.rejects(p.HybridWeb.call('test.nope'), (error) => {
    assert.equal(error.code, 'permission_denied');
    assert.equal(error.message, 'no');
    assert.deepEqual(plain(error.details), { a: 1 });
    return true;
  });
});

test('HybridWebMock.error in a handler answers that code, message and details', async () => {
  const p = ready();
  p.mock.handle('test.nope', () => {
    throw p.HybridWebMock.error('permission_denied', 'no', { a: 1 });
  });
  await assert.rejects(p.HybridWeb.call('test.nope'), (error) => {
    assert.equal(error.code, 'permission_denied');
    assert.equal(error.message, 'no');
    assert.deepEqual(plain(error.details), { a: 1 });
    return true;
  });
});

test('an ordinary error answers internal_error without its message and warns', async () => {
  const p = ready();
  p.mock.handle('test.boom', () => {
    throw new Error('secret detail');
  });
  await assert.rejects(p.HybridWeb.call('test.boom'), (error) => {
    assert.equal(error.code, 'internal_error');
    assert.equal(error.message, 'internal_error');
    return true;
  });
  assert.equal(p.logs.warn.length, 1);
});

test('undefined results answer null', async () => {
  const p = ready();
  p.mock.handle('test.void', () => undefined);
  assert.equal(await p.HybridWeb.call('test.void'), null);
});

test('results are JSON-encoded and decoded', async () => {
  const p = ready();
  p.mock.handle('test.rich', () => ({ date: new Date(0), skipped: undefined, n: 1 }));
  assert.deepEqual(plain(await p.HybridWeb.call('test.rich')), { date: '1970-01-01T00:00:00.000Z', n: 1 });
});

test('results that are not JSON-encodable answer internal_error', async () => {
  const p = ready();
  p.mock.handle('test.big', () => ({ value: BigInt(1) }));
  await assert.rejects(p.HybridWeb.call('test.big'), (error) => {
    assert.equal(error.code, 'internal_error');
    assert.equal(error.message, 'Result is not JSON-encodable');
    return true;
  });
});

test('omitted parameters reach the handler as null', async () => {
  const p = ready();
  let seen = 'unset';
  p.mock.handle('test.params', (params) => {
    seen = params;
    return null;
  });
  await p.HybridWeb.call('test.params');
  assert.equal(seen, null);
});

test('a handler that changes its parameters does not affect the caller or the call log', async () => {
  const p = ready();
  p.mock.handle('test.mutate', (params) => {
    params.list.push('added');
    return params;
  });
  const sent = { list: ['a'] };
  const result = await p.HybridWeb.call('test.mutate', sent);
  assert.deepEqual(plain(sent), { list: ['a'] });
  assert.deepEqual(plain(result), { list: ['a', 'added'] });
  assert.deepEqual(plain(p.mock.calls[0].params), { list: ['a'] });
});

test('the handler context describes the call', async () => {
  const p = ready();
  let context;
  p.mock.handle('test.context', (params, received) => {
    context = received;
    return null;
  });
  await p.HybridWeb.call('test.context');
  assert.equal(context.method, 'test.context');
  assert.equal(context.origin, 'http://localhost:8080');
  assert.equal(context.isMainFrame, true);
  assert.match(context.id, /^r\d+$/);
});

test('methods given at install are registered', async () => {
  const p = ready({ methods: { 'test.echo': (params) => params } });
  assert.deepEqual(plain(await p.HybridWeb.call('test.echo', [1, 2])), [1, 2]);
  assert.ok(p.HybridWeb.has('test.echo'));
});

test('testAsyncHandlerRejectionMatchesSyncThrow', async () => {
  const failureOf = async (makeError, isAsync) => {
    const p = ready();
    const thrown = makeError(p.HybridWebMock);
    p.mock.handle('test.fails', isAsync ? async () => { throw thrown; } : () => { throw thrown; });
    try {
      await p.HybridWeb.call('test.fails');
      return null;
    } catch (error) {
      return { code: error.code, message: error.message, details: plain(error.details ?? null) };
    }
  };
  const variants = {
    'mock error': (mock) => mock.error('rejected_by_host', 'not today', { why: 1 }),
    'plain error': () => new Error('plain'),
  };
  for (const [label, makeError] of Object.entries(variants)) {
    const sync = await failureOf(makeError, false);
    assert.ok(sync, label);
    assert.deepEqual(await failureOf(makeError, true), sync, label);
  }
  assert.equal((await failureOf(variants['mock error'], true)).code, 'rejected_by_host');
  assert.equal((await failureOf(variants['plain error'], true)).code, 'internal_error');
});

test('an async handler resolves like a synchronous one', async () => {
  const p = ready();
  p.mock.handle('test.later', async () => ({ ok: true }));
  assert.deepEqual(plain(await p.HybridWeb.call('test.later')), { ok: true });
});

test('a request before the handshake answers handshake_required on the wire', async () => {
  const p = page();
  p.install().handle('test.echo', (params) => params);
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  const reply = JSON.parse(await transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.echo' })));
  assert.deepEqual(plain(reply), { id: 'r1', ok: false, error: { code: 'handshake_required', message: '' } });
});

// MARK: - Call log

test('calls records every call in order, including failed ones, and clearCalls empties it', async () => {
  const p = ready();
  p.mock.handle('test.one', () => 1).deny('test.two');
  await p.HybridWeb.call('test.one', { a: 1 });
  await p.HybridWeb.call('test.two').catch(() => {});
  await p.HybridWeb.call('test.three').catch(() => {});
  const calls = plain(p.mock.calls);
  assert.deepEqual(calls.map((call) => [call.method, call.params]), [
    ['test.one', { a: 1 }],
    ['test.two', null],
    ['test.three', null],
  ]);
  assert.ok(calls.every((call) => typeof call.id === 'string' && call.id.length > 0));
  p.mock.clearCalls();
  assert.deepEqual(plain(p.mock.calls), []);
});

// MARK: - Handshake state

test('after simulateNavigation the SDK shakes hands again and the call succeeds', async () => {
  const p = ready({ methods: { 'test.echo': (params) => params } });
  await p.HybridWeb.call('test.echo', 1);
  p.mock.simulateNavigation();
  assert.equal(await p.HybridWeb.call('test.echo', 2), 2);
});

test('emit reaches declared events only once the page has shaken hands', async () => {
  const p = page();
  const mock = p.install({ events: ['test.changed'] });
  assert.equal(mock.emit('test.changed', 1), false, 'SDK not loaded');
  p.loadSdk();
  await p.HybridWeb.ready();
  const seen = [];
  p.HybridWeb.on('test.changed', (data) => seen.push(data));
  assert.equal(mock.emit('test.changed', { n: 1 }), true);
  assert.equal(mock.emit('test.other', 1), false);
  assert.deepEqual(plain(seen), [{ n: 1 }]);
  mock.simulateNavigation();
  assert.equal(mock.emit('test.changed', 2), false, 'handshake voided');
});
