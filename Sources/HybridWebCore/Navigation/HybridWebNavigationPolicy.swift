import Foundation

/// A synchronous host rule in the navigation policy chain.
///
/// Return `nil` to express no opinion and let the next rule decide. Policies run on the main actor,
/// in the order they appear in ``HybridWebNavigationConfiguration/hostPolicies``; the first non-`nil`
/// decision wins.
public protocol HybridWebNavigationPolicy: Sendable {
    @MainActor
    func decision(for request: HybridWebNavigationRequest) -> HybridWebNavigationDecision?
}

/// An asynchronous host rule, consulted after every synchronous rule abstained.
///
/// The runtime waits at most ``HybridWebNavigationConfiguration/asyncDecisionTimeout`` seconds and
/// cancels the navigation when the policy does not answer in time.
public protocol HybridWebAsyncNavigationPolicy: Sendable {
    @MainActor
    func decision(for request: HybridWebNavigationRequest) async -> HybridWebNavigationDecision?
}

/// A synchronous policy backed by a closure.
public struct HybridWebNavigationPolicyClosure: HybridWebNavigationPolicy {
    private let body: @MainActor @Sendable (HybridWebNavigationRequest) -> HybridWebNavigationDecision?

    public init(_ body: @escaping @MainActor @Sendable (HybridWebNavigationRequest) -> HybridWebNavigationDecision?) {
        self.body = body
    }

    @MainActor
    public func decision(for request: HybridWebNavigationRequest) -> HybridWebNavigationDecision? {
        body(request)
    }
}
