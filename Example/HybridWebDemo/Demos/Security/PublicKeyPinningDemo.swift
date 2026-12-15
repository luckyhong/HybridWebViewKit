import HybridWebViewKit
import UIKit

extension Demo {
    /// Public key pinning: configuration rules offline, a pin mismatch against a live server.
    static let publicKeyPinning = Demo(
        id: "public-key-pinning",
        category: .security,
        title: "Public Key Pinning",
        summary: "Pin server keys; validation rules and a pin mismatch",
        symbolName: "pin",
        tint: .red,
        overview: """
        A session can pin the public keys of its servers. After the system's own trust evaluation, the \
        certificate chain must contain a pinned key, or the connection is cancelled and a \
        publicKeyPinMismatch event is recorded; no handler can overrule it. Pins need an isolated data \
        store, because web views on one store share their connections.
        """,
        steps: [
            "Validate each configuration and read why it is accepted or refused. This works offline.",
            "Open apple.com with a wrong pin: the connection is cancelled and the event log shows the mismatch.",
            "Open apple.com without pins: it loads normally.",
        ],
        apis: [
            "HybridWebPublicKeyPin(host:includesSubdomains:sha256Base64:)",
            "navigation.publicKeyPins",
            "HybridWebSessionConfiguration.validated()",
            "HybridWebConfigurationError",
            "HybridWebEvent.publicKeyPinMismatch(host:reason:)",
        ],
        sourceFile: "Demos/Security/PublicKeyPinningDemo.swift",
        article: .authentication,
        usesNetwork: true,
        makeViewController: { context in PublicKeyPinningDemoViewController(context: context) }
    )
}

final class PublicKeyPinningDemoViewController: UITableViewController {
    private struct Check {
        let title: String
        let detail: String
        let configure: (inout HybridWebSessionConfiguration) -> Void
    }

    private enum Outcome {
        case valid
        case refused(String)
    }

    private enum Section: Int, CaseIterable {
        case checks, live
    }

    private static let liveURL = URL(string: "https://www.apple.com")!
    /// Placeholder hashes: valid SHA-256 lengths, but no server has these keys.
    private static let wrongPins: Set<String> = [
        Data(repeating: 0, count: 32).base64EncodedString(),
        Data(repeating: 1, count: 32).base64EncodedString(),
    ]

    private let context: DemoContext
    private var outcomes: [Int: Outcome] = [:]

    private let checks: [Check] = [
        Check(title: "Two pins, non-persistent store", detail: "The recommended setup: the current key and a backup") {
            $0.dataStore = .nonPersistent
            $0.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: wrongPins)]
        },
        Check(title: "Pins with the default store", detail: "Shared connections could skip the pin check") {
            $0.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: wrongPins)]
        },
        Check(title: "Wildcard host", detail: "*.example.com instead of includesSubdomains") {
            $0.dataStore = .nonPersistent
            $0.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "*.example.com", sha256Base64: wrongPins)]
        },
        Check(title: "Hash of the wrong length", detail: "A SHA-1 hash instead of SHA-256") {
            $0.dataStore = .nonPersistent
            let sha1Length = Data(repeating: 7, count: 20).base64EncodedString()
            $0.navigation.publicKeyPins = [HybridWebPublicKeyPin(host: "api.example.com", sha256Base64: [sha1Length])]
        },
    ]

    init(context: DemoContext) {
        self.context = context
        super.init(style: .insetGrouped)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "Public Key Pinning"
        DemoChrome.install(on: self, demo: .publicKeyPinning, context: context)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
    }

    private func validate(_ index: Int) {
        var configuration = HybridWebSessionConfiguration.browser(Self.liveURL)
        checks[index].configure(&configuration)
        do {
            _ = try configuration.validated()
            outcomes[index] = .valid
        } catch {
            outcomes[index] = .refused(Self.describe(error))
        }
        tableView.reloadRows(at: [IndexPath(row: index, section: Section.checks.rawValue)], with: .automatic)
        if let outcome = outcomes[index] {
            let text = switch outcome {
            case .valid: "Valid"
            case .refused(let reason): "Refused: \(reason)"
            }
            UIAccessibility.post(notification: .announcement, argument: text)
        }
    }

    private static func describe(_ error: HybridWebConfigurationError) -> String {
        switch error {
        case .publicKeyPinsRequireIsolatedDataStore: "publicKeyPinsRequireIsolatedDataStore"
        case .invalidPublicKeyPin(let host): "invalidPublicKeyPin(\"\(host)\")"
        default: "\(error)"
        }
    }

    private func openLive(withPins: Bool) {
        var configuration = HybridWebSessionConfiguration.browser(Self.liveURL, title: .fixedThenPage(withPins ? "Wrong Pin" : "No Pins"))
        configuration.observability = context.eventSink(for: .publicKeyPinning)
        configuration.dataStore = .nonPersistent
        if withPins {
            configuration.navigation.publicKeyPins = [
                HybridWebPublicKeyPin(host: "apple.com", includesSubdomains: true, sha256Base64: Self.wrongPins),
            ]
        }
        do {
            let controller = try HybridWebViewController(configuration: configuration)
            DemoChrome.install(on: controller, demo: .publicKeyPinning, context: context)
            navigationController?.pushViewController(controller, animated: true)
        } catch {
            DemoChrome.showAlert(title: "Cannot Open Page", message: "\(error)", from: self)
        }
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Section(rawValue: section) == .checks ? checks.count : 2
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section) == .checks ? "Validate a Configuration" : "Connect to a Live Server"
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        if Section(rawValue: section) == .checks {
            return "Tap a row. Validation runs when a session is created, so a wrong setup fails before any page loads."
        }
        return "Needs an internet connection. Pins are SHA-256 hashes of the server's SubjectPublicKeyInfo, encoded "
            + "as Base64; the guide shows how to compute them with openssl."
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = .secondaryLabel
        content.textToSecondaryTextVerticalPadding = 3
        cell.accessoryType = .none
        if Section(rawValue: indexPath.section) == .checks {
            let check = checks[indexPath.row]
            content.text = check.title
            switch outcomes[indexPath.row] {
            case nil:
                content.secondaryText = check.detail
                content.image = UIImage(systemName: "questionmark.circle")
                content.imageProperties.tintColor = .tertiaryLabel
            case .valid:
                content.secondaryText = "\(check.detail)\nValid"
                content.image = UIImage(systemName: "checkmark.circle.fill")
                content.imageProperties.tintColor = .systemGreen
            case .refused(let reason):
                content.secondaryText = "\(check.detail)\nRefused: \(reason)"
                content.image = UIImage(systemName: "xmark.octagon.fill")
                content.imageProperties.tintColor = .systemRed
            }
        } else {
            let withPins = indexPath.row == 0
            content.text = withPins ? "Open apple.com with a Wrong Pin" : "Open apple.com without Pins"
            content.secondaryText = withPins ? "Expect a cancelled load and a pin mismatch event" : "Loads normally"
            content.image = UIImage(systemName: withPins ? "pin.slash" : "globe")
            content.imageProperties.tintColor = withPins ? .systemRed : .systemBlue
            cell.accessoryType = .disclosureIndicator
        }
        cell.contentConfiguration = content
        cell.accessibilityTraits = .button
        return cell
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        if Section(rawValue: indexPath.section) == .checks {
            validate(indexPath.row)
        } else {
            openLive(withPins: indexPath.row == 0)
        }
    }
}
