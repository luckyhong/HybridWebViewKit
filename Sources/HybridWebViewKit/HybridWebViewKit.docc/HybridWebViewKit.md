# ``HybridWebViewKit``

Host web content in an iOS app: plain browsing, local documents and trusted hybrid pages that talk
to native code through a typed, permission-checked bridge.

## Overview

HybridWebViewKit wraps `WKWebView` in a session with an explicit trust level. You choose the mode when
you create the session, and the mode never changes while the session lives:

- **Browser** shows ordinary web pages. There is no bridge.
- **Local document** shows HTML the app owns, such as an agreement. Page scripts are off by default and
  the document can follow the app's dark appearance.
- **Hybrid** loads pages from origins you trust and lets them call native code. Access rules decide which
  origin, frame and method may be used.

Every navigation passes a fixed policy chain. Built-in safety rules come first, then your host rules.
The session publishes its state (phase, title, progress, history) and records diagnostic events with
redacted URLs. UI is composable: embed a ``HybridWebView`` anywhere, or use the ready-made
``HybridWebViewController``.

The package has no third-party dependencies, supports iOS 15 and later, and is written in the Swift 6
language mode.

```swift
import HybridWebViewKit

let configuration = HybridWebSessionConfiguration.browser(URL(string: "https://example.com")!)
let controller = try HybridWebViewController(configuration: configuration)
navigationController?.pushViewController(controller, animated: true)
```

The umbrella module `HybridWebViewKit` re-exports `HybridWebCore`, `HybridWebRuntime` and `HybridWebUI`.
Built-in bridge plugins live in the separate products `HybridWebCapabilities` and
`HybridWebDeviceCapabilities`, so apps that do not use them carry no extra code. SwiftUI apps add
`HybridWebSwiftUI`; see <doc:SwiftUI>. Plugin authors add `HybridWebBridgeTesting` to their test
targets; see <doc:TestingPlugins>.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:SessionModes>
- <doc:SecurityModel>
- <doc:SwiftUI>
- ``HybridWebSession``
- ``HybridWebSessionConfiguration``
- ``HybridWebState``

### Bridge

- <doc:WritingPlugins>
- <doc:TestingPlugins>
- <doc:JavaScriptSDK>
- ``HybridWebBridgePlugin``
- ``HybridWebBridgeMethod``
- ``HybridWebBridgeCall``
- ``HybridWebBridgeEvent``
- ``HybridWebBridgeConfiguration``
- ``HybridWebBridgeAccessRule``
- ``HybridWebBridgeAuthorizing``
- ``HybridWebBridgeError``
- ``HybridWebBridgeErrorCode``
- ``HybridWebJSONValue``

### Migration

- <doc:MigratingFromWKWebView>

### Modes and content

- ``HybridWebMode``
- ``HybridWebLocalDocumentOptions``
- ``HybridWebLinkActivation``
- ``HybridWebContentSource``
- ``HybridWebVirtualHost``
- ``HybridWebVirtualResource``
- ``HybridWebHTMLDocument``
- ``HybridWebContentSecurityPolicy``

### Navigation

- ``HybridWebNavigationConfiguration``
- ``HybridWebNavigationPolicy``
- ``HybridWebAsyncNavigationPolicy``
- ``HybridWebNavigationPolicyClosure``
- ``HybridWebNavigationRequest``
- ``HybridWebNavigationDecision``
- ``HybridWebNavigationRule``
- ``HybridWebInsecureHTTPPolicy``
- ``HybridWebNewWindowBehavior``
- ``HybridWebUntrustedNavigationBehavior``
- ``HybridWebOrigin``
- ``HybridWebOriginMatcher``

### Session policies

- ``HybridWebTitlePolicy``
- ``HybridWebUserAgentPolicy``
- ``HybridWebAppearancePolicy``
- ``HybridWebDocumentAppearanceAdapting``
- ``HybridWebDataStorePolicy``
- ``HybridWebRequestHeaderProviding``
- ``HybridWebCookieProviding``
- ``HybridWebRecoveryPolicy``
- ``HybridWebMediaPolicy``
- ``HybridWebDownloadPolicy``
- ``HybridWebDebugOptions``
- ``HybridWebSessionGroup``

### Authentication and key pinning

- <doc:Authentication>
- ``HybridWebAuthenticationChallengeHandling``
- ``HybridWebAuthenticationResponse``
- ``HybridWebAuthenticationHandlerChain``
- ``HybridWebHTTPCredentialHandler``
- ``HybridWebPublicKeyPin``
- ``HybridWebPinFailureReason``

### Host services

- ``HybridWebDialogPresenting``
- ``HybridWebRouteHandling``
- ``HybridWebDownloadHandling``
- ``HybridWebExternalURLOpening``
- ``HybridWebPopupPresenting``

### User interface

- ``HybridWebView``
- ``HybridWebLayoutMode``
- ``HybridWebHeightMeasurement``
- ``HybridWebScrollBehavior``
- ``HybridWebViewController``
- ``HybridWebNavigationItemCoordinator``
- ``HybridWebProgressBar``
- ``HybridWebBrowserToolbar``
- ``HybridWebPageStateView``
- ``HybridWebSystemDialogPresenter``
- ``HybridWebFilePreviewDownloadHandler``
- ``HybridWebUIStrings``

### Diagnostics

- ``HybridWebObservabilitySink``
- ``HybridWebEventRecord``
- ``HybridWebEvent``
- ``HybridWebPopupEvent``
- ``HybridWebExternalAuthenticationEvent``
- ``HybridWebRedactedURL``
- ``HybridWebError``
