# Getting Started

Add the package, show a web page, observe its state and embed web content in your own views.

## Overview

A ``HybridWebSession`` owns one `WKWebView` and everything that belongs to it: the navigation policy
chain, the bridge (in hybrid mode), state publishing and clean-up. Views and controllers only display a
session. Create the session from a ``HybridWebSessionConfiguration``, display it, and call
``HybridWebSession/close()`` when you are done; ``HybridWebViewController`` closes its session for you
when it leaves its container.

All types that touch UIKit or WebKit are main-actor isolated.

### Add the package

Add the package to your project in Xcode, or reference it from another package:

```swift
dependencies: [
    .package(url: "https://github.com/luckyhong/HybridWebViewKit.git", from: "0.3.1"),
],
targets: [
    .target(name: "MyFeature", dependencies: [
        .product(name: "HybridWebViewKit", package: "HybridWebViewKit"),
    ]),
]
```

Add `HybridWebCapabilities` or `HybridWebDeviceCapabilities` only when you use their built-in plugins, and
`HybridWebSwiftUI` when you show web content from SwiftUI (see <doc:SwiftUI>).

### Show a web page

The fastest path is the ready-made controller:

```swift
import HybridWebViewKit

func showHelp() throws {
    let configuration = HybridWebSessionConfiguration.browser(
        URL(string: "https://example.com/help")!,
        title: .fixedThenPage("Help")
    )
    let controller = try HybridWebViewController(configuration: configuration)
    controller.showsToolbar = true
    navigationController?.pushViewController(controller, animated: true)
}
```

The controller combines reusable parts: a ``HybridWebProgressBar``, an optional
``HybridWebBrowserToolbar``, a ``HybridWebPageStateView`` with a retry button for failed loads, and a
``HybridWebNavigationItemCoordinator`` that goes back in web history before it pops or dismisses the
controller. Use the parts directly when your app has its own base view controller.

### Check the configuration

Presets produce valid configurations. After you change individual properties, call
``HybridWebSessionConfiguration/validated()`` to catch combinations that can never work, such as a
negative timeout or bridge plugins outside hybrid mode. Creating a session validates again and throws
``HybridWebConfigurationError``.

### Observe state

``HybridWebSession/state`` is a ``HybridWebState`` value with the phase, URL, resolved title, progress
and history. Subscribe to ``HybridWebSession/statePublisher`` to update your UI:

```swift
session.statePublisher
    .map(\.title)
    .removeDuplicates()
    .sink { [weak self] title in self?.navigationItem.title = title }
    .store(in: &cancellables)
```

One-off happenings arrive on ``HybridWebSession/activityPublisher`` as ``HybridWebSessionActivity``
values: the page called `window.close()`, or a navigation was handed to the system or your router.

### Embed web content

``HybridWebView`` displays a session inside any view hierarchy. In ``HybridWebLayoutMode/fill`` the page
scrolls inside the view. In ``HybridWebLayoutMode/selfSizing(_:)`` the view's intrinsic height follows the
document, so it can sit in a stack view, a scroll view or a self-sizing cell:

```swift
let configuration = HybridWebSessionConfiguration.localDocument(html: html)
let session = try HybridWebSession(configuration: configuration)
let webView = HybridWebView(session: session, layoutMode: .selfSizing(.resizeObserver))
webView.isTransparent = true
webView.onContentHeightChange = { [weak self] height in
    self?.heightConstraint.constant = height
}
session.load()
```

Assigning a new session to ``HybridWebView/session`` closes the previous one, unless you turn off
``HybridWebView/closesReplacedSession``. That makes cell reuse safe: a late height report from the old
document never reaches the new content. Call ``HybridWebView/unloadContentKeepingSource()`` to release
memory for off-screen content and ``HybridWebView/restoreContentIfNeeded()`` to bring it back.

### Sign-out

Create one ``HybridWebSessionGroup`` and keep it in your app's composition root. Create sessions
through it, and call ``HybridWebSessionGroup/invalidateAll(removing:)`` when the user signs out. It closes
every live session and removes website data from their stores.

### Diagnostics

Set ``HybridWebSessionConfiguration/observability`` to forward ``HybridWebEventRecord`` values to your
logger. URLs in events are always redacted to scheme, host and path. In debug builds, set
``HybridWebDebugOptions/isInspectable`` so that Safari Web Inspector can attach.
