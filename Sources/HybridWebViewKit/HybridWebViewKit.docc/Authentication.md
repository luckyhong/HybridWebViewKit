# Authentication Challenges

Answer HTTP authentication and client certificate requests, pin the public keys of your servers, share
cookies between the app and the page, and hand identity-provider sign-in to the system.

## Overview

When a server asks for credentials, or when WebKit opens a TLS connection, WebKit sends the session an
authentication challenge. The session answers every challenge of its web view and of its downloads in
the same way, and it answers each one exactly once.

By default nothing changes compared with a plain `WKWebView`: without public key pins and without an
``HybridWebSession/authenticationHandler``, every challenge gets the system's default handling.

### Order of decisions

1. **Closed session.** A challenge whose answer is still pending when ``HybridWebSession/close()`` runs
   is cancelled. After closing, the session leaves an internal navigation delegate on its web view that
   cancels every navigation action, navigation response and authentication challenge, so a load started
   on the web view later cannot skip your pins. That delegate lives as long as the session: if you keep
   the web view, keep the session too. Downloads are cancelled when the session closes, and a challenge
   that still reaches one of them is cancelled.
2. **Public key pins.** A server trust challenge for a host listed in
   ``HybridWebNavigationConfiguration/publicKeyPins`` is evaluated by the system first, and then the
   certificate chain must contain a pinned key. If either check fails, the connection is cancelled and the
   session records ``HybridWebEvent/publicKeyPinMismatch(host:reason:)``. Your handler is not asked and
   cannot overrule the result.
3. **Your handler.** Every other challenge, and a pinned server trust challenge that passed, goes to
   ``HybridWebSession/authenticationHandler``. Its answer is used as is.
4. **Fallback.** When there is no handler, or it returns `nil`, a pinned host that passed is trusted
   and every other challenge gets default handling.

The handler runs on the main actor and may suspend, for example to ask the user for a password. The
session retains it, so do not retain the session from the handler. When the session closes, a challenge
still waiting for the handler is cancelled at once and the handler's later answer is ignored. Return
promptly anyway, for example by dismissing your password prompt: until the handler returns, the suspended
call keeps the session and its web view alive.

### Answering HTTP authentication

``HybridWebHTTPCredentialHandler`` answers HTTP Basic, Digest and NTLM challenges with fixed credentials
per host:

```swift
let credential = URLCredential(user: user, password: password, persistence: .forSession)
session.authenticationHandler = HybridWebHTTPCredentialHandler(credentials: ["intranet.example.com": credential])
```

- Hosts match case-insensitively; the port is ignored.
- Only the first attempt is answered. After the server rejects the credential the handler returns `nil`,
  so the page shows the server's response instead of retrying forever.
- A protection space that would send the password in clear text (its `receivesCredentialSecurely` is
  `false`, such as Basic authentication over plain `http`) is not answered unless you pass
  `allowsInsecureTransport: true`, for example for a test server on your own machine. Digest and NTLM do
  not transmit the password itself, so they may be answered over plain `http` as well.
- Other challenges, including server trust, get `nil`.

To combine several handlers, wrap them in ``HybridWebAuthenticationHandlerChain``; the first answer that
is not `nil` wins. Write your own ``HybridWebAuthenticationChallengeHandling`` type for client
certificates or credentials that you fetch on demand.

### Pinning public keys

A ``HybridWebPublicKeyPin`` lists the SHA-256 hashes of acceptable SubjectPublicKeyInfo structures for a
host, encoded as Base64. Any certificate in the evaluated chain may match: the leaf, an intermediate or
the anchor. A certificate whose key cannot be read is skipped; when nothing matches and such a
certificate was present, the mismatch is reported as ``HybridWebPinFailureReason/unreadableCertificate``.

```swift
var configuration = HybridWebSessionConfiguration.browser(URL(string: "https://api.example.com/app")!)
configuration.dataStore = .nonPersistent
configuration.navigation.publicKeyPins = [
    HybridWebPublicKeyPin(
        host: "api.example.com",
        includesSubdomains: false,
        sha256Base64: [currentKeyHash, backupKeyHash]
    ),
]
```

The host is a bare ASCII host name or IPv4 address, compared case-insensitively and without a trailing
dot: no scheme, path, port, whitespace, `*` wildcard (set `includesSubdomains` instead) or empty label,
such as a leading dot or two dots in a row. Write an
internationalized domain name in its punycode form, such as `xn--bcher-kva.example`. Other hosts fail
validation with ``HybridWebConfigurationError/invalidPublicKeyPin(_:)``.

Configure at least two hashes per host: the key in use and a backup key that is not yet deployed. With a
single hash, replacing the server's key locks out every installed version of the app.

One way to compute the hash of a server's current key:

```bash
openssl s_client -connect api.example.com:443 -servername api.example.com </dev/null \
  | openssl x509 -pubkey -noout \
  | openssl pkey -pubin -outform der \
  | openssl dgst -sha256 -binary \
  | openssl enc -base64
```

#### Pins need their own data store

WebKit sends a server trust challenge only when it opens a new TLS connection, and all web views on one
`WKWebsiteDataStore` share their connections and their HTTP cache. A session without pins could open a
connection that a pinned session then reuses without any check. Therefore:

- A session with pins must use ``HybridWebDataStorePolicy/nonPersistent`` or
  ``HybridWebDataStorePolicy/identified(_:)``. With ``HybridWebDataStorePolicy/default`` the
  configuration fails to validate with ``HybridWebConfigurationError/publicKeyPinsRequireIsolatedDataStore``.
- An identified store has one set of pins for its whole life, and "no pins" counts as a set of pins.
  The first session on the store in a process fixes it; creating a later session with other pins throws
  ``HybridWebConfigurationError/conflictingPublicKeyPins``, even after every earlier session has closed,
  because the store's connections and cache outlive its sessions. The HTTP cache is kept on disk, so
  keep the same pins for the store across launches as well.
- To change the pins while the app is running, use a new identifier: removing the store's data does not
  release its pins within the process, and a session with other pins still throws. To reuse an identifier
  with other pins in a later launch, remove the store's data first (for example with
  `WKWebsiteDataStore.remove(forIdentifier:)`), so no cached response from the old pins remains.

#### What pinning does not cover

Pinning applies to the challenges WebKit hands to the session. Requests that bypass the web view's
delegates, such as those of a Service Worker, are not covered. Do not rely on pinning to protect a site
that serves its content through a Service Worker.

Pinning also does not replace the system's trust evaluation: a pinned host must first pass it, so a
self-signed certificate is not accepted just because its key is pinned.

### Cookies

A session reads and writes the cookies of its website data store:

```swift
let cookies = await session.cookies(for: URL(string: "https://app.example.com/")!)
await session.setCookie(HybridWebCookie(name: "session", value: sessionValue, domain: "app.example.com"))
await session.deleteCookies { $0.name == "session" }
```

- ``HybridWebSession/cookies(for:)`` returns every cookie of the store, or, given a URL, the cookies a
  request to it would carry.
- ``HybridWebSession/setCookie(_:)`` returns `false` and writes nothing when the cookie has an empty name
  or domain, or when Foundation cannot represent it.
- ``HybridWebSession/deleteCookies(where:)`` reads the store, then deletes the matching cookies; a cookie
  written in between is not affected.

These methods act on the session's data store, not on the session alone: the
``HybridWebDataStorePolicy/default`` store, and so its cookies, is shared by every session that uses it.

#### Synchronizing with the app's cookies

When the app signs in natively and the page needs the cookie, or the other way round, let a
``HybridWebCookieSync`` keep both sides equal. Keep a reference to it; nothing is synchronized without one.

```swift
let sync = HybridWebCookieSync(session: session, domains: [.domainAndSubdomains("example.com")])
await sync.start()
```

- **Allow-list.** Only cookies whose domain matches one of the ``HybridWebCookieDomain`` values are read,
  written or deleted, on either side. An empty list is a programming error.
- **HTTP-only cookies** are left alone on both sides unless you pass `includesHTTPOnlyCookies: true`.
  Session cookies are often HTTP-only, so a login usually needs this option. Without it, a cookie is also
  never written over, or deleted in place of, an HTTP-only cookie with the same name, domain and path.
- **Initial alignment.** ``HybridWebCookieSync/start()`` first copies the app's cookies that the web
  side lacks or holds with another value, then the web side's cookies that the app lacks. When both sides
  hold a cookie with different values, the app's value wins.
- **Changes** after that are copied as each side reports them: additions, changes and deletions. An
  expired cookie counts as deleted. When both sides changed the same cookie, the app's value wins again.
  `direction` limits the copying to one way (``HybridWebCookieSyncDirection``).
- **Refused cookies.** A cookie the other side does not store, or refuses to overwrite (it still holds
  the cookie it had before the write), is recorded once per value as
  ``HybridWebEvent/cookieSyncRejected(name:domain:)``, without its value, and that value is not written to
  that side again. A server that refreshes a cookie's expiry usually sends a new value, which is a new
  attempt and, if refused, a new report. A cookie stored with other attributes is taken as stored. Any
  other value that side holds when the round checks counts as a change made there, except value rewrites
  the two stores repeat or apply inversely, which are taken as stored so that the stores settle.
- **End.** Synchronization stops when you call ``HybridWebCookieSync/stop()``, when the session closes, or
  when the sync object is released. A stopped sync cannot be started again.
- **Non-persistent sessions.** Synchronizing a ``HybridWebDataStorePolicy/nonPersistent`` session with
  `HTTPCookieStorage.shared` copies its allow-listed cookies into the app's persistent cookie storage.

The app's side reports every change of its `HTTPCookieStorage`. The web side relies on WebKit's cookie
store observer. On the iOS 18.3 and 26.0 simulators, that observer reported the changes of the
``HybridWebDataStorePolicy/default`` store, but none for ``HybridWebDataStorePolicy/nonPersistent`` or
``HybridWebDataStorePolicy/identified(_:)`` stores, whether it was registered before or after the store
was first used. This has not been verified on devices. The sync therefore also aligns whenever a
main-frame document is committed and whenever the app's cookies change. With a non-persistent or
identified store, a cookie the page sets reaches the app only on one of those occasions: a cookie a page
sets with `fetch` or `XMLHttpRequest` without navigating, as in a typical single-page login, does not
reach the app until a main-frame document is committed or a synchronized cookie changes on the app's
side. Same-document navigations, such as `pushState` or a hash change, do not commit a main-frame
document. Use the default store when the app needs the page's cookies right away.

A popup window shares its opener's data store, so its cookies are the opener's, but the sync reacts only
to its own session's main-frame commits. With a non-persistent or identified store, a cookie set inside a
popup, such as by a login page shown there, therefore reaches the app on the opener's next main-frame
commit or the next change of a synchronized cookie on the app's side, not when the popup's page commits.
To pick up such cookies as soon as the popup's pages commit, also synchronize the popup's session, one
way only: create a ``HybridWebCookieSync`` for it with `direction: .webToNative` and the same
`nativeStorage`, `domains` and `includesHTTPOnlyCookies` as the opener's sync. Its initial alignment and
later rounds never write to the web side, so it cannot roll back a cookie the page just set or deleted
there. A second sync in the default ``HybridWebCookieSyncDirection/bidirectional`` direction would first
copy the app's values to the web side and could undo such changes. ``HybridWebPopupPresenting/present(popup:openedBy:)``
is synchronous, so call ``HybridWebCookieSync/start()`` from a `Task`, and keep a strong reference to the
sync while the popup is open: releasing it stops it, and so does closing the popup. Alternatively, use the
``HybridWebDataStorePolicy/default`` store.

```swift
func present(popup: HybridWebSession, openedBy opener: HybridWebSession) {
    let sync = HybridWebCookieSync(
        session: popup,
        domains: [.domainAndSubdomains("example.com")],
        direction: .webToNative,
        includesHTTPOnlyCookies: true
    )
    popupCookieSyncs[popup.id] = sync // Remove it when the popup is dismissed or closed.
    Task { await sync.start() }
    // Show the popup.
}
```

The sync identifies a cookie by name, domain and path, ignoring a leading dot, so a host-only cookie and
a domain cookie with the same name and path count as one cookie. After a copy the other side may hold
both variants, and deleting the cookie deletes both.

Foundation reports both `SameSite=None` and a missing `SameSite` attribute as no policy, so
``HybridWebCookie/sameSite`` is `nil` for both, and such a cookie is written to the other side without a
`SameSite` attribute.

### External sign-in

Identity providers such as Google refuse to sign people in inside embedded web views, so their sign-in
page cannot simply load in the session. `HybridWebExternalAuthenticator`, in the `HybridWebCapabilities`
product, hands such pages to the system's authentication session (`ASWebAuthenticationSession`): when the
page sends its main frame or a new window to a matching address, the navigation is routed to the system's
sign-in sheet instead, and the provider's redirect to the callback ends the sheet.

```swift
import HybridWebCapabilities

let rule = try HybridWebExternalAuthenticationRule.hosts(
    ["accounts.example.com"],
    pathPrefix: "/oauth",
    callback: .customScheme("com.example.app")
)
let authenticator = HybridWebExternalAuthenticator(rules: [rule], fallbackRouteHandler: router) { result, session in
    guard case .callback(let callbackURL) = result else { return }
    // Exchange the code from `callbackURL` natively, then load a trusted page or pass the outcome to the page.
}
configuration.navigation.hostPolicies.append(authenticator.navigationPolicy)
let session = try HybridWebSession(configuration: configuration, plugins: plugins)
session.routeHandler = authenticator
self.authenticator = authenticator // The session holds its route handler weakly.
```

- **Wiring.** Add `navigationPolicy` to the host policies and make the authenticator the session's route
  handler. Every URL routed to the authenticator is checked against the rules, including routes the page
  requests through the router plugin, so a matching bridge route is handed off as well. Pass the route
  handler you had before as `fallbackRouteHandler`: it receives every URL that matches no rule. The session holds its
  route handler weakly and the authenticator holds the fallback weakly, so keep a strong reference to the
  authenticator. One authenticator can serve several sessions.
- **Matching.** `hosts(_:pathPrefix:callback:prefersEphemeralSession:)` matches only `https` URLs whose
  host is one of the given hosts exactly (case-insensitive, no subdomains, port ignored) and whose path,
  compared after percent-decoding, equals the prefix or continues below it at a `/` (`/oauth` matches
  `/oauth/authorize` but not `/oauthx`). Write your own test with
  `HybridWebExternalAuthenticationRule.init(callback:prefersEphemeralSession:matches:)`. The navigation
  policy routes only `GET` main-frame navigations and new-window requests, never subframes; other methods
  continue through the remaining rules.
- **Results.** With a `completion`, it receives every result (`HybridWebExternalAuthenticationResult`:
  `.callback(URL)`, `.cancelled` or `.failed(String)`) with the session, and the authenticator loads
  nothing. Without one, a callback URL is loaded in the session when the session may show it: in hybrid
  mode when its origin is trusted, in browser mode when it is `http` or `https`. A callback that matches
  one of the rules is never loaded, because loading it would hand it off again; choose a callback URL that
  matches no rule. Every other callback is dropped and recorded as
  ``HybridWebExternalAuthenticationEvent/callbackDropped``. A custom-scheme callback is therefore dropped
  unless its origin is a trusted one, such as the trusted virtual host of the session itself. With other
  custom-scheme callbacks, provide a `completion`: exchange the code natively, then load a trusted URL or
  pass the result to the page.
- **One at a time.** The system shows one sign-in at a time. A second hand-off while one is running is
  refused (the route returns `false`) and recorded as ``HybridWebExternalAuthenticationEvent/busy``.
- **Popups.** A popup's routed first navigation ends the popup, for example when a page opens an empty
  window and then sends it to the provider. Such a hand-off belongs to the popup's opener: the opener's
  window presents the sheet, the opener's closing cancels it, and the default handling and `completion`
  use the opener. The same holds when a popup that already shows a page is sent to the provider later:
  that popup is not ended and stays on screen, and the callback loads in the opener, not in the popup.
  Once the opener is gone, the popup owns the hand-off; a popup ended by its routed first navigation then
  takes the hand-off with it.
- **Closing.** When the session that owns the hand-off closes, the system's sheet is cancelled, and
  neither `completion` nor the default handling runs. Each hand-off delivers its result at most once.
- **Diagnostics.** ``HybridWebEvent/externalAuthentication(_:)`` records when a sign-in starts, is busy,
  receives its callback (``HybridWebExternalAuthenticationEvent/callbackReceived``, without the URL), is
  cancelled, fails or has its callback dropped.

#### What can be handed off

- **Redirect-style sign-in only.** The page sends its main frame or a new window to the provider, and the
  provider redirects to the callback URL. The authenticator does not rewrite URLs, so the web side must
  cooperate: inside the app, the page has to use the rule's callback as its `redirect_uri`.
- **`GET` only.** The hand-off carries only the URL. A flow that posts a form to the provider, such as a
  SAML POST binding, cannot be handed off; the `POST` continues through the remaining navigation rules.
- **Callbacks.** A `.customScheme` callback works on iOS 15 and later. An `.https(host:path:)` callback
  needs iOS 17.4 or later (creating such a rule earlier throws
  `HybridWebExternalAuthenticationError.httpsCallbackUnavailable`), and the app must list the callback's
  host as a `webcredentials` associated domain. A malformed callback throws
  `HybridWebExternalAuthenticationError.invalidCallback`: a custom scheme must be a valid URL scheme (an
  ASCII letter followed by letters, digits, `+`, `-` or `.`), an `https` host a bare host name without
  scheme, port or slash, and an `https` path must start with `/`.
- **Not `postMessage` flows.** A provider that opens a popup and reports back through
  `window.opener.postMessage` cannot be handed off, because the system's sheet cannot post messages to the
  page. Show such flows as popups with ``HybridWebNewWindowBehavior/popup`` instead. If the provider refuses
  even that embedded popup, the page has to switch to a redirect-style sign-in.
- **Untrusted providers in hybrid mode.** The rule for untrusted origins runs before host policies. With
  ``HybridWebNavigationConfiguration/untrustedNavigationInHybridMode`` set to `.cancel` or
  `.openExternally`, a navigation to a provider outside the trusted origins is cancelled or opened in
  Safari before the authenticator can route it. Handing off such a provider needs the default
  ``HybridWebUntrustedNavigationBehavior/allowWithoutBridge``. Do not add the provider to the trusted
  origins to get around this: its pages would then get the bridge.

## Topics

### Handling challenges

- ``HybridWebAuthenticationChallengeHandling``
- ``HybridWebAuthenticationResponse``
- ``HybridWebAuthenticationHandlerChain``
- ``HybridWebHTTPCredentialHandler``

### Public key pinning

- ``HybridWebPublicKeyPin``
- ``HybridWebPinFailureReason``

### Cookies

- ``HybridWebCookie``
- ``HybridWebCookieDomain``
- ``HybridWebCookieSync``
- ``HybridWebCookieSyncDirection``
