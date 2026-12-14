@_spi(HybridWebUnsafe) import HybridWebRuntime
import HybridWebCore
import HybridWebTestSupport
import XCTest

/// Shared fixture of the popup tests: an opener page that opens `/child` in several ways.
class PopupTestCase: RuntimeTestCase {
    let openerPage = """
    <title>opener</title>
    <button id="open" onclick="window.open('/child')">open</button>
    <button id="blank" onclick="var w = window.open(); w.location = '/child'">blank</button>
    <a id="link" href="/child" target="_blank">link</a>
    <script>window.addEventListener('message', function (event) { document.title = event.data; });</script>
    """

    let childPage = """
    <title>child</title>
    <script>window.opener && window.opener.postMessage('hi', '*')</script>
    <button id="close" onclick="window.close()">close</button>
    """

    override func setUp() async throws {
        try await super.setUp()
        server.route("/opener", response: .html(openerPage))
        server.route("/child", response: .html(childPage))
    }

    func popupConfiguration(
        _ configure: (inout HybridWebSessionConfiguration) -> Void = { _ in }
    ) -> HybridWebSessionConfiguration {
        var configuration = browserConfiguration("/opener")
        configuration.navigation.newWindowBehavior = .popup
        configure(&configuration)
        return configuration
    }

    func loadOpener(
        _ configuration: HybridWebSessionConfiguration,
        presenter: TestPopupPresenter?
    ) async throws -> HybridWebSession {
        let session = try makeSession(configuration)
        session.popupPresenter = presenter
        session.load()
        try await session.waitForState { $0.phase == .finished && $0.url?.path == "/opener" }
        return session
    }

    /// Opens a popup from the opener page and waits until it shows `/child`.
    func openPopup(
        from opener: HybridWebSession,
        presenter: TestPopupPresenter,
        button: String = "open"
    ) async throws -> HybridWebSession {
        try await click(button, in: opener)
        let popup = try await presenter.didPresent.value()
        try await popup.waitForState { $0.phase == .finished && $0.url?.path == "/child" }
        return popup
    }
}
