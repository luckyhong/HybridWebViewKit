/// Every demo of the app, in the order the home screen shows them within their category.
///
/// To add a demo, create a file under `Demos/<Category>/` that declares `extension Demo { static let … }`
/// and add one line here. See `Example/README.md` for the full checklist.
enum DemoCatalog {
    static let all: [Demo] = [
        // Basics
        .browserMode,
        .localDocument,
        .swiftUIContainer,
        // Bridge & Plugins
        .bridgeBasics,
        .standardPlugins,
        .devicePlugins,
        .accessControl,
        // Security
        .navigationPolicy,
        .popups,
        .externalSignIn,
        .httpAuthentication,
        .publicKeyPinning,
        // Network & Storage
        .downloads,
        .cookies,
        .loadingAndErrors,
        // Diagnostics
        .eventLog,
    ]

    /// Non-empty categories with their demos, in display order.
    static var sections: [(category: DemoCategory, demos: [Demo])] {
        DemoCategory.allCases.compactMap { category in
            let demos = all.filter { $0.category == category }
            return demos.isEmpty ? nil : (category, demos)
        }
    }

    static func demo(withID id: String) -> Demo? {
        all.first { $0.id == id }
    }
}
