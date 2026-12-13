# Authentication Challenges

Answer HTTP authentication and client certificate requests, and pin the public keys of your servers.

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

## Topics

### Handling challenges

- ``HybridWebAuthenticationChallengeHandling``
- ``HybridWebAuthenticationResponse``
- ``HybridWebAuthenticationHandlerChain``
- ``HybridWebHTTPCredentialHandler``

### Public key pinning

- ``HybridWebPublicKeyPin``
- ``HybridWebPinFailureReason``
