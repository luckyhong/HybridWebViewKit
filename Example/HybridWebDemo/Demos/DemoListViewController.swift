import HybridWebViewKit
import UIKit

/// The demos, one per row.
final class DemoListViewController: UITableViewController {
    private enum Demo: CaseIterable {
        case browser
        case localDocument
        case hybrid
        case navigationPolicy
        case basicAuthentication
        case popups
        case externalSignIn
        case swiftUIContainer

        var title: String {
            switch self {
            case .browser: "Browser"
            case .localDocument: "Local document"
            case .hybrid: "Hybrid page"
            case .navigationPolicy: "Navigation policy"
            case .basicAuthentication: "Basic authentication"
            case .popups: "Popup windows"
            case .externalSignIn: "External sign-in"
            case .swiftUIContainer: "SwiftUI container"
            }
        }

        var subtitle: String {
            switch self {
            case .browser: "A remote page with toolbar, progress and page title"
            case .localDocument: "Self-sizing HTML inside native content, following dark mode"
            case .hybrid: "Virtual host page calling standard and custom bridge plugins"
            case .navigationPolicy: "Host rules that allow, cancel, route or open links externally"
            case .basicAuthentication: "An authentication handler answering HTTP Basic for your own test page"
            case .popups: "window.open as a sheet that reports back with postMessage and closes itself"
            case .externalSignIn: "Identity provider pages handed to the system sign-in sheet"
            case .swiftUIContainer: "HybridWebContainer in a SwiftUI view with page buttons and close requests"
            }
        }
    }

    private let eventLog = DemoEventLog()
    /// Keeps the standard plugins' system UI services alive while the hybrid page is open.
    /// An app would keep them with the screen that owns the session.
    private var hybridDemo: HybridDemo?

    init() {
        super.init(style: .insetGrouped)
        title = "HybridWebViewKit"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Demo")
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Demo.allCases.count
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        "HybridWebViewKit \(HybridWebKitVersion.package), bridge protocol \(HybridWebKitVersion.bridgeProtocol). "
            + "Diagnostic events are printed to the console."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Demo", for: indexPath)
        let demo = Demo.allCases[indexPath.row]
        var content = UIListContentConfiguration.subtitleCell()
        content.text = demo.title
        content.secondaryText = demo.subtitle
        content.secondaryTextProperties.color = .secondaryLabel
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        do {
            let controller = try makeViewController(for: Demo.allCases[indexPath.row])
            navigationController?.pushViewController(controller, animated: true)
        } catch {
            let alert = UIAlertController(title: "Cannot open demo", message: "\(error)", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
        }
    }

    private func makeViewController(for demo: Demo) throws -> UIViewController {
        switch demo {
        case .browser:
            try BrowserDemo.makeViewController(eventLog: eventLog)
        case .localDocument:
            LocalDocumentDemoViewController(eventLog: eventLog)
        case .hybrid:
            try makeHybridDemo()
        case .navigationPolicy:
            try NavigationPolicyDemoViewController.make()
        case .basicAuthentication:
            BasicAuthDemoViewController(eventLog: eventLog)
        case .popups:
            try PopupDemo.makeViewController(eventLog: eventLog)
        case .externalSignIn:
            try ExternalSignInDemoViewController.make()
        case .swiftUIContainer:
            try SwiftUIContainerDemo.make()
        }
    }

    private func makeHybridDemo() throws -> UIViewController {
        let demo = HybridDemo()
        let controller = try demo.makeViewController(eventLog: eventLog)
        hybridDemo = demo
        return controller
    }
}
