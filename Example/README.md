# HybridWebDemo

A UIKit app with an interactive demo for every feature of HybridWebViewKit. It depends on the package
through a local path (`..`), so it always builds against the sources in this repository.

Every demo works offline. Pages are bundled with the app and served from a virtual host, or from a small
HTTP server that the app starts on `127.0.0.1` when a demo needs real HTTP (status codes, headers,
cookies, downloads, authentication). A few optional steps use the internet: the live check in *Public Key
Pinning*, the *Your Own Server* section of *HTTP Authentication*, the system sign-in sheet in *External
Sign-In*, and the external links in *Browser Mode* and *Local Document*.

## Run

Open `HybridWebDemo.xcodeproj` in Xcode, choose an iOS 15 or later simulator and run. From the command
line:

```bash
xcodebuild build -project HybridWebDemo.xcodeproj -scheme HybridWebDemo \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

To open a demo directly at launch, pass its ID (see the table below) as a launch argument, for example
to take screenshots:

```bash
xcrun simctl launch booted com.example.HybridWebDemo -DemoID bridge-basics
```

In debug builds every web view can be inspected with Safari's Develop menu. Diagnostic events are also
written to the unified log (subsystem `HybridWebDemo`).

## Demos

| Category | Demo (ID) | Shows |
|---|---|---|
| Basics | Browser Mode (`browser`) | `HybridWebViewController` in browser mode: toolbar, progress, page title, find in page, an appended user agent, allowed `mailto:` and `tel:` links, a blocked unknown scheme and a slow page |
| Basics | Local Document (`local-document`) | A self-sizing `HybridWebView` between native views; `HybridWebHTMLDocument` with scripts off; an appearance adapter that follows dark mode; links that open outside the app |
| Basics | SwiftUI Container (`swiftui-container`) | `HybridWebContainer` from the `HybridWebSwiftUI` product: the page title and progress, the container's own back button once the page has history, page-defined toolbar buttons served by a `HybridWebNavigationBarHosting` adapter with `backInterception(_:)`, and `navigation.close` / `window.close()` reaching `onCloseRequest(_:)`. `HybridWebSessionObject` on iOS 15 and 16, `HybridWebSessionModel` on iOS 17 and later. The page is bundled |
| Bridge & Plugins | JavaScript Bridge (`bridge-basics`) | Hybrid mode on a virtual host; a custom `HybridWebBridgePlugin` with a typed method, an event pushed with `emit`, and stable error codes |
| Bridge & Plugins | Standard Plugins (`standard-plugins`) | `HybridWebStandardPlugins`: app info and lifecycle events, toast, alert, confirm, action sheet, loading, navigation bar title and buttons, back interception, share, clipboard, haptics, network status, storage, routes, picking images, file download and preview, and a scanner backed by the app |
| Bridge & Plugins | Device Plugins (`device-plugins`) | `HybridWebDeviceCapabilities`: camera, saving to the photo library and location, including what a denied permission returns |
| Bridge & Plugins | Access Control (`access-control`) | Access rules per origin, frame and method; a `HybridWebBridgeAuthorizing` object that requires sign-in (`rejected_by_host`); an embedded frame with fewer rights; message size and rate limits |
| Security | Navigation Policy (`navigation-policy`) | A screen composed from `HybridWebView`, `HybridWebProgressBar` and `HybridWebNavigationItemCoordinator`; host policies that cancel, route and replace; an async policy with a timeout; the rule behind every decision |
| Security | Popup Windows (`popups`) | `HybridWebNewWindowBehavior.popup` with `HybridWebViewController` as the default popup presenter: `window.open`, a blank window navigated later and a `target="_blank"` link each open a sheet. Windows opened by script report back with `postMessage` and close themselves with `window.close()`; the close button and swiping down close them too. Both pages are bundled; no account or third-party page is involved |
| Security | External Sign-In (`external-sign-in`) | `HybridWebExternalAuthenticator` hands a link and a blank window sent to an identity provider to the system's sign-in sheet (`ASWebAuthenticationSession`); the window's hand-off belongs to the opener. Events and results appear in a panel below the page and in the event log. The provider (`https://example.com/oauth/...`) and the callback scheme are placeholders to replace with your provider's values; the sheet shows only the domain's placeholder page, and closing it reports `cancelled`. No account is involved |
| Security | HTTP Authentication (`http-authentication`) | `HybridWebHTTPCredentialHandler`, a custom handler that asks the user, and no handler, against a Basic-protected page on the local server (test account `demo` / `hybridweb`) |
| Security | Public Key Pinning (`public-key-pinning`) | `validated()` catching invalid pin setups before any load, and a live connection with a wrong pin and without pins |
| Network & Storage | Downloads (`downloads`) | `HybridWebDownloadPolicy` with a size limit; attachments and the `download` attribute; `HybridWebFilePreviewDownloadHandler` with Quick Look; the error for a file over the limit |
| Network & Storage | Cookies (`cookies`) | `session.cookies()`, `setCookie` and `deleteCookies`; `HybridWebCookieSync` between the web view and `HTTPCookieStorage`; HTTP-only cookies |
| Network & Storage | Loading & Errors (`loading-errors`) | Request header and cookie providers, pull to refresh, the progress bar for a slow page, and the error page for 404, 500 and an unreachable host |
| Diagnostics | Event Log (`event-log`) | Every `HybridWebEvent` of every demo, from a `HybridWebObservabilitySink` |

Each demo has an **About** button (ⓘ) with the steps to try, the API it uses, and links to its source
file and the matching guide. The **Event Log** button shows the events of the current demo or of all
demos.

## Tests and browser preview

`HybridWebDemoTests` unit-tests `GreetingPlugin`, the custom plugin of the JavaScript Bridge demo, with
`HybridWebBridgeTestHarness` from the `HybridWebBridgeTesting` product: no web view, no page and no app
window. The test bundle compiles `Demos/Bridge/GreetingPlugin.swift` itself instead of loading the app.
`HybridWebDemoUITests` launches the app on the Standard Plugins demo and taps the native dialogs its page
asks for, checking that the page receives the tapped button's answer; the package's own tests run without a
host app, where UIKit never finishes presenting an alert. Run the tests on any iOS simulator:

```bash
xcodebuild test -project HybridWebDemo.xcodeproj -scheme HybridWebDemo \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' CODE_SIGNING_ALLOWED=NO
```

[`BrowserPreview/`](BrowserPreview) runs the JavaScript Bridge page (`Resources/Web/bridge.html` with
`demo.css` and `demo.js`) in a desktop browser against the SDK's mock (`JavaScript/mock/hybridweb-mock.js`),
whose handlers mirror `GreetingPlugin`. From the repository root run `python3 -m http.server`, then open
`http://localhost:8000/Example/BrowserPreview/`. `BrowserPreview/greeting.d.ts` declares the plugin's
methods and events for TypeScript. Neither file is part of the app.

## Project layout

```
HybridWebDemo/
├── App/            AppDelegate and SceneDelegate (reads the -DemoID launch argument)
├── Catalog/        Demo (the model), DemoCatalog (the list), DemoContext (shared services)
├── Home/           The grouped demo list
├── Demos/<Category>/<Name>Demo.swift   One file per demo (plus GreetingPlugin.swift, shared with the tests)
├── Shared/         Event store and log, local HTTP server, About sheet, navigation bar items, icons
└── Resources/Web/  Demo pages, plus demo.css and demo.js shared by all of them
```

`demo.css` follows `prefers-color-scheme`, uses the system font and respects the safe area. `demo.js`
adds a console to each page and a few helpers: `Demo.call` logs a bridge call with its result and
duration, `Demo.connect` shows the bridge status, and elements with `data-call="namespace.method"` call
that method when tapped.

## Add a demo

When you add or change a public feature of the package, add or update its demo in the same pull request.

1. Create `Demos/<Category>/<Name>Demo.swift` with a `Demo` declaration and a factory:

   ```swift
   import HybridWebViewKit
   import UIKit

   extension Demo {
       static let myFeature = Demo(
           id: "my-feature",                       // used by -DemoID
           category: .bridge,
           title: "My Feature",
           summary: "One line for the home screen",
           symbolName: "sparkles",                 // an SF Symbol available on iOS 15
           tint: .teal,
           overview: "What the demo shows and why.",
           steps: ["What to tap first.", "What to look for."],
           apis: ["HybridWebSomething"],
           sourceFile: "Demos/Bridge/MyFeatureDemo.swift",
           article: nil,                           // or a DocC article, see DemoArticle
           makeViewController: MyFeatureDemo.make
       )
   }

   enum MyFeatureDemo {
       @MainActor
       static func make(context: DemoContext) throws -> UIViewController {
           let virtualHost = try DemoWebContent.virtualHost(scheme: "demo-mine", host: "page", page: "my-feature.html")
           var configuration = HybridWebSessionConfiguration(
               mode: .browser,
               content: .virtualHost(virtualHost, path: "/index.html")
           )
           configuration.applyDemoDefaults(eventSink: context.eventSink(for: .myFeature))
           let controller = HybridWebViewController(session: try HybridWebSession(configuration: configuration))
           DemoChrome.install(on: controller, demo: .myFeature, context: context)
           return controller
       }
   }
   ```

   `make` may also be `async`. Demos that need real HTTP register routes on `context.server` and load
   `try await context.serverURL()`; see `DownloadsDemo.swift`. Objects that the package holds weakly
   (route handlers, download handlers, plugin UI services) are kept with
   `context.keepAlive(_:whileOpen:)`.

2. Add one line to `DemoCatalog.all`, in the position the home screen should show it.
3. Put the page in `Resources/Web/`. Link `/assets/demo.css` and `/assets/demo.js`, which both the
   virtual host and the local server provide, and reuse the existing classes (`hero`, `group`, `card`,
   `row`, `note`).
4. Regenerate the project (below), build, and open the demo in light and dark mode.
5. Add the demo to the table in this file.

## Regenerate the project

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.
Run it after adding, removing or renaming files:

```bash
cd Example && xcodegen generate
```

XcodeGen names the package reference after the folder that contains `Example/`. Run it from a checkout
whose folder is named `HybridWebViewKit`, so that the committed project does not change by accident.
