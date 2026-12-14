import HybridWebViewKit
import UIKit

extension Demo {
    /// Access rules per origin, frame and method; host authorization; bridge limits.
    static let accessControl = Demo(
        id: "access-control",
        category: .bridge,
        title: "Access Control",
        summary: "Rules per origin, frame and method; sign-in checks; limits",
        symbolName: "lock.shield",
        tint: .green,
        overview: """
        Access rules decide which pages may call which methods: per origin, per frame and per method. An \
        authorizer adds business rules such as "signed-in users only". Limits protect the app from pages \
        that send too many or too large messages. The origin always comes from WebKit, never from the \
        message.
        """,
        steps: [
            "Call a method the rules do not grant: not_authorized.",
            "Read the profile while signed out: rejected_by_host. Sign in with the native alert and try again.",
            "Use the embedded frame: it may call only the one method granted to all frames.",
            "Send a burst of calls and an oversized message to hit the limits.",
        ],
        apis: [
            "HybridWebBridgeAccessRule(origin:frames:methods:)",
            "HybridWebBridgeMethodSelector.methods(_:)",
            "HybridWebBridgeFrameScope.allFrames",
            "HybridWebBridgeAuthorizing",
            "HybridWebSession.bridgeAuthorizer",
            "HybridWebBridgeLimits",
        ],
        sourceFile: "Demos/Bridge/AccessControlDemo.swift",
        article: .securityModel,
        makeViewController: AccessControlDemo.make
    )
}

enum AccessControlDemo {
    @MainActor
    static func make(context: DemoContext) throws -> UIViewController {
        let virtualHost = try DemoWebContent.virtualHost(
            scheme: "demo-access",
            host: "portal",
            page: "access.html",
            extraPages: ["/frame.html": "access-frame.html"]
        )
        guard let origin = virtualHost.origin else { throw DemoError.missingResource("access.html") }
        let bridge = HybridWebBridgeConfiguration(
            accessRules: [
                // The main frame gets the account methods, but not `account.delete`.
                HybridWebBridgeAccessRule(
                    origin: .exact(origin),
                    frames: .mainFrameOnly,
                    methods: .methods(["account.publicInfo", "account.profile", "account.signIn", "account.signOut", "account.echo"])
                ),
                // Every frame of the origin, including the embedded one, gets public information only.
                HybridWebBridgeAccessRule(origin: .exact(origin), frames: .allFrames, methods: .methods(["account.publicInfo"])),
            ],
            // Stricter than the defaults, so the demo can reach them.
            limits: HybridWebBridgeLimits(maxMessageBytes: 64 * 1_024, maxRequestsPerSecond: 10)
        )
        var configuration = HybridWebSessionConfiguration(
            mode: .hybrid(bridge),
            content: .virtualHost(virtualHost, path: "/index.html"),
            title: .fixed("Access Control")
        )
        configuration.applyDemoDefaults(eventSink: context.eventSink(for: .accessControl))
        configuration.debug.tracesBridgeMessages = true

        let account = DemoAccount()
        let session = try HybridWebSession(configuration: configuration, plugins: [AccountPlugin(account: account)])
        let controller = HybridWebViewController(session: session)
        account.presenter = controller
        // Business rule: the profile needs a signed-in user.
        session.bridgeAuthorizer = account
        DemoChrome.install(on: controller, demo: .accessControl, context: context)
        context.keepAlive([account], whileOpen: session)
        return controller
    }
}

/// The app's sign-in state and the authorizer that depends on it.
@MainActor
final class DemoAccount: HybridWebBridgeAuthorizing {
    weak var presenter: UIViewController?
    private(set) var userName: String?

    func shouldAllow(_ call: HybridWebBridgeCall) async -> Bool {
        call.qualifiedMethod != "account.profile" || userName != nil
    }

    /// Shows a native sign-in prompt, as an app would show its login screen.
    func signIn() async -> Bool {
        // Another prompt is showing, or the screen is gone: the sign-in fails instead of waiting forever.
        guard let presenter = DemoChrome.promptPresenter(from: presenter) else { return false }
        let signedIn = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let alert = UIAlertController(title: "Sign In", message: "Sign in as Ada to read the profile.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in continuation.resume(returning: false) })
            alert.addAction(UIAlertAction(title: "Sign In", style: .default) { _ in continuation.resume(returning: true) })
            presenter.present(alert, animated: true)
        }
        if signedIn {
            userName = "Ada"
        }
        return signedIn
    }

    func signOut() {
        userName = nil
    }
}

/// The `account` namespace of the access control demo.
@MainActor
final class AccountPlugin: HybridWebBridgePlugin {
    private struct EchoRequest: Decodable {
        var text: String
    }

    let namespace = "account"
    private let account: DemoAccount

    init(account: DemoAccount) {
        self.account = account
    }

    var methods: [HybridWebBridgeMethod] {
        [
            .typed("publicInfo") { call in
                ["service": "HybridWeb Demo", "callerFrame": call.isMainFrame ? "main frame" : "subframe"]
            },
            .typed("profile") { [account] _ in
                ["name": account.userName ?? "", "plan": "Pro"]
            },
            .typed("signIn") { [account] _ in
                ["signedIn": await account.signIn()]
            },
            .typed("signOut") { [account] _ in
                account.signOut()
                return ["signedIn": false]
            },
            // Registered, but no access rule grants it.
            .typed("delete") { _ in
                ["deleted": true]
            },
            .typed("echo") { (request: EchoRequest, _) in
                ["length": request.text.count]
            },
        ]
    }
}
