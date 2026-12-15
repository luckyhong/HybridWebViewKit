import UIKit

/// One entry of the demo catalog: what the home screen shows, what the About sheet explains, and how
/// to build the screen.
///
/// Every demo lives in its own file under `Demos/` and declares itself as a static member, for example
/// `extension Demo { static let downloads = Demo(...) }`. ``DemoCatalog`` lists the members in order.
struct Demo: Sendable {
    /// Stable identifier, also accepted by the `-DemoID` launch argument.
    let id: String
    let category: DemoCategory
    let title: String
    /// One line for the home screen.
    let summary: String
    /// An SF Symbols name available on iOS 15.
    let symbolName: String
    let tint: DemoTint
    /// A short paragraph for the About sheet.
    let overview: String
    /// What to try on the screen, in order.
    let steps: [String]
    /// The public API the demo uses, as it appears in code.
    let apis: [String]
    /// The file that implements the demo, relative to `Example/HybridWebDemo/`.
    let sourceFile: String
    /// The DocC article that explains the feature, if any.
    let article: DemoArticle?
    /// Further articles the About sheet links to, after ``article``.
    let relatedArticles: [DemoArticle]
    /// Whether part of the demo reaches the internet. Every demo also works offline.
    let usesNetwork: Bool
    /// Builds the screen. Throwing shows the error in an alert instead of pushing a screen.
    let makeViewController: @MainActor @Sendable (DemoContext) async throws -> UIViewController

    init(
        id: String,
        category: DemoCategory,
        title: String,
        summary: String,
        symbolName: String,
        tint: DemoTint,
        overview: String,
        steps: [String],
        apis: [String],
        sourceFile: String,
        article: DemoArticle? = nil,
        relatedArticles: [DemoArticle] = [],
        usesNetwork: Bool = false,
        makeViewController: @escaping @MainActor @Sendable (DemoContext) async throws -> UIViewController
    ) {
        self.id = id
        self.category = category
        self.title = title
        self.summary = summary
        self.symbolName = symbolName
        self.tint = tint
        self.overview = overview
        self.steps = steps
        self.apis = apis
        self.sourceFile = sourceFile
        self.article = article
        self.relatedArticles = relatedArticles
        self.usesNetwork = usesNetwork
        self.makeViewController = makeViewController
    }
}

/// Sections of the home screen, in display order.
enum DemoCategory: CaseIterable, Sendable {
    case basics
    case bridge
    case security
    case networkAndStorage
    case diagnostics

    var title: String {
        switch self {
        case .basics: "Basics"
        case .bridge: "Bridge & Plugins"
        case .security: "Security"
        case .networkAndStorage: "Network & Storage"
        case .diagnostics: "Diagnostics"
        }
    }

    var footer: String? {
        switch self {
        case .basics: "The session modes and the ready-made UI, in UIKit and SwiftUI."
        case .bridge: "Hybrid pages calling native code through permission-checked plugins."
        case .security: "Navigation rules, popup windows, sign-in, authentication challenges and public key pinning."
        case .networkAndStorage: "Pages served by a local HTTP server inside this app, so every demo runs offline."
        case .diagnostics: nil
        }
    }
}

/// Icon colors, fixed so that icons look the same in light and dark mode, like the Settings app.
enum DemoTint: Sendable {
    case blue, green, indigo, orange, pink, purple, red, teal, gray

    var color: UIColor {
        let light = UITraitCollection(userInterfaceStyle: .light)
        let color: UIColor = switch self {
        case .blue: .systemBlue
        case .green: .systemGreen
        case .indigo: .systemIndigo
        case .orange: .systemOrange
        case .pink: .systemPink
        case .purple: .systemPurple
        case .red: .systemRed
        case .teal: .systemTeal
        case .gray: .systemGray
        }
        return color.resolvedColor(with: light)
    }
}

/// A DocC article of the package.
enum DemoArticle: String, Sendable {
    case gettingStarted = "GettingStarted"
    case sessionModes = "SessionModes"
    case securityModel = "SecurityModel"
    case writingPlugins = "WritingPlugins"
    case testingPlugins = "TestingPlugins"
    case javaScriptSDK = "JavaScriptSDK"
    case authentication = "Authentication"
    case swiftUI = "SwiftUI"

    var title: String {
        switch self {
        case .gettingStarted: "Getting Started"
        case .sessionModes: "Choosing a Session Mode"
        case .securityModel: "Security Model"
        case .writingPlugins: "Writing Bridge Plugins"
        case .testingPlugins: "Testing Bridge Plugins"
        case .javaScriptSDK: "Using the JavaScript SDK"
        case .authentication: "Authentication Challenges"
        case .swiftUI: "Using HybridWebViewKit in SwiftUI"
        }
    }
}

/// Links into the public repository.
enum DemoRepository {
    static let url = URL(string: "https://github.com/luckyhong/HybridWebViewKit")!

    static func sourceURL(for demo: Demo) -> URL {
        url.appendingPathComponent("blob/main/Example/HybridWebDemo/\(demo.sourceFile)")
    }

    static func articleURL(_ article: DemoArticle) -> URL {
        url.appendingPathComponent("blob/main/Sources/HybridWebViewKit/HybridWebViewKit.docc/\(article.rawValue).md")
    }
}

/// Errors of the demo app itself.
enum DemoError: Error, CustomStringConvertible {
    case missingResource(String)
    case serverUnavailable(String)

    var description: String {
        switch self {
        case .missingResource(let name): "The app bundle has no \(name)."
        case .serverUnavailable(let reason): "The local demo server did not start: \(reason)"
        }
    }
}
