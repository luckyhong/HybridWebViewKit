import HybridWebViewKit
import UIKit

/// The navigation policy chain, composed from the package's UI parts instead of the ready-made controller.
///
/// A host policy cancels one host and routes a custom scheme to native code. Built-in rules block plain
/// HTTP and unknown schemes before host policies run. Every decision is shown in a panel below the page.
final class NavigationPolicyDemoViewController: UIViewController, HybridWebRouteHandling {
    private let session: HybridWebSession
    private let eventLog: DemoEventLog
    private let webContentView: HybridWebView
    private let progressBar = HybridWebProgressBar()
    private let decisionsLabel = UILabel()
    private var decisions: [String] = []
    private var navigationItemCoordinator: HybridWebNavigationItemCoordinator?

    static func make() throws -> NavigationPolicyDemoViewController {
        guard
            let pageURL = Bundle.main.url(forResource: "navigation", withExtension: "html"),
            let page = try? Data(contentsOf: pageURL),
            let virtualHost = HybridWebVirtualHost(
                scheme: "demo-policy",
                host: "links",
                resources: ["/index.html": HybridWebVirtualResource(data: page, mimeType: "text/html", textEncodingName: "utf-8")]
            )
        else {
            throw DemoError.missingResource("navigation.html")
        }

        let hostPolicy = HybridWebNavigationPolicyClosure { request in
            guard let url = request.url else { return nil }
            if url.host?.lowercased() == "blocked.example.com" {
                return .cancel
            }
            if url.scheme?.lowercased() == "demo-route" {
                return .route(url)
            }
            return nil
        }
        var configuration = HybridWebSessionConfiguration(
            mode: .browser,
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("Navigation policy")
        )
        configuration.navigation.hostPolicies = [hostPolicy]
        configuration.navigation.allowedExternalSchemes = ["mailto"]
        let eventLog = DemoEventLog()
        configuration.observability = eventLog
        return NavigationPolicyDemoViewController(session: try HybridWebSession(configuration: configuration), eventLog: eventLog)
    }

    private init(session: HybridWebSession, eventLog: DemoEventLog) {
        self.session = session
        self.eventLog = eventLog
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
        navigationItem.title = "Navigation policy"
        layoutViews()

        session.routeHandler = self
        progressBar.session = session
        // Back goes through web history first, then pops this screen.
        navigationItemCoordinator = HybridWebNavigationItemCoordinator(viewController: self, session: session)
        eventLog.onRecord = { [weak self] record in
            guard case .navigationDecided(let url, true, let decision, let rule) = record.event else { return }
            self?.showDecision("\(decision) by \(rule)\n\(url)")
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
        let alert = UIAlertController(
            title: "Routed to a native screen",
            message: "The page asked for \(url.absoluteString). An app would open its own screen here.",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
        return true
    }

    // MARK: - Layout

    private func layoutViews() {
        let panel = UIView()
        panel.backgroundColor = .secondarySystemBackground
        decisionsLabel.font = .preferredFont(forTextStyle: .footnote)
        decisionsLabel.adjustsFontForContentSizeCategory = true
        decisionsLabel.numberOfLines = 0
        decisionsLabel.text = "Main-frame decisions appear here."

        [webContentView, progressBar, panel, decisionsLabel].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
        }
        view.addSubview(webContentView)
        view.addSubview(progressBar)
        view.addSubview(panel)
        panel.addSubview(decisionsLabel)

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
            decisionsLabel.topAnchor.constraint(equalTo: panel.topAnchor, constant: 12),
            decisionsLabel.leadingAnchor.constraint(equalTo: panel.layoutMarginsGuide.leadingAnchor),
            decisionsLabel.trailingAnchor.constraint(equalTo: panel.layoutMarginsGuide.trailingAnchor),
            decisionsLabel.bottomAnchor.constraint(equalTo: safeArea.bottomAnchor, constant: -12),
        ])
    }

    private func showDecision(_ text: String) {
        decisions.insert(text, at: 0)
        decisions = Array(decisions.prefix(3))
        decisionsLabel.text = decisions.joined(separator: "\n\n")
    }
}
