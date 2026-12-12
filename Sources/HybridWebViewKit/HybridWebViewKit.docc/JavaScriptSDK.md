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
