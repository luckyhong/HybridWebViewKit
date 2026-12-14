import HybridWebCapabilities
import HybridWebSwiftUI
import HybridWebViewKit
import SwiftUI
import UIKit

/// `HybridWebContainer`: a host-owned session in a SwiftUI view.
///
/// The page is bundled and served from a virtual host that trusts only the `navigation` namespace. A
/// small adapter, `PageButtonsAdapter`, receives the page's buttons and back interception and hands them
/// to the SwiftUI toolbar and to `backInterception(_:)`. The status line below the page reads the
/// session's state through `HybridWebSessionObject` (all systems) or `HybridWebSessionModel` (iOS 17+).
enum SwiftUIContainerDemo {
    @MainActor
    static func make() throws -> UIViewController {
        UIHostingController(rootView: SwiftUIDemoRoot(screen: try SwiftUIDemoScreen()))
    }
}

/// Everything the screen owns: the session, the plugin that serves the navigation bar, and its adapter.
/// The state objects below close the session when the screen goes away.
@MainActor
final class SwiftUIDemoScreen: ObservableObject {
    let session: HybridWebSession
    let pageButtons = PageButtonsAdapter()
    /// The plugin refers to its host weakly, so the screen keeps the adapter alive.
    private let navigation = HybridWebNavigationPlugin()

    init() throws {
        guard
            let pageURL = Bundle.main.url(forResource: "swiftui-container", withExtension: "html"),
            let page = try? Data(contentsOf: pageURL)
        else {
            throw DemoError.missingResource("swiftui-container.html")
        }
        let resource = HybridWebVirtualResource(data: page, mimeType: "text/html", textEncodingName: "utf-8")
        guard
            let virtualHost = HybridWebVirtualHost(
                scheme: "demo-swiftui",
                host: "container",
                resources: ["/index.html": resource, "/second.html": resource]
            ),
            let origin = virtualHost.origin
        else {
            throw DemoError.missingResource("swiftui-container.html")
        }
        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(origin: .exact(origin), methods: .namespaces(["navigation"])),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixedThenPage("SwiftUI container")
        )
        #if DEBUG
        configuration.debug.isInspectable = true
        #endif
        session = try HybridWebSession(configuration: configuration, plugins: [navigation])
        navigation.host = pageButtons
    }
}

/// Publishes the page's buttons and back handler for SwiftUI. This is the whole adapter a host needs.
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

    func tap(_ id: String) {
        onTap?(id)
    }
}

/// Creates the state object that follows the session, in the way each API recommends.
private struct SwiftUIDemoRoot: View {
    let screen: SwiftUIDemoScreen

    var body: some View {
        if #available(iOS 17, *) {
            ObservationDemoView(screen: screen)
        } else {
            ObservableObjectDemoView(screen: screen)
        }
    }
}

/// iOS 15 and 16: `@StateObject` evaluates its initializer once, so the object lives as long as the view.
private struct ObservableObjectDemoView: View {
    let screen: SwiftUIDemoScreen
    @StateObject private var sessionObject: HybridWebSessionObject

    init(screen: SwiftUIDemoScreen) {
        self.screen = screen
        _sessionObject = StateObject(wrappedValue: HybridWebSessionObject(session: screen.session))
    }

    var body: some View {
        SwiftUIDemoContent(screen: screen, state: sessionObject.state)
    }
}

/// iOS 17 and later: an optional model, created once in `.task`. `@State var model = HybridWebSessionModel(…)`
/// would create (and close) a model on every re-evaluation of the parent.
@available(iOS 17, *)
private struct ObservationDemoView: View {
    let screen: SwiftUIDemoScreen
    @State private var model: HybridWebSessionModel?

    var body: some View {
        Group {
            if let model {
                SwiftUIDemoContent(screen: screen, state: model.state)
            } else {
                ProgressView()
            }
        }
        .task {
            if model == nil {
                model = HybridWebSessionModel(session: screen.session)
            }
        }
    }
}

private struct SwiftUIDemoContent: View {
    let screen: SwiftUIDemoScreen
    let state: HybridWebState
    @ObservedObject private var pageButtons: PageButtonsAdapter
    @State private var closeRequested = false
    @Environment(\.dismiss) private var dismiss

    init(screen: SwiftUIDemoScreen, state: HybridWebState) {
        self.screen = screen
        self.state = state
        _pageButtons = ObservedObject(wrappedValue: screen.pageButtons)
    }

    var body: some View {
        VStack(spacing: 0) {
            HybridWebContainer(session: screen.session)
                .onCloseRequest { closeRequested = true }
                .backInterception(pageButtons.backHandler)
            Text(statusLine)
                .font(.footnote.monospacedDigit())
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .toolbar {
            ToolbarItemGroup(placement: .navigationBarTrailing) {
                ForEach(pageButtons.buttons, id: \.id) { button in
                    Button { pageButtons.tap(button.id) } label: {
                        if let systemImage = button.systemImage {
                            Image(systemName: systemImage)
                        } else {
                            Text(button.title ?? button.id)
                        }
                    }
                }
            }
        }
        .alert("The page asked to close", isPresented: $closeRequested) {
            Button("Close the screen") { dismiss() }
            Button("Stay", role: .cancel) {}
        }
    }

    private var statusLine: String {
        let progress = Int((state.progress * 100).rounded())
        return "phase \(state.phase), progress \(progress)%, title \(state.title ?? "none"), "
            + "page history \(state.canGoBack ? "yes" : "no")"
    }
}
