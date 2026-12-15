# Contributing to HybridWebViewKit

Thanks for taking the time to contribute! This document explains how to report problems, propose
changes and get a pull request merged.

## Ground rules

- Be respectful. This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
- **Security problems are never reported in public issues.** Follow [SECURITY.md](SECURITY.md).
- Never paste real user data, cookies, tokens or production URLs into issues, pull requests or test
  fixtures. Use `example.com` and placeholder values.

## Reporting bugs and requesting features

Search [existing issues](https://github.com/luckyhong/HybridWebViewKit/issues) first. When you open a new
one, use the issue templates and include:

- the package version (`HybridWebKitVersion.package`), Xcode version and iOS version;
- the session mode and a minimal configuration or page that shows the problem;
- what you expected and what happened instead, including bridge error codes or diagnostic events.

For larger changes — new public API, a new built-in plugin, a change to the bridge wire protocol — please
open an issue to discuss the design before you write code.

## Development setup

Requirements: macOS with Xcode 16 or later, an iOS Simulator runtime, Python 3, and optionally Node.js 18+
for the JavaScript SDK.

```bash
git clone https://github.com/luckyhong/HybridWebViewKit.git
cd HybridWebViewKit
open Package.swift            # or: xed .
```

Run the checks that CI runs:

```bash
python3 scripts/check_package.py          # structural checks (no Xcode needed)
swiftlint lint --strict                   # style (brew install swiftlint)
scripts/test.sh                           # XCTest on the iOS Simulator + JavaScript SDK tests
node JavaScript/scripts/build.mjs --check # the bundled SDK matches its sources
```

The example app lives in `Example/` and is generated with [XcodeGen](https://github.com/yonaskolb/XcodeGen)
from `Example/project.yml`. Run `xcodegen generate` in `Example/` after changing that file or after adding,
removing or renaming files in the app. Build it with:

```bash
xcodebuild build -project Example/HybridWebDemo.xcodeproj -scheme HybridWebDemo \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO
```

## Example app

The example app has an interactive demo for every public feature, and it is part of the documentation.
**A pull request that adds or changes a public feature must also add or update its demo** in
`Example/HybridWebDemo`: one file under `Demos/<Category>/` plus one line in `DemoCatalog.swift`, and a row
in the table of [`Example/README.md`](Example/README.md), which describes the steps. Demos must run offline:
serve pages from a virtual host or from the app's local HTTP server. Check the demo in light and dark mode
before opening the pull request. Bug fixes and internal changes don't need a demo. When you change the bridge
demo's `GreetingPlugin`, update its tests in `Example/HybridWebDemoTests` and its mirror in
`Example/BrowserPreview` (mock handlers and `greeting.d.ts`) in the same pull request. `Example/HybridWebDemoUITests`
taps the dialogs of the Standard Plugins demo page by their titles; update it when you change them.

## Design principles

Please keep these in mind; reviews check them.

1. **Generic, not app-specific.** The package provides mechanisms (policies, providers, hooks). Business
   rules — login, routing, payments, analytics — belong in the host app.
2. **Secure by default.** New capabilities are off or narrowly scoped by default. Origins come from
   WebKit, never from page-supplied data. Every bridge call is answered exactly once.
3. **No third-party dependencies.** Only system frameworks on the allow-list in
   `scripts/check_package.py`.
4. **Strict layering.** `HybridWebCore` must not import UIKit, WebKit or Combine. Don't add dependencies
   between targets that the [architecture](README.md#architecture) does not show.
5. **Swift 6 concurrency without escape hatches.** No `@unchecked Sendable`, `nonisolated(unsafe)` or
   `static let shared` in `Sources/`. If an exception is truly needed, add
   `// hybridweb-allow: <reason>` on the same line and explain it in the pull request.
6. **iOS 15 deployment target.** APIs newer than iOS 15 must be behind availability checks and must not
   appear unconditionally in public API.

## Coding conventions

- Public types use the `HybridWeb` prefix.
- Document every public declaration with `///` comments in English. Update the DocC articles in
  `Sources/HybridWebViewKit/HybridWebViewKit.docc` when behavior changes.
- Prefer value types and small, focused files; keep UIKit and WebKit types on the main actor.
- Errors that reach a page use stable `HybridWebBridgeErrorCode` values. Codes are only ever added;
  existing codes never change meaning.
- Follow `.editorconfig` (4 spaces for Swift, 2 for JavaScript, aim for 120 columns) and keep
  `swiftlint lint --strict` clean; CI runs SwiftLint with the repository's `.swiftlint.yml`.

### JavaScript SDK

The SDK in `JavaScript/src` is plain ES2017 without dependencies. After changing it, rebuild the bundled
copy and update the type declarations if the API changed:

```bash
node JavaScript/scripts/build.mjs
node --test JavaScript/test/*.test.mjs
```

Commit the regenerated `Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js` together with the
source change. `SDK_VERSION` and the `version` in `JavaScript/package.json` are the same value, which
`node JavaScript/scripts/check-npm-package.mjs` checks (it also runs `npm pack --dry-run`; nothing is
uploaded). When you add or rename a method or event of a built-in plugin, update
`JavaScript/types/builtin-plugins.d.ts` and `Tests/HybridWebCapabilitiesTests/Fixtures/BuiltInPlugins.json`
together, then run `node JavaScript/scripts/check-types.mjs`. A new built-in plugin class must also be added to
`builtInPlugins()` in `Tests/HybridWebCapabilitiesTests/BuiltInPluginManifestTests.swift`; otherwise neither
check sees its methods and events. The declarations are compiled with TypeScript as described in
`JavaScript/README.md`. Changes to the wire protocol must update the shared fixtures in
`Tests/HybridWebCoreTests/Fixtures/BridgeProtocol` so both sides stay in sync.

## Tests

- Every behavior change needs a test. Runtime and UI tests run without an app host on the simulator;
  use the helpers in `Tests/HybridWebTestSupport` (local HTTP server, test plugins, `TestSignal`).
- Tests must not touch the network: serve pages from the local test server or a virtual host.
- Make sure the full suite passes on the oldest iOS runtime you have installed (`scripts/test.sh`), and
  ideally on all of them (`scripts/test.sh --all-os`).

## Pull requests

1. Fork the repository and create a branch from `main`.
2. Keep each pull request focused on one change; separate refactors from behavior changes.
3. Add an entry under `[Unreleased]` in [CHANGELOG.md](CHANGELOG.md) for user-visible changes, and call out
   breaking changes explicitly.
4. Write commit messages in the imperative mood (`Add scanner timeout`, `Fix dialog completion on close`).
5. Fill in the pull request template and make sure CI is green.

## Releases

Maintainers release from `main`:

1. Move the `[Unreleased]` entries in `CHANGELOG.md` to a new version section.
2. Update `HybridWebKitVersion.package` (and `bridgeProtocol` if the wire protocol changed).
3. Tag the commit `vX.Y.Z` and publish a GitHub release with the changelog section.

## License

By contributing you agree that your contributions are licensed under the [MIT License](LICENSE).
