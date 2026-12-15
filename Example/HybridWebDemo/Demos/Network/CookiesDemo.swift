import Combine
import HybridWebViewKit
import UIKit
import WebKit

extension Demo {
    /// The cookie API of a session and two-way synchronization with the app's cookies.
    static let cookies = Demo(
        id: "cookies",
        category: .networkAndStorage,
        title: "Cookies",
        summary: "Read and write cookies; sync them with HTTPCookieStorage",
        symbolName: "tray.2",
        tint: .pink,
        overview: """
        A session reads, writes and deletes the cookies of its website data store. HybridWebCookieSync keeps \
        allow-listed cookies equal between the web view and the app's HTTPCookieStorage, for apps that sign \
        in natively and need the cookie in the page, or the other way round.
        """,
        steps: [
            "Set a cookie from the page's JavaScript and one from the server; watch the web view list.",
            "Set a cookie in the app: it stays in HTTPCookieStorage while sync is off.",
            "Turn on two-way sync: both lists align, except the HTTP-only server cookie.",
            "Reload the page: the server receives the cookie the app set.",
        ],
        apis: [
            "HybridWebSession.cookies(for:)",
            "HybridWebSession.setCookie(_:)",
            "HybridWebSession.deleteCookies(where:)",
            "HybridWebCookie",
            "HybridWebCookieSync(session:domains:)",
            "HybridWebCookieDomain.exact(_:)",
        ],
        sourceFile: "Demos/Network/CookiesDemo.swift",
        article: .authentication,
        makeViewController: CookiesDemoViewController.make
    )
}

final class CookiesDemoViewController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    private enum Section: Int, CaseIterable {
        case sync, actions, web, app
    }

    private enum Action: CaseIterable {
        case setInWebView, setInApp, deleteAll

        var title: String {
            switch self {
            case .setInWebView: "Set a Cookie in the Web View"
            case .setInApp: "Set a Cookie in the App"
            case .deleteAll: "Delete Demo Cookies"
            }
        }

        var subtitle: String {
            switch self {
            case .setInWebView: "session.setCookie(_:)"
            case .setInApp: "HTTPCookieStorage.shared.setCookie(_:)"
            case .deleteAll: "Both stores, domain 127.0.0.1"
            }
        }
    }

    private nonisolated static let domain = "127.0.0.1"

    private let context: DemoContext
    private let session: HybridWebSession
    private let webContentView: HybridWebView
    private let progressBar = HybridWebProgressBar()
    private let tableView = UITableView(frame: .zero, style: .insetGrouped)
    private let cookieObserver = CookieStoreObserver()
    private var webCookies: [HybridWebCookie] = []
    private var appCookies: [HTTPCookie] = []
    private var sync: HybridWebCookieSync?
    private var stateSubscription: AnyCancellable?

    static func make(context: DemoContext) async throws -> UIViewController {
        registerRoutes(on: context.server)
        let url = try await context.serverURL().appendingPathComponent("cookies/")
        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixed("Cookies"))
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .cookies))
        configuration.navigation.insecureHTTP = .allowedHosts([domain])
        // WebKit reports cookie changes of the default store right away; see the Authentication guide
        // for non-persistent and identified stores.
        configuration.dataStore = .default
        let session = try HybridWebSession(configuration: configuration)
        return CookiesDemoViewController(context: context, session: session)
    }

    private init(context: DemoContext, session: HybridWebSession) {
        self.context = context
        self.session = session
        webContentView = HybridWebView(session: session)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.title = "Cookies"
        view.backgroundColor = .systemGroupedBackground
        DemoChrome.install(on: self, demo: .cookies, context: context)
        layoutViews()
        progressBar.session = session

        cookieObserver.onChange = { [weak self] in self?.refreshLists() }
        session.webView.configuration.websiteDataStore.httpCookieStore.add(cookieObserver)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(appCookiesDidChange),
            name: .NSHTTPCookieManagerCookiesChanged,
            object: HTTPCookieStorage.shared
        )
        stateSubscription = session.statePublisher
            .map(\.phase)
            .removeDuplicates()
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refreshLists() } }
        session.load()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        if isMovingFromParent || navigationController?.isBeingDismissed == true {
            sync?.stop()
            session.webView.configuration.websiteDataStore.httpCookieStore.remove(cookieObserver)
            session.close()
        }
    }

    private func layoutViews() {
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "Cell")
        let separator = UIView()
        separator.backgroundColor = .separator
        [webContentView, progressBar, tableView, separator].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        let safeArea = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            webContentView.topAnchor.constraint(equalTo: safeArea.topAnchor),
            webContentView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webContentView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webContentView.heightAnchor.constraint(equalTo: safeArea.heightAnchor, multiplier: 0.42),
            progressBar.topAnchor.constraint(equalTo: safeArea.topAnchor),
            progressBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.topAnchor.constraint(equalTo: webContentView.bottomAnchor),
            separator.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: 1 / max(traitCollection.displayScale, 1)),
            tableView.topAnchor.constraint(equalTo: separator.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    // MARK: - Cookies

    /// `HTTPCookieStorage` posts this notification on its own background queue.
    @objc private nonisolated func appCookiesDidChange() {
        Task { @MainActor [weak self] in
            self?.refreshLists()
        }
    }

    private func refreshLists() {
        Task {
            let web = await session.cookies().filter { $0.domain.trimmingCharacters(in: ["."]) == Self.domain }
            let app = (HTTPCookieStorage.shared.cookies ?? []).filter { $0.domain.trimmingCharacters(in: ["."]) == Self.domain }
            webCookies = web.sorted { $0.name < $1.name }
            appCookies = app.sorted { $0.name < $1.name }
            tableView.reloadSections(IndexSet([Section.web.rawValue, Section.app.rawValue]), with: .none)
        }
    }

    private func perform(_ action: Action) {
        let value = String(UUID().uuidString.prefix(6)).lowercased()
        switch action {
        case .setInWebView:
            Task {
                let cookie = HybridWebCookie(
                    name: "web_note",
                    value: value,
                    domain: Self.domain,
                    expiresAt: Date().addingTimeInterval(3_600),
                    // The demo server uses plain HTTP, so the cookie must not be secure-only.
                    isSecure: false,
                    isHTTPOnly: false
                )
                let stored = await session.setCookie(cookie)
                if !stored {
                    DemoChrome.showAlert(title: "Cookie Not Stored", message: nil, from: self)
                }
                refreshLists()
            }
        case .setInApp:
            let cookie = HTTPCookie(properties: [
                .name: "app_token",
                .value: value,
                .domain: Self.domain,
                .path: "/",
                .expires: Date().addingTimeInterval(3_600),
            ])
            if let cookie {
                HTTPCookieStorage.shared.setCookie(cookie)
            }
        case .deleteAll:
            Task {
                await session.deleteCookies { $0.domain.trimmingCharacters(in: ["."]) == Self.domain }
                for cookie in HTTPCookieStorage.shared.cookies ?? [] where cookie.domain.trimmingCharacters(in: ["."]) == Self.domain {
                    HTTPCookieStorage.shared.deleteCookie(cookie)
                }
                refreshLists()
            }
        }
    }

    private func setSyncEnabled(_ isEnabled: Bool) {
        if isEnabled {
            // Only allow-listed domains are read, written or deleted, on either side.
            let sync = HybridWebCookieSync(session: session, domains: [.exact(Self.domain)])
            self.sync = sync
            Task {
                await sync.start()
                refreshLists()
            }
        } else {
            // A stopped sync cannot start again; the switch creates a new one next time.
            sync?.stop()
            sync = nil
        }
    }

    // MARK: - Table

    func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        switch Section(rawValue: section) {
        case .sync: 1
        case .actions: Action.allCases.count
        case .web: max(webCookies.count, 1)
        case .app: max(appCookies.count, 1)
        case nil: 0
        }
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .sync: nil
        case .actions: "From Native Code"
        case .web: "Web View Store (session.cookies)"
        case .app: "App (HTTPCookieStorage.shared)"
        case nil: nil
        }
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        switch Section(rawValue: section) {
        case .sync:
            "Copies cookies of 127.0.0.1 both ways. When both sides hold different values, the app's value wins."
        case .app:
            "HTTP-only cookies, such as the server's server_token, are left alone unless the sync is created with includesHTTPOnlyCookies: true."
        default:
            nil
        }
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = .secondaryLabel
        cell.accessoryView = nil
        cell.selectionStyle = .none
        cell.accessibilityTraits = []
        switch Section(rawValue: indexPath.section) {
        case .sync:
            content.text = "Two-Way Sync"
            content.secondaryText = "HybridWebCookieSync"
            let toggle = UISwitch()
            toggle.isOn = sync != nil
            toggle.accessibilityLabel = "Two-Way Sync"
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.setSyncEnabled(toggle?.isOn == true) }, for: .valueChanged)
            cell.accessoryView = toggle
        case .actions:
            let action = Action.allCases[indexPath.row]
            content.text = action.title
            content.secondaryText = action.subtitle
            content.textProperties.color = action == .deleteAll ? .systemRed : .tintColor
            cell.selectionStyle = .default
            cell.accessibilityTraits = .button
        case .web:
            configure(&content, cookie: webCookies.indices.contains(indexPath.row) ? webCookies[indexPath.row] : nil)
        case .app:
            configure(&content, cookie: appCookies.indices.contains(indexPath.row) ? HybridWebCookie(appCookies[indexPath.row]) : nil)
        case nil:
            break
        }
        cell.contentConfiguration = content
        return cell
    }

    private func configure(_ content: inout UIListContentConfiguration, cookie: HybridWebCookie?) {
        guard let cookie else {
            content.text = "No cookies for 127.0.0.1"
            content.textProperties.color = .secondaryLabel
            return
        }
        content.text = "\(cookie.name) = \(cookie.value)"
        content.textProperties.font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .monospacedSystemFont(ofSize: 15, weight: .regular))
        var flags = ["path \(cookie.path)"]
        if cookie.isHTTPOnly { flags.append("HTTP-only") }
        if cookie.isSecure { flags.append("secure") }
        flags.append(cookie.expiresAt == nil ? "session" : "expires in 1 h")
        content.secondaryText = flags.joined(separator: " · ")
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard Section(rawValue: indexPath.section) == .actions else { return }
        perform(Action.allCases[indexPath.row])
    }

    // MARK: - Local server

    private static func registerRoutes(on server: DemoLocalServer) {
        server.route("/cookies/") { request in
            .page("cookies.html", values: ["COOKIE_HEADER": request.header("Cookie") ?? "(none)"])
        }
        server.route("/cookies/set") { _ in
            var response = DemoHTTPResponse.redirect(to: "/cookies/")
            let visit = String(Int(Date().timeIntervalSince1970) % 100_000)
            response.headers += [
                ("Set-Cookie", "server_visit=\(visit); Path=/; Max-Age=3600; SameSite=Lax"),
                ("Set-Cookie", "server_token=t\(visit); Path=/; Max-Age=3600; HttpOnly; SameSite=Lax"),
            ]
            return response
        }
    }
}

/// Reports changes of a WebKit cookie store.
@MainActor
private final class CookieStoreObserver: NSObject, WKHTTPCookieStoreObserver {
    var onChange: (() -> Void)?

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        onChange?()
    }
}
