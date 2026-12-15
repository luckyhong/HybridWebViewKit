# hybridweb-bridge

The JavaScript SDK, a browser mock and TypeScript types for pages that run inside a
[HybridWebViewKit](https://github.com/luckyhong/HybridWebViewKit) hybrid session. Inside the app the SDK is
injected into documents of trusted origins before any page script runs, so pages use `window.HybridWeb`
directly:

```js
const info = await HybridWeb.ready();           // { version, methods, events }
const result = await HybridWeb.call('share.open', { url: location.href });
const unsubscribe = HybridWeb.on('app.visibility', ({ visible }) => { /* ... */ });
```

Failed calls reject with a `HybridWebError` whose `code` is stable (`not_authorized`, `timeout`, …).
Outside the app `HybridWeb.isAvailable` is `false` and every call rejects with `unsupported`, so the
same page works in a browser.

## Install

The package will be published to npm as `hybridweb-bridge`. It is not published yet; until it is, install it from a
clone of the repository (npm links the folder into `node_modules`, so imports work as they will from npm):

```bash
git clone https://github.com/luckyhong/HybridWebViewKit.git
npm install ./HybridWebViewKit/JavaScript
```

The package has no dependencies. In the app, the copy that the app injects is the one that runs (the first copy
to load wins; a copy that your page bundles does not replace it). The package therefore gives you three things: the
types, the browser mock, and the SDK as a fallback for browsers.

```js
import 'hybridweb-bridge';   // defines window.HybridWeb unless the app already did
```

Do not branch on `HybridWeb.sdkVersion`: the app reports the version of the copy it injected, and that depends
on the app. Test for a method with `HybridWeb.has('namespace.method')` after `ready()`.

## Types

The declarations (`types/hybridweb.d.ts`) describe every built-in plugin method and event, so
`HybridWeb.call('storage.get', { key: 'a' })` checks the parameters and returns `{ value: string | null }`, and
`HybridWeb.on('app.visibility', …)` types the event data. The names that are typed are listed in the global
interfaces `HybridWebMethodMap` and `HybridWebEventMap`.

TypeScript loads them when a module imports `hybridweb-bridge` (or `hybridweb-bridge/mock`). A page that uses the
injected SDK and never imports the package has to name them, either in a source file:

```ts
/// <reference types="hybridweb-bridge" />
// Only in files that use the mock:
/// <reference types="hybridweb-bridge/mock" />
```

or for the whole project, in `compilerOptions` of `tsconfig.json` or `jsconfig.json` (this also covers plain
scripts checked with `// @ts-check`):

```json
{ "compilerOptions": { "types": ["hybridweb-bridge", "hybridweb-bridge/mock"] } }
```

The package exports types only; the SDK file defines globals and has no module exports.
`import type { HybridWebError } from 'hybridweb-bridge'` works for annotations, but the class exists at runtime
only as `HybridWeb.HybridWebError`, so test errors with `error instanceof HybridWeb.HybridWebError`.

Methods of your own plugins are typed by declaration merging. Put a declaration file next to your page scripts:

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

After that, `HybridWeb.call('greeting.hello', { name: 'Ada' })` resolves to `{ text: string }` and the mock's
`handle('greeting.hello', …)` infers the same types. A method without a declaration is still accepted, and its
result is `unknown`.

A built-in method is typed only if the name is spelled correctly. A name that is not declared is treated as an
undeclared method of a host plugin, so a typo in a built-in name is not reported.

**Explicit result types.** `HybridWeb.call<Result>('ns.method', params)` with an explicit `Result` bypasses the
per-method typing, also for declared names. The parameters are then `unknown` and the result is `Result`. It
keeps code that was written against the 1.0 types compiling; prefer the typed form (omit `Result`) for new code.
`HybridWeb.on<Data>('ns.event', …)` and the mock's `handle<Result>('ns.method', …)` work the same way.

## Browser mock

`hybridweb-bridge/mock` fakes the native side so a page that uses the SDK runs in a desktop browser with
replies you define. It exports nothing: importing it only defines the global `HybridWebMock`, and nothing
happens until you call `HybridWebMock.install()`. Install it before the SDK loads. `import` declarations are
hoisted, so `install()` and the SDK import must not share a module (the SDK would run first and `install()`
would throw). Put the installation in its own file:

```js
// mock-setup.js
import 'hybridweb-bridge/mock';
HybridWebMock.install({ events: ['greeting.changed'] })
  .handle('greeting.hello', ({ name }) => ({ text: `Hello, ${name}!`, count: 1 }));
```

```js
// main.js, the entry point
import './mock-setup.js';       // first: installs the mock
import 'hybridweb-bridge';      // then the SDK finds the fake transport
```

For a declared method, `handle()` checks the handler's parameters and its result against the declaration. To
answer with part of a result, pass the result type:
`handle<{ appName: string }>('app.getInfo', () => ({ appName: 'Demo' }))`.

Without a bundler, load the files directly: `mock/hybridweb-mock.js`, an inline `HybridWebMock.install({ … })`
script, then `src/hybridweb-bridge.js`, in that order.

The mock installs only on `localhost`, `127.0.0.1`, `[::1]`, `*.localhost`, `*.test` and `file:` pages (more hosts
via `allowedHosts`, matched ignoring case), never inside the app, and throws if the SDK loaded first. Reload the
page to reinstall. Register handlers, failures and denials before the SDK loads: the SDK shakes hands as it
loads, so methods registered later can be called but do not show up in `HybridWeb.ready()` or `has()` until
`simulateNavigation()` makes the page shake hands again. Events are delivered asynchronously, as in the app. The
mock does not model rate limits, the nesting depth limit, subframes or access rules. A runnable page is in
[`Example/BrowserPreview`](https://github.com/luckyhong/HybridWebViewKit/tree/main/Example/BrowserPreview); the
[JavaScript SDK article](https://github.com/luckyhong/HybridWebViewKit/blob/main/Sources/HybridWebViewKit/HybridWebViewKit.docc/JavaScriptSDK.md)
lists the differences from the app.

## Versions

The package version is the SDK version (`SDK_VERSION` in `src/hybridweb-bridge.js`), and it is independent of the
version of the Swift package.

- patch: fixes to the SDK, the mock or the types;
- minor: new features, types for new built-in methods (released with the Swift version that adds them), support
  for a new protocol minor version;
- major: a breaking change to the public API of `window.HybridWeb`, or dropping a protocol major version.

| `hybridweb-bridge` | HybridWebViewKit | Bridge protocol |
|---|---|---|
| 1.1.x | 0.3.x | 1.0 |

A row says which Swift package the built-in plugin types describe.

## Development

The SDK is plain JavaScript without dependencies; `npm install` is not needed. From the repository root:

```bash
node JavaScript/scripts/build.mjs           # writes Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js
node JavaScript/scripts/build.mjs --check   # fails when the checked-in file is out of date
node JavaScript/scripts/check-types.mjs     # built-in typings name the same methods and events as the Swift plugins
node JavaScript/scripts/check-npm-package.mjs   # npm pack --dry-run lists exactly the intended files
node --test JavaScript/test/*.test.mjs      # SDK, mock and script tests
```

The declarations are checked with TypeScript, which is installed in a temporary directory so that it is not a
dependency of the package:

```bash
tmp=$(mktemp -d)
npm install --prefix "$tmp" --no-save --no-package-lock --ignore-scripts typescript@7.0.2
"$tmp/node_modules/.bin/tsc" -p JavaScript/type-tests/tsconfig.json
"$tmp/node_modules/.bin/tsc" -p JavaScript/type-tests/tsconfig.nodenext.json
```

The built file is checked in so app builds and CI need no node. Its banner records a hash of the sources and the
build script; `scripts/check_package.py` verifies it without node. The package is published from a maintainer's
machine after a release; CI never publishes it.

MIT licensed, see `LICENSE`.
