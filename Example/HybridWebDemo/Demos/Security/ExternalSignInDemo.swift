import HybridWebCapabilities
import HybridWebViewKit
import UIKit

extension Demo {
    /// Identity-provider sign-in handed to `ASWebAuthenticationSession`.
    static let externalSignIn = Demo(
        id: "external-sign-in",
        category: .security,
        title: "External Sign-In",
        summary: "Identity provider pages handed to the system sign-in sheet",
        symbolName: "person.crop.circle.badge.checkmark",
        tint: .blue,
        overview: """
        Identity providers such as Google refuse to sign people in inside an embedded web view. \
        HybridWebExternalAuthenticator routes navigations and new windows that match its rules to the system's \
        sign-in sheet (ASWebAuthenticationSession); a window's hand-off belongs to its opener. The provider \
        (https://example.com/oauth/…) and the callback scheme are placeholders to replace with your provider's \
        values, so the sheet shows only the domain's placeholder page. No account is involved.
        """,
        steps: [
            "Tap Sign in: the system sheet opens instead of loading the provider in the page.",
            "Close the sheet: the panel below the page shows the cancelled result.",
            "Tap Sign in in a new window: the blank window closes and the hand-off belongs to this page.",
            "Replace the provider, rule and callback with your own to see a callback result.",
        ],
        apis: [
            "HybridWebExternalAuthenticator(rules:completion:)",
            "HybridWebExternalAuthenticationRule.hosts(_:pathPrefix:callback:)",
            "HybridWebExternalAuthenticationResult",
            "authenticator.navigationPolicy",
            "HybridWebSession.routeHandler",
            "navigation.newWindowBehavior = .popup",
            "HybridWebEvent.externalAuthentication(_:)",
        ],
        sourceFile: "Demos/Security/ExternalSignInDemo.swift",
        article: .authentication,
        usesNetwork: true,
        makeViewController: ExternalSignInDemoViewController.make
    )
}

/// The page with a panel of hand-off events and results below it.
final class ExternalSignInDemoViewController: UIViewController {
    /// Replace with your provider's host and sign-in path.
    private static let providerHost = "example.com"
    private static let providerPath = "/oauth"
    /// Replace with the scheme of the `redirect_uri` your provider redirects to.
    private static let callbackScheme = "hybridwebdemo-signin"

    private let context: DemoContext
    private let webController: HybridWebViewController
    private let resultsPanel: SignInResultsPanel

    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(scheme: "demo-signin", host: "pages", page: "external-sign-in.html")
        let rule = try HybridWebExternalAuthenticationRule.hosts(
            [providerHost],
            pathPrefix: providerPath,
            callback: .customScheme(callbackScheme)
        )
        return try ExternalSignInDemoViewController(context: context, virtualHost: virtualHost, rule: rule)
    }

    private init(context: DemoContext, virtualHost: HybridWebVirtualHost, rule: HybridWebExternalAuthenticationRule) throws {
        self.context = context
        let resultsPanel = SignInResultsPanel()
        self.resultsPanel = resultsPanel
        // With a completion, the authenticator loads nothing itself: a custom-scheme callback needs the app.
        let authenticator = HybridWebExternalAuthenticator(rules: [rule]) { [weak resultsPanel] result, _ in
            resultsPanel?.show(result)
        }

        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("External Sign-In")
        )
        let eventSink = context.eventSink(for: .externalSignIn)
        configuration.applyDemoDefaults(eventSink: eventSink)
        // Routes navigations and new windows that match the rule; the authenticator takes them over.
        configuration.navigation.hostPolicies = [authenticator.navigationPolicy]
        // Windows the page opens become popups; a popup sent to the provider hands off for its opener.
        configuration.navigation.newWindowBehavior = .popup
        webController = try HybridWebViewController(configuration: configuration)
        super.init(nibName: nil, bundle: nil)

        let session = webController.session
        session.routeHandler = authenticator
        // The session holds its route handler weakly.
        context.keepAlive([authenticator], whileOpen: session)
        eventSink.onRecord = { [weak resultsPanel] record in
            guard case .externalAuthentication(let event) = record.event else { return }
            resultsPanel?.show(DemoEventFormatter(event: .externalAuthentication(event)))
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        navigationItem.title = "External Sign-In"
        DemoChrome.install(on: self, demo: .externalSignIn, context: context)
        layoutViews()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true {
            // Closing the session also cancels a sign-in that is still running.
            webController.session.close()
        }
    }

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
            resultsPanel.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.4),
        ])
    }
}

/// The latest hand-off events and results, newest first.
private final class SignInResultsPanel: UIView {
    private let rows = UIStackView()
    private let separator = UIView()
    private lazy var separatorHeight = separator.heightAnchor.constraint(equalToConstant: 1)

    init() {
        super.init(frame: .zero)
        backgroundColor = .secondarySystemBackground
        separator.backgroundColor = .separator

        let heading = UILabel()
        heading.text = "HAND-OFF EVENTS AND RESULTS"
        heading.font = .preferredFont(forTextStyle: .caption1)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = .secondaryLabel
        heading.accessibilityTraits = .header

        rows.axis = .vertical
        rows.spacing = 8
        rows.addArrangedSubview(Self.label(
            "Start a sign-in above. What the authenticator reports appears here.",
            style: .footnote,
            color: .secondaryLabel
        ))

        let stack = UIStackView(arrangedSubviews: [heading, rows])
        stack.axis = .vertical
        stack.spacing = 10
        [separator, stack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            addSubview($0)
        }
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separatorHeight,
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: safeAreaLayoutGuide.bottomAnchor, constant: -12),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        separatorHeight.constant = 1 / max(traitCollection.displayScale, 1)
    }

    /// A diagnostic event recorded by the authenticator.
    func show(_ event: DemoEventFormatter) {
        add(symbolName: event.symbolName, color: event.color, title: event.title, detail: event.detail)
    }

    /// The result passed to the authenticator's completion.
    func show(_ result: HybridWebExternalAuthenticationResult) {
        switch result {
        case .callback(let url):
            // An app would exchange the code from the callback natively here, then load a trusted page or pass
            // the outcome to the page. The demo shows only which parameters arrived, not their values.
            let names = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.map(\.name) ?? []
            add(
                symbolName: "checkmark.seal",
                color: .systemGreen,
                title: "Result: callback",
                detail: "\(url.scheme ?? "")://\(url.host ?? "") with \(names.joined(separator: ", "))"
            )
        case .cancelled:
            add(symbolName: "xmark.seal", color: .systemOrange, title: "Result: cancelled", detail: "The completion received .cancelled")
        case .failed(let message):
            add(symbolName: "exclamationmark.triangle", color: .systemRed, title: "Result: failed", detail: message)
        }
    }

    private func add(symbolName: String, color: UIColor, title: String, detail: String) {
        if rows.arrangedSubviews.first is UILabel {
            rows.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        let icon = UIImageView(image: UIImage(systemName: symbolName))
        icon.tintColor = color
        icon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(textStyle: .subheadline)
        icon.contentMode = .center
        // A fixed width keeps the text of all rows aligned, whatever the symbol's width.
        icon.widthAnchor.constraint(equalToConstant: 26).isActive = true
        let text = UIStackView(arrangedSubviews: [
            Self.label(title, style: .subheadline, color: .label),
            Self.label(detail, style: .footnote, color: .secondaryLabel),
        ])
        text.axis = .vertical
        text.spacing = 1
        let row = UIStackView(arrangedSubviews: [icon, text])
        row.alignment = .top
        row.spacing = 10
        row.isAccessibilityElement = true
        row.accessibilityLabel = "\(title). \(detail)"
        rows.insertArrangedSubview(row, at: 0)
        while rows.arrangedSubviews.count > 3 {
            rows.arrangedSubviews.last?.removeFromSuperview()
        }
        UIAccessibility.post(notification: .announcement, argument: title)
    }

    private static func label(_ text: String, style: UIFont.TextStyle, color: UIColor) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .preferredFont(forTextStyle: style)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = color
        label.numberOfLines = 0
        return label
    }
}
