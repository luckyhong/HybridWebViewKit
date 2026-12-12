import Foundation

/// Error thrown when ``TestSignal/value(timeout:)`` does not complete in time.
public struct TestSignalTimeout: Error, CustomStringConvertible {
    public let seconds: TimeInterval
    public var description: String { "TestSignal timed out after \(seconds)s" }
}

/// A one-shot, main-actor value that tests can await with a timeout.
///
/// The first `send` or `fail` wins; later calls are ignored. Waiting after completion
/// returns the stored result immediately.
@MainActor
public final class TestSignal<Value: Sendable> {
    private var result: Result<Value, Error>?
    private var waiters: [CheckedContinuation<Value, Error>] = []

    public init() {}

    /// Whether the signal has completed.
    public var isCompleted: Bool { result != nil }

    public func send(_ value: Value) {
        complete(.success(value))
    }

    public func fail(_ error: Error) {
        complete(.failure(error))
    }

    /// Waits for the value, failing with ``TestSignalTimeout`` after `timeout` seconds.
    public func value(timeout: TimeInterval = 10) async throws -> Value {
        if let result { return try result.get() }
        let timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.complete(.failure(TestSignalTimeout(seconds: timeout)))
        }
        defer { timer.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func complete(_ result: Result<Value, Error>) {
        guard self.result == nil else { return }
        self.result = result
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume(with: result) }
    }
}

extension TestSignal where Value == Void {
    public func send() {
        send(())
    }
}
