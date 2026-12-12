import HybridWebCore
import XCTest

final class HybridWebObservabilityTests: XCTestCase {
    private func redact(_ string: String?) -> String {
        HybridWebRedactedURL(string.flatMap(URL.init(string:))).description
    }

    func testRedactionDropsQueryFragmentAndUserInfo() {
        XCTAssertEqual(redact("https://user:secret@Example.com/a/b?token=abc#frag"), "https://example.com/a/b")
    }

    func testRedactionKeepsNonDefaultPort() {
        XCTAssertEqual(redact("http://127.0.0.1:8080/x?q=1"), "http://127.0.0.1:8080/x")
        XCTAssertEqual(redact("https://example.com:443/"), "https://example.com/")
    }

    func testRedactionOfOpaqueAndLocalURLs() {
        XCTAssertEqual(redact("data:text/html;base64,PGh0bWw+"), "data:")
        XCTAssertEqual(redact("about:blank"), "about:")
        XCTAssertEqual(redact("tel:10086"), "tel:")
        XCTAssertEqual(redact("file:///Users/someone/Library/doc.html"), "file://…/doc.html")
        XCTAssertEqual(redact(nil), "(none)")
    }

    // MARK: - Errors

    func testURLErrorClassification() {
        let cases: [(Int, HybridWebErrorCategory)] = [
            (NSURLErrorNotConnectedToInternet, .offline),
            (NSURLErrorNetworkConnectionLost, .offline),
            (NSURLErrorTimedOut, .timedOut),
            (NSURLErrorCannotFindHost, .hostUnreachable),
            (NSURLErrorServerCertificateUntrusted, .insecureConnection),
            (NSURLErrorAppTransportSecurityRequiresSecureConnection, .insecureConnection),
            (NSURLErrorCancelled, .cancelled),
            (NSURLErrorUnsupportedURL, .unsupportedContent),
            (NSURLErrorUnknown, .other),
        ]
        for (code, category) in cases {
            XCTAssertEqual(HybridWebError(NSError(domain: NSURLErrorDomain, code: code)).category, category, "\(code)")
        }
    }

    func testWebKitErrorClassification() {
        XCTAssertEqual(HybridWebError(NSError(domain: "WebKitErrorDomain", code: 100)).category, .unsupportedContent)
        XCTAssertEqual(HybridWebError(NSError(domain: "WebKitErrorDomain", code: 102)).category, .cancelled)
        XCTAssertEqual(HybridWebError(NSError(domain: "WKErrorDomain", code: 2)).category, .contentProcessTerminated)
    }

    func testCancellationDetection() {
        XCTAssertTrue(HybridWebError.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)))
        XCTAssertTrue(HybridWebError.isCancellation(NSError(domain: "WebKitErrorDomain", code: 102)))
        XCTAssertFalse(HybridWebError.isCancellation(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)))
    }

    func testFailingURLIsRedacted() {
        let error = NSError(
            domain: NSURLErrorDomain,
            code: NSURLErrorTimedOut,
            userInfo: [NSURLErrorFailingURLErrorKey: URL(string: "https://example.com/p?token=1")!]
        )
        XCTAssertEqual(HybridWebError(error).failingURL?.description, "https://example.com/p")
    }

    func testRetryability() {
        XCTAssertTrue(HybridWebError(NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)).isRetryable)
        XCTAssertFalse(HybridWebError(NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted)).isRetryable)
        XCTAssertTrue(HybridWebError.httpStatus(503, url: nil).isRetryable)
        XCTAssertTrue(HybridWebError.httpStatus(429, url: nil).isRetryable)
        XCTAssertFalse(HybridWebError.httpStatus(404, url: nil).isRetryable)
    }

    func testDownloadTooLargeError() {
        let error = HybridWebError.downloadTooLarge(url: URL(string: "https://example.com/a.zip?token=1"))
        XCTAssertEqual(error.category, .unsupportedContent)
        XCTAssertEqual(error.domain, "HybridWebDownload")
        XCTAssertEqual(error.code, 1)
        XCTAssertFalse(error.isRetryable)
        XCTAssertEqual(error.failingURL?.description.contains("token"), false)
    }
}
