import HybridWebViewKit
import UIKit

extension Demo {
    /// HTTP authentication challenges answered by the session's authentication handler.
    static let httpAuthentication = Demo(
        id: "http-authentication",
        category: .security,
        title: "HTTP Authentication",
        summary: "Answer Basic challenges with fixed or prompted credentials",
        symbolName: "person.badge.key",
        tint: .indigo,
        overview: """
        When a server asks for credentials, WebKit sends the session an authentication challenge. The \
        session's authentication handler answers it: HybridWebHTTPCredentialHandler with fixed credentials \
        per host, or your own handler that may suspend, for example to ask the user. The local server in \
        this app protects a page with HTTP Basic authentication.
        """,
        steps: [
            "Open the protected page with the fixed credential: it loads signed in.",
            "Change the password and open it again: the handler answers once, then the page shows the server's 401 response.",
            "Choose Ask the User and enter the credential in the prompt.",
            "Choose No Handler: WebKit's default handling shows the 401 page.",
        ],
        apis: [
            "HybridWebSession.authenticationHandler",
            "HybridWebHTTPCredentialHandler(credentials:allowsInsecureTransport:)",
            "HybridWebAuthenticationChallengeHandling",
            "HybridWebAuthenticationResponse",
            "HybridWebDataStorePolicy.nonPersistent",
        ],
        sourceFile: "Demos/Security/HTTPAuthenticationDemo.swift",
        article: .authentication,
        usesNetwork: true,
        makeViewController: { context in HTTPAuthenticationDemoViewController(context: context) }
    )
}

/// A form that opens protected pages with the chosen way of answering the challenge.
final class HTTPAuthenticationDemoViewController: UITableViewController {
    /// Test values for the local demo server only.
    static let expectedUser = "demo"
    static let expectedPassword = "hybridweb"

    private enum Answer: CaseIterable {
        case fixedCredential, askUser, noHandler

        var title: String {
            switch self {
            case .fixedCredential: "Fixed Credential"
            case .askUser: "Ask the User"
            case .noHandler: "No Handler"
            }
        }

        var subtitle: String {
            switch self {
            case .fixedCredential: "HybridWebHTTPCredentialHandler with the fields above"
            case .askUser: "A custom handler that shows a sign-in prompt"
            case .noHandler: "WebKit's default handling"
            }
        }
    }

    private enum Section: Int, CaseIterable {
        case localCredential, answer, openLocal, ownServer, openOwn
    }

    private let context: DemoContext
    private var answer = Answer.fixedCredential
    private let userField = UITextField()
    private let passwordField = UITextField()
    private let ownURLField = UITextField()
    private let ownUserField = UITextField()
    private let ownPasswordField = UITextField()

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
        navigationItem.title = "HTTP Authentication"
        DemoChrome.install(on: self, demo: .httpAuthentication, context: context)
        tableView.keyboardDismissMode = .interactive
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        configure(userField, placeholder: "User Name", text: Self.expectedUser, contentType: .username)
        configure(passwordField, placeholder: "Password", text: Self.expectedPassword, contentType: .password)
        configure(ownURLField, placeholder: "https://example.com/protected", text: nil, contentType: .URL)
        ownURLField.keyboardType = .URL
        configure(ownUserField, placeholder: "User Name", text: nil, contentType: .username)
        configure(ownPasswordField, placeholder: "Password", text: nil, contentType: .password)
        context.server.route("/auth/") { request in Self.protectedPage(for: request) }
    }

    private func configure(_ field: UITextField, placeholder: String, text: String?, contentType: UITextContentType) {
        field.placeholder = placeholder
        field.text = text
        field.textContentType = contentType
        field.isSecureTextEntry = contentType == .password
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.clearButtonMode = .whileEditing
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
        field.accessibilityLabel = placeholder
    }

    // MARK: - Local server

    private static func protectedPage(for request: DemoHTTPRequest) -> DemoHTTPResponse {
        let expected = "Basic " + Data("\(expectedUser):\(expectedPassword)".utf8).base64EncodedString()
        if request.header("Authorization") == expected {
            return .page("auth.html", values: ["USER": expectedUser])
        }
        return .page("auth-denied.html", status: 401, values: [:])
            .adding(header: ("WWW-Authenticate", "Basic realm=\"HybridWeb Demo\", charset=\"UTF-8\""))
    }

    // MARK: - Opening pages

    private func openLocalPage() {
        Task {
            do {
                let url = try await context.serverURL().appendingPathComponent("auth/")
                var configuration = makeConfiguration(url: url)
                // The demo server uses plain HTTP on this device only.
                configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
                let controller = try HybridWebViewController(configuration: configuration)
                let credential = URLCredential(user: userField.text ?? "", password: passwordField.text ?? "", persistence: .forSession)
                switch answer {
                case .fixedCredential:
                    // Basic sends the password in clear text over plain HTTP, so the handler refuses it unless
                    // allowed explicitly. Allow it only for a test server on your own machine.
                    controller.session.authenticationHandler = HybridWebHTTPCredentialHandler(
                        credentials: ["127.0.0.1": credential],
                        allowsInsecureTransport: true
                    )
                case .askUser:
                    controller.session.authenticationHandler = SignInPromptHandler(presenter: controller)
                case .noHandler:
                    break
                }
                push(controller)
            } catch {
                DemoChrome.showAlert(title: "Cannot Open Page", message: "\(error)", from: self)
            }
        }
    }

    private func openOwnPage() {
        guard
            let url = URL(string: ownURLField.text ?? ""),
            url.scheme?.lowercased() == "https",
            let host = url.host
        else {
            DemoChrome.showAlert(title: "Enter an HTTPS Address", message: "The page must use https.", from: self)
            return
        }
        do {
            let controller = try HybridWebViewController(configuration: makeConfiguration(url: url))
            let credential = URLCredential(user: ownUserField.text ?? "", password: ownPasswordField.text ?? "", persistence: .forSession)
            // Answers the first Basic, Digest or NTLM challenge of this host. A rejected credential is not
            // retried, so the page shows the server's response instead.
            controller.session.authenticationHandler = HybridWebHTTPCredentialHandler(credentials: [host: credential])
            push(controller)
        } catch {
            DemoChrome.showAlert(title: "Cannot Open Page", message: "\(error)", from: self)
        }
    }

    private func makeConfiguration(url: URL) -> HybridWebSessionConfiguration {
        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixedThenPage("Protected Page"))
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .httpAuthentication))
        // Keep credentials and cookies out of the app's shared data store.
        configuration.dataStore = .nonPersistent
        return configuration
    }

    private func push(_ controller: HybridWebViewController) {
        DemoChrome.install(on: controller, demo: .httpAuthentication, context: context)
        navigationController?.pushViewController(controller, animated: true)
    }

    // MARK: - Table

    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .localCredential: 2
        case .answer: Answer.allCases.count
        case .ownServer: 3
        case .openLocal, .openOwn: 1
        case nil: 0
        }
    }

    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .localCredential: "Local Test Server"
        case .answer: "Answer the Challenge With"
        case .ownServer: "Your Own Server"
        default: nil
        }
    }

    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .localCredential:
            "The page on 127.0.0.1 expects \(Self.expectedUser) / \(Self.expectedPassword). These are test values of the demo server."
        case .openLocal:
            "The demo server uses plain HTTP on this device, so the fixed-credential handler is created with "
                + "allowsInsecureTransport: true. Never allow that for remote hosts."
        case .openOwn:
            "Optional: a page protected with HTTP Basic authentication that you control. Nothing you enter is stored."
        default:
            nil
        }
    }

    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        cell.contentConfiguration = nil
        cell.contentView.subviews.forEach { $0.removeFromSuperview() }
        cell.accessoryType = .none
        cell.selectionStyle = .default
        switch Section(rawValue: indexPath.section) {
        case .localCredential:
            embed([userField, passwordField][indexPath.row], in: cell)
        case .ownServer:
            embed([ownURLField, ownUserField, ownPasswordField][indexPath.row], in: cell)
        case .answer:
            let option = Answer.allCases[indexPath.row]
            var content = UIListContentConfiguration.subtitleCell()
            content.text = option.title
            content.secondaryText = option.subtitle
            content.secondaryTextProperties.color = .secondaryLabel
            cell.contentConfiguration = content
            cell.accessoryType = option == answer ? .checkmark : .none
            cell.accessibilityTraits = option == answer ? [.button, .selected] : .button
        case .openLocal, .openOwn:
            var content = UIListContentConfiguration.cell()
            content.text = indexPath.section == Section.openLocal.rawValue ? "Open Protected Page" : "Open Page"
            content.textProperties.color = .tintColor
            content.textProperties.alignment = .center
            cell.contentConfiguration = content
            cell.accessibilityTraits = .button
        case nil:
            break
        }
        return cell
    }

    private func embed(_ field: UITextField, in cell: UITableViewCell) {
        cell.selectionStyle = .none
        field.translatesAutoresizingMaskIntoConstraints = false
        cell.contentView.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: cell.contentView.layoutMarginsGuide.trailingAnchor),
            field.topAnchor.constraint(equalTo: cell.contentView.topAnchor, constant: 11),
            field.bottomAnchor.constraint(equalTo: cell.contentView.bottomAnchor, constant: -11),
        ])
    }

    override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        switch Section(rawValue: indexPath.section) {
        case .answer:
            answer = Answer.allCases[indexPath.row]
            tableView.reloadSections(IndexSet(integer: indexPath.section), with: .none)
        case .openLocal:
            view.endEditing(true)
            openLocalPage()
        case .openOwn:
            view.endEditing(true)
            openOwnPage()
        default:
            break
        }
    }
}

/// Asks the user for a user name and password, like Safari does.
///
/// Handlers run on the main actor and may suspend. When the session closes while the prompt is shown,
/// the challenge is cancelled at once and the later answer is ignored.
@MainActor
private final class SignInPromptHandler: HybridWebAuthenticationChallengeHandling {
    private weak var presenter: UIViewController?

    init(presenter: UIViewController) {
        self.presenter = presenter
    }

    func session(_ session: HybridWebSession, respondTo challenge: URLAuthenticationChallenge) async -> HybridWebAuthenticationResponse? {
        let space = challenge.protectionSpace
        guard
            [NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest].contains(space.authenticationMethod),
            challenge.previousFailureCount < 3,
            // With nothing to ask from (for example, a second challenge while the first prompt is showing),
            // leave the challenge to the next handler or to WebKit's default handling.
            let presenter = DemoChrome.promptPresenter(from: presenter)
        else { return nil }
        let message = challenge.previousFailureCount > 0
            ? "The user name or password was wrong. Try again."
            : "\(space.host) asks you to sign in to “\(space.realm ?? "this site")”."
        return await withCheckedContinuation { continuation in
            let alert = UIAlertController(title: "Sign In", message: message, preferredStyle: .alert)
            alert.addTextField { field in
                field.placeholder = "User Name"
                field.textContentType = .username
                field.autocapitalizationType = .none
            }
            alert.addTextField { field in
                field.placeholder = "Password"
                field.textContentType = .password
                field.isSecureTextEntry = true
            }
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
                continuation.resume(returning: .performDefaultHandling)
            })
            alert.addAction(UIAlertAction(title: "Sign In", style: .default) { [weak alert] _ in
                let fields = alert?.textFields ?? []
                let credential = URLCredential(
                    user: fields.first?.text ?? "",
                    password: fields.last?.text ?? "",
                    persistence: .forSession
                )
                continuation.resume(returning: .useCredential(credential))
            })
            presenter.present(alert, animated: true)
        }
    }
}

private extension DemoHTTPResponse {
    func adding(header: (String, String)) -> DemoHTTPResponse {
        var response = self
        response.headers.append(header)
        return response
    }
}
