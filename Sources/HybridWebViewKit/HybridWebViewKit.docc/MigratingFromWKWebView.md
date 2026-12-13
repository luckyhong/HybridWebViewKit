# Migrating from a Custom WKWebView Controller

Replace hand-written `WKWebView` screens and embedded web views with sessions, policies and the
package's UI parts.

## Overview

Most apps grow their own web view controller. It usually sets `navigationDelegate` and `uiDelegate`
itself, observes properties with KVO, special-cases a few URLs, and sometimes injects script to change the
user agent. Migrate one entry point at a time and keep the old implementation behind a feature flag until
the new one has shipped.

### Map existing behavior

| Hand-written code | Package equivalent |
|---|---|
| `webView.load(URLRequest(url:))` | ``HybridWebSessionConfiguration/browser(_:title:)`` and ``HybridWebSession/load()`` |
| `loadHTMLString(_:baseURL:)` | ``HybridWebSessionConfiguration/localDocument(html:baseURL:title:options:)`` |
| `decidePolicyFor navigationAction` with URL checks | ``HybridWebNavigationPolicy`` in ``HybridWebNavigationConfiguration/hostPolicies`` |
| `UIApplication.open` for `tel:` or App Store links | ``HybridWebNavigationDecision/openExternally(_:)`` or ``HybridWebNavigationConfiguration/allowedExternalSchemes`` |
| Blocking payment or deep links | A host policy returning ``HybridWebNavigationDecision/cancel`` |
| Opening app screens from links | ``HybridWebNavigationDecision/route(_:)`` with a ``HybridWebRouteHandling`` |
| KVO on `title`, `estimatedProgress`, `canGoBack` | ``HybridWebSession/statePublisher`` |
| `navigationItem.title = webView.title` | ``HybridWebTitlePolicy``, for example ``HybridWebTitlePolicy/fixedThenPage(_:)`` |
| `runJavaScriptAlertPanelWithMessage` | ``HybridWebDialogPresenting`` or ``HybridWebSystemDialogPresenter`` |
| `customUserAgent` or script that overrides `navigator.userAgent` | ``HybridWebUserAgentPolicy/appendingApplicationName(_:)`` |
| Back button that calls `goBack()` first | ``HybridWebNavigationItemCoordinator`` |
| `webViewWebContentProcessDidTerminate` reload | ``HybridWebRecoveryPolicy`` |
| `scrollView.contentSize` observation for height | ``HybridWebLayoutMode/selfSizing(_:)`` with ``HybridWebView/onContentHeightChange`` |
| `WKScriptMessageHandler` with string commands | A ``HybridWebBridgePlugin`` in a hybrid session |
| `createWebViewWith` returning a second web view for sign-in windows | ``HybridWebNewWindowBehavior/popup`` with a ``HybridWebPopupPresenting``, by default ``HybridWebViewController`` |
| `webViewDidClose` dismissing that window | ``HybridWebPopupPresenting/dismiss(popup:)`` |

### Keep the host's rules outside the package

The package contains mechanisms only. Put your domains, payment hosts, router URLs and copy in an adapter
layer in your app. A small builder that turns an app-specific request into a
``HybridWebSessionConfiguration`` keeps call sites short and gives you one place to switch between the old
and the new implementation.

### Change call sites, not presentation

Replace only the lines that create the page. Keep how each screen is pushed or presented, and keep its
animations and bottom bar settings, so that a migration batch changes one thing at a time.

### Watch for behavior changes

- **Plain HTTP.** It is blocked by default. If the old screen loaded `http` pages, set
  ``HybridWebNavigationConfiguration/insecureHTTP`` explicitly. Prefer
  ``HybridWebInsecureHTTPPolicy/allowedHosts(_:)``.
- **New windows.** `target="_blank"` links load in the current view by default. Old code often ignored
  them. Choose with ``HybridWebNavigationConfiguration/newWindowBehavior``.
- **Popup windows.** If the old controller returned a new `WKWebView` from `createWebViewWith`, for
  example for a sign-in window that reports back with `window.opener.postMessage`, set
  ``HybridWebNewWindowBehavior/popup``. ``HybridWebViewController`` then presents each window as a page
  sheet. With your own container, implement ``HybridWebPopupPresenting`` and set
  ``HybridWebSession/popupPresenter``: show ``HybridWebSession/webView`` of the popup in
  ``HybridWebPopupPresenting/present(popup:openedBy:)`` without calling ``HybridWebSession/load()``,
  remove it in ``HybridWebPopupPresenting/dismiss(popup:)``, and call ``HybridWebSession/close()`` on the
  popup when the user closes it. Unlike the old web view, a popup never has the bridge; see
  <doc:SecurityModel>.
- **Local documents run no scripts by default.** If agreements or rich text relied on inline script, for
  example to resize images, replace it with CSS or turn on
  ``HybridWebLocalDocumentOptions/allowsContentJavaScript`` for that entry point.
- **Dark mode.** Remote pages are forced light. Local documents follow the host and may need an
  ``HybridWebDocumentAppearanceAdapting`` adapter for colors written inline.
- **User agent.** The package never fakes another browser's user agent. Before you remove an old fake
  user agent, compare how user-agent-sniffing pages render.
- **Layout insets.** A web view under a navigation bar may receive safe-area insets that change the page
  viewport. Match the old `contentInsetAdjustmentBehavior` when you compare rendered heights.

### Embedded web views

For web content inside cells or other screens, share one ``HybridWebView`` per cell and give it a new session
for each content change. The view closes the replaced session and ignores its late height reports.
Documents without a `<!DOCTYPE html>` render in quirks mode, where the measured height cannot be smaller
than the view. Reset the height to a small default before you load new content.

### Verify

For each migrated entry point, compare old and new with the feature flag on and off: title, back
behavior, external links, blocked links, dark mode, failure and retry, and memory after leaving the screen.
