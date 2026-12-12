# Choosing a Session Mode

Pick browser, local document or hybrid mode based on who wrote the content and what it may do.

## Overview

``HybridWebMode`` is the trust level of a session. You choose it when you create the session. A session
never upgrades its mode, and a page can never change it.

| | Browser | Local document | Hybrid |
|---|---|---|---|
| Content | Any web page | HTML the app owns | Pages from trusted origins |
| Bridge | Does not exist | Does not exist | Per origin, frame and method |
| Page scripts | On | Off by default | On |
| Appearance | Forced light | Follows the host | Forced light |
| Default title | Page title | Hidden | Page title |

Defaults come from the presets; every property can be changed before you create the session.

### Browser

Use ``HybridWebSessionConfiguration/browser(_:title:)`` for remote pages that you do not control, such
as help articles, announcements or partner sites:

```swift
var configuration = HybridWebSessionConfiguration.browser(url, title: .page(placeholder: "Loading"))
configuration.navigation.allowedExternalSchemes = ["tel", "mailto"]
configuration.userAgent = .appendingApplicationName("MyApp/2.0")
```

Remote pages are rendered light by default, because most of them were not designed for dark mode.

### Local document

Use ``HybridWebSessionConfiguration/localDocument(html:baseURL:title:options:)`` for agreements, rich
text or any HTML the app produces:

```swift
let document = HybridWebHTMLDocument(
    title: "Terms",
    bodyHTML: termsHTML,
    styleSheets: ["body { font: -apple-system-body; } img { max-width: 100%; }"]
)
var configuration = HybridWebSessionConfiguration.localDocument(html: document.render())
configuration.appearance = .followsHost(documentAdapter: TermsAppearance())
```

``HybridWebHTMLDocument`` renders a complete document with a nonce-based Content Security Policy, so
only your own styles and scripts run.

``HybridWebLocalDocumentOptions`` controls two things. ``HybridWebLocalDocumentOptions/allowsContentJavaScript``
turns scripts inside the document on; it is off by default. ``HybridWebLocalDocumentOptions/linkActivation``
decides what a tapped `http(s)` link does: load in place, open in the system browser, or nothing.

With ``HybridWebAppearancePolicy/followsHost(documentAdapter:)`` the web view follows the host's
light and dark appearance. When the document needs more than `prefers-color-scheme`, an
``HybridWebDocumentAppearanceAdapting`` adapter returns a script for each color scheme. The script runs
in the package's internal content world, so it works even with page scripts off.

### Hybrid

Use ``HybridWebSessionConfiguration/hybrid(_:bridge:title:)`` for your own web pages that call native
features:

```swift
let bridge = HybridWebBridgeConfiguration(accessRules: [
    HybridWebBridgeAccessRule(
        origin: .exact("https://m.example.com")!,
        methods: .namespaces(["app", "navigation", "share"])
    ),
])
let session = try HybridWebSession(
    configuration: .hybrid(url, bridge: bridge),
    plugins: [AccountPlugin()]
)
```

The JavaScript SDK is injected only into documents whose origin an access rule trusts. If the main frame
navigates elsewhere, ``HybridWebNavigationConfiguration/untrustedNavigationInHybridMode`` decides what
happens. The default lets the page load without the bridge; you can also cancel the navigation or hand
the URL to the system. See <doc:SecurityModel> and <doc:WritingPlugins>.

### Content sources

Every mode loads exactly one ``HybridWebContentSource``: a URL request, an HTML string, a file with an
explicit read-access directory, in-memory data, or a ``HybridWebVirtualHost``. A virtual host serves
documents from memory under a custom scheme, for example `app-demo://playground/index.html`. That gives
bundled pages a real, stable origin that access rules can trust.
