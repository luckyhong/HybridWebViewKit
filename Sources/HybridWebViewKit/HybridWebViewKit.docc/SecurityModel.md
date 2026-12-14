# Security Model

How the package decides what a page may load and which native code it may call.

## Overview

The package treats every page as untrusted input. Three mechanisms protect the app:

1. The trust level of a session is fixed when you create it (<doc:SessionModes>).
2. Every navigation passes a policy chain whose safety rules come before your rules.
3. Bridge calls are authorized by origin, frame and method, and the origin always comes from WebKit.

### Navigation policy chain

Each navigation request becomes a ``HybridWebNavigationRequest`` and is evaluated in a fixed order. The
first rule with an opinion decides:

1. **Structure.** A request without a URL is cancelled.
2. **Scheme safety.** `javascript:`, unexpected `about:`, top-level `data:` and stray `file:` URLs are
   cancelled.
3. **Insecure HTTP.** Plain `http` is blocked unless ``HybridWebNavigationConfiguration/insecureHTTP``
   allows the host.
4. **Mode.** Link handling in local documents, and a hybrid main frame leaving its trusted origins.
5. **Host policies.** Your ``HybridWebNavigationPolicy`` values, in order.
6. **Async host policy.** One ``HybridWebAsyncNavigationPolicy``. If it does not answer within
   ``HybridWebNavigationConfiguration/asyncDecisionTimeout``, the navigation is cancelled.
7. **Downloads** that WebKit flags.
8. **Custom schemes.** Schemes in ``HybridWebNavigationConfiguration/allowedExternalSchemes`` open
   externally, but only from the main frame. Other custom schemes are cancelled.
9. **Default.** Everything else is allowed.

Host policies never see requests the safety rules already rejected, so they cannot re-enable them. Each
decision is a ``HybridWebNavigationDecision``: allow, cancel, open externally, route inside the app,
download, or replace with another request. Each decision is answered exactly once.
``HybridWebNavigationRule`` in diagnostic events records which rule decided.

```swift
let blocksPayments = HybridWebNavigationPolicyClosure { request in
    request.url?.host == "pay.example.com" ? .cancel : nil
}
configuration.navigation.hostPolicies = [blocksPayments]
```

Requests for a new window (`target="_blank"`, `window.open`) enter the same chain. After the chain allows
one, ``HybridWebNavigationConfiguration/newWindowBehavior`` decides whether it loads in the current view,
opens externally, is ignored, or opens a popup window. Only ``HybridWebNewWindowBehavior/popup`` creates
extra web views.

### Popup windows

With ``HybridWebNewWindowBehavior/popup`` and a ``HybridWebSession/popupPresenter``, a window the page
opens becomes a child ``HybridWebSession``, shown by a ``HybridWebPopupPresenting`` object.
``HybridWebViewController`` is the default presenter and shows popups as page sheets. The boundaries:

- **No bridge.** A popup is always in ``HybridWebMode/browser``. Its web view gets a fresh user content
  controller, so neither the SDK script nor the bridge's message handler reaches it, whatever page it
  shows, even when the opener is a hybrid session. A popup on the opener's own origin can still script
  its opener through `window.opener`, as any same-origin page can, and so call the opener's bridge.
  Such messages are authorized by the opener's main-frame origin, so the trust boundary remains the
  origin: give bridge access only to origins whose every page you trust.
- **The opener's rules decide.** The request for the window passes the opener's policy chain, including
  your host policies, before a popup exists; a refusal opens no window. The popup's own navigations pass
  the same rules, including the redirects of each navigation. If its first real navigation, or a redirect
  of it, is refused before a page was committed, the session closes the popup instead of showing an empty
  window; a `.route` or `.openExternally` hand-off still happens first. Once the popup shows a page, a
  refused navigation leaves it on that page. A popup that has only ever shown `about:blank`, even with
  content the opener wrote into it with `document.write`, has not shown a page yet, so a later refused
  navigation still ends it.
- **The opener's trusted origins.** In a hybrid opener, a window request is judged like a main-frame
  navigation. With ``HybridWebNavigationConfiguration/untrustedNavigationInHybridMode`` set to
  ``HybridWebUntrustedNavigationBehavior/cancel`` or ``HybridWebUntrustedNavigationBehavior/openExternally``,
  a popup to an origin outside the opener's trusted ones is therefore refused or handed off, and so is
  every later main-frame navigation of a popup to such an origin, such as setting the location of a
  window opened as `about:blank`. With the default, ``HybridWebUntrustedNavigationBehavior/allowWithoutBridge``,
  popups browse anywhere the other rules allow; they never have a bridge either way.
- **Shared website data.** WebKit requires a popup to use its opener's configuration, so it shares the
  opener's data store, cookies and TLS connections, and the session applies the opener's public key pins
  to it. Request header and cookie providers do not apply, because the popup has no content source. A
  ``HybridWebCookieSync`` of the opener copies cookies set in the popup to the app when it next aligns;
  see "Synchronizing with the app's cookies" in <doc:Authentication>.
- **Inherited host services.** A popup uses the opener's dialog presenter, download, route and
  authentication handlers and external URL opener. A route handler can tell popups apart with
  ``HybridWebSession/isPopup``. Popups do not inherit the popup presenter: windows a popup opens load
  inside it.
- **One way to end.** When the page calls `window.close()`, when the opener closes, or when the first
  navigation is refused, the session calls ``HybridWebPopupPresenting/dismiss(popup:)`` once and closes
  the popup. A popup sends no ``HybridWebSessionActivity/closeRequested``. A popup the user closes through
  your interface should be closed with ``HybridWebSession/close()``; it is then not dismissed again.

WebKit only opens windows during a user gesture, such as a tap; a page that calls `window.open` after an
asynchronous call is blocked. Open the window during the tap, even as `about:blank`, and set its address
later. A popup whose first navigation becomes a download stays open on a blank page; dismiss it from your
download handler if that is unwanted. Windows opened by links get no `window.opener` unless the link has
`rel="opener"`, so they cannot report back with `postMessage`.

### Bridge authorization

In a hybrid session, a call reaches a plugin only after all of these checks pass:

1. The calling frame's origin, taken from WebKit's `WKFrameInfo.securityOrigin`, matches a
   ``HybridWebBridgeAccessRule``. Anything the page reports about itself is ignored.
2. The rule covers the frame. Rules apply to the main frame only unless they say
   ``HybridWebBridgeFrameScope/allFrames``. A sub-frame needs its own matching origin either way.
3. The rule grants the method, through ``HybridWebBridgeMethodSelector``.
4. The frame completed the handshake and negotiated a protocol version.
5. The message is within ``HybridWebBridgeLimits``: size, nesting depth, pending requests and requests per
   second.
6. Your ``HybridWebBridgeAuthorizing`` object, if set, allows the call. This is where business rules
   belong, for example "signed-in users only".

Origins compare scheme, host and port after normalization: lower case, default ports, and punycode for
international domains. ``HybridWebOriginMatcher/domainAndSubdomains(host:scheme:)`` must be chosen explicitly; trusting
`example.com` never implies trusting `sub.example.com`.

Every request is answered exactly once. Requests of a document are cancelled when the main frame commits
a new document, when the web content process terminates, and when the session closes. Late results of an
old document are dropped. Errors other than ``HybridWebBridgeError`` reach the page as `internal_error`,
without their description.

### First-party scope

The bridge is designed for pages the host app's own team publishes. App Review Guideline 4.7.2 (November
2025) does not allow apps to extend or expose native platform APIs to third-party mini apps or HTML5
games without Apple's prior permission. Keep access rules limited to first-party origins and show
third-party content in ``HybridWebMode/browser``, which never injects the SDK.

### Events

``HybridWebSession/emit(_:)`` delivers only events that a plugin declared. They go only to a main frame
that completed the handshake with an origin whose rules grant the event's namespace. Event data travels as
an argument value and is never spliced into script source.

### Test harness

`HybridWebBridgeTestHarness` (product `HybridWebBridgeTesting`) is for test targets. It operates only on
the session it creates itself: no API accepts another session or injects a message into one. It does not
skip access rules, the handshake or limits. The hook that lets it observe emitted events is `package`
level, so app code cannot reach it, and the hook replaces delivery to a page, so the harness's session
never runs script.

### Script isolation

The SDK is added to documents of trusted origins only, and is re-evaluated after every redirect. Package
scripts (height measurement, appearance adapters) run in a separate `WKContentWorld`, so page scripts can
neither see nor replace them. The package never overrides `navigator.userAgent` with script; user agent
changes go through WebKit, so HTTP headers and JavaScript agree.

### Authentication and public key pins

Authentication challenges of the web view and its downloads go through one dispatcher; see
<doc:Authentication>. Public key pins in ``HybridWebNavigationConfiguration/publicKeyPins`` are checked
before your ``HybridWebSession/authenticationHandler`` is asked. A failed pin check cancels the connection
and records ``HybridWebEvent/publicKeyPinMismatch(host:reason:)``; no host handler can overrule it. After
``HybridWebSession/close()`` the web view cancels every navigation and authentication challenge for as long
as the session exists, so it cannot be used to reach a pinned host without the check.

Because web views on one data store share TLS connections, a session with pins needs a data store of its
own (``HybridWebDataStorePolicy/nonPersistent`` or ``HybridWebDataStorePolicy/identified(_:)``), and an
identified store keeps one set of pins for its whole life, across sessions and launches. Within a running
process only a new identifier allows other pins; removing the store's data first is what makes it safe to
use other pins with the same identifier in a later launch. Requests that bypass the web view's
delegates, such as those of a Service Worker, are not covered by pinning.

Without a handler, the session supplies no credentials of its own; under default handling the system may
still use credentials it has stored. The built-in ``HybridWebHTTPCredentialHandler`` does not answer a
protection space that would send the password in clear text (`receivesCredentialSecurely == false`, such
as Basic over plain `http`) unless `allowsInsecureTransport` is `true`; Digest and NTLM, which do not
transmit the password itself, may be answered over `http`. It answers only the first attempt, so a wrong
password cannot cause a retry loop.

### Process termination and dialogs

When the web content process terminates, the session reloads automatically within the limits of
``HybridWebRecoveryPolicy``. Content that is not idempotent, such as a `POST` request, is never reloaded; the session reports the failure instead. JavaScript
dialogs always complete. Without a presenter, or after the session closes, `alert` returns, `confirm`
answers `false` and `prompt` answers `nil`.

### Privacy

Diagnostic events carry ``HybridWebRedactedURL`` values: scheme, host and path only, never query strings or
fragments. Bridge tracing (``HybridWebDebugOptions/tracesBridgeMessages``, off by default) reports each
completed request with its method name, never parameters or results. Rejected bridge messages are reported
whether or not tracing is on, because they are security signals.
