# HybridWeb JavaScript SDK

The page side of the HybridWebViewKit bridge. Inside the app the SDK is injected into documents of
trusted origins before any page script runs, so pages use `window.HybridWeb` directly:

```js
const info = await HybridWeb.ready();           // { version, methods, events }
const result = await HybridWeb.call('share.open', { url: location.href });
const unsubscribe = HybridWeb.on('app.visibility', ({ visible }) => { /* ... */ });
```

Failed calls reject with a `HybridWebError` whose `code` is stable (`not_authorized`, `timeout`, …).
Outside the app `HybridWeb.isAvailable` is `false` and every call rejects with `unsupported`, so the
same page works in a browser. Types: `types/hybridweb.d.ts`.

## Browser mock

`mock/hybridweb-mock.js` (types: `types/hybridweb-mock.d.ts`) fakes the native transport so a page using the
SDK runs in a desktop browser with replies you define. Install it before the SDK loads:

```html
<script src="mock/hybridweb-mock.js"></script>
<script>
  HybridWebMock.install({ events: ['greeting.changed'] })
    .handle('greeting.hello', ({ name }) => ({ text: `Hello, ${name}!`, count: 1 }));
</script>
<script src="src/hybridweb-bridge.js"></script>
```

It installs only on `localhost`, `127.0.0.1`, `[::1]`, `*.localhost`, `*.test` and `file:` pages (more hosts via
`allowedHosts`, matched ignoring case), never inside the app, and throws if the SDK loaded first. Reload the page
to reinstall. Register handlers, failures and denials before the SDK loads: the SDK shakes hands as it loads,
so methods registered later can be called but do not show up in `HybridWeb.ready()` or `has()` until
`simulateNavigation()` makes the page shake hands again. Events are delivered asynchronously, as in the app. A
runnable page is in `Example/BrowserPreview/`: run `python3 -m http.server` in the repository root and open
`http://localhost:8000/Example/BrowserPreview/`. The mock does not model rate limits, the nesting depth limit,
subframes or access rules; see the "Develop in a desktop browser" section of the DocC article for the differences.

With a bundler, `import` declarations are hoisted, so `install()` and the SDK import must not share a module
(the SDK would run first and `install()` would throw). Put the installation in its own file:

```js
// mock-setup.js
import './mock/hybridweb-mock.js';
HybridWebMock.install({ events: ['greeting.changed'] });
```

```js
// main.js
import './mock-setup.js';            // first: installs the mock
import './src/hybridweb-bridge.js';  // then the SDK
```

## Development

The SDK is plain JavaScript without dependencies; `npm install` is not needed.

```bash
node scripts/build.mjs           # writes Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js
node scripts/build.mjs --check   # fails when the checked-in file is out of date
node --test test/*.test.mjs      # SDK and mock tests, the SDK ones using the protocol fixtures shared with the Swift tests
```

The built file is checked in so app builds and CI need no node. Its banner records a hash of the
sources and the build script; `scripts/check_package.py` verifies it without node.
