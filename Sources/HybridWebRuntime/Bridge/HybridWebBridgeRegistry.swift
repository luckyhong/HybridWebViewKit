import Foundation
import HybridWebCore

/// The methods and events of a session's plugins, validated once when the session is created.
@MainActor
struct HybridWebBridgeRegistry {
    private struct Namespace {
        var methods: [String: HybridWebBridgeMethod] = [:]
        var events: Set<String> = []
    }

    private var namespaces: [String: Namespace] = [:]

    /// - Throws: ``HybridWebConfigurationError/invalidBridgeRegistration(_:)`` for an invalid name or a
    ///   namespace, method or event registered twice.
    init(plugins: [any HybridWebBridgePlugin]) throws(HybridWebConfigurationError) {
        for plugin in plugins {
            let namespace = plugin.namespace
            guard HybridWebBridgeNames.isValidNamespace(namespace) else {
                throw .invalidBridgeRegistration(namespace)
            }
            guard namespaces[namespace] == nil else { throw .invalidBridgeRegistration(namespace) }
            var entry = Namespace()
            for method in plugin.methods {
                let qualified = "\(namespace).\(method.name)"
                guard HybridWebBridgeNames.isValidMember(method.name), entry.methods[method.name] == nil else {
                    throw .invalidBridgeRegistration(qualified)
                }
                entry.methods[method.name] = method
            }
            for event in plugin.events {
                let qualified = "\(namespace).\(event)"
                guard HybridWebBridgeNames.isValidMember(event), entry.events.insert(event).inserted else {
                    throw .invalidBridgeRegistration(qualified)
                }
            }
            namespaces[namespace] = entry
        }
    }

    var isEmpty: Bool {
        namespaces.isEmpty
    }

    func method(namespace: String, name: String) -> HybridWebBridgeMethod? {
        namespaces[namespace]?.methods[name]
    }

    func declaresEvent(namespace: String, name: String) -> Bool {
        namespaces[namespace]?.events.contains(name) ?? false
    }

    /// Every registered method as `(namespace, method)`.
    var allMethods: [(namespace: String, method: String)] {
        namespaces.flatMap { namespace, entry in entry.methods.keys.map { (namespace, $0) } }
    }

    /// Every declared event as `(namespace, event)`.
    var allEvents: [(namespace: String, event: String)] {
        namespaces.flatMap { namespace, entry in entry.events.map { (namespace, $0) } }
    }
}
