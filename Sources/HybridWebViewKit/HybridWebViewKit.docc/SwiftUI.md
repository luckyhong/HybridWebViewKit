# Using HybridWebViewKit in SwiftUI

Show a session in a SwiftUI view with `HybridWebContainer`, keep its state in a state object, and serve
the page's navigation bar buttons from SwiftUI.

## Overview

The `HybridWebSwiftUI` product is a thin shell around ``HybridWebViewController``. It adds no second
engine: the container wraps a controller in a `UIViewControllerRepresentable`, so progress bar, failure
view, JavaScript dialogs, download previews and popups behave exactly as in UIKit. Add the product to
your target:

```swift
.product(name: "HybridWebSwiftUI", package: "HybridWebViewKit")
```

`HybridWebSwiftUI` requires iOS 15. `HybridWebSessionModel` needs iOS 17.

### Show a session

You create the session and own it. The container only shows it:

```swift
import HybridWebSwiftUI
import HybridWebViewKit
import SwiftUI

struct HelpScreen: View {
    @StateObject private var sessionObject = HybridWebSessionObject(
        session: try! HybridWebSession(configuration: .browser(URL(string: "https://example.com/help")!))
    )

    var body: some View {
        HybridWebContainer(session: sessionObject.session)
            .onCloseRequest { /* the page asked to close */ }
    }
}
```

`HybridWebContainer(session:navigationBar:prepare:)` never creates or closes a session. Its controller
loads the session the first time it appears while the session is still idle, as in UIKit; call
`HybridWebSession/load()` yourself to start earlier. Removing the container, or passing it another
session, leaves the previous session open. Do not call `unloadContent()` on a session that a container
shows: to free its memory, close the session and create a new one when the page is needed again.
Do not show one session in two containers at once: the container that appears last shows the page and
the other one stays blank. A session that is already closed is shown as it is: the container
does not load it and its state stays `closed`.

`prepare` runs once for each controller the container creates, before its view loads. Configure the
controller there: `showsToolbar`, `showsFailureView`, or `plugins.useSystemUI(in:)` for the built-in
plugins' system UI. Do not set `closesSessionOnRemoval` or `managesNavigationItem` back: the container
turns both off, because the host owns the session and SwiftUI owns the navigation bar. The controller's
`viewDidLoad` sets `session.dialogPresenter` to its own presenter, so a host dialog presenter set earlier
in `prepare` is overwritten. The container does not load the view before `prepare` returns; set your
other options first, then call `controller.loadViewIfNeeded()` in `prepare` and assign
`session.dialogPresenter = presenter` after it. A popup presenter set in `prepare` is kept, because the
controller only installs itself when `session.popupPresenter` is `nil`. The container's appearance
follows `.environment(\.colorScheme, ...)`; an `overrideUserInterfaceStyle` set in `prepare` is
overwritten on the next update, so use the environment instead.

### Keep the session state

Views read the session's state through a state object. `HybridWebSessionObject` is an `ObservableObject`
for iOS 15 and later; `HybridWebSessionModel` uses Observation on iOS 17 and later. Both default to
`closesSessionOnRelease: true`, so the session lives exactly as long as the object. Exactly one state
object per session may close it; wrap a session that several owners share with
`closesSessionOnRelease: false`.

With `@StateObject` the initializer runs once and the object lives as long as the view. The iOS 17 model
has no such wrapper. `@State var model = HybridWebSessionModel(session: session)` evaluates its initial
value every time the parent re-creates the view, and every discarded model closes the session when it is
released. Create the model once, in one of two ways:

- Create it in an object owned by a parent, which holds it for as long as the session is shown.
- Declare `@State private var model: HybridWebSessionModel?` and create it in `.task` when it is `nil`.
  The view body must handle `nil` until then, for example with a `ProgressView`:

```swift
@available(iOS 17, *)
struct HelpScreen: View {
    let session: HybridWebSession
    @State private var model: HybridWebSessionModel?

    var body: some View {
        Group {
            if let model {
                HybridWebContainer(session: model.session)
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil { model = HybridWebSessionModel(session: session) }
        }
    }
}
```

One-off events arrive on ``HybridWebSession/activityPublisher``; use `.onReceive(session.activityPublisher)`
to react to them in a view.

### The navigation bar

`.automatic` needs a navigation container (`NavigationStack` or `NavigationView`) around the container.
Without one, for example in a `.sheet` that has none, the title and the in-page back button never appear.

With `navigationBar: .automatic` (the default) the container sets the navigation title to the page title
and manages the back button. While the page has history, the container hides the system back button and
shows its own, which goes back in the page; an edge swipe also goes back in the page then, as in the
UIKit controller. Without page history the system back button and the swipe work normally. Next to the
in-page back button the container shows a close button, which closes the container like a close request.
It never appears without the in-page back button, so a sheet that shows a page without history has no close button:
the user swipes it down, or your view provides its own close control. SwiftUI's `isPresented` cannot tell a
push from a sheet, so the close button also appears next to the in-page back button in a pushed container
(observed with a `UIHostingController` pushed by UIKit). Pass `.none` to leave the whole navigation bar to
your view.

### Close requests

When the page asks to close, either with `window.close()` or with `navigation.close`, the container calls
the closure of `onCloseRequest(_:)`. Without one it calls the environment's `dismiss`, which pops a pushed
container, dismisses a presented one and does nothing at the root. WebKit ignores `window.close()` from a
page whose history has more than one entry; `navigation.close` always works.

### Popups

With ``HybridWebNewWindowBehavior/popup`` the controller behind the container presents each popup as a
page sheet, as in UIKit, so nothing more is needed. To show popups with SwiftUI's `.sheet` instead,
set your own ``HybridWebPopupPresenting`` object as the opener's ``HybridWebSession/popupPresenter``
before the container appears. The session holds it weakly, so keep it with the screen:

```swift
@MainActor
final class PopupPresenter: ObservableObject, HybridWebPopupPresenting {
    @Published var popup: HybridWebSession?

    func present(popup: HybridWebSession, openedBy opener: HybridWebSession) { self.popup = popup }
    func dismiss(popup: HybridWebSession) { if self.popup === popup { self.popup = nil } }
}

struct PopupItem: Identifiable {
    let session: HybridWebSession
    var id: ObjectIdentifier { ObjectIdentifier(session) }
}

struct SignInScreen: View {
    let session: HybridWebSession
    @StateObject private var presenter = PopupPresenter()

    var body: some View {
        HybridWebContainer(session: session, prepare: { _ in session.popupPresenter = presenter })
            .sheet(
                item: Binding(
                    get: { presenter.popup.map(PopupItem.init) },
                    set: { _ in presenter.popup?.close(); presenter.popup = nil }
                )
            ) { item in
                NavigationView {
                    HybridWebContainer(session: item.session, navigationBar: .none)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                // Closing through your own interface: the session then does not call `dismiss(popup:)`.
                                Button("Close") { item.session.close(); presenter.popup = nil }
                            }
                        }
                }
            }
    }
}
```

A popup is a child session that its opener manages: the container only shows it, and nothing may call
`load()` on it. Swiping the sheet down sets the binding to `nil`, and the setter closes the popup then.

### Page buttons and back interception

The built-in navigation plugin (`HybridWebNavigationPlugin` in `HybridWebCapabilities`) lets a page add
up to two buttons to the navigation bar and take over the back button. It needs a host that implements
`HybridWebNavigationBarHosting`; without one, `navigation.setButtons` and `navigation.setBackInterception`
answer `unsupported`. SwiftUI hosts can serve them with a small adapter that publishes the buttons for a
`.toolbar` and passes its back handler to `backInterception(_:)`. The interception only has an effect
with `navigationBar: .automatic`.

```swift
import HybridWebCapabilities

@MainActor
final class PageButtonsAdapter: ObservableObject, HybridWebNavigationBarHosting {
    @Published private(set) var buttons: [HybridWebNavigationButton] = []
    @Published private(set) var backHandler: (@MainActor () -> Void)?
    private var onTap: (@MainActor (String) -> Void)?

    func setPageButtons(_ buttons: [HybridWebNavigationButton], onTap: @escaping @MainActor (String) -> Void) {
        self.buttons = buttons
        self.onTap = onTap
    }

    func setBackInterception(_ handler: (@MainActor () -> Void)?) {
        backHandler = handler
    }

    func tap(_ id: String) { onTap?(id) }
}
```

Keep the adapter alive as long as the session (the plugin holds its host weakly), assign it to
`navigationPlugin.host`, and use it in the view:

```swift
HybridWebContainer(session: session)
    .backInterception(adapter.backHandler)
    .toolbar {
        ToolbarItemGroup(placement: .navigationBarTrailing) {
            ForEach(adapter.buttons, id: \.id) { button in
                Button(button.title ?? button.id) { adapter.tap(button.id) }
            }
        }
    }
```

The Example app's SwiftUI demo shows the complete wiring, including an iOS 17 branch.

### Relationship to WebPage

Apple's SwiftUI `WebView` and `WebPage` (iOS 26) are a SwiftUI-native web view without a policy layer.
HybridWebViewKit keeps ``HybridWebSession`` as the one engine, with its trust modes, navigation policy
chain, bridge and authentication. The container does not use `WebPage`, and it needs no newer system
than iOS 15.

## Topics

### Essentials

- <doc:GettingStarted>
- <doc:SessionModes>
