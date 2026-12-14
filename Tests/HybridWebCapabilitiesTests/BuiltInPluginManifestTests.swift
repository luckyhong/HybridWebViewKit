import HybridWebCapabilities
import HybridWebDeviceCapabilities
import HybridWebRuntime
import XCTest

/// Pins the method and event names of every built-in plugin to `Fixtures/BuiltInPlugins.json`, the
/// file `JavaScript/scripts/check-types.mjs` compares `JavaScript/types/builtin-plugins.d.ts` with.
@MainActor
final class BuiltInPluginManifestTests: XCTestCase {
    private struct Entry: Decodable {
        var namespace: String
        var methods: [String]
        var events: [String]
    }

    private func builtInPlugins() -> [any HybridWebBridgePlugin] {
        let standard = HybridWebStandardPlugins(store: HybridWebMemoryStore())
        return standard.all + [
            HybridWebScannerPlugin(scanner: FakeScanner()),
            HybridWebCameraPlugin(capturer: nil),
            HybridWebAlbumPlugin(),
            HybridWebLocationPlugin(),
        ]
    }

    private func loadManifest() throws -> [Entry] {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "BuiltInPlugins", withExtension: "json", subdirectory: "Fixtures"))
        return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: url))
    }

    func testBuiltInPluginsMatchManifest() throws {
        var actual: [String: (methods: Set<String>, events: Set<String>)] = [:]
        for plugin in builtInPlugins() {
            XCTAssertNil(actual[plugin.namespace], "Duplicate namespace \(plugin.namespace)")
            actual[plugin.namespace] = (Set(plugin.methods.map(\.name)), Set(plugin.events))
        }
        let manifest = try loadManifest()
        let pinned = Dictionary(manifest.map { ($0.namespace, ($0.methods, $0.events)) }, uniquingKeysWith: { first, _ in first })
        XCTAssertEqual(pinned.count, manifest.count, "The manifest lists a namespace twice")
        XCTAssertEqual(manifest.map(\.namespace), manifest.map(\.namespace).sorted(), "The manifest is sorted by namespace")
        for entry in manifest {
            XCTAssertEqual(entry.methods, entry.methods.sorted(), "\(entry.namespace): methods are sorted")
            XCTAssertEqual(entry.events, entry.events.sorted(), "\(entry.namespace): events are sorted")
        }

        var problems: [String] = []
        for namespace in Set(actual.keys).union(pinned.keys).sorted() {
            guard let built = actual[namespace] else {
                problems.append("\(namespace): in the manifest but not a built-in plugin")
                continue
            }
            guard let listed = pinned[namespace] else {
                problems.append("\(namespace): built-in plugin missing from the manifest")
                continue
            }
            for (kind, builtNames, listedNames) in [
                ("methods", built.methods, Set(listed.0)),
                ("events", built.events, Set(listed.1)),
            ] {
                let extra = builtNames.subtracting(listedNames).sorted()
                let missing = listedNames.subtracting(builtNames).sorted()
                if !extra.isEmpty { problems.append("\(namespace) \(kind): plugin has names the manifest lacks: \(extra.joined(separator: ", "))") }
                if !missing.isEmpty { problems.append("\(namespace) \(kind): manifest has names the plugin lacks: \(missing.joined(separator: ", "))") }
            }
        }
        XCTAssertTrue(
            problems.isEmpty,
            (problems + ["Update both JavaScript/types/builtin-plugins.d.ts and Fixtures/BuiltInPlugins.json."]).joined(separator: "\n")
        )
    }
}
