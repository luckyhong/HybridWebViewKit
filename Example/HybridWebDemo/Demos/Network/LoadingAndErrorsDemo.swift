import HybridWebViewKit
import UIKit

extension Demo {
    /// Request headers and cookies for the session's own loads, progress, HTTP errors and retry.
    static let loadingAndErrors = Demo(
        id: "loading-errors",
        category: .networkAndStorage,
        title: "Loading & Errors",
        summary: "Request headers, progress, HTTP errors and retry",
        symbolName: "arrow.triangle.2.circlepath",
        tint: .blue,
        overview: """
        The session adds headers and cookies from the app's providers to the loads it starts itself. It \
        publishes progress and phase, and with failsOnErrorStatus it treats 4xx and 5xx responses as \
        failures, so the ready-made controller shows its retry view instead of the server's error page.
        """,
        steps: [
            "Read the headers and cookie the app added to this page's request.",
            "Open the slow page and watch the progress bar.",
            "Open the 404 and 500 pages, and the unreachable server: the retry view appears.",
            "Pull down to reload: the reload carries the headers again.",
        ],
        apis: [
            "HybridWebRequestHeaderProviding",
            "HybridWebCookieProviding",
            "navigation.httpErrors = .failsOnErrorStatus",
            "HybridWebPageStateView",
            "HybridWebView.isRefreshControlEnabled",
            "HybridWebState.phase / progress",
        ],
        sourceFile: "Demos/Network/LoadingAndErrorsDemo.swift",
        article: .gettingStarted,
        makeViewController: LoadingAndErrorsDemo.make
    )
}

enum LoadingAndErrorsDemo {
    @MainActor
    static func make(context: DemoContext) async throws -> UIViewController {
        registerRoutes(on: context.server)
        let url = try await context.serverURL().appendingPathComponent("loading/")
        var configuration = HybridWebSessionConfiguration.browser(url, title: .fixedThenPage("Loading & Errors"))
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .loadingAndErrors))
        configuration.navigation.insecureHTTP = .allowedHosts(["127.0.0.1"])
        // Treat 4xx and 5xx responses as failures instead of showing the server's error page.
        configuration.navigation.httpErrors = .failsOnErrorStatus
        configuration.requestHeaders = [DemoHeaderProvider()]
        configuration.cookies = [DemoLocaleCookieProvider()]
        configuration.dataStore = .nonPersistent

        let controller = try HybridWebViewController(configuration: configuration)
        controller.webContentView.isRefreshControlEnabled = true
        DemoChrome.install(on: controller, demo: .loadingAndErrors, context: context)
        return controller
    }

    @MainActor
    private static func registerRoutes(on server: DemoLocalServer) {
        server.route("/loading/") { request in
            .page("loading.html", values: [
                "CLIENT": request.header("X-Demo-Client") ?? "(not sent)",
                "LOAD": request.header("X-Demo-Load") ?? "(not sent)",
                "COOKIE": request.header("Cookie") ?? "(none)",
            ])
        }
        server.route("/loading/slow") { _ in
            var response = message(
                eyebrow: "200 OK · after 3 seconds",
                title: "Worth the wait",
                text: "The server held this response for three seconds while the progress bar advanced."
            )
            response.delay = 3
            return response
        }
        server.route("/loading/missing") { _ in
            message(eyebrow: "404", title: "Not found", text: "You see this only when failsOnErrorStatus is off.", status: 404)
        }
        server.route("/loading/error") { _ in
            message(eyebrow: "500", title: "Server error", text: "You see this only when failsOnErrorStatus is off.", status: 500)
        }
    }

    @MainActor
    private static func message(eyebrow: String, title: String, text: String, status: Int = 200) -> DemoHTTPResponse {
        .page("message.html", status: status, values: ["EYEBROW": eyebrow, "TITLE": title, "TEXT": text])
    }
}

/// Adds headers to the main-frame requests the session sends itself: the initial load and reloads.
///
/// WebKit cannot add headers to requests a page makes on its own, such as link clicks; a navigation
/// policy can cancel those and `.replace(_:)` them with a request that has the headers.
private struct DemoHeaderProvider: HybridWebRequestHeaderProviding {
    @MainActor
    func headerFields(for url: URL, isInitialLoad: Bool) async -> [String: String] {
        ["X-Demo-Client": "HybridWebDemo/1.0", "X-Demo-Load": isInitialLoad ? "initial load" : "reload"]
    }
}

/// Puts a cookie into the session's store before the session loads a URL.
private struct DemoLocaleCookieProvider: HybridWebCookieProviding {
    @MainActor
    func cookies(for url: URL) async -> [HybridWebCookie] {
        guard let host = url.host else { return [] }
        let locale = Locale.current.identifier
        // The demo server uses plain HTTP, so the cookie must not be secure-only.
        return [HybridWebCookie(name: "demo_locale", value: locale, domain: host, isSecure: false)]
    }
}
