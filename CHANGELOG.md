# Changelog

All notable changes to this package are documented here. The project follows
[Semantic Versioning](https://semver.org); before 1.0 minor versions may contain breaking changes.

## [Unreleased]

## [0.3.3] - 2026-12-15

### Fixed
- An opaque `HybridWebView` painted the area behind a page shorter than the view with the system background
  instead of the page's own background, which showed as a strip of a different color, for example over the
  home indicator in a popup's sheet. The view no longer sets the color of the web view's scroll view, so
  WebKit derives it from the `<html>` and `<body>` backgrounds; transparent views still clear it.
  Affected every release since 0.1.0.

### Changed
- The documentation builds without warnings. On the landing page, the "Authentication" topic group is now
  called "Authentication and key pinning", so links to the Authentication Challenges article are no longer
  ambiguous, and the `managesNavigationItem` reference to `HybridWebNavigationBarHosting`, which lives in
  another module, is no longer a broken link.
- The README shows the platform and Swift version badges of the Swift Package Index, which now lists the
  package.

## [0.3.2] - 2026-12-15

### Changed
- Library sources stay within 120 columns, so apps that vendor the package and lint it with that common limit
  need no exceptions. The root SwiftLint `line_length` limit is now 120 (was 160); `Tests/` and
  `Example/HybridWebDemo/` keep 160 through nested configurations. Only line wrapping changed; no API or behavior
  changes.

## [0.3.1] - 2026-12-15

### Fixed
- Native dialogs answered with the default instead of the tapped button: `ui.confirm` always answered
  `{"confirmed": false}`, `ui.actionSheet` `{"index": null}`, and the page's `window.confirm()` and
  `prompt()` returned `false` and `null`. When a button is tapped, UIKit calls the alert's
  `viewDidDisappear` before the button's handler, and the fallback that answers dialogs closed without a tap
  ran first. The fallback now waits for the next turn of the main queue; dialogs closed another way still
  answer the default. Affected every release since 0.1.0. `HybridWebDemoUITests`, a new UI test target of the
  example app, taps real dialogs of the Standard Plugins demo.

### Changed
- The example app was rebuilt as a catalog with an interactive, offline demo for every feature, grouped by
  topic, with an About sheet, a shared event log and a `-DemoID` launch argument. The popup, external sign-in
  and SwiftUI demos are part of it. New or changed public features now come with a demo (see
  `CONTRIBUTING.md`).
- `HybridWebDemoTests` now tests the bridge demo's `GreetingPlugin` (`hello`, `countdown` with the
  `greeting.tick` event, `wait` and `fail`) and compiles the plugin into the test bundle instead of loading
  the app. `Example/BrowserPreview` runs the same demo page against the mock, and
  `Example/BrowserPreview/greeting.d.ts` types the plugin. The previous test target was hosted by the app and
  linked a second copy of the package, so errors thrown by the plugin reached the harness as `internal_error`
  without their message; its assertions were too weak to notice.
- Documentation: Testing Bridge Plugins explains how to avoid a second copy of the package when the plugins
  live in an app target: compile them into a test target without a host app, or move them into their own
  package or framework.
- The README (English and Chinese) opens with an animation of a bridge call, shows screenshots of the example
  app and draws the module architecture and the checks of a bridge call as diagrams. The JavaScript
  documentation now says that `hybridweb-bridge` is not on npm yet and how to install it from a clone.

## [0.3.0] - 2026-12-14

### Added
- JavaScript browser mock `JavaScript/mock/hybridweb-mock.js` (`HybridWebMock`, types in
  `JavaScript/types/hybridweb-mock.d.ts`): fakes the native transport so pages that use the SDK run in a
  desktop browser, with handlers, failures, denied methods, events, latency, timeouts, message size limits and
  simulated navigation. It installs only on development hosts (`localhost`, `127.0.0.1`, `[::1]`,
  `*.localhost`, `*.test`, `file:`, plus `allowedHosts`) and never inside the app. Not part of the app's
  resources; `Example/BrowserPreview` shows it with the demo page.
- `HybridWebSession.authenticationHandler` (`HybridWebAuthenticationChallengeHandling`) answers the
  authentication challenges of the web view and its downloads. Without a handler, challenges are now
  answered explicitly with `performDefaultHandling`. Before, the session did not implement the challenge
  delegate methods; the SDK headers describe that case as rejecting the protection space, while WebKit's
  observable behavior was default handling, which the explicit answer keeps. The session retains its handler.
  Closing the session cancels challenges still waiting for the handler at once and ignores the handler's
  late answers.
- `HybridWebAuthenticationResponse`, `HybridWebAuthenticationHandlerChain` (first non-`nil` answer wins) and
  `HybridWebHTTPCredentialHandler` (fixed Basic, Digest and NTLM credentials per host; answers only the
  first attempt and, unless `allowsInsecureTransport` is set, never when the protection space would send
  the password in clear text, such as Basic over plain `http`; Digest and NTLM may be answered over `http`).
- Public key pinning: `HybridWebNavigationConfiguration.publicKeyPins` (`HybridWebPublicKeyPin`, SHA-256 of
  the SubjectPublicKeyInfo). Any certificate in the chain may match, and certificates that cannot be read
  are skipped; hosts compare case-insensitively and without a trailing dot. A failed check cancels the
  connection, cannot be overruled by the handler and is recorded as
  `HybridWebEvent.publicKeyPinMismatch(host:reason:)` with a `HybridWebPinFailureReason`. Pins are empty
  by default.
- `HybridWebConfigurationError.invalidPublicKeyPin(_:)` (a pin host that is not a bare ASCII host name,
  for example with a scheme, path, port, whitespace, `*`, an empty label or non-ASCII characters; write
  internationalized names in punycode; or a missing or malformed hash), `.publicKeyPinsRequireIsolatedDataStore` (pins
  need a `.nonPersistent` or `.identified` data store) and `.conflictingPublicKeyPins` (thrown by the
  session initializer when the same identified data store was used with different pins earlier in the
  process, even by a session that has closed since; a store keeps one set of pins for its whole life.
  Within a running process, use a new identifier to change them; to reuse an identifier with other pins in
  a later launch, remove the store's data first).
- Documentation: the Authentication Challenges article.
- Cookies of a session's website data store: `HybridWebSession.cookies(for:)` (all cookies, or those a
  request to the URL would carry), `setCookie(_:)` (returns `false` for a cookie with an empty name or
  domain, or one Foundation cannot represent) and `deleteCookies(where:)`. `HybridWebCookie` gains
  `init(_:)` from an `HTTPCookie` and `isApplicable(to:)`. The default data store, and so its cookies, is
  shared by every session that uses it.
- `HybridWebCookieSync` keeps the cookies of selected domains (`HybridWebCookieDomain`: `.exact` or
  `.domainAndSubdomains`) equal between an `HTTPCookieStorage` and a session's data store, in both
  directions or one (`HybridWebCookieSyncDirection`). HTTP-only cookies are left alone unless
  `includesHTTPOnlyCookies` is set. `start()` aligns both sides first, with the app's value winning
  conflicts; afterwards additions, changes and deletions are copied as each side reports them, and once
  more on every main-frame commit. On the iOS 18.3 and 26.0 simulators WebKit reported no cookie changes
  for `.nonPersistent` and `.identified` data stores (not verified on devices); with those stores a cookie
  the page sets without navigating, for example with `fetch`, reaches the app only at the next main-frame
  commit or the next change on the app's side. A cookie the other side does not store or refuses to
  overwrite is recorded once per value as `HybridWebEvent.cookieSyncRejected(name:domain:)`, without its
  value, and that value is not retried. Synchronization stops with `stop()`, when the session closes, or when the object is released.
  Without a sync object nothing is synchronized.
- Popup windows: with `HybridWebNewWindowBehavior.popup`, a window the page opens with `window.open` or a
  `target="_blank"` link becomes a child `HybridWebSession` that a `HybridWebPopupPresenting` object shows
  (`present(popup:openedBy:)`, `dismiss(popup:)`), for example a sign-in window that reports back
  through `window.opener.postMessage`. New session members: `popupPresenter` (held weakly; popups do not
  inherit it, so a popup's own windows load inside it), `opener`, `popups` and `isPopup`. A popup is
  in browser mode with no bridge, is judged by the opener's navigation rules, shares the opener's data
  store, cookies and public key pins, and takes the opener's dialog presenter, download, route and
  authentication handlers and external URL opener. It shows its own page's title, whatever the opener's
  title policy. A hybrid opener's `untrustedNavigationInHybridMode` (`.cancel` or `.openExternally`)
  also applies, with the opener's trusted origins, to every main-frame navigation of its popups, such as
  setting the location of a window opened as `about:blank`. `window.open()` without an address opens
  `about:blank`. Pages must open windows during a user gesture; `javaScriptCanOpenWindowsAutomatically`
  stays off. Without a presenter the request loads in the opener's web view. The session ends a popup
  in one way, calling `dismiss(popup:)` once and then closing it: when its page calls `window.close()`
  (no `HybridWebSessionActivity.closeRequested` is sent for popups), when its opener closes, and when its
  first navigation, or a redirect of it, is refused before a page was committed (`.openExternally` and
  `.route` hand-offs still happen). A presenter that closes the popup in `present(popup:openedBy:)` makes
  `window.open` return `null`, and no `.opened` event is recorded. A popup the host
  closes with `close()` is not dismissed. Diagnostics: `HybridWebEvent.popup(_:)` with
  `HybridWebPopupEvent.opened`, `.fellBackToCurrentView` and `.closedBeforeFirstNavigation`. The default
  stays `.loadInCurrentView`.
- `HybridWebViewController` is a `HybridWebPopupPresenting`: when its view loads it becomes the session's
  `popupPresenter` unless the host set one. It presents each popup in a new controller inside a
  `UINavigationController` as a page sheet, from the topmost view controller above it, with a close
  button on the left; the sheet shows the popup page's title, or its host. The close button and swiping
  the sheet down close the popup. A popup's controller never loads its session and ignores close
  requests, which its presenter handles. If the popup would use the opener controller's built-in download
  handler, the popup's controller gets its own. When UIKit refuses the presentation, for example because
  the controller is not in a window, the popup is closed. Sessions that keep the default new-window
  behavior are unaffected.
- Documentation and Example: popup windows in the Security Model and Migrating from WKWebView articles,
  and a Popup windows demo.
- External sign-in in `HybridWebCapabilities`: `HybridWebExternalAuthenticator` hands identity-provider
  pages that refuse embedded web views to `ASWebAuthenticationSession`. Add its `navigationPolicy` to the
  host policies and make it the session's `routeHandler`; URLs that match no rule, including bridge routes,
  go to `fallbackRouteHandler`. The session holds its route handler weakly and the authenticator holds its
  fallback route handler weakly, so keep a strong reference to the authenticator.
  `HybridWebExternalAuthenticationRule` describes a provider:
  `hosts(_:pathPrefix:callback:prefersEphemeralSession:)` matches `https` URLs on exact hosts
  (case-insensitive, port ignored) whose percent-decoded path equals the prefix or continues below it at a
  `/`, or pass your own `matches` closure; the navigation policy routes only `GET` main-frame navigations
  and new-window requests (a `POST`, such as a SAML POST binding, cannot be handed off and continues through
  the remaining rules), while bridge routes that match a rule are handed off too. Callbacks are a custom
  scheme, or an `https` host and path on iOS 17.4 and later
  (`HybridWebExternalAuthenticationError.httpsCallbackUnavailable` earlier, `.emptyCallbackScheme` for an
  empty scheme, `.invalidCallback` for a scheme that is not a valid URL scheme or an `https` host that is
  not a bare host name or path that does not start with `/`). Results
  (`HybridWebExternalAuthenticationResult`: `.callback`, `.cancelled`, `.failed`) go to the optional
  `completion`; without one, a callback the session may show (a trusted origin in hybrid mode, `http` or
  `https` in browser mode) is loaded unless it matches a rule, and any other is dropped. One sign-in runs at
  a time. A hand-off started by a popup's navigation belongs to the popup's opener; a popup routed after its
  first page stays open, and the callback loads in the opener. Closing the owning session cancels the
  sign-in without delivering a result. Diagnostics: `HybridWebEvent.externalAuthentication(_:)` with
  `HybridWebExternalAuthenticationEvent` (`.started`, `.busy`, `.callbackReceived`, `.callbackDropped`,
  `.cancelled`, `.failed`). Only redirect-style sign-in can be handed off; flows that report through
  `window.opener.postMessage` need `.popup`. `scripts/check_package.py` allows `AuthenticationServices`.
- Documentation and Example: an External sign-in section in the Authentication Challenges article, and an
  External sign-in demo with a placeholder provider.
- SwiftUI support in the new product `HybridWebSwiftUI` (iOS 15 and later):
  - `HybridWebContainer(session:navigationBar:prepare:)` shows a session the host owns in a
    `HybridWebViewController`; it never creates or closes the session. `prepare` configures each controller
    the container creates. `.onCloseRequest(_:)` handles `window.close()` and `navigation.close` (without it
    the container calls the environment's `dismiss`), and `.backInterception(_:)` hands the back button to
    the page and only takes effect with `HybridWebContainerNavigationBar.automatic`.
  - `HybridWebContainerNavigationBar` (`.automatic`, `.none`) chooses whether the container manages the
    navigation title and the back and close buttons. While the page has history the container hides the
    system back button and shows its own, and an edge swipe goes back in the page, as in the UIKit controller.
    A close button appears only together with the in-page back button, in a sheet and also in a pushed
    container, because SwiftUI cannot tell the two apart.
  - `HybridWebSessionObject` (`ObservableObject`) and `HybridWebSessionModel` (Observation, iOS 17 and
    later) publish a session's `state`. Both take `init(session:closesSessionOnRelease:)`, which defaults to
    `true`: releasing the object closes the session, so only one state object per session may close it.
    `scripts/check_package.py` allows `SwiftUI` and `Observation` only in this target and its tests.
  - `HybridWebViewController.managesNavigationItem` (default `true`) lets a host such as SwiftUI own the
    navigation bar, and `HybridWebViewController.closeRequestHandler` (default `nil`) replaces popping or
    dismissing when the page asks to close. Defaults keep the previous behavior.
- Documentation and Example: a SwiftUI article (state objects, the navigation bar, close requests, popups and
  a page buttons adapter for `HybridWebNavigationBarHosting`), README sections, and a SwiftUI container demo.
- Plugin unit tests without a web view, in the new product `HybridWebBridgeTesting` for test targets. It may
  change before 1.0, and every change will be named here.
  - `HybridWebBridgeTestHarness` creates its own hybrid session and sends calls into the production bridge
    code as JSON text: `call`, `callResult`, `start` (returns a `HybridWebBridgeTestPendingCall`), `sendRaw`,
    `handshake`, `simulateDocumentChange`, `close`, plus `emittedEvents`, `waitForEvent` (returns a `HybridWebBridgeTestEvent`: the event and whether the
    page would have received it) and `diagnostics`.
    Access rules, the handshake, limits and timeouts are those of a real page; the harness has no way to skip
    them and only operates on the session it creates.
  - `HybridWebBridgeTestFrame`, `HybridWebBridgeTestResponse`, `HybridWebBridgeTestEvent` and
    `HybridWebBridgeTestTimeout` describe the calling frame, replies, recorded events and a timed-out wait.
    The product imports neither XCTest nor Swift Testing.
  - The bridge kernel and its frame type, plus an event observation hook on the session, became `package`
    level for the harness. No other public API changed.
- Documentation and Example: a Testing Bridge Plugins article, a test section in Writing Plugins, and
  `HybridWebDemoTests` in the Example project, which tests the demo's `GreetingPlugin` with the harness.
  The package's own storage and navigation plugin tests now use the harness.
- The JavaScript SDK is ready to publish on npm as `hybridweb-bridge` 1.1.0 (the package version follows
  `SDK_VERSION` and is independent of the Swift package). It ships the SDK (`hybridweb-bridge`), the browser
  mock (`hybridweb-bridge/mock`), their TypeScript declarations (also for TypeScript 5 projects on
  `moduleResolution: node`, through `typesVersions`) and a `LICENSE`. Both entry points are plain scripts that
  define globals (`HybridWeb`, `HybridWebMock`) and export nothing, so they load with `import` and `require`;
  the package exports types only. `JavaScript/scripts/check-npm-package.mjs`, run in CI and before publishing,
  checks that the version equals the SDK's, that every referenced file exists and that `npm pack` lists
  exactly the intended files. The package was named `@hybridweb/bridge` and `private` before, so it was never
  published.
- Per-method TypeScript types for the built-in plugins (`JavaScript/types/builtin-plugins.d.ts`): every built-in
  method and event with its parameters, result or data, in the global interfaces `HybridWebMethodMap` and
  `HybridWebEventMap`. Host plugins add theirs by declaration merging; see the JavaScript SDK article. New
  exported types: `HybridWebMethodMap`, `HybridWebEventMap`, `HybridWebCallArgs`, `HybridWebUndeclared`,
  `HybridWebImage`, `HybridWebNetworkStatus`, `HybridWebSafeArea` and `HybridWebNavigationButton`. The globals
  `HybridWeb` and `HybridWebMock` are declared next to `window.HybridWeb` and `window.HybridWebMock`.
  `JavaScript/scripts/check-types.mjs` and a Swift test read the same manifest
  (`Tests/HybridWebCapabilitiesTests/Fixtures/BuiltInPlugins.json`), so the typed names stay equal to the
  plugins' real methods and events.

### Changed
- `HybridWeb.call`, `on` and `has`, and the mock's `handle`, are typed per built-in method: parameters are
  checked and results are no longer `unknown`. This tightens the types: a call to a built-in method with wrong
  or missing parameters, or a mock handler with the wrong result, that compiled before is now an error. An
  explicit type argument, as in `HybridWeb.call<Result>('ns.method', params)`, `on<Data>(…)` or
  `handle<Result>(…)`, bypasses the per-method typing, also for declared names; for `call` and `on` this keeps
  code written against the 1.0 types compiling.
- `HybridWebError` is exported from the declarations as a type only. They declared a class export before,
  which the SDK file never provided; test errors with `error instanceof HybridWeb.HybridWebError`.
- The bundled SDK reports `sdkVersion` 1.1.0. The field is informational and does not affect negotiation.
- After `HybridWebSession.close()`, the web view keeps an internal navigation delegate that cancels every
  navigation action, navigation response and authentication challenge for as long as the session exists.
  Before, the closed session removed its navigation delegate, so a load started on the web view afterwards
  ran unchecked. `close()` also sets `authenticationHandler` to `nil`.
- `HybridWebStandardPlugins.useSystemUI(in:)` no longer sets `navigation.host` on a `HybridWebViewController` whose
  `managesNavigationItem` is `false`; the host that owns the navigation bar serves it. Controllers that manage
  their navigation item behave as before.
- Source-breaking for exhaustive `switch` statements: new cases `HybridWebEvent.publicKeyPinMismatch(host:reason:)`,
  `HybridWebEvent.cookieSyncRejected(name:domain:)`, `HybridWebConfigurationError.invalidPublicKeyPin(_:)`,
  `.publicKeyPinsRequireIsolatedDataStore` and `.conflictingPublicKeyPins`, `HybridWebNewWindowBehavior.popup`,
  `HybridWebEvent.popup(_:)` (`HybridWebPopupEvent`) and
  `HybridWebEvent.externalAuthentication(_:)` (`HybridWebExternalAuthenticationEvent`).

### Fixed
- A download without `Content-Length` that grew past `HybridWebDownloadPolicy.maxBytes` while still
  transferring was cancelled but never reported, and its partial file was left behind: WebKit does not
  call the download delegate after the app cancels a download. It is now reported as
  `HybridWebError.downloadTooLarge(url:)` once the cancellation completes, after the file is removed.
- `HybridWebSession.close()` cancelled downloads in progress without telling the download handler and left
  their partial files behind. Each is now reported through `downloadDidFail(_:session:)` with a
  `.cancelled` error (or `downloadTooLarge` if it was already being stopped for size) after its file is
  removed. A destination the handler returns after `close()` is no longer used, so no file is created.

## [0.2.0] - 2026-12-12

### Added
- `HybridWebNavigationConfiguration.httpErrors` (`HybridWebHTTPErrorPolicy`): with `.failsOnErrorStatus`,
  a main-frame response with status 400 or above fails the session with
  `HybridWebErrorCategory.httpStatus` so the container shows its failure view. The default,
  `.showsServerPage`, keeps the previous behavior.
- `HybridWebRecoveryPolicy.checksContentOnForeground` (on by default): when the app becomes active, a
  page that lost its document or whose web content process no longer answers is recovered like a
  reported process termination.
- `HybridWebMediaCaptureDecision.grant(origins:)` grants camera and microphone requests from matching
  origins without WebKit's per-page prompt and refuses all others; `permission(for:)` exposes the decision.
- `HybridWebSessionConfiguration.interaction` (`HybridWebInteractionPolicy`): Find in Page (iOS 16+),
  element full screen (iOS 15.4+) and Writing Tools behavior (iOS 18+). Defaults keep WebKit's behavior.
- `HybridWebSessionGroup.makeSession(configuration:plugins:)` accepts bridge plugins.
- `HybridWebError.downloadTooLarge(url:)`.
- Documentation: the bridge is for first-party pages (App Review Guideline 4.7.2).

### Changed
- `HybridWebDebugOptions.tracesBridgeMessages` now controls `bridgeRequestCompleted` events, which were
  previously reported whatever the option said. Hosts that rely on these events must turn the option on.
  Rejected bridge messages are still always reported.
- After a web content process terminates, a session whose web view lost its URL reloads the last
  committed page instead of its content source.
- `HybridWebMediaCaptureDecision` has a new case; exhaustive `switch` statements over it need updating.

### Fixed
- `HybridWebDownloadPolicy.maxBytes` is enforced when the server sends no `Content-Length` and while bytes
  arrive. Oversized downloads fail with `HybridWebError.downloadTooLarge(url:)` and their partial file is removed.

## [0.1.0] - 2026-12-11

First public release.

### Added
- Package skeleton: `HybridWebCore`, `HybridWebRuntime`, `HybridWebUI`, umbrella `HybridWebViewKit`,
  `HybridWebCapabilities`, `HybridWebDeviceCapabilities`.
- Test support: local HTTP server and `TestSignal` for host-less simulator tests.
- `HybridWebCore` model layer:
  - Origins (`HybridWebOrigin`, `HybridWebOriginMatcher`) compared in punycode form.
  - Session configuration with `browser` / `localDocument` / `hybrid` presets and `validated()`.
  - Content sources, including in-memory virtual hosts.
  - Navigation policy chain with a fixed rule order, host policies and a time-bounded asynchronous policy.
  - Title resolution, user agent, appearance, header and cookie providers, data store, recovery, media,
    download and debug policies.
  - Bridge wire protocol 1.0: configuration and access rules, JSON values with size and depth limits,
    stable error codes, envelopes, version negotiation; shared protocol fixtures for Swift and JavaScript.
  - Redacted URLs, diagnostic events and error classification.
  - `HybridWebHTMLDocument` with a nonce-based Content Security Policy.
- `HybridWebRuntime`:
  - `HybridWebSession` owns a `WKWebView`, loads the content source after cookie and header providers ran,
    publishes `HybridWebState` (phase, URL, resolved title, progress, history, HTTP status, trust) and
    one-off activities, and closes deterministically.
  - Navigation delegate that answers every policy decision exactly once, converts attachments to downloads,
    and keeps refused navigations from leaving the state in `loading`.
  - New windows (`target="_blank"`, `window.open`) re-enter the policy chain; JavaScript dialogs always
    complete, with default answers when no presenter is set or the session closes.
  - Automatic recovery after web content process termination that never replays non-idempotent requests.
  - `WKDownload` support through `HybridWebDownloadHandling`, in-memory virtual hosts served by a URL scheme
    handler, and `HybridWebSessionGroup` for closing sessions and removing website data on sign-out.
  - Package-internal user scripts and message handlers in a dedicated content world, and
    `unloadContent()` / `restoreContentIfNeeded()` for releasing memory while keeping the content source.
- Bridge (`HybridWebRuntime`):
  - `HybridWebBridgePlugin` with raw and `Codable` methods (`HybridWebBridgeMethod.raw` / `.typed`), declared
    events, `HybridWebBridgeCall` context and `HybridWebBridgeAuthorizing` for host business rules.
  - Kernel enforcing access rules from WebKit's frame security origin, handshake and version negotiation,
    message size and depth limits, pending and per-second limits, timeouts, and cancellation of every
    pending request when the main-frame document changes or the session closes. Each message is answered
    exactly once; internal errors never reach the page with details.
  - SDK injected only into documents of trusted origins, re-evaluated after redirects; events delivered with
    `HybridWebSession.emit(_:)` as argument values, only when declared and granted.
- JavaScript SDK 1.0 (`JavaScript/`): dependency-free, `window.HybridWeb` with `ready`, `call`, `has`, `on`,
  `off` and `HybridWebError`; re-handshakes after back-forward cache restores and lost handshakes; works as a
  no-op (`isAvailable === false`) outside the app. Type declarations in `JavaScript/types/hybridweb.d.ts`.
- `HybridWebUI`:
  - `HybridWebView` for embedding: fill or self-sizing layout (scroll view content size, document height
    after load, or a `ResizeObserver` that also reports shrinking), scroll behavior, transparency,
    pull to refresh, session replacement for cell reuse, and content unloading.
  - `HybridWebViewController` composed of reusable parts: progress bar, browser toolbar, failure view with
    retry, and `HybridWebNavigationItemCoordinator` (page back interception, web history before pop or
    dismiss, close button while the page has history). An optional `ItemProvider` lets hosts build the back
    and close buttons in their own style.
  - `HybridWebSystemDialogPresenter` (alerts always complete, also when dismissed by the system) and
    `HybridWebFilePreviewDownloadHandler` (sanitized unique file names, Quick Look preview, cleanup).
  - English and Simplified Chinese strings; hosts can override any string.
- Plugin lifecycle: `HybridWebBridgePlugin.didAttach(to:)`, `documentDidChange(in:)` and `didDetach(from:)`
  (default no-ops); sessions retain their plugins until they close. `HybridWebViewController` now leaves its
  container on `window.close()` and bridge close requests.
- `HybridWebCapabilities` (built-in plugins, no privacy usage descriptions needed):
  - `app` (`getInfo` without device identifiers; `lifecycle`, `visibility`, `themeChanged`,
    `safeAreaChanged` events), `navigation` (title, up to two buttons, back interception, close),
    `ui` (toast, loading, alert, confirm, action sheet), `share`, `clipboard` (reading off by default),
    `haptics`, `network` (status and `changed` event), `storage` (per-origin key-value with quota),
    `router` (`open` through the route handler, `openExternal` for allowed schemes), `media.pickImages`
    (downscaled JPEG data URLs within a size budget), `file.download` and `scanner.scan`.
  - Replaceable host services: `HybridWebNavigationBarHosting`, `HybridWebInterfacePresenting`,
    `HybridWebSharing`, `HybridWebKeyValueStore`, `HybridWebImagePicking`, `HybridWebCodeScanning`, with
    UIKit defaults; `HybridWebStandardPlugins` creates the set and keeps the defaults alive.
  - Every UI method answers exactly once and dismisses its UI when the call is cancelled.
- `HybridWebDeviceCapabilities`: `camera.capture`, `album.saveImage` (image data URLs only, add-only access)
  and `location.getCurrent`, each checking the Info.plist usage description first and mapping permission
  states to `missing_usage_description`, `permission_denied` and `permission_restricted`.
- Documentation: DocC catalog with articles on getting started, session modes, the security model, writing
  plugins, the JavaScript SDK and migration; `SECURITY.md`; and an `Example/` app.

### Fixed
- `HybridWebUserAgentPolicy.appendingApplicationName(_:)` keeps WebKit's `Mobile/…` token, so pages that
  look for it still treat the app as a mobile browser.
- `HybridWebView` is transparent as soon as `isTransparent` is set, also before it has a session.
- A self-sizing `HybridWebView` no longer reports heights measured in a session it has already replaced.

### Project
- Published as a standalone open-source repository under the MIT License, with GitHub Actions CI,
  contribution guidelines and `scripts/` for tests and package checks.

[Unreleased]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.3.3...HEAD
[0.3.3]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.3.2...v0.3.3
[0.3.2]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.3.1...v0.3.2
[0.3.1]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.3.0...v0.3.1
[0.3.0]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/luckyhong/HybridWebViewKit/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/luckyhong/HybridWebViewKit/releases/tag/v0.1.0
