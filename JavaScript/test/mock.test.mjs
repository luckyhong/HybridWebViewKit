// Tests the browser mock together with the shipped SDK file (not the source), each in a fresh vm context.
import { test, mock as nodeMock } from 'node:test';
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
  // Timers that are scheduled and neither fired nor cleared.
  const liveTimers = new Set();
  const location = new URL(url);
  const logs = { warn: [], info: [] };
  const window = { location };
  if (webkit) {
    window.webkit = webkit;
  }
  const context = vm.createContext({
    window,
    // Look the timers up on every call so `mock.timers` can replace them.
    setTimeout: (callback, ...args) => {
      const handle = setTimeout((...fired) => {
        liveTimers.delete(handle);
        return callback(...fired);
      }, ...args);
      liveTimers.add(handle);
      return handle;
    },
    clearTimeout: (handle) => {
      liveTimers.delete(handle);
      clearTimeout(handle);
    },
    console: {
      warn: (...args) => logs.warn.push(args),
      info: (...args) => logs.info.push(args),
    },
  });
  vm.runInContext(mockSource, context);
  return {
    window,
    logs,
    liveTimers: () => liveTimers.size,
    HybridWebMock: window.HybridWebMock,
    install: (options) => window.HybridWebMock.install(options),
    loadSdk: () => vm.runInContext(sdkSource, context),
    get HybridWeb() {
      return window.HybridWeb;
    },
  };
}

const flush = () => new Promise((resolve) => setImmediate(resolve));
/** Lets the zero-delay timer that delivers events fire. */
const delivered = () => new Promise((resolve) => setTimeout(resolve, 5));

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

test('allowedHosts ignores case', () => {
  assert.equal(page({ url: 'https://Dev.Example.com/' }).install({ allowedHosts: ['dev.EXAMPLE.com'] }).installed, true);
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
  assert.deepEqual(plain(seen), [], 'delivered asynchronously');
  await delivered();
  assert.deepEqual(plain(seen), [{ n: 1 }]);
  mock.simulateNavigation();
  assert.equal(mock.emit('test.changed', 2), false, 'handshake voided');
});

test('emit hands the SDK the wire event; only subscribed listeners receive it', async () => {
  const p = ready({ events: ['test.a', 'test.b'] });
  await p.HybridWeb.ready();
  const a = [];
  const b = [];
  p.HybridWeb.on('test.a', (data) => a.push(data));
  p.HybridWeb.on('test.b', (data) => b.push(data));
  assert.equal(p.mock.emit('test.a', { n: 1 }), true);
  await delivered();
  assert.deepEqual([plain(a), b], [[{ n: 1 }], []]);
});

test('emit with data that is not JSON-encodable returns false and warns without throwing', async () => {
  const p = ready({ events: ['test.a'] });
  await p.HybridWeb.ready();
  const before = p.logs.warn.length;
  assert.equal(p.mock.emit('test.a', { value: BigInt(1) }), false);
  const cycle = {};
  cycle.self = cycle;
  assert.equal(p.mock.emit('test.a', cycle), false);
  assert.equal(p.logs.warn.length, before + 2);
});

test('an event is dropped when the page navigates before it is delivered', async () => {
  const p = ready({ events: ['test.a'] });
  await p.HybridWeb.ready();
  const seen = [];
  p.HybridWeb.on('test.a', (data) => seen.push(data));
  assert.equal(p.mock.emit('test.a', 1), true);
  p.mock.simulateNavigation();
  await delivered();
  assert.deepEqual(seen, []);
});

test('emit returns false and warns when the event message exceeds maxMessageBytes', async () => {
  const p = ready({ events: ['test.a'], maxMessageBytes: 100 });
  await p.HybridWeb.ready();
  const seen = [];
  p.HybridWeb.on('test.a', (data) => seen.push(data));
  assert.equal(p.mock.emit('test.a', 'x'.repeat(200)), false);
  assert.equal(p.logs.warn.length, 1);
  assert.equal(p.mock.emit('test.a', '\u4e2d'.repeat(30)), false, 'counts bytes');
  assert.equal(p.mock.emit('test.a', 'ok'), true);
  await delivered();
  assert.deepEqual(seen, ['ok']);
});

test('emit warns for each refusal', async () => {
  const p = page();
  const mock = p.install({ events: ['test.a'] });
  mock.emit('test.a');
  p.loadSdk();
  mock.emit('test.undeclared');
  mock.simulateNavigation();
  mock.emit('test.a');
  assert.equal(p.logs.warn.length, 3);
});

// MARK: - Navigation

test('after simulateNavigation the next call is refused once, the SDK shakes hands again and retries', async () => {
  const p = ready({ methods: { 'test.echo': (params) => params } });
  await p.HybridWeb.call('test.echo', 1);
  p.mock.simulateNavigation();
  assert.equal(await p.HybridWeb.call('test.echo', 2), 2);
  // First call, the call refused after navigation, and its retry.
  assert.deepEqual(plain(p.mock.calls.map((call) => call.params)), [1, 2, 2]);
});

test('the call refused after navigation is logged and the retry is a second record', async () => {
  const p = ready({ methods: { 'test.echo': (params) => params } });
  await p.HybridWeb.ready();
  p.mock.simulateNavigation();
  p.mock.clearCalls();
  assert.equal(await p.HybridWeb.call('test.echo', 5), 5);
  assert.equal(p.mock.calls.length, 2);
});

test('simulateNavigation answers pending calls cancelled and the late result is dropped', async () => {
  const p = ready();
  let release;
  p.mock.handle('test.slow', () => new Promise((resolve) => { release = resolve; }));
  const call = p.HybridWeb.call('test.slow');
  await new Promise((resolve) => setImmediate(resolve));
  p.mock.simulateNavigation();
  await assert.rejects(call, (error) => error.code === 'cancelled' && error.message === 'Page navigated away');
  release('late');
  await new Promise((resolve) => setImmediate(resolve));
});

test('on the wire a pending call is answered once even when the handler finishes later', async () => {
  const p = page();
  let release;
  const mock = p.install();
  mock.handle('test.slow', () => new Promise((resolve) => { release = resolve; }));
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  let replies = 0;
  const reply = transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.slow' }))
    .then((text) => { replies += 1; return JSON.parse(text); });
  await new Promise((resolve) => setImmediate(resolve));
  mock.simulateNavigation();
  assert.deepEqual(plain(await reply), { id: 'r1', ok: false, error: { code: 'cancelled', message: 'Page navigated away' } });
  release('late');
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(replies, 1);
});

// MARK: - Calls, deny and handshake order

test('a denied method answers not_authorized even before the handshake', async () => {
  const p = page();
  p.install().deny('test.secret');
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  const reply = JSON.parse(await transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.secret' })));
  assert.equal(reply.error.code, 'not_authorized');
});

test('calls returns copies; changing them does not change the log', async () => {
  const p = ready({ methods: { 'test.echo': (params) => params } });
  await p.HybridWeb.call('test.echo', { list: [1] });
  const first = p.mock.calls;
  first[0].method = 'changed';
  first[0].params.list.push(2);
  first.pop();
  const second = plain(p.mock.calls);
  assert.equal(second.length, 1);
  assert.equal(second[0].method, 'test.echo');
  assert.deepEqual(second[0].params, { list: [1] });
});

// MARK: - Timeout, size, latency

test('a handler that never answers is answered timeout after requestTimeout', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const p = ready({ requestTimeout: 50 });
  p.mock.handle('test.hang', () => new Promise(() => {}));
  const call = p.HybridWeb.call('test.hang');
  const outcome = call.then(() => null, (error) => error.code);
  await new Promise((resolve) => setImmediate(resolve));
  t.mock.timers.tick(49);
  await new Promise((resolve) => setImmediate(resolve));
  let settled = false;
  outcome.then(() => { settled = true; });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(settled, false);
  t.mock.timers.tick(1);
  assert.equal(await outcome, 'timeout');
});

test('the default request timeout is 30000 ms', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const p = page();
  const mock = p.install();
  mock.handle('test.hang', () => new Promise(() => {}));
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  const reply = transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.hang' }));
  await new Promise((resolve) => setImmediate(resolve));
  t.mock.timers.tick(29999);
  let settled = false;
  reply.then(() => { settled = true; });
  await new Promise((resolve) => setImmediate(resolve));
  assert.equal(settled, false);
  t.mock.timers.tick(1);
  assert.equal(JSON.parse(await reply).error.code, 'timeout');
});

test('a reply that arrives after the timeout is dropped and answers nothing twice', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const p = page();
  let release;
  const mock = p.install({ requestTimeout: 10, latency: 5 });
  mock.handle('test.slow', () => new Promise((resolve) => { release = resolve; }));
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  let replies = 0;
  const reply = transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.slow' }))
    .then((text) => { replies += 1; return text; });
  await flush();
  assert.equal(p.liveTimers(), 1, 'the timeout timer');
  t.mock.timers.tick(10);
  assert.equal(JSON.parse(await reply).error.code, 'timeout');
  assert.equal(p.liveTimers(), 0);
  release('late');
  await flush();
  // The late result must not start the latency timer or answer again.
  assert.equal(p.liveTimers(), 0);
  t.mock.timers.tick(1000);
  await flush();
  assert.equal(replies, 1);
});

test('an answered call leaves no timer behind', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const p = page();
  p.install({ requestTimeout: 50 }).handle('test.fast', () => 1);
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  const reply = transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.fast' }));
  await flush();
  assert.equal(JSON.parse(await reply).result, 1);
  assert.equal(p.liveTimers(), 0);
});

test('maxMessageBytes answers a call that is too large with payload_too_large', async () => {
  const p = ready({ maxMessageBytes: 256, methods: { 'test.echo': (params) => params } });
  await p.HybridWeb.ready();
  assert.equal(await p.HybridWeb.call('test.echo', 'ok'), 'ok');
  await assert.rejects(
    p.HybridWeb.call('test.echo', 'x'.repeat(300)),
    (error) => error.code === 'payload_too_large' && error.message === 'Message too large'
  );
});

test('maxMessageBytes also limits the result', async () => {
  const p = ready({ maxMessageBytes: 256 });
  p.mock.handle('test.big', () => 'y'.repeat(400));
  await assert.rejects(
    p.HybridWeb.call('test.big'),
    (error) => error.code === 'payload_too_large' && error.message === 'Result too large'
  );
});

test('the size limit counts bytes, not characters', async () => {
  const p = page();
  const mock = p.install({ maxMessageBytes: 100 });
  mock.handle('test.echo', (params) => params);
  const transport = p.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  const text = JSON.stringify({ type: 'request', id: 'r1', method: 'test.echo', params: '\u4e2d'.repeat(30) });
  assert.ok(text.length < 100 && Buffer.byteLength(text) > 100);
  assert.equal(JSON.parse(await transport.postMessage(text)).error.code, 'payload_too_large');
});

test('latency delays every reply by at least that long, per-method latency wins', async (t) => {
  t.mock.timers.enable({ apis: ['setTimeout'] });
  const p = ready({ latency: 30 });
  p.mock.handle('test.global', () => 'g').handle('test.slow', () => 's', { latency: 80 });
  await p.HybridWeb.ready();
  const track = (promise) => {
    const state = { done: false };
    promise.then(() => { state.done = true; });
    return state;
  };
  const flush = () => new Promise((resolve) => setImmediate(resolve));
  const global = track(p.HybridWeb.call('test.global'));
  const slow = track(p.HybridWeb.call('test.slow'));
  await flush();
  t.mock.timers.tick(29);
  await flush();
  assert.deepEqual([global.done, slow.done], [false, false]);
  t.mock.timers.tick(1);
  await flush();
  assert.deepEqual([global.done, slow.done], [true, false]);
  t.mock.timers.tick(49);
  await flush();
  assert.equal(slow.done, false);
  t.mock.timers.tick(1);
  await flush();
  assert.equal(slow.done, true);
});

test('invalid numeric options are programming errors', () => {
  assert.throws(() => page().install({ latency: -1 }), /latency/);
  assert.throws(() => page().install({ requestTimeout: 'soon' }), /requestTimeout/);
  assert.throws(() => page().install({ maxMessageBytes: 0 }), /maxMessageBytes/);
  assert.throws(() => page().install().handle('test.a', () => 1, { latency: -5 }), /latency/);
});

test('requestTimeout must be at least 1', () => {
  assert.throws(() => page().install({ requestTimeout: 0 }), /requestTimeout/);
  assert.equal(page().install({ requestTimeout: 1 }).installed, true);
});

// MARK: - Details, names, handshake snapshot

const isTypeError = (error) => error.name === 'TypeError';

/** Fails the test on any unhandled rejection while `body` runs. */
async function withoutUnhandledRejections(body) {
  const seen = [];
  const listener = (reason) => seen.push(reason);
  process.on('unhandledRejection', listener);
  try {
    await body();
    await flush();
    await flush();
  } finally {
    process.off('unhandledRejection', listener);
  }
  assert.deepEqual(seen, []);
}

test('error() with details that are not JSON-encodable throws a TypeError at that call', () => {
  const p = page();
  assert.throws(() => p.HybridWebMock.error('x', 'm', { n: 1n }), isTypeError);
  const cycle = {};
  cycle.self = cycle;
  assert.throws(() => p.HybridWebMock.error('x', 'm', cycle), isTypeError);
  assert.throws(() => p.HybridWebMock.error('x', 'm', () => 1), isTypeError);
  assert.doesNotThrow(() => p.HybridWebMock.error('x', 'm', undefined));
  assert.doesNotThrow(() => p.HybridWebMock.error('x', 'm', { a: [1] }));
});

test('a handler whose error() call throws answers internal_error promptly and leaves nothing behind', async () => {
  await withoutUnhandledRejections(async () => {
    const p = ready();
    p.mock.handle('test.bad', () => {
      throw p.HybridWebMock.error('x_code', 'm', { n: 1n });
    });
    await assert.rejects(p.HybridWeb.call('test.bad'), (error) => error.code === 'internal_error');
    assert.equal(p.liveTimers(), 0);
  });
});

test('fail() with cyclic details throws a TypeError at registration', () => {
  const p = ready();
  const cycle = {};
  cycle.self = cycle;
  assert.throws(() => p.mock.fail('test.a', 'x_code', 'm', cycle), isTypeError);
  assert.throws(() => p.mock.fail('test.a', 'x_code', 'm', { n: 1n }), isTypeError);
});

test('failure messages are converted with String()', async () => {
  const p = ready();
  p.mock.handle('test.num', () => {
    throw p.HybridWebMock.error('x_code', 42);
  });
  p.mock.fail('test.nothing', 'x_code', null);
  await assert.rejects(p.HybridWeb.call('test.num'), (error) => error.code === 'x_code' && error.message === '42');
  await assert.rejects(p.HybridWeb.call('test.nothing'), (error) => error.code === 'x_code' && error.message === 'x_code');
  const wire = page();
  wire.install().fail('test.m', 'x_code', undefined);
  const transport = wire.window.webkit.messageHandlers.hybridWebBridge;
  await transport.postMessage(JSON.stringify({ type: 'handshake', id: 'h', versions: ['1.0'] }));
  const reply = JSON.parse(await transport.postMessage(JSON.stringify({ type: 'request', id: 'r1', method: 'test.m' })));
  assert.equal(reply.error.message, '');
});

test('method names are validated like the SDK does, at registration', () => {
  const p = ready();
  for (const name of ['foo', 'Foo.bar', 'test.Bar', '', 'a.b.c', 42]) {
    assert.throws(() => p.mock.handle(name, () => 1), isTypeError, String(name));
    assert.throws(() => p.mock.fail(name, 'x_code'), isTypeError, String(name));
    assert.throws(() => p.mock.deny(name), isTypeError, String(name));
  }
  assert.throws(() => page().install({ methods: { foo: () => 1 } }), isTypeError);
});

test('event names are validated at install; emit with an invalid name returns false and warns', async () => {
  assert.throws(() => page().install({ events: ['visibility'] }), isTypeError);
  assert.throws(() => page().install({ events: ['Foo.bar'] }), isTypeError);
  const p = ready({ events: ['test.a'] });
  await p.HybridWeb.ready();
  assert.equal(p.mock.emit('visibility'), false);
  assert.equal(p.logs.warn.length, 1);
});

test('methods registered after the SDK loaded are callable but listed only after a new handshake', async () => {
  const p = ready({ methods: { 'test.early': () => 'early' } });
  assert.deepEqual(plain((await p.HybridWeb.ready()).methods), ['test.early']);
  p.mock.handle('test.late', () => 'late').deny('test.early');
  assert.deepEqual(plain((await p.HybridWeb.ready()).methods), ['test.early']);
  assert.equal(p.HybridWeb.has('test.late'), false);
  assert.equal(p.HybridWeb.has('test.early'), true);
  assert.equal(await p.HybridWeb.call('test.late'), 'late');
  p.mock.simulateNavigation();
  assert.equal(await p.HybridWeb.call('test.late'), 'late');
  assert.deepEqual(plain((await p.HybridWeb.ready()).methods), ['test.late']);
  assert.equal(p.HybridWeb.has('test.late'), true);
  assert.equal(p.HybridWeb.has('test.early'), false);
});
