# Testing Bridge Plugins

Unit-test a bridge plugin without a web view, a page or a simulator window, through the same code
path that serves real pages.

## Overview

`HybridWebBridgeTestHarness` creates its own hybrid ``HybridWebSession`` and sends your test's calls
into the bridge as the same JSON text the JavaScript SDK sends. Access rules, the handshake, limits,
timeouts and the single reply per message therefore behave as in production. The session never loads
anything and is never put in a window, so the tests are fast and need no local web server.

The harness lives in the `HybridWebBridgeTesting` product. Add it to your test target only:

```swift
.testTarget(
    name: "MyAppTests",
    dependencies: [
        .product(name: "HybridWebBridgeTesting", package: "HybridWebViewKit"),
    ]
)
```

The product does not import XCTest or Swift Testing. Failures come back as values and thrown errors, so
the harness works in either framework. All of its API is isolated to the main actor.

The API may still change before version 1.0 of the package; every change is named in the changelog.

### Plugins in an app target

Make sure the plugin under test and the harness use the same copy of the package. In a common Xcode
setup they do not: the app links HybridWebViewKit statically, its unit tests are hosted by the app, and
the test target links `HybridWebBridgeTesting`, which brings its own copy of the package types. The
plugin then throws the app's `HybridWebBridgeError`, which the harness's copy does not recognize. The
reply becomes `internal_error` without your message, and tests either fail in confusing ways or pass only
because they check too little. Xcode may log that classes are "implemented in both" the app and a package
framework.

Avoid it in one of two ways:

- Compile the plugin's source files into a test target that has no host app, instead of loading the app
  with `@testable import`. The Example project's `HybridWebDemoTests` does this for its `GreetingPlugin`.
- Move your plugins into their own Swift package or framework target, which both the app and the tests
  depend on.

Plugins in a Swift package are tested from the package's own test target, which has only one copy.

### Write a test

```swift
import HybridWebBridgeTesting
import HybridWebViewKit
import XCTest

@MainActor
final class GreetingPluginTests: XCTestCase {
    let app = HybridWebOrigin(scheme: "https", host: "app.test")!

    func testHelloIsGrantedToTheAppOnly() async throws {
        let harness = try HybridWebBridgeTestHarness(
            accessRules: [HybridWebBridgeAccessRule(origin: .exact(app))],
            plugins: [GreetingPlugin()]
        )
        defer { harness.close() }
        let reply = try await harness.callResult("greeting.hello", params: ["name": "Ada"],
                                                 from: .main(app), as: GreetingPlugin.Reply.self)
        XCTAssertEqual(reply.text, "Hello, Ada")
        let other = HybridWebOrigin(scheme: "https", host: "other.test")!
        let denied = await harness.call("greeting.hello", from: .main(other))
        XCTAssertEqual(denied.errorCode, .notAuthorized)
    }
}
```

Plugins receive `didAttach(to:)` as in an app. To test with a full configuration (title policy,
observability sink, debug options), use `HybridWebBridgeTestHarness(configuration:plugins:)`. It needs a
hybrid configuration, and the configuration is validated like any session's. The session is available as
`harness.session`, so you can set `bridgeAuthorizer` or `routeHandler` as a host would.

### Frames and origins

WebKit reports which origin and frame a message comes from, and a page cannot claim otherwise. The
harness takes the same information from the test through `HybridWebBridgeTestFrame`:

- `.main(origin)` is the main frame of a document from `origin`.
- `.subframe(origin)` is a child frame. Rules need `.allFrames` to admit it.
- `.opaque()` is a frame without a usable origin, such as a sandboxed iframe. It is always refused.

A page shows one main-frame document at a time. When a message arrives from the main frame of an origin
other than the previous main frame's, the harness first simulates a document change, as a navigation
does in an app: pending calls are answered with `cancelled`, every handshake is forgotten and plugins
receive `documentDidChange(in:)`. Calls from `.main(a)` then `.main(b)` therefore behave like a page
that navigated from `a` to `b`, and events are judged against `b` alone. Sub-frames and opaque frames
never start a new document.

The harness has no switch that skips access rules. A test that wants a call to succeed grants it in the
rules, the same as an app does.

### Calls and replies

- `call(_:params:from:id:)` sends a request and waits for its single reply. Errors are part of the
  returned `HybridWebBridgeTestResponse`, which makes them easy to assert: `result`, `error`,
  `errorCode`, `decodeResult(_:)` and `wireText`, the JSON text the page would receive.
- `callResult(_:params:from:as:)` decodes a successful result and throws the bridge's error otherwise.
- `start(_:params:from:id:)` sends a request without waiting and returns a
  `HybridWebBridgeTestPendingCall`. Use it to close the harness, simulate a page change or look at
  `pendingRequestCount` while the plugin is still working.
- `sendRaw(_:from:)` sends text exactly as given and returns the reply text unchanged, for malformed
  messages.

Replies pass through the production size limit, so an oversized result is answered with
`payload_too_large`. A plugin that never answers is ended by the bridge's own request timeout; configure
a short `requestTimeout` in the limits to test it.

Request identifiers are `t1`, `t2` and so on unless you pass one. An explicit identifier such as `t1`
can collide with a generated one, and a duplicate identifier is refused, so pick distinctive ones.

### The handshake

By default, the first call from a frame completes the handshake for it, as the JavaScript SDK does. When
that handshake fails, the call is not sent and the reply carries the handshake's error with the call's
own identifier. Set `handshakesAutomatically` to `false` to test the state before the handshake:
calls are answered with `handshake_required` until `handshake(from:versions:)` succeeds. After
`simulateDocumentChange()` every frame has to handshake again, exactly as after a navigation.

### Events

Plugins emit events with ``HybridWebSession/emit(_:)``. The harness records each one in `emittedEvents`
with `wasDelivered`: whether, under the production rules, the page would have received it. That needs a
main frame that completed the handshake, an event the plugin declares and a rule that grants the
namespace. Nothing is run in a page. Events a plugin emits from `didAttach(to:)` are not recorded,
because they precede any handshake and could never be delivered. Events emitted from `didDetach(from:)`
during `close()` are recorded with `wasDelivered` set to `false`; events emitted after `close()` returns
are not recorded.

`waitForEvent(_:timeout:)` returns the next event with a given qualified name, as a
`HybridWebBridgeTestEvent` (the event plus `wasDelivered`), including one that was
emitted before the call, so an event emitted while `call` was running is returned at once. Mind these
details:

- The harness keeps one cursor. A returned event moves it past every event recorded up to that one,
  including unconsumed events with other names. Read `emittedEvents` when you need all of them.
- A wait that ends because the harness was closed, or because the task was cancelled, throws
  `CancellationError`. A wait that runs out of time throws `HybridWebBridgeTestTimeout`.

### Diagnostics

`diagnostics` lists the session's diagnostic events, such as rejected messages and changes of bridge
availability. The harness replaces the configuration's `observability` with its own recorder and
forwards every event to the sink you configured, so `harness.session.configuration.observability` is the
recorder, not your sink. Events of type `bridgeRequestCompleted` are recorded only when the
configuration enables `debug.tracesBridgeMessages`.

### Clean up

Call `close()` when a test ends, for example in `defer` or `tearDown`. Pending requests are answered
with `cancelled` and plugins receive `didDetach(from:)`. A harness that is released without `close()`
closes its session shortly afterwards.
