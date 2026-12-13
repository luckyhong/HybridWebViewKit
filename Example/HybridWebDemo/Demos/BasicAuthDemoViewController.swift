import HybridWebViewKit
import UIKit

/// HTTP Basic authentication answered by the session's authentication handler.
///
/// The demo ships no server and no account: enter the address of a page protected with Basic
/// authentication that you control, and its user name and password. The credential is kept only for
/// this session, in a non-persistent data store, and is never sent over plain HTTP.
final class BasicAuthDemoViewController: UIViewController {
    private let eventLog: DemoEventLog
    private let urlField = UITextField()
    private let userField = UITextField()
    private let passwordField = UITextField()

    init(eventLog: DemoEventLog) {
        self.eventLog = eventLog
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        navigationItem.title = "Basic authentication"

        let note = UILabel()
        note.text = "Bring your own test page protected with HTTP Basic authentication. Nothing you enter is stored."
        note.font = .preferredFont(forTextStyle: .footnote)
        note.adjustsFontForContentSizeCategory = true
        note.textColor = .secondaryLabel
        note.numberOfLines = 0

        configure(urlField, placeholder: "https://example.com/protected", contentType: .URL)
        urlField.keyboardType = .URL
        configure(userField, placeholder: "User name", contentType: .username)
        configure(passwordField, placeholder: "Password", contentType: .password)
        passwordField.isSecureTextEntry = true

        var buttonConfiguration = UIButton.Configuration.filled()
        buttonConfiguration.title = "Open page"
        let openButton = UIButton(configuration: buttonConfiguration, primaryAction: UIAction { [weak self] _ in
            self?.openPage()
        })

        let stack = UIStackView(arrangedSubviews: [note, urlField, userField, passwordField, openButton])
        stack.axis = .vertical
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 20),
            stack.leadingAnchor.constraint(equalTo: view.layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: view.layoutMarginsGuide.trailingAnchor),
        ])
    }

    private func configure(_ field: UITextField, placeholder: String, contentType: UITextContentType) {
        field.placeholder = placeholder
        field.textContentType = contentType
        field.borderStyle = .roundedRect
        field.autocapitalizationType = .none
        field.autocorrectionType = .no
        field.font = .preferredFont(forTextStyle: .body)
        field.adjustsFontForContentSizeCategory = true
    }

    private func openPage() {
        guard
            let url = URL(string: urlField.text ?? ""),
            url.scheme?.lowercased() == "https",
            let host = url.host
        else {
            showMessage("Enter an https address.")
            return
        }
        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixedThenPage("Basic authentication"))
        // Keep the credential and any cookies the page sets out of the app's shared data store.
        configuration.dataStore = .nonPersistent
        configuration.observability = eventLog
        do {
            let controller = try HybridWebViewController(configuration: configuration)
            let credential = URLCredential(
                user: userField.text ?? "",
                password: passwordField.text ?? "",
                persistence: .forSession
            )
            // Answers the first Basic, Digest or NTLM challenge of this host. A rejected credential is not
            // retried, so the page shows the server's response instead.
            controller.session.authenticationHandler = HybridWebHTTPCredentialHandler(credentials: [host: credential])
            navigationController?.pushViewController(controller, animated: true)
        } catch {
            showMessage("\(error)")
        }
    }

    private func showMessage(_ message: String) {
        let alert = UIAlertController(title: "Cannot open page", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
