# HybridWebDemo

A small UIKit app that shows how to use HybridWebViewKit. It depends on the package through a local
path (`..`), so it always builds against the sources in this repository.

| Demo | Shows |
|---|---|
| Browser | Browser mode in `HybridWebViewController` with toolbar, progress, page title, an appended user agent and allowed `mailto:` / `tel:` links |
| Local document | A self-sizing `HybridWebView` between native views; `HybridWebHTMLDocument` with its Content Security Policy; following dark mode with an appearance adapter; links opening externally |
| Hybrid page | A page served from a virtual host (`demo-app://playground`), the standard plugins from `HybridWebCapabilities`, a custom typed plugin with an event, and calls refused by access rules |
| Navigation policy | A screen composed from `HybridWebView`, `HybridWebProgressBar` and `HybridWebNavigationItemCoordinator`; a host policy that cancels and routes; built-in rules for plain HTTP and unknown schemes |
| Basic authentication | `HybridWebHTTPCredentialHandler` as the session's authentication handler, with a non-persistent data store. Enter the address, user name and password of a Basic-protected https page you control; the demo contains no account |
| Popup windows | `HybridWebNewWindowBehavior.popup` with `HybridWebViewController` as the default popup presenter: `window.open`, a blank window navigated later and a `target="_blank"` link each open a sheet. Windows opened by script report back with `postMessage` and close themselves with `window.close()`; the close button and swiping down close them too. Both pages are bundled; no account or third-party page is involved |
| External sign-in | `HybridWebExternalAuthenticator` hands a link and a blank window sent to an identity provider to the system's sign-in sheet (`ASWebAuthenticationSession`); the window's hand-off belongs to the opener. Events and results appear in a panel below the page. The provider (`https://example.com/oauth/...`) and the callback scheme are placeholders to replace with your provider's values; the sheet shows only the domain's placeholder page, and closing it reports `cancelled`. No account is involved |
| SwiftUI container | `HybridWebContainer` from the `HybridWebSwiftUI` product: the page title and progress, the container's own back button once the page has history, page-defined toolbar buttons served by a `HybridWebNavigationBarHosting` adapter with `backInterception(_:)`, and `navigation.close` / `window.close()` reaching `onCloseRequest(_:)`. `HybridWebSessionObject` on iOS 15 and 16, `HybridWebSessionModel` on iOS 17 and later. The page is bundled |

Diagnostic events of every session are printed to the console (`Logger` subsystem `HybridWebDemo`). In
debug builds the web views can be inspected with Safari's Develop menu.

## Run

Open `HybridWebDemo.xcodeproj` in Xcode, choose an iOS Simulator and run. To build from the command line:

```bash
xcodebuild build -project HybridWebDemo.xcodeproj -scheme HybridWebDemo \
  -destination 'generic/platform=iOS Simulator'
```

The project is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen) from `project.yml`.
After changing `project.yml`, regenerate it:

```bash
xcodegen generate
```

The Browser demo, the external links and the External sign-in sheet need network access. All other pages are bundled.
