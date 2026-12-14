import HybridWebCapabilities
import HybridWebViewKit
import UIKit

/// Identity-provider sign-in handed to the system's authentication session (`ASWebAuthenticationSession`)
/// by `HybridWebExternalAuthenticator`, because providers such as Google refuse embedded web views.
///
/// The provider is a placeholder: `https://example.com/oauth/...` has no sign-in page, so the system sheet
/// only shows the domain's placeholder page. Close it to see the `.cancelled` result. Replace the address in
/// `external-sign-in.html`, the rule below and the callback scheme with your provider's values; the
/// provider must redirect to the rule's callback (`redirect_uri`). No account is involved.
final class ExternalSignInDemoViewController: UIViewController {
    /// Replace with your provider's host and sign-in path.
    private static let providerHost = "example.com"
    private static let providerPath = "/oauth"
    /// Replace with the scheme of the `redirect_uri` your provider redirects to.
    private static let callbackScheme = "hybridwebdemo-signin"

    private let webController: HybridWebViewController
    private let authenticator: HybridWebExternalAuthenticator
    private let eventLog = DemoEventLog()
    private let resultsPanel: SignInResultsPanel

    static func make() throws -> ExternalSignInDemoViewController {
        guard
            let pageURL = Bundle.main.url(forResource: "external-sign-in", withExtension: "html"),
            let page = try? Data(contentsOf: pageURL),
            let virtualHost = HybridWebVirtualHost(
                scheme: "demo-signin",
                host: "pages",
                resources: ["/index.html": HybridWebVirtualResource(data: page, mimeType: "text/html", textEncodingName: "utf-8")]
            )
        else {
            throw DemoError.missingResource("external-sign-in.html")
        }
        let rule = try HybridWebExternalAuthenticationRule.hosts(
            [providerHost],
            pathPrefix: providerPath,
            callback: .customScheme(callbackScheme)
        )
        return try ExternalSignInDemoViewController(virtualHost: virtualHost, rule: rule)
    }

    private init(virtualHost: HybridWebVirtualHost, rule: HybridWebExternalAuthenticationRule) throws {
        let resultsPanel = SignInResultsPanel()
        self.resultsPanel = resultsPanel
        // With a completion, the authenticator loads nothing itself: a custom-scheme callback needs the app.
        authenticator = HybridWebExternalAuthenticator(rules: [rule]) { [weak resultsPanel] result, _ in
            resultsPanel?.show(result)
        }

        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("External sign-in")
        )
        // Routes navigations and new windows that match the rule; the authenticator takes them over.
        configuration.navigation.hostPolicies = [authenticator.navigationPolicy]
        // Windows the page opens become popups; a popup sent to the provider hands off for its opener.
        configuration.navigation.newWindowBehavior = .popup
        configuration.observability = eventLog
        #if DEBUG
        configuration.debug.isInspectable = true
        #endif
        webController = try HybridWebViewController(configuration: configuration)
        super.init(nibName: nil, bundle: nil)
        // The session holds its route handler weakly; this controller keeps the authenticator.
        webController.session.routeHandler = authenticator
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.title = "External sign-in"
        layoutViews()
        eventLog.onRecord = { [weak self] record in
            guard case .externalAuthentication(let event) = record.event else { return }
            self?.resultsPanel.append("Event: \(event)")
        }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true {
            // Closing the session also cancels a sign-in that is still running.
            webController.session.close()
        }
    }

    // MARK: - Layout

    private func layoutViews() {
        addChild(webController)
        let webView = webController.view!
        [webView, resultsPanel].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        view.addSubview(webView)
        view.addSubview(resultsPanel)
        webController.didMove(toParent: self)

        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: resultsPanel.topAnchor),
            resultsPanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            resultsPanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            resultsPanel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }
}

/// Lists the latest hand-off events and results below the page.
private final class SignInResultsPanel: UIView {
    private let label = UILabel()
    private var lines: [String] = []

    init() {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemBackground
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        label.text = "Hand-off events and results appear here."
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            label.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            label.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    func show(_ result: HybridWebExternalAuthenticationResult) {
        switch result {
        case .callback(let url):
            // An app would exchange the code from the callback natively here, then load a trusted page or
            // pass the outcome to the page. The demo shows only which parameters arrived, not their values.
            let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
            append("Result: callback to \(url.scheme ?? "")://\(url.host ?? "") with \(names.joined(separator: ", "))")
        case .cancelled:
            append("Result: cancelled")
        case .failed(let message):
            append("Result: failed (\(message))")
        }
    }

    func append(_ line: String) {
        lines.insert(line, at: 0)
        lines = Array(lines.prefix(4))
        label.text = lines.joined(separator: "\n")
    }
}
