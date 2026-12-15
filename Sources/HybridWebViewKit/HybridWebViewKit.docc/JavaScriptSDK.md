# Using the JavaScript SDK

Call native methods and receive events from a page loaded in a hybrid session.

## Overview

The SDK is the page side of the bridge. Inside the app, the session injects it into documents of trusted
origins before any page script runs, so pages use `window.HybridWeb` without loading anything. Outside the
app `HybridWeb` may be missing (the SDK is not on the page) or report `isAvailable === false` (you bundle
the SDK yourself). Either way, the same page works in an ordinary browser.

The SDK is also packaged for npm as `hybridweb-bridge`, with TypeScript declarations for every built-in
method and the browser mock (see "Install the package" and "Types" below).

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

### Install the package

The package will be published to npm as `hybridweb-bridge`. Until it is, install it from a clone of the
repository; npm links the folder into `node_modules`, so imports work as they will from npm:

```bash
git clone https://github.com/luckyhong/HybridWebViewKit.git
npm install ./HybridWebViewKit/JavaScript
```

```js
import 'hybridweb-bridge';   // defines window.HybridWeb unless the app already did
```

Inside the app the copy that the app injects is the one that runs: the first copy to load wins, and a copy that
your page bundles does not replace it. The package therefore gives a page the types, the browser mock and a
fallback SDK for browsers. Do not branch on `HybridWeb.sdkVersion`, which reports the injected copy; test for a
method with `HybridWeb.has()` after `ready()`.

The package version is the SDK version and is independent of the Swift package version:

| `hybridweb-bridge` | HybridWebViewKit | Bridge protocol |
|---|---|---|
| 1.1.x | 0.3.x | 1.0 |

A row says which Swift package the built-in plugin types describe. The package is published from a
maintainer's machine after a release, never from CI.

### Types

The package's declarations describe every method and event of the built-in plugins, so
`HybridWeb.call('storage.get', { key: 'a' })` checks the parameters and resolves to
`{ value: string | null }`, and `HybridWeb.on('app.visibility', …)` types the event data. The typed names
are the keys of two global interfaces, `HybridWebMethodMap` and `HybridWebEventMap`. A repository check keeps
them equal to the plugins' real methods and events.

TypeScript loads the declarations when a module imports `hybridweb-bridge` (or `hybridweb-bridge/mock`). A page
that uses the injected SDK and never imports the package names them instead, with
`/// <reference types="hybridweb-bridge" />` (and `/// <reference types="hybridweb-bridge/mock" />` where the
mock is used) at the top of a source file, or for the whole project with
`"types": ["hybridweb-bridge", "hybridweb-bridge/mock"]` in `compilerOptions` of `tsconfig.json` or
`jsconfig.json`. The `jsconfig.json` route also covers plain scripts checked with `// @ts-check`.

The package exports types only, because the SDK file defines globals and has no module exports:
`import type { HybridWebError } from 'hybridweb-bridge'` works for annotations, but at runtime the class exists
only as `HybridWeb.HybridWebError`. Test errors with `error instanceof HybridWeb.HybridWebError`.

Add the methods and events of your own plugins by declaration merging, in a declaration file next to your page
scripts:

```ts
// greeting.d.ts
declare global {
  interface HybridWebMethodMap {
    'greeting.hello': { params: { name: string }; result: { text: string } };
  }
  interface HybridWebEventMap {
    'greeting.changed': { count: number };
  }
}
export {};
```

Now `HybridWeb.call('greeting.hello', { name: 'Ada' })` resolves to `{ text: string }`, and the mock's
`handle('greeting.hello', …)` infers the same parameter and result types. A method without a declaration is
still accepted and resolves to `unknown`. The demo page's declaration is
`Example/BrowserPreview/greeting.d.ts`; it is not part of the demo app's resources.

An explicit result type, as in `HybridWeb.call<Result>('ns.method', params)`, bypasses the per-method typing,
also for declared names: the parameters are then not checked and the result is `Result`. This keeps code
written against the 1.0 declarations compiling. Omit the type argument to get the checked form.
`HybridWeb.on<Data>('ns.event', …)` and the mock's `handle<Result>('ns.method', …)` work the same way.
A misspelled built-in name is not reported either, because an undeclared name is taken for a method of a host
plugin.

### Develop in a desktop browser

The mock fakes the native side of the bridge, so a page that uses the SDK runs in an ordinary browser with
replies you define. Only the transport is faked: the real SDK runs on top of it, so the handshake, retries and
event filtering behave as in the app. It is `mock/hybridweb-mock.js` in the repository, and
`hybridweb-bridge/mock` in the npm package, with types in `types/hybridweb-mock.d.ts`. The import exports no
bindings: it only defines the global `HybridWebMock`, and nothing happens until you call `install()`.

The mock must be installed before the SDK loads, because the SDK detects its transport once at load time.
With script tags, load the mock, install it, then load the SDK (the files are in `JavaScript/` of the
repository):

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

`import` declarations are hoisted: they all run before the code of the importing module. Calling `install()`
and importing the SDK in the same module therefore runs the SDK first, and `install()` throws. Put the
installation in its own module and import that module first:

```js
// mock-setup.js
import 'hybridweb-bridge/mock';

HybridWebMock.install({ events: ['greeting.changed'] })
  .handle('greeting.hello', ({ name }) => ({ text: `Hello, ${name}!`, count: 1 }));
```

```js
// main.js, the entry point
import './mock-setup.js';                         // runs first: installs the mock
import 'hybridweb-bridge';                        // then the SDK finds the fake transport
```

```js
const mock = HybridWebMock.install({ events: ['app.visibility'] });
mock.handle('storage.get', ({ key }) => ({ value: key === 'name' ? 'Ada' : null }), { latency: 300 });
mock.fail('clipboard.readText', 'permission_denied');
mock.deny('share.open');                       // missing from the handshake, calls answer not_authorized
mock.emit('app.visibility', { visible: false });
mock.simulateNavigation();                     // pending calls answer cancelled, the SDK shakes hands again
```

The SDK shakes hands as it loads, and the mock answers with the methods registered at that moment. Methods
you register with `handle()`, `fail()` or `deny()` afterwards can be called, but they do not appear in
`HybridWeb.ready()` or `HybridWeb.has()` (and a `deny()` does not remove a method from them) until the page
shakes hands again: call `simulateNavigation()`, and the SDK repeats the handshake at its next call. Register
everything before the SDK loads.

A handler receives the parameters and a context (`id`, `method`, `origin`, `isMainFrame`) and returns the
result, or a promise of it. For a declared method, TypeScript checks the handler's parameters and result
against the declaration, so `handle('app.getInfo', …)` must return a complete `app.getInfo` result. To answer
with part of a result, pass the result type explicitly:
`mock.handle<{ appName: string }>('app.getInfo', () => ({ appName: 'Demo' }))`. Results are JSON-encoded and
decoded, so the SDK sees a copy. To fail with a specific code, throw `HybridWebMock.error('invalid_params', 'Parameter is empty')`, also from an async
handler; any other error becomes `internal_error`. Methods without a handler answer `method_not_found`.
`mock.calls` lists the calls received so far, as copies and without the handshake.

Options of `install()`:

- `events`: the events the page may subscribe to. `emit()` returns `false` and logs a warning for an event
  that is not declared, before the page has shaken hands, when the SDK is not loaded, when the data is
  not JSON-encodable, or when the event message exceeds `maxMessageBytes`. Events arrive asynchronously, as
  in the app: `emit()` returns at once and the listeners run in a later task. An event is dropped if
  `simulateNavigation()` runs before it is delivered. Event names, like method names, must look like
  `namespace.name`; anything else throws a `TypeError` at registration.
- `latency`: milliseconds before every call reply, not before the handshake. `handle()` can set it per method;
  only methods registered with `handle()` take a per-method latency.
- `requestTimeout`: milliseconds, at least 1, from receiving a call until the reply is `timeout`, latency
  included. Defaults to 30000, like the app.
- `maxMessageBytes`: calls larger than this, and larger results, answer `payload_too_large`. Oversized
  calls are not recorded in `calls`.
- `version` and `handshakeError`: negotiate another protocol version, or make the handshake fail.
- `methods`: handlers registered at install time.

Options that must be numbers throw a `TypeError` when they are not. `HybridWebMock.error()` and `fail()`
throw a `TypeError` when `details` cannot be encoded as JSON; the message is converted with `String()`.

The mock only installs where it cannot be confused with the app. By default it accepts `localhost`,
`127.0.0.1`, `[::1]`, `*.localhost`, `*.test` and `file:` pages. Add other hosts, for example a staging name
on `example.com`, with `allowedHosts`, which matches the host name exactly, ignoring case. Elsewhere, and in any
page that has `webkit.messageHandlers` (every hybrid session of the app does), `install()` does nothing and returns a controller whose
`installed` is `false`, so a production page that still includes the mock is not affected.

In Node tests, load the mock and the SDK with the `vm` module. Give every test file its own context:
the SDK defines `HybridWeb` once per global environment, so a shared context cannot be reinstalled.

The repository has a runnable page in `Example/BrowserPreview/`. From the repository root run
`python3 -m http.server`, then open `http://localhost:8000/Example/BrowserPreview/`. The page is not part of
the demo app's resources.

#### Differences from the app

The mock answers what you tell it to. It does not model:

- rate limiting or the limit on concurrent calls;
- the nesting depth limit (32 levels by default; deeper payloads answer `payload_too_large` in the app);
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
