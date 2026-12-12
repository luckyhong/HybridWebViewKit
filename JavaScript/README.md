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

## Development

The SDK is plain JavaScript without dependencies; `npm install` is not needed.

```bash
node scripts/build.mjs           # writes Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js
node scripts/build.mjs --check   # fails when the checked-in file is out of date
node --test test/*.test.mjs      # SDK tests, using the protocol fixtures shared with the Swift tests
```

The built file is checked in so app builds and CI need no node. Its banner records a hash of the
sources and the build script; `scripts/check_package.py` verifies it without node.
