# Using the JavaScript SDK

Call native methods and receive events from a page loaded in a hybrid session.

## Overview

The SDK is the page side of the bridge. Inside the app, the session injects it into documents of trusted
origins before any page script runs, so pages use `window.HybridWeb` without loading anything. Outside the
app `HybridWeb` may be missing (the SDK is not on the page) or report `isAvailable === false` (you bundle
the SDK yourself). Either way, the same page works in an ordinary browser.

Type declarations are in `JavaScript/types/hybridweb.d.ts` in the package repository.

### Handshake

```js
if (window.HybridWeb?.isAvailable) {
  const info = await HybridWeb.ready();
  // info.version  -> negotiated protocol version, for example "1.0"
  // info.methods  -> methods this frame may call, for example ["share.open"]
  // info.events   -> events this frame may receive
}
```

`ready()` negotiates the protocol version once and resolves with what the app grants to this frame. Calls
made before the handshake wait for it. If the handshake fails, calls reject, and the next call retries it.
After a back-forward cache restore the SDK repeats the handshake by itself.

### Call methods

```js
try {
  const reply = await HybridWeb.call('greeting.hello', { name: 'Ada' }, { timeout: 5000 });
  console.log(reply.text);
} catch (error) {
  if (error instanceof HybridWeb.HybridWebError && error.code === 'not_authorized') {
    // The app does not offer this method to this page.
  }
}
```

Parameters must be JSON-serializable. Use `HybridWeb.has('greeting.hello')` after `ready()` to check for a
method before you show UI that depends on it.

### Receive events

```js
const unsubscribe = HybridWeb.on('app.visibility', ({ visible }) => {
  if (!visible) pauseVideo();
});
// later
unsubscribe();
```

### Develop in a desktop browser

`JavaScript/mock/hybridweb-mock.js` fakes the native side of the bridge, so a page that uses the SDK runs in
an ordinary browser with replies you define. Only the transport is faked: the real SDK runs on top of it, so
the handshake, retries and event filtering behave as in the app. Types are in
`JavaScript/types/hybridweb-mock.d.ts`.

The mock must be installed before the SDK loads, because the SDK detects its transport once at load time.
With script tags, load the mock, install it, then load the SDK:

```html
<script src="hybridweb-mock.js"></script>
<script>
  HybridWebMock.install({ events: ['greeting.changed'] })
    .handle('greeting.hello', ({ name }) => ({ text: `Hello, ${name}!`, count: 1 }));
</script>
<script src="hybridweb-bridge.js"></script>
```

With a bundler, import the mock and call `install()` before anything imports the SDK. If the SDK has already
loaded, `install()` throws. Installing a second time is refused with a console warning and does not
change the first installation: reload the page to start over.

```js
const mock = HybridWebMock.install({ events: ['app.visibility'] });
mock.handle('app.getInfo', () => ({ appName: 'Demo' }), { latency: 300 });
mock.fail('clipboard.readText', 'permission_denied');
mock.deny('share.open');                       // missing from the handshake, calls answer not_authorized
mock.emit('app.visibility', { visible: false });
mock.simulateNavigation();                     // pending calls answer cancelled, the SDK shakes hands again
```

A handler receives the parameters and a context (`id`, `method`, `origin`, `isMainFrame`) and returns the
result, or a promise of it. Results are JSON-encoded and decoded, so the SDK sees a copy. To fail with a
specific code, throw `HybridWebMock.error('invalid_params', 'Parameter is empty')`, also from an async
handler; any other error becomes `internal_error`. Methods without a handler answer `method_not_found`.
`mock.calls` lists the calls received so far, as copies and without the handshake.

Options of `install()`:

- `events`: the events the page may subscribe to. `emit()` returns `false` and logs a warning for an event
  that is not declared, before the page has shaken hands, when the SDK is not loaded, or when the data is
  not JSON-encodable.
- `latency`: milliseconds before every call reply, not before the handshake. `handle()` can set it per method;
  only methods registered with `handle()` take a per-method latency.
- `requestTimeout`: milliseconds from receiving a call until the reply is `timeout`, latency included.
  Defaults to 30000, like the app.
- `maxMessageBytes`: calls larger than this, and larger results, answer `payload_too_large`. Oversized
  calls are not recorded in `calls`.
- `version` and `handshakeError`: negotiate another protocol version, or make the handshake fail.
- `methods`: handlers registered at install time.

Options that must be numbers throw a `TypeError` when they are not.

The mock only installs where it cannot be confused with the app. By default it accepts `localhost`,
`127.0.0.1`, `[::1]`, `*.localhost`, `*.test` and `file:` pages. Add other hosts, for example a staging name
on `example.com`, with `allowedHosts`, which matches the host name exactly. Elsewhere, and inside any
`WKWebView` that has `webkit.messageHandlers`, `install()` does nothing and returns a controller whose
`installed` is `false`, so a production page that still includes the mock is not affected.

In Node tests, load the mock and the SDK with the `vm` module. Give every test file its own context:
the SDK defines `HybridWeb` once per global environment, so a shared context cannot be reinstalled.

The repository has a runnable page in `Example/BrowserPreview/`. From the repository root run
`python3 -m http.server`, then open `http://localhost:8000/Example/BrowserPreview/`. The page is not part of
the demo app's resources.

#### Differences from the app

The mock answers what you tell it to. It does not model:

- rate limiting or the limit on concurrent calls;
- subframes and cross-origin grants: every call comes from a main frame of the page's own origin;
- access rules: use `deny()` to see what a page does without a method;
- the automatic `rejected_by_host` replies that business rules cause; use `fail()` to produce them;
- what a plugin really does, such as showing a sheet or reading the device.

Test against the app before you ship.

### Error codes

Failed calls reject with `HybridWebError`. Branch on `code`; `message` is meant for developers.

| Code | Meaning |
|---|---|
| `not_authorized` | No access rule grants the method to this origin and frame |
| `rejected_by_host` | The app's business rules refused the call |
| `method_not_found` | No plugin provides the method |
| `invalid_params` | Parameters did not match what the method expects |
| `permission_denied`, `permission_restricted` | The user or the device refused a system permission |
| `missing_usage_description` | The app lacks the Info.plist entry the feature needs |
| `timeout`, `cancelled` | The call did not complete, for example because the page navigated away |
| `rate_limited`, `payload_too_large` | The page exceeded the bridge limits |
| `handshake_required`, `version_mismatch` | The handshake did not complete or found no common version |
| `unsupported` | The page runs outside the app |
| `internal_error` | The native side failed; details stay in the app |

Codes are only ever added. Plugins may define their own codes as `namespace.code`.

### Build and test the SDK

The SDK is plain JavaScript without dependencies. The built file
`Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js` is checked in, so app builds need no Node.js:

```bash
node JavaScript/scripts/build.mjs           # rebuilds the checked-in file
node JavaScript/scripts/build.mjs --check   # fails when the checked-in file is out of date
node --test JavaScript/test/*.test.mjs      # tests, sharing protocol fixtures with the Swift tests
```
