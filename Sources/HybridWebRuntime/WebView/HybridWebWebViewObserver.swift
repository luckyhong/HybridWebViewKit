import Foundation
import WebKit

/// Observes the `WKWebView` properties that make up ``HybridWebState``.
///
/// The title is observed rather than read in `didFinish`: on recent iOS versions WebKit may update it
/// after the navigation finished.
@MainActor
final class HybridWebWebViewObserver {
    private var observations: [NSKeyValueObservation] = []

    init(webView: WKWebView, onChange: @escaping @MainActor () -> Void) {
        func observe<Value>(_ keyPath: KeyPath<WKWebView, Value>) -> NSKeyValueObservation {
            webView.observe(keyPath, options: [.new]) { _, _ in
                // WebKit posts these notifications on the main thread.
                MainActor.assumeIsolated { onChange() }
            }
        }
        observations = [
            observe(\.title),
            observe(\.url),
            observe(\.estimatedProgress),
            observe(\.canGoBack),
            observe(\.canGoForward),
            observe(\.isLoading),
        ]
    }

    func invalidate() {
        observations.forEach { $0.invalidate() }
        observations.removeAll()
    }
}
