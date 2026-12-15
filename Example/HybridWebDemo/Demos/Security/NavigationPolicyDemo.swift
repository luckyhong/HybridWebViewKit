import HybridWebViewKit
import UIKit

extension Demo {
    /// The navigation policy chain, on a screen composed from the package's UI parts.
    static let navigationPolicy = Demo(
        id: "navigation-policy",
        category: .security,
        title: "Navigation Policy",
        summary: "Allow, cancel, route, replace or hand off every navigation",
        symbolName: "signpost.right",
        tint: .orange,
        overview: """
        Every navigation passes a fixed chain: built-in safety rules first, then the app's host policies in \
        order, then an optional asynchronous policy with a timeout. Host policies can never re-enable what \
        the built-in rules block. This screen is composed from HybridWebView, HybridWebProgressBar and \
        HybridWebNavigationItemCoordinator instead of the ready-made controller.
        """,
        steps: [
            "Tap each link and read the decision and rule in the panel below the page.",
            "Follow the allowed link, then go back with the back button or a swipe.",
            "Try the partner link: an asynchronous policy decides after a short check.",
            "Try the slow check: the policy runs out of time and the navigation is cancelled.",
        ],
        apis: [
            "navigation.hostPolicies",
            "HybridWebNavigationPolicyClosure",
            "HybridWebAsyncNavigationPolicy",
            "navigation.asyncDecisionTimeout",
            "HybridWebNavigationDecision",
            "HybridWebRouteHandling",
            "HybridWebExternalURLOpening",
            "HybridWebView + HybridWebProgressBar",
            "HybridWebNavigationItemCoordinator",
        ],
        sourceFile: "Demos/Security/NavigationPolicyDemo.swift",
        article: .securityModel,
        makeViewController: NavigationPolicyDemoViewController.make
    )
}

final class NavigationPolicyDemoViewController: UIViewController, HybridWebRouteHandling {
    private let context: DemoContext
    private let session: HybridWebSession
    private let eventSink: DemoEventSink
    private let webContentView: HybridWebView
    private let progressBar = HybridWebProgressBar()
    private let decisionsStack = UIStackView()
    private var navigationItemCoordinator: HybridWebNavigationItemCoordinator?

    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(
            scheme: "demo-policy",
            host: "links",
            page: "navigation.html",
            extraPages: ["/next.html": "navigation-next.html", "/replaced.html": "navigation-replaced.html"]
        )
        let replacement = virtualHost.url(forPath: "/replaced.html")
        // Synchronous host policies run in order; `nil` means "no opinion".
        let hostPolicy = HybridWebNavigationPolicyClosure { request in
            guard let url = request.url else { return nil }
            switch (url.scheme?.lowercased(), url.host?.lowercased()) {
            case (_, "blocked.example.com"):
                return .cancel
            case ("demo-route", _):
                return .route(url)
            case (_, "old.example.com"):
                return replacement.map { .replace(URLRequest(url: $0)) }
            default:
                return nil
            }
        }

        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixedThenPage("Navigation Policy")
        )
        let eventSink = context.eventSink(for: .navigationPolicy)
        configuration.applyDemoDefaults(eventSink: eventSink)
        configuration.navigation.hostPolicies = [hostPolicy]
        configuration.navigation.asyncHostPolicy = PartnerCheckPolicy()
        configuration.navigation.asyncDecisionTimeout = 1.5
        configuration.navigation.allowedExternalSchemes = ["mailto"]
        configuration.navigation.newWindowBehavior = .loadInCurrentView
        let session = try HybridWebSession(configuration: configuration)
        return NavigationPolicyDemoViewController(context: context, session: session, eventSink: eventSink)
    }

    private init(context: DemoContext, session: HybridWebSession, eventSink: DemoEventSink) {
        self.context = context
        self.session = session
        self.eventSink = eventSink
        webContentView = HybridWebView(session: session)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        DemoChrome.install(on: self, demo: .navigationPolicy, context: context)
        layoutViews()

        session.routeHandler = self
        // Ask before leaving the app instead of opening external URLs right away.
        session.externalURLOpener = DemoConfirmingURLOpener(presenter: self)
        progressBar.session = session
        // Back goes through the page's history first, then pops this screen.
        navigationItemCoordinator = HybridWebNavigationItemCoordinator(viewController: self, session: session)
        eventSink.onRecord = { [weak self] record in
            guard case .navigationDecided(let url, true, let decision, let rule) = record.event else { return }
            self?.showDecision(decision, rule: rule, url: url)
        }
        session.load()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        navigationItemCoordinator?.restoreInteractivePopGesture()
        if isMovingFromParent || navigationController?.isBeingDismissed == true {
            session.close()
        }
    }

    // MARK: - HybridWebRouteHandling

    func route(_ url: URL, from session: HybridWebSession) -> Bool {
        DemoChrome.showAlert(
            title: "Routed to a Native Screen",
            message: "The page asked for \(url.absoluteString). An app would show its own screen here.",
            from: self
        )
        return true
    }

    // MARK: - Layout

    private func layoutViews() {
        let panel = UIView()
        panel.backgroundColor = .secondarySystemBackground
        let separator = UIView()
        separator.backgroundColor = .separator

        let heading = UILabel()
        heading.text = "MAIN-FRAME DECISIONS"
        heading.font = .preferredFont(forTextStyle: .caption1)
        heading.adjustsFontForContentSizeCategory = true
        heading.textColor = .secondaryLabel
        heading.accessibilityTraits = .header

        decisionsStack.axis = .vertical
        decisionsStack.spacing = 10
        decisionsStack.addArrangedSubview(Self.placeholderLabel())

        let panelStack = UIStackView(arrangedSubviews: [heading, decisionsStack])
        panelStack.axis = .vertical
        panelStack.spacing = 10

        [webContentView, progressBar, panel, separator, panelStack].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(webContentView)
        view.addSubview(progressBar)
        view.addSubview(panel)
        panel.addSubview(separator)
        panel.addSubview(panelStack)

        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            progressBar.topAnchor.constraint(equalTo: safeArea.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContentView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            webContentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContentView.bottomAnchor.constraint(equalTo: panel.topAnchor),
            panel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            panel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            panel.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            separator.topAnchor.constraint(equalTo: panel.topAnchor),
            separator.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)),
            panelStack.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
            panelStack.leadingAnchor.constraint(equalTo: panel.layoutMarginsGuide.leadingAnchor),
            panelStack.trailingAnchor.constraint(equalTo: panel.layoutMarginsGuide.trailingAnchor),
            panelStack.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -12),
            panel.heightAnchor.constraint(lessThanOrEqualTo: view.heightAnchor, multiplier: 0.4),
        ])
    }

    private static func placeholderLabel() -> UILabel {
        let label = UILabel()
        label.text = "Tap a link above. Each decision and the rule that made it appear here."
        label.font = .preferredFont(forTextStyle: .footnote)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        label.numberOfLines = 0
        return label
    }

    private func showDecision(_ decision: HybridWebNavigationDecisionKind, rule: HybridWebNavigationRule, url: HybridWebRedactedURL) {
        if decisionsStack.arrangedSubviews.first is UILabel {
            decisionsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        }
        let row = DecisionRow(decision: decision, rule: DemoEventFormatter.describe(rule), url: "\(url)")
        decisionsStack.insertArrangedSubview(row, at: 0)
        while decisionsStack.arrangedSubviews.count > 3 {
            decisionsStack.arrangedSubviews.last?.removeFromSuperview()
        }
        UIAccessibility.post(notification: .announcement, argument: "\(decision.rawValue) by \(DemoEventFormatter.describe(rule))")
    }
}

/// One decision: a colored badge, the rule and the URL.
private final class DecisionRow: UIView {
    init(decision: HybridWebNavigationDecisionKind, rule: String, url: String) {
        super.init(frame: .zero)
        let color: UIColor = switch decision {
        case .allow: .systemGreen
        case .cancel: .systemRed
        case .route, .replace: .systemIndigo
        case .openExternally, .download: .systemOrange
        }

        let badge = PaddedLabel()
        badge.text = decision.rawValue.uppercased()
        badge.font = UIFontMetrics(forTextStyle: .caption2).scaledFont(for: .systemFont(ofSize: 11, weight: .bold))
        badge.adjustsFontForContentSizeCategory = true
        badge.textColor = color
        badge.backgroundColor = color.withAlphaComponent(0.15)
        badge.layer.cornerRadius = 6
        badge.layer.masksToBounds = true
        badge.setContentHuggingPriority(.required, for: .horizontal)
        badge.setContentCompressionResistancePriority(.required, for: .horizontal)

        let ruleLabel = UILabel()
        ruleLabel.text = "Rule: \(rule)"
        ruleLabel.font = .preferredFont(forTextStyle: .subheadline)
        let urlLabel = UILabel()
        urlLabel.text = url
        urlLabel.font = .preferredFont(forTextStyle: .footnote)
        urlLabel.textColor = .secondaryLabel
        urlLabel.lineBreakMode = .byTruncatingMiddle
        [ruleLabel, urlLabel].forEach { $0.adjustsFontForContentSizeCategory = true }

        let text = UIStackView(arrangedSubviews: [ruleLabel, urlLabel])
        text.axis = .vertical
        text.spacing = 1
        let row = UIStackView(arrangedSubviews: [badge, text])
        row.alignment = .firstBaseline
        row.spacing = 10
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = "\(decision.rawValue), rule \(rule), \(url)"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }
}

private final class PaddedLabel: UILabel {
    private let insets = UIEdgeInsets(top: 3, left: 7, bottom: 3, right: 7)

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: insets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + insets.left + insets.right, height: size.height + insets.top + insets.bottom)
    }
}

/// Asks a (simulated) server before partner links open, after the synchronous policies had no opinion.
private struct PartnerCheckPolicy: HybridWebAsyncNavigationPolicy {
    @MainActor
    func decision(for request: HybridWebNavigationRequest) async -> HybridWebNavigationDecision? {
        guard request.isMainFrame, let url = request.url else { return nil }
        switch url.host?.lowercased() {
        case "partner.example.com":
            try? await Task.sleep(nanoseconds: 600_000_000)
            return .openExternally(url)
        case "slow.example.com":
            // Longer than `asyncDecisionTimeout`: the session cancels the navigation when time runs out.
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return .allow
        default:
            return nil
        }
    }
}
