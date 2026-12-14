import Foundation
import HybridWebCore

/// Records what the harness's session reports and hands events to the tasks waiting for them.
///
/// Every waiter is resumed exactly once: it is removed from `waiters` before its continuation is
/// resumed, and nothing resumes a waiter that is not there any more.
@MainActor
final class HybridWebBridgeTestRecorder: HybridWebObservabilitySink {
    private struct Waiter {
        let id: Int
        let name: String
        let continuation: CheckedContinuation<HybridWebBridgeTestEvent, any Error>
        let timer: Task<Void, Never>
    }

    private let forwardingSink: (any HybridWebObservabilitySink)?
    private(set) var events: [HybridWebBridgeTestEvent] = []
    private(set) var diagnostics: [HybridWebEvent] = []
    private var cursor = 0
    private var nextWaiterID = 0
    private var waiters: [Waiter] = []
    private var isFinished = false

    init(forwardingTo sink: (any HybridWebObservabilitySink)?) {
        forwardingSink = sink
    }

    // MARK: - Recording

    func record(_ record: HybridWebEventRecord) {
        diagnostics.append(record.event)
        forwardingSink?.record(record)
        if case .sessionClosed = record.event {
            finish()
        }
    }

    func record(_ event: HybridWebBridgeEvent, wasDelivered: Bool) {
        events.append(HybridWebBridgeTestEvent(event: event, wasDelivered: wasDelivered))
        guard let waiter = waiters.first(where: { $0.name == event.qualifiedName }) else { return }
        cursor = events.count
        resolve(waiter.id, with: .success(events[events.count - 1]))
    }

    // MARK: - Waiting

    func waitForEvent(_ qualifiedName: String, timeout: TimeInterval) async throws -> HybridWebBridgeTestEvent {
        if let index = events[cursor...].firstIndex(where: { $0.event.qualifiedName == qualifiedName }) {
            cursor = index + 1
            return events[index]
        }
        if isFinished || Task.isCancelled {
            throw CancellationError()
        }
        let id = nextWaiterID
        nextWaiterID += 1
        let seconds = timeout.isNaN ? 0 : min(max(timeout, 0), 86_400)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                let timer = Task { @MainActor [weak self] in
                    do {
                        try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                    } catch {
                        return
                    }
                    self?.resolve(id, with: .failure(HybridWebBridgeTestTimeout()))
                }
                waiters.append(Waiter(id: id, name: qualifiedName, continuation: continuation, timer: timer))
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.resolve(id, with: .failure(CancellationError())) }
        }
    }

    /// Ends every wait with `CancellationError`, and any later wait that finds nothing recorded.
    func finish() {
        isFinished = true
        for waiter in waiters {
            resolve(waiter.id, with: .failure(CancellationError()))
        }
    }

    private func resolve(_ id: Int, with result: Result<HybridWebBridgeTestEvent, any Error>) {
        guard let index = waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = waiters.remove(at: index)
        waiter.timer.cancel()
        waiter.continuation.resume(with: result)
    }
}
