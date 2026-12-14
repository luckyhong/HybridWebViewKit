# HybridWebViewKit

[![CI](https://github.com/luckyhong/HybridWebViewKit/actions/workflows/ci.yml/badge.svg)](https://github.com/luckyhong/HybridWebViewKit/actions/workflows/ci.yml)
[![Swift 6](https://img.shields.io/badge/Swift-6.0%2B-F05138.svg?logo=swift&logoColor=white)](https://swift.org)
[![Platform](https://img.shields.io/badge/platform-iOS%2015%2B-lightgrey.svg)](https://developer.apple.com/ios/)
[![SwiftPM](https://img.shields.io/badge/SwiftPM-compatible-brightgreen.svg)](https://swift.org/package-manager/)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

**English** | [简体中文](README.zh-CN.md)

A secure, composable `WKWebView` container for iOS: plain browsing, local documents and trusted hybrid
pages that talk to native code through a typed, permission-checked JavaScript bridge.

> **Status: 0.x.** The package runs in a production app, but the public API may still change before 1.0.
> Breaking changes are listed in the [changelog](CHANGELOG.md).

## Contents

- [Why HybridWebViewKit](#why-hybridwebviewkit)
- [Requirements](#requirements)
- [Installation](#installation)
- [Quick start](#quick-start)
- [Session modes](#session-modes)
- [The bridge](#the-bridge)
- [Built-in plugins](#built-in-plugins)
- [Navigation policies](#navigation-policies)
- [Embedding](#embedding)
- [Architecture](#architecture)
- [Documentation](#documentation)
- [Example app](#example-app)
- [Development](#development)
- [Security](#security)
- [Contributing](#contributing)
- [License](#license)

## Why HybridWebViewKit

Most apps grow a `BaseWebViewController` that mixes navigation rules, login cookies, a JavaScript
bridge and UI chrome in one class, and every page gets the same broad bridge access. HybridWebViewKit
splits those concerns and makes trust explicit:

- **Three explicit modes.** `browser` (no bridge), `localDocument` (HTML the app owns, scripts off by
  default) and `hybrid` (bridge for trusted origins only). A session never upgrades its mode.
- **Secure by default.** HTTPS only unless you opt in, custom schemes are allow-listed, dangerous URLs
  (`javascript:`, top-level `data:`, stray `file:`) are always blocked, and bridge calls are authorized
  per **origin, frame and method**. The origin comes from WebKit, never from the message payload.
- **Authentication and pinning.** Answer HTTP authentication and client certificate challenges with
  your own handler, and pin servers' public keys; a failed pin check cannot be overruled.
- **Cookies.** Read, write and delete the cookies of a session's data store, and keep chosen domains
  synchronized both ways with the app's `HTTPCookieStorage`.
- **Popup windows.** `window.open` and `target="_blank"` can open child sessions shown as sheets, for
  sign-in windows that report back to their opener; popups never get a bridge and follow the opener's rules.
- **External sign-in.** Hand identity-provider pages that refuse embedded web views, such as Google's,
  to the system's `ASWebAuthenticationSession` with `HybridWebExternalAuthenticator` (`HybridWebCapabilities`).
- **A robust bridge.** Versioned wire protocol, handshake, size and depth limits, rate limiting,
  timeouts, and cancellation of every pending call when the page changes. Every call is answered
  exactly once; internal errors never leak details to the page.
- **Mechanisms, not business logic.** A navigation policy chain, header and cookie providers, dialog,
  download and routing hooks. Your app plugs in its own login, routing and payment rules.
- **Composable UI.** An embeddable `HybridWebView` (fill or self-sizing), a ready-made
  `HybridWebViewController`, and reusable parts: progress bar, toolbar, navigation item coordinator
  and page state view.
- **SwiftUI container.** `HybridWebContainer` shows a host-owned session in SwiftUI with title, back and
  close buttons; `HybridWebSessionObject` and `HybridWebSessionModel` (iOS 17) publish its state.
- **Modern Swift.** Swift 6 language mode with complete concurrency checking, no `@unchecked Sendable`,
  no singletons, and **zero third-party dependencies** (Apple system frameworks only).
- **Well tested.** 220+ XCTest cases run on the iOS Simulator without an app host, including real
  `WKWebView` loads against a local HTTP server; the JavaScript SDK shares protocol fixtures with the
  Swift tests.

## Requirements

| | Minimum |
|---|---|
| iOS | 15.0 |
| Swift | 6.0 (Swift 6 language mode) |
| Xcode | 16.0 |

Some features need newer systems: separate persistent data stores need iOS 17, and Safari Web
Inspector support (`isInspectable`) needs iOS 16.4.

## Installation

### Swift Package Manager

In Xcode choose **File › Add Package Dependencies…** and enter:

```
https://github.com/luckyhong/HybridWebViewKit.git
```

Or add it to `Package.swift`:

```swift
dependencies: [
    .package(url: "https://github.com/luckyhong/HybridWebViewKit.git", from: "0.3.0"),
],
targets: [
    .target(name: "MyApp", dependencies: [
        .product(name: "HybridWebViewKit", package: "HybridWebViewKit"),
        // Optional built-in bridge plugins:
        .product(name: "HybridWebCapabilities", package: "HybridWebViewKit"),
        .product(name: "HybridWebDeviceCapabilities", package: "HybridWebViewKit"),
        // Optional SwiftUI container:
        .product(name: "HybridWebSwiftUI", package: "HybridWebViewKit"),
    ]),
    // Plugin unit tests (test targets only):
    .testTarget(name: "MyAppTests", dependencies: [
        .product(name: "HybridWebBridgeTesting", package: "HybridWebViewKit"),
    ]),
]
```

| Product | Contents |
|---|---|
| `HybridWebViewKit` | Core models, runtime and UI (umbrella module) |
| `HybridWebCapabilities` | Built-in bridge plugins that need no privacy usage descriptions |
| `HybridWebDeviceCapabilities` | Camera, photo library and location plugins (require usage descriptions) |
| `HybridWebSwiftUI` | `HybridWebContainer` and session state objects for SwiftUI |
| `HybridWebBridgeTesting` | `HybridWebBridgeTestHarness` for unit-testing bridge plugins without a web view; test targets only, may change before 1.0 |

## Quick start

Show a web page with a progress bar, toolbar and title:

```swift
import HybridWebViewKit

let configuration = HybridWebSessionConfiguration.browser(
    URL(string: "https://example.com/help")!,
    title: .fixedThenPage("Help")
)
let controller = try HybridWebViewController(configuration: configuration)
controller.showsToolbar = true
navigationController?.pushViewController(controller, animated: true)
```

The controller goes back in web history before it pops itself, shows a retry view when loading fails,
and closes its session when it leaves its container.

Observe state with Combine:

```swift
session.statePublisher
    .map(\.title)
    .removeDuplicates()
    .sink { [weak self] title in self?.navigationItem.title = title }
    .store(in: &cancellables)
```

## Session modes

A `HybridWebSession` owns one `WKWebView`. Its mode is chosen once, when it is created:

| | Browser | Local document | Hybrid |
|---|---|---|---|
| Content | Any web page | HTML the app owns | Pages from trusted origins |
| Bridge | Does not exist | Does not exist | Per origin, frame and method |
| Page scripts | On | Off by default | On |
| Appearance | Forced light | Follows the host | Forced light |
| Default title | Page title | Hidden | Page title |

```swift
// Remote pages you do not control.
var browser = HybridWebSessionConfiguration.browser(url)
browser.navigation.allowedExternalSchemes = ["tel", "mailto"]
browser.userAgent = .appendingApplicationName("MyApp/2.0")

// Agreements and rich text, rendered with a nonce-based Content Security Policy.
let document = HybridWebHTMLDocument(title: "Terms", bodyHTML: termsHTML)
let local = HybridWebSessionConfiguration.localDocument(html: document.render())

// Your own pages that call native code.
let bridge = HybridWebBridgeConfiguration(accessRules: [
    HybridWebBridgeAccessRule(
        origin: .exact("https://m.example.com")!,
        methods: .namespaces(["app", "navigation", "share"])
    ),
])
let hybrid = HybridWebSessionConfiguration.hybrid(url, bridge: bridge)
```

Every preset can be adjusted property by property; call `validated()` to catch combinations that can
never work.

## The bridge

Native side — a typed plugin:

```swift
@MainActor
final class GreetingPlugin: HybridWebBridgePlugin {
    struct Request: Decodable { var name: String }
    struct Reply: Encodable { var text: String }

    let namespace = "greeting"
    let events = ["changed"]

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("hello") { (request: Request, _) in
                guard !request.name.isEmpty else {
                    throw HybridWebBridgeError(.invalidParams, message: "name is empty")
                }
                return Reply(text: "Hello, \(request.name)")
            },
        ]
    }
}

let session = try HybridWebSession(configuration: hybrid, plugins: [GreetingPlugin()])
let controller = HybridWebViewController(session: session)
```

Page side — the SDK is injected into trusted documents before any page script runs:

```js
const info = await HybridWeb.ready();      // { version, methods, events }
const { text } = await HybridWeb.call('greeting.hello', { name: 'Ada' });
const off = HybridWeb.on('greeting.changed', (data) => console.log(data));
```

Failed calls reject with a `HybridWebError` whose `code` is stable (`not_authorized`, `invalid_params`,
`timeout`, …). Outside the app `HybridWeb.isAvailable` is `false` and every call rejects with
`unsupported`, so the same page also works in a normal browser. Install the SDK, its browser mock and the
TypeScript declarations (typed parameters and results for every built-in method) from npm:

```bash
npm install hybridweb-bridge
```

Try the mock with [`Example/BrowserPreview`](Example/BrowserPreview); the package is described in the
[JavaScript README](JavaScript/README.md).

Access rules decide *which pages* may call *which methods*. For business rules such as "signed-in users
only", add a `HybridWebBridgeAuthorizing` object.

The bridge is meant for your own, first-party pages. Since November 2025, App Review Guideline 4.7.2
does not let apps extend or expose native platform APIs to third-party mini apps or HTML5 games without
Apple's prior permission. Show third-party content in browser mode, which has no bridge.

## Built-in plugins

```swift
import HybridWebCapabilities
import HybridWebViewKit

let plugins = HybridWebStandardPlugins(store: HybridWebUserDefaultsStore())
let session = try HybridWebSession(configuration: hybrid, plugins: plugins.all)
let controller = HybridWebViewController(session: session)
plugins.useSystemUI(in: controller) // keep `plugins` alive as long as the session
```

| Namespace | Methods / events |
|---|---|
| `app` | `getInfo`; events `lifecycle`, `visibility`, `themeChanged`, `safeAreaChanged` |
| `navigation` | Title, up to two bar buttons, back interception, close |
| `ui` | Toast, loading, alert, confirm, action sheet |
| `share` | `open` (system share sheet) |
| `clipboard` | `writeText`; `readText` is off by default |
| `haptics` | `impact`, `selection`, `notification` |
| `network` | Status and `changed` event |
| `storage` | Per-origin key-value storage with a quota |
| `router` | `open` through your route handler, `openExternal` for allowed schemes |
| `media` | `pickImages` (downscaled JPEG data URLs within a size budget) |
| `file` | `download` with Quick Look preview |
| `scanner` | `scan` through a replaceable code scanner |
| `camera`, `album`, `location` | In `HybridWebDeviceCapabilities`; check usage descriptions and permissions first |

Every host service (`HybridWebInterfacePresenting`, `HybridWebSharing`, `HybridWebImagePicking`, …) is
a protocol with a UIKit default, so you can swap in your app's own components.

## Navigation policies

Every navigation passes a fixed chain: built-in safety rules first, then your host policies in order,
then an optional asynchronous policy with a timeout.

```swift
var configuration = HybridWebSessionConfiguration.browser(url)
configuration.navigation.hostPolicies = [
    HybridWebNavigationPolicyClosure { request in
        guard let url = request.url, url.host == "pay.example.com" else { return nil } // nil = no opinion
        return .route(url) // handled by session.routeHandler
    },
]
```

Decisions are `allow`, `cancel`, `openExternally(URL)`, `route(URL)`, `download` and
`replace(URLRequest)`. Host policies can never re-enable what the built-in rules block.

## Embedding

`HybridWebView` displays a session inside any view hierarchy, for example between native views or in a
table view cell:

```swift
let webView = HybridWebView(session: session, layoutMode: .selfSizing(.resizeObserver))
stackView.addArrangedSubview(webView)
session.load()
```

Self-sizing views report their content height (also when it shrinks), and `unloadContent()` /
`restoreContentIfNeeded()` release memory for off-screen pages.

### SwiftUI

Add the `HybridWebSwiftUI` product. The container shows a session you own; a state object keeps it alive
and publishes its state:

```swift
import HybridWebSwiftUI
import HybridWebViewKit
import SwiftUI

struct HelpScreen: View {
    @StateObject private var sessionObject: HybridWebSessionObject

    init(session: HybridWebSession) {
        _sessionObject = StateObject(wrappedValue: HybridWebSessionObject(session: session))
    }

    var body: some View {
        HybridWebContainer(session: sessionObject.session)
            .onCloseRequest { /* the page asked to close */ }
    }
}
```

On iOS 17, `HybridWebSessionModel` does the same with Observation; create it once, as described in the
SwiftUI article of the documentation.

## Architecture

```mermaid
graph TD
    Kit[HybridWebViewKit<br/>umbrella] --> UI[HybridWebUI]
    Kit --> Runtime[HybridWebRuntime]
    Kit --> Core[HybridWebCore]
    UI --> Runtime
    UI --> Core
    Runtime --> Core
    Cap[HybridWebCapabilities] --> UI
    Cap --> Runtime
    Dev[HybridWebDeviceCapabilities] --> Cap
    SUI[HybridWebSwiftUI] --> UI
    SUI --> Runtime
```

| Module | Responsibility |
|---|---|
| `HybridWebCore` | Pure models: configuration, origins, navigation policy chain, bridge wire protocol, JSON values, errors, diagnostics. No UIKit or WebKit. |
| `HybridWebRuntime` | `HybridWebSession`, WebKit delegates, bridge kernel and transport, virtual hosts, downloads, recovery. |
| `HybridWebUI` | `HybridWebView`, `HybridWebViewController` and reusable UI parts, dialogs, file preview. |
| `HybridWebCapabilities` | Built-in bridge plugins and their replaceable host services. |
| `HybridWebDeviceCapabilities` | Plugins that need privacy usage descriptions. |
| `HybridWebSwiftUI` | `HybridWebContainer` and the session state objects; wraps `HybridWebViewController` for SwiftUI. |
| `HybridWebBridgeTesting` | `HybridWebBridgeTestHarness`: drives the bridge with real messages and no web view, for plugin unit tests. |

Layering is enforced by the compiler through target dependencies, and by
[`scripts/check_package.py`](scripts/check_package.py) for what the compiler cannot check.

## Documentation

The DocC catalog in [`Sources/HybridWebViewKit/HybridWebViewKit.docc`](Sources/HybridWebViewKit/HybridWebViewKit.docc)
covers getting started, session modes, the security model, SwiftUI, writing plugins, the JavaScript SDK and
migrating from a custom `WKWebView` controller. Build it locally:

```bash
xcodebuild docbuild -scheme HybridWebViewKit-Package \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath .build/docs
```

The JavaScript SDK has its own [README](JavaScript/README.md).

## Example app

[`Example/`](Example) contains a UIKit app with an interactive demo for every feature, grouped by topic:
browser mode, a self-sizing local document and a SwiftUI container; typed bridge calls and events, the
standard and device plugins, access rules and limits; navigation policies, popup windows, external sign-in,
HTTP authentication and public key pinning; downloads, cookie sync and loading errors; and the event stream.
Every demo works offline from bundled pages or a small HTTP server inside the app; a few optional steps use
the internet. The project also has unit tests for the demo's custom plugin and a browser preview of its
bridge page.

```bash
open Example/HybridWebDemo.xcodeproj
```

[`Example/README.md`](Example/README.md) lists what each demo shows and how to add a new one.

## Development

```bash
scripts/test.sh                    # XCTest on the oldest installed iOS Simulator, then the JS SDK tests
scripts/test.sh --all-os           # once on every installed iOS version
python3 scripts/check_package.py   # import allow-list, layering, concurrency and JS bundle checks
swiftlint lint --strict            # style
node JavaScript/scripts/build.mjs  # rebuild the bundled SDK after changing JavaScript/src
```

Runtime tests start a local HTTP server on `127.0.0.1` (see `Tests/HybridWebTestSupport`).

## Security

See [SECURITY.md](SECURITY.md) for the threat model, the host app's responsibilities and how to report a
vulnerability privately. Please do not open public issues for security problems.

## Contributing

Issues and pull requests are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md) before you start, and note
that this project follows a [Code of Conduct](CODE_OF_CONDUCT.md).

## License

HybridWebViewKit is released under the MIT License. See [LICENSE](LICENSE).
