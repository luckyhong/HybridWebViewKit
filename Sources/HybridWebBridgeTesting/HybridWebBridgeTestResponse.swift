import Foundation
import HybridWebCore

/// The single reply to a message sent through ``HybridWebBridgeTestHarness``.
///
/// Errors are values, so a test can assert on them directly:
///
/// ```swift
/// let denied = await harness.call("greeting.hello", from: .main(other))
/// XCTAssertEqual(denied.errorCode, .notAuthorized)
/// ```
public struct HybridWebBridgeTestResponse: Sendable, Equatable {
    /// The identifier the reply is addressed to. Empty when the bridge could not read one, for example
    /// for malformed JSON or a message sent after the session closed.
    public let id: String
    /// The result, or the error the page would receive.
    public let outcome: Result<HybridWebJSONValue, HybridWebBridgeError>
    /// The JSON text the page would receive, after the bridge applied its size limit.
    public let wireText: String

    /// Reads a reply as the bridge sent it.
    init(wireText: String) {
        self.wireText = wireText
        if let response = HybridWebBridgeResponse.decode(wireText: wireText) {
            id = response.id
            outcome = response.outcome
        } else {
            // The bridge always answers with a response envelope; keep the text for diagnosis otherwise.
            id = ""
            outcome = .failure(HybridWebBridgeError(.internalError, message: "Reply is not a response envelope"))
        }
    }

    /// A reply the harness answers itself, encoded the way the bridge would send it.
    init(id: String, error: HybridWebBridgeError) {
        let response = HybridWebBridgeResponse.failure(id: id, error)
        self.id = id
        outcome = response.outcome
        wireText = response.jsonValue.jsonString()
    }

    /// The result of a successful call; `nil` when the call failed.
    public var result: HybridWebJSONValue? {
        if case .success(let value) = outcome {
            return value
        }
        return nil
    }

    /// The error of a failed call; `nil` when the call succeeded.
    public var error: HybridWebBridgeError? {
        if case .failure(let error) = outcome {
            return error
        }
        return nil
    }

    /// The code of ``error``; `nil` when the call succeeded.
    public var errorCode: HybridWebBridgeErrorCode? {
        error?.code
    }

    /// Decodes the result of a successful call.
    ///
    /// - Throws: The call's `HybridWebBridgeError` when it failed, or a `DecodingError` when the
    ///   result does not decode as `T`.
    public func decodeResult<T: Decodable>(_ type: T.Type = T.self) throws -> T {
        switch outcome {
        case .success(let value):
            return try value.decode(as: T.self)
        case .failure(let error):
            throw error
        }
    }
}
