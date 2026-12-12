# Security

HybridWebViewKit puts untrusted web content next to native code. This document describes what the
package protects against, what the host app remains responsible for, and how to report a problem.

## Reporting a vulnerability

Do not open a public issue for a security problem. Report it privately through GitHub's
[private vulnerability reporting](https://github.com/luckyhong/HybridWebViewKit/security/advisories/new).
Include the package version (`HybridWebKitVersion`), the iOS version, a minimal page or configuration that
shows the problem and its impact. Never include real user data, cookies or tokens in a report.

You can expect an acknowledgement within a few days. Fixes are released as a new version and announced
in a GitHub security advisory once users have had a chance to update.

## Supported versions

| Version | Supported |
|---|---|
| Latest 0.x release | Yes |
| Older releases | No |

Before 1.0 only the latest version receives security fixes.

## Threat model

The package assumes that any page can be hostile, including a page on a trusted origin that was
compromised or that redirected somewhere else.

| Threat | Mitigation |
|---|---|
| A page calls native code it should not reach | Bridge only in hybrid mode; access rules per origin, frame and method; origin taken from WebKit's frame security origin, never from the payload |
| A trusted page redirects or links to an untrusted origin | The SDK is injected per document and re-evaluated after redirects; pending requests are cancelled when the main frame commits a new document; the untrusted main frame gets no bridge |
| An iframe impersonates its parent | Rules cover the main frame only unless they opt in; a sub-frame always needs its own matching origin |
| Resource exhaustion through the bridge | Limits on message size, nesting depth, pending requests and requests per second; per-request timeouts |
| Script injection through events or arguments | Event data and package arguments are passed as values (`callAsyncJavaScript` arguments), never spliced into script source |
| Page scripts tampering with package scripts | Package scripts run in a separate `WKContentWorld` |
| Dangerous URLs (`javascript:`, top-level `data:`, stray `file:`, unknown custom schemes) | Cancelled by built-in rules that run before host policies; host policies cannot re-enable them |
| Plain HTTP | Blocked unless the host allows specific hosts |
| Launching other apps from frames | Allowed external schemes open only from the main frame |
| Pages hanging the app with dialogs | Every JavaScript dialog completes, with default answers when no presenter is set or the session closed |
| Replaying form posts after a crash | Non-idempotent content is never reloaded automatically |
| Leaking data through logs | Diagnostic URLs are redacted to scheme, host and path; bridge tracing records method names only |
| Internal errors revealing details | Errors other than `HybridWebBridgeError` reach the page as `internal_error` without a description |

## Host responsibilities

The package provides mechanisms. These decisions stay with the host app:

- **Trust as little as possible.** Use exact origins in access rules. Choose subdomain matching only for
  domains you fully control, and grant namespaces or single methods instead of `.all`.
- **Keep the bridge first-party.** Grant bridge access only to pages you or your organization publish.
  App Review Guideline 4.7.2 requires Apple's prior permission before native APIs are exposed to
  third-party mini apps or HTML5 games. Third-party content belongs in browser mode.
- **Authorize business actions.** Access rules say which pages may use the bridge. Use
  `HybridWebBridgeAuthorizing` for rules such as "signed-in users only", and validate every parameter in
  your plugins.
- **Choose the mode by author.** Content you do not control belongs in browser mode. Local document mode
  is for HTML your app produces. Sanitize user-generated HTML before you render it there.
- **Keep secrets out of pages.** Do not return tokens through the bridge unless a reviewed plugin needs
  to. Header providers apply only to requests the session sends itself. Cookies from cookie providers
  go into the session's cookie store, so every page in that store whose domain matches receives them.
  Scope them with `domain`, `isSecure` and `isHTTPOnly`, or use a non-persistent data store.
- **Sign out completely.** Call `HybridWebSessionGroup.invalidateAll(removing:)` on sign-out.
- **Debug builds only.** Turn on `HybridWebDebugOptions.isInspectable` and bridge tracing only in debug
  builds.
- **Grant camera and microphone narrowly.** `HybridWebMediaCaptureDecision.grant(origins:)` skips
  WebKit's per-page prompt, so list only origins you control. Use `.prompt` for anything else.
- **Allow HTTP narrowly.** Prefer `HybridWebInsecureHTTPPolicy.allowedHosts(_:)` to allowing every host.
- **Declare permissions.** Plugins in `HybridWebDeviceCapabilities` need Info.plist usage descriptions.
  Without them the plugins answer `missing_usage_description` instead of asking.

## Platform limits

- WebKit cannot add headers to requests a page makes itself, such as sub-resources, `fetch` and link
  navigations it follows.
- `WKWebsiteDataStore(forIdentifier:)` needs iOS 17. Earlier versions cannot keep a separate persistent
  store.
- Safari Web Inspector control (`isInspectable`) needs iOS 16.4.
