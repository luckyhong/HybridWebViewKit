# Writing Bridge Plugins

Expose native features to trusted pages with typed methods and declared events.

## Overview

A ``HybridWebBridgePlugin`` groups methods and events under one namespace. Pages call
`namespace.method` through the JavaScript SDK. The session checks access rules, then your
``HybridWebBridgeAuthorizing`` object, and only then calls the plugin on the main actor.

### Define a plugin

```swift
import HybridWebViewKit

@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    struct Request: Decodable { var name: String }
    struct Reply: Codable { var text: String }

    let namespace = "greeting"
    let events = ["changed"]
    private weak var session: HybridWebSession?

    func didAttach(to session: HybridWebSession) {
        self.session = session
    }

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { [weak self] (request: Request, _) in
                guard !request.name.isEmpty else {
                    throw HybridWebBridgeError(.invalidParams, message: "name is empty")
                }
                self?.session?.emit(HybridWebBridgeEvent(namespace: "greeting", name: "changed", data: ["name": .string(request.name)]))
                return Reply(text: "Hello, \(request.name)")
            },
            .typed("version") { _ in Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String },
        ]
    }
}
```

Namespaces are a lower-case letter followed by up to 31 ASCII letters or digits. Method and event names
follow the same rule. Registering two plugins with the same namespace fails when you create the session.

### Choose a method style

- `typed(_:_:)` with a `(Params, HybridWebBridgeCall)` handler decodes
  parameters into a `Decodable` type and encodes the `Encodable` result. Parameters that do not decode are
  answered with ``HybridWebBridgeErrorCode/invalidParams``. The message names the failing key, never its
  value.
- `typed(_:_:)` with a `(HybridWebBridgeCall)` handler is for methods without parameters.
- ``HybridWebBridgeMethod/raw(_:_:)`` works with ``HybridWebJSONValue`` directly.

Return ``HybridWebJSONValue/null`` from methods that have no result.

### Report errors

Throw ``HybridWebBridgeError`` to answer with a specific ``HybridWebBridgeErrorCode``. Plugins may add their
own codes in the form `namespace.code`:

```swift
throw HybridWebBridgeError("greeting.quota_exceeded", message: "Try again tomorrow")
```

`CancellationError` becomes ``HybridWebBridgeErrorCode/cancelled``. Any other error becomes
``HybridWebBridgeErrorCode/internalError`` without its description, so internal details never reach the page.
Codes are only ever added; existing codes never change meaning.

### Cancellation

Handlers are cancelled when the request times out, the main frame loads a new document, or the session
closes. Long-running work should check `Task.isCancelled` or call `Task.checkCancellation()`. Code that
presents UI should dismiss it when the task is cancelled; the built-in plugins do this.

### Use the call context

``HybridWebBridgeCall`` carries the request ID, the method, the raw parameters, and the calling frame's
``HybridWebBridgeCall/origin`` and ``HybridWebBridgeCall/isMainFrame``. The origin comes from WebKit. It also
has a weak reference to the ``HybridWebBridgeCall/session``, for example to present UI.

### Emit events

Declare event names in ``HybridWebBridgePlugin/events`` and send them through the session:

```swift
session.emit(HybridWebBridgeEvent(namespace: "greeting", name: "changed", data: ["count": 3]))
```

Undeclared events are dropped. Declared events reach only a main frame that completed the handshake and
whose access rules grant the namespace.

### Lifecycle and ownership

The session retains its plugins until it closes and calls three hooks, which do nothing by default:

- ``HybridWebBridgePlugin/didAttach(to:)`` once, after the bridge is set up.
- ``HybridWebBridgePlugin/documentDidChange(in:)`` when the main frame commits a new document or the web
  content process terminates. Reset per-page state here, such as buttons the old page configured.
- ``HybridWebBridgePlugin/didDetach(from:)`` when the session closes.

A plugin must never retain the session. A stateless plugin may serve several sessions. A plugin that
emits events or keeps per-page state should serve one session and hold it weakly.

### Authorize business rules

Access rules decide which pages may use the bridge at all. Set ``HybridWebSession/bridgeAuthorizer`` to
decide whether a specific call is allowed right now:

```swift
final class SignedInOnly: HybridWebBridgeAuthorizing {
    func shouldAllow(_ call: HybridWebBridgeCall) async -> Bool {
        call.namespace != "account" || AccountStore.shared.isSignedIn
    }
}
```

A refused call is answered with ``HybridWebBridgeErrorCode/rejectedByHost``. The session retains the
authorizer.

### Built-in plugins

The `HybridWebCapabilities` product provides common plugins: `app`, `navigation`, `ui`, `share`,
`clipboard`, `haptics`, `network`, `storage`, `router`, `media`, `file` and `scanner`. Every host service
they use (presenters, the key-value store, the router) is a protocol with a UIKit default that you can
replace. `HybridWebStandardPlugins` creates the common set:

```swift
import HybridWebCapabilities

let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore())
let session = try HybridWebSession(configuration: .hybrid(url, bridge: bridge), plugins: plugins.all)
let controller = HybridWebViewController(session: session)
plugins.useSystemUI(in: controller)
```

`HybridWebDeviceCapabilities` adds `camera`, `album` and `location`. Each checks the Info.plist usage
description before it asks for permission. Missing descriptions and denied or restricted permissions map
to dedicated error codes instead of crashing.

### Declare types for your plugin

Pages that use TypeScript, or `// @ts-check`, get parameter and result types for your plugin when you add its
methods and events to the SDK's global interfaces. Put a declaration file next to the page scripts:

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

After that, `HybridWeb.call('greeting.hello', { name: 'Ada' })` resolves to `{ text: string }`, and the browser
mock's `handle('greeting.hello', …)` infers the same types. Write the `params` and `result` shapes from your
plugin's `Codable` types. See <doc:JavaScriptSDK> for the `hybridweb-bridge` package and the mock.

### Test your plugin

The `HybridWebBridgeTesting` product drives the production bridge code with real messages and no web
view, so a plugin test checks access rules, parameter validation, results and events in a few lines:

```swift
let harness = try HybridWebBridgeTestHarness(
    accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))],
    plugins: [GreetingPlugin()]
)
defer { harness.close() }
let reply = try await harness.callResult("greeting.hello", params: ["name": "Ada"],
                                         from: .main(app), as: GreetingPlugin.Reply.self)
// reply.text == "Hello, Ada"
let recorded = try await harness.waitForEvent("greeting.changed")
// recorded.event.data == ["name": "Ada"], recorded.wasDelivered == true
```

See <doc:TestingPlugins> for frames, the handshake, events and the other parts of the API.
