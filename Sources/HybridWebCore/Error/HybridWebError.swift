import Foundation

/// A load failure, classified so hosts can choose a message and a recovery action.
public struct HybridWebError: Error, Sendable, Equatable, CustomStringConvertible {
    public let category: HybridWebErrorCategory
    /// The underlying error domain, for example `NSURLErrorDomain`.
    public let domain: String
    /// The underlying error code.
    public let code: Int
    /// The URL that failed, redacted.
    public let failingURL: HybridWebRedactedURL?

    public init(category: HybridWebErrorCategory, domain: String, code: Int, failingURL: HybridWebRedactedURL? = nil) {
        self.category = category
        self.domain = domain
        self.code = code
        self.failingURL = failingURL
    }

    /// Classifies an error reported by WebKit or the URL loading system.
    public init(_ error: any Error) {
        let nsError = error as NSError
        let url = (nsError.userInfo[NSURLErrorFailingURLErrorKey] as? URL)
            ?? (nsError.userInfo[NSURLErrorFailingURLStringErrorKey] as? String).flatMap(URL.init(string:))
        self.init(
            category: Self.category(domain: nsError.domain, code: nsError.code),
            domain: nsError.domain,
            code: nsError.code,
            failingURL: url.map(HybridWebRedactedURL.init)
        )
    }

    /// The navigation policy refused the content source at `url`.
    public static func blockedByPolicy(url: URL?) -> HybridWebError {
        HybridWebError(
            category: .blockedByPolicy,
            domain: "HybridWebNavigation",
            code: 0,
            failingURL: HybridWebRedactedURL(url)
        )
    }

    /// An HTTP error status received for a main-frame document.
    public static func httpStatus(_ status: Int, url: URL?) -> HybridWebError {
        HybridWebError(
            category: .httpStatus(status),
            domain: "HTTP",
            code: status,
            failingURL: HybridWebRedactedURL(url)
        )
    }

    /// A download was stopped because it is larger than ``HybridWebDownloadPolicy/maxBytes``.
    public static func downloadTooLarge(url: URL?) -> HybridWebError {
        HybridWebError(
            category: .unsupportedContent,
            domain: downloadErrorDomain,
            code: downloadTooLargeCode,
            failingURL: HybridWebRedactedURL(url)
        )
    }

    /// The domain of download errors raised by the package itself.
    public static let downloadErrorDomain = "HybridWebDownload"
    /// The code of ``downloadTooLarge(url:)`` errors.
    public static let downloadTooLargeCode = 1

    /// Whether `error` only means that a navigation was superseded or cancelled on purpose.
    ///
    /// Such errors must not be shown to users: they happen when the user taps another link, when a
    /// policy cancels a navigation, or when a navigation turns into a download.
    public static func isCancellation(_ error: any Error) -> Bool {
        let nsError = error as NSError
        switch (nsError.domain, nsError.code) {
        case (NSURLErrorDomain, NSURLErrorCancelled):
            return true
        case (webKitErrorDomain, frameLoadInterruptedByPolicyChange):
            return true
        default:
            return false
        }
    }

    /// Whether retrying the same request may succeed.
    public var isRetryable: Bool {
        switch category {
        case .offline, .timedOut, .hostUnreachable, .contentProcessTerminated:
            true
        case .httpStatus(let status):
            status >= 500 || status == 408 || status == 429
        case .insecureConnection, .unsupportedContent, .blockedByPolicy, .cancelled, .other:
            false
        }
    }

    public var description: String {
        "\(category) (\(domain) \(code))"
    }

    // MARK: - Classification

    // WebKit's domains and codes, spelled out because this module does not import WebKit.
    static let webKitErrorDomain = "WebKitErrorDomain"
    static let wkErrorDomain = "WKErrorDomain"
    static let cannotShowMIMEType = 100
    static let cannotShowURL = 101
    static let frameLoadInterruptedByPolicyChange = 102
    static let webContentProcessTerminated = 2

    private static func category(domain: String, code: Int) -> HybridWebErrorCategory {
        switch domain {
        case NSURLErrorDomain:
            return urlErrorCategory(code)
        case webKitErrorDomain where code == cannotShowMIMEType || code == cannotShowURL:
            return .unsupportedContent
        case webKitErrorDomain where code == frameLoadInterruptedByPolicyChange:
            return .cancelled
        case wkErrorDomain where code == webContentProcessTerminated:
            return .contentProcessTerminated
        default:
            return .other
        }
    }

    private static func urlErrorCategory(_ code: Int) -> HybridWebErrorCategory {
        switch code {
        case NSURLErrorCancelled:
            return .cancelled
        case NSURLErrorNotConnectedToInternet, NSURLErrorNetworkConnectionLost, NSURLErrorDataNotAllowed,
             NSURLErrorInternationalRoamingOff, NSURLErrorCallIsActive:
            return .offline
        case NSURLErrorTimedOut:
            return .timedOut
        case NSURLErrorCannotFindHost, NSURLErrorCannotConnectToHost, NSURLErrorDNSLookupFailed,
             NSURLErrorBadServerResponse, NSURLErrorZeroByteResource:
            return .hostUnreachable
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate,
             NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasUnknownRoot,
             NSURLErrorServerCertificateNotYetValid,
             NSURLErrorClientCertificateRejected, NSURLErrorClientCertificateRequired,
             NSURLErrorAppTransportSecurityRequiresSecureConnection:
            return .insecureConnection
        case NSURLErrorUnsupportedURL, NSURLErrorBadURL, NSURLErrorCannotDecodeContentData,
             NSURLErrorCannotDecodeRawData:
            return .unsupportedContent
        default:
            return .other
        }
    }
}

/// Coarse kinds of load failure.
public enum HybridWebErrorCategory: Sendable, Hashable {
    /// No network connection.
    case offline
    /// The server did not answer in time.
    case timedOut
    /// The server could not be found or reached.
    case hostUnreachable
    /// TLS failed or plain HTTP was refused by App Transport Security.
    case insecureConnection
    /// The main document answered with an HTTP error status.
    case httpStatus(Int)
    /// The content cannot be displayed.
    case unsupportedContent
    /// The web content process terminated and the session did not recover automatically.
    case contentProcessTerminated
    /// The navigation policy refused to load the session's content source.
    case blockedByPolicy
    /// The load was cancelled on purpose. Never shown to users.
    case cancelled
    /// Anything else.
    case other
}
