import Combine
import Foundation
import HybridWebCore
import HybridWebRuntime

/// Collects diagnostic events.
@MainActor
public final class RecordingObservabilitySink: HybridWebObservabilitySink {
    public private(set) var records: [HybridWebEventRecord] = []

    public nonisolated init() {}

    public func record(_ record: HybridWebEventRecord) {
        records.append(record)
    }

    public var events: [HybridWebEvent] {
        records.map(\.event)
    }
}

/// Records URLs instead of leaving the app.
@MainActor
public final class FakeURLOpener: HybridWebExternalURLOpening {
    public private(set) var openedURLs: [URL] = []
    public let opened = TestSignal<URL>()
    public var result = true

    public init() {}

    public func open(_ url: URL) async -> Bool {
        openedURLs.append(url)
        opened.send(url)
        return result
    }
}

/// Answers JavaScript dialogs with canned values.
@MainActor
public final class FakeDialogPresenter: HybridWebDialogPresenting {
    public private(set) var messages: [String] = []
    public var confirmAnswer = true
    public var promptAnswer: String? = "answer"
    /// When set, dialogs wait for this signal before answering.
    public var gate: TestSignal<Void>?
    public let presented = TestSignal<Void>()

    public init() {}

    public func presentAlert(message: String, from origin: HybridWebOrigin?) async {
        await show(message)
    }

    public func presentConfirm(message: String, from origin: HybridWebOrigin?) async -> Bool {
        await show(message)
        return confirmAnswer
    }

    public func presentPrompt(message: String, defaultText: String?, from origin: HybridWebOrigin?) async -> String? {
        await show(message)
        return promptAnswer
    }

    private func show(_ message: String) async {
        messages.append(message)
        presented.send()
        if let gate {
            _ = try? await gate.value(timeout: 60)
        }
    }
}

/// Saves downloads into a temporary directory.
@MainActor
public final class FakeDownloadHandler: HybridWebDownloadHandling {
    public let directory: URL
    public let finished = TestSignal<URL>()
    public private(set) var failures: [HybridWebError] = []

    public init() {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    public func destination(forSuggestedFilename filename: String, response: URLResponse, session: HybridWebSession) async -> URL? {
        directory.appendingPathComponent(filename)
    }

    public func downloadDidFinish(at fileURL: URL, session: HybridWebSession) {
        finished.send(fileURL)
    }

    public func downloadDidFail(_ error: HybridWebError, session: HybridWebSession) {
        failures.append(error)
        finished.fail(error)
    }
}

extension HybridWebSession {
    /// Waits until the state satisfies `predicate`, failing after `timeout` seconds.
    @discardableResult
    public func waitForState(
        timeout: TimeInterval = 15,
        _ predicate: @escaping @MainActor (HybridWebState) -> Bool
    ) async throws -> HybridWebState {
        let signal = TestSignal<HybridWebState>()
        var lastState = state
        let subscription = statePublisher.sink { state in
            MainActor.assumeIsolated {
                lastState = state
                if predicate(state) {
                    signal.send(state)
                }
            }
        }
        defer { subscription.cancel() }
        do {
            return try await signal.value(timeout: timeout)
        } catch let error as TestSignalTimeout {
            throw StateWaitTimeout(timeout: error, lastState: lastState, isLoading: webView.isLoading)
        }
    }

    /// Waits for the main frame to finish loading.
    @discardableResult
    public func waitForFinish(timeout: TimeInterval = 15) async throws -> HybridWebState {
        try await waitForState(timeout: timeout) { state in
            switch state.phase {
            case .finished, .failed, .terminated, .closed: true
            default: false
            }
        }
    }
}

/// Thrown by ``HybridWebSession/waitForState(timeout:_:)``; describes the last state seen, to tell a slow
/// load from one that is stuck.
public struct StateWaitTimeout: Error, CustomStringConvertible {
    public let timeout: TestSignalTimeout
    public let lastState: HybridWebState
    public let isLoading: Bool

    public var description: String {
        "\(timeout); last state: phase=\(lastState.phase) url=\(lastState.url?.absoluteString ?? "nil") "
            + "progress=\(lastState.progress) httpStatus=\(lastState.httpStatusCode.map(String.init) ?? "nil") "
            + "webView.isLoading=\(isLoading)"
    }
}
