import HybridWebCapabilities
import HybridWebSwiftUI
import HybridWebViewKit
import SwiftUI
import UIKit

extension Demo {
    /// `HybridWebContainer`: a host-owned session in a SwiftUI view.
    static let swiftUIContainer = Demo(
        id: "swiftui-container",
        category: .basics,
        title: "SwiftUI Container",
        summary: "HybridWebContainer with page buttons and close requests",
        symbolName: "swift",
        tint: .orange,
        overview: """
        The HybridWebSwiftUI product shows a session in a SwiftUI view. The host creates and owns the \
        session; HybridWebContainer follows the page title and progress and shows its own back button once \
        the page has history. A small adapter serves the page's navigation bar buttons and back interception \
        from SwiftUI, and window.close() or navigation.close reach onCloseRequest. The status line reads the \
        session state through HybridWebSessionObject on iOS 15 and 16, and HybridWebSessionModel on iOS 17 \
        and later. The page is bundled.
        """,
        steps: [
            "Open the second page: the container replaces the back button with its own, which goes back in the page.",
            "Show the page buttons and tap them; Refresh reloads the page.",
            "Turn on back interception, then tap back: the page receives navigation.backRequested.",
            "Ask to close: the SwiftUI view asks before it leaves the screen.",
            "Watch the status line below the page follow the session state.",
        ],
        apis: [
            "HybridWebContainer(session:)",
            "HybridWebContainer.onCloseRequest(_:)",
            "HybridWebContainer.backInterception(_:)",
            "HybridWebSessionObject",
            "HybridWebSessionModel (iOS 17)",
            "HybridWebNavigationBarHosting",
            "HybridWebNavigationPlugin",
        ],
        sourceFile: "Demos/Basics/SwiftUIContainerDemo.swift",
        article: .swiftUI,
        makeViewController: SwiftUIContainerDemo.make
    )
}

enum SwiftUIContainerDemo {
    @MainActor
    static func make(context: DemoContext) throws -> UIViewController {
        let screen = try SwiftUIDemoScreen(context: context)
        let controller = UIHostingController(rootView: SwiftUIDemoRoot(screen: screen))
        controller.navigationItem.largeTitleDisplayMode = .never
        // The About and Event Log buttons sit in the status strip below the page, so that the navigation bar
        // shows only what the page and the container put there. They present from the hosting controller.
        screen.presenter = controller
        return controller
    }
}

/// Everything the screen owns: the session, the plugin that serves the navigation bar, and its adapter.
/// The state objects below close the session when the screen goes away.
@MainActor
final class SwiftUIDemoScreen: ObservableObject {
    let session: HybridWebSession
    let pageButtons = PageButtonsAdapter()
    weak var presenter: UIViewController?
    private let context: DemoContext
    /// The plugin refers to its host weakly, so the screen keeps the adapter alive.
    private let navigation = HybridWebNavigationPlugin()

    init(context: DemoContext) throws {
        self.context = context
        let virtualHost = try DemoWebContent.virtualHost(
            scheme: "demo-swiftui",
            host: "container",
            page: "swiftui-container.html",
            extraPages: ["/second.html": "swiftui-container.html"]
        )
        guard let origin = virtualHost.origin else { throw DemoError.missingResource("swiftui-container.html") }
        let bridge = HybridWebBridgeConfiguration(accessRules: [
            HybridWebBridgeAccessRule(origin: .exact(origin), methods: .namespaces(["navigation"])),
        ])
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixedThenPage("SwiftUI Container")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .swiftUIContainer))
        session = try HybridWebSession(configuration: configuration, plugins: [navigation])
        navigation.host = pageButtons
    }

    func showAbout() {
        guard let presenter else { return }
        DemoChrome.presentAbout(.swiftUIContainer, context: context, from: presenter)
    }

    func showEventLog() {
        guard let presenter else { return }
        DemoChrome.presentEventLog(for: .swiftUIContainer, context: context, from: presenter)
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
        SwiftUIDemoContent(screen: screen, state: sessionObject.state, api: "HybridWebSessionObject")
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
                SwiftUIDemoContent(screen: screen, state: model.state, api: "HybridWebSessionModel")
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
    /// The state object that provides `state`.
    let api: String
    @ObservedObject private var pageButtons: PageButtonsAdapter
    @State private var closeRequested = false
    @Environment(\.dismiss) private var dismiss

    init(screen: SwiftUIDemoScreen, state: HybridWebState, api: String) {
        self.screen = screen
        self.state = state
        self.api = api
        _pageButtons = ObservedObject(wrappedValue: screen.pageButtons)
    }

    var body: some View {
        VStack(spacing: 0) {
            HybridWebContainer(session: screen.session)
                .onCloseRequest { closeRequested = true }
                .backInterception(pageButtons.backHandler)
            Divider()
            statusLine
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
                    .accessibilityLabel(button.title ?? button.id)
                }
            }
        }
        .alert("The page asked to close", isPresented: $closeRequested) {
            Button("Close the Screen") { dismiss() }
            Button("Stay", role: .cancel) {}
        } message: {
            Text("onCloseRequest(_:) lets the SwiftUI view decide. Without it, the container calls dismiss.")
        }
    }

    private var statusLine: some View {
        HStack(alignment: .center, spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text(api.uppercased())
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(.secondary)
                Text("Phase \(String(describing: state.phase)) · \(Int((state.progress * 100).rounded())) %")
                    .font(.footnote.monospacedDigit())
                Text("Title “\(state.title ?? "none")” · page history: \(state.canGoBack ? "yes" : "no")")
                    .font(.footnote)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            Button { screen.showEventLog() } label: { Image(systemName: "list.bullet.rectangle.portrait") }
                .accessibilityLabel("Event Log")
            Button { screen.showAbout() } label: { Image(systemName: "info.circle") }
                .accessibilityLabel("About This Demo")
        }
        .font(.title3)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemBackground).ignoresSafeArea(edges: .bottom))
    }
}
