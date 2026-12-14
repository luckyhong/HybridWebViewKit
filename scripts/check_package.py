#!/usr/bin/env python3
"""Structural checks for HybridWebViewKit that the Swift compiler cannot enforce.

  1. Swift `import`s are limited to an allow-list of system frameworks and the package's own
     `HybridWeb*` modules (tests may also import XCTest).
  2. `Package.swift` declares no external package dependencies.
  3. `SwiftUI` and `Observation` are imported only by `HybridWebSwiftUI` and its tests.
  4. `HybridWebCore` stays free of UIKit, WebKit and Combine.
  5. `Sources/` contains no `@unchecked Sendable`, `nonisolated(unsafe)` or `static let shared`.
     A justified exception carries `// hybridweb-allow: <reason>` on the same line.
  6. The checked-in JavaScript bundle matches its sources and build script (the `source-sha256`
     in the bundle banner equals the hash of the sources), so builds and CI never need node.

Uses the Python standard library only, so it runs on any CI runner.

Usage:
  scripts/check_package.py [package_root]          exits 1 when a check fails
  scripts/check_package.py [package_root] --hash   prints the JavaScript source hash
"""

import hashlib
import re
import sys
from pathlib import Path

JS_BUNDLE = "Sources/HybridWebRuntime/Resources/hybridweb-bridge.min.js"
JS_SOURCE_DIR = "JavaScript/src"
JS_BUILD_SCRIPT = "JavaScript/scripts/build.mjs"
JS_BUILD_COMMAND = "node JavaScript/scripts/build.mjs"

SKIPPED_DIRS = {".build", ".swiftpm", "node_modules", "DerivedData", "xcuserdata", ".git"}
CHECKED_ROOTS = ("Sources/", "Tests/", "Package.swift")

ALLOWED_IMPORTS = {
    "Foundation", "UIKit", "WebKit", "Combine", "Network", "Photos", "PhotosUI", "AVFoundation",
    "CoreLocation", "QuickLook", "UniformTypeIdentifiers", "SafariServices", "os", "Dispatch", "ImageIO",
    "CoreGraphics", "QuartzCore", "PackageDescription", "CryptoKit", "Security",
    "AuthenticationServices", "SwiftUI", "Observation",
}
# Frameworks that only the SwiftUI target (and its tests) may import.
SWIFTUI_ONLY_IMPORTS = {"SwiftUI", "Observation"}
SWIFTUI_ROOTS = ("Sources/HybridWebSwiftUI/", "Tests/HybridWebSwiftUITests/")
TEST_ONLY_IMPORTS = {"XCTest"}
CORE_FORBIDDEN_IMPORTS = {"UIKit", "WebKit", "Combine"}
IMPORT_LINE = re.compile(
    r"^\s*(?:@[\w()]+\s+)*import\s+(?:(?:class|struct|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_][\w]*)",
    re.M,
)
UNSAFE_CONCURRENCY = re.compile(r"@unchecked\s+Sendable|nonisolated\(unsafe\)|static\s+let\s+shared\b")
ALLOW_MARKER = "hybridweb-allow:"
PACKAGE_DEPENDENCY = re.compile(r"\.package\s*\(")
SHA_BANNER = re.compile(r"source-sha256=([0-9a-f]{64})")


def iter_swift_files(root):
    for path in sorted(root.rglob("*.swift")):
        rel = path.relative_to(root)
        if any(part in SKIPPED_DIRS for part in rel.parts):
            continue
        if rel.as_posix().startswith(CHECKED_ROOTS):
            yield path


def line_of(text, index):
    return text.count("\n", 0, index) + 1


def js_source_files(package_root):
    source_dir = package_root / JS_SOURCE_DIR
    return sorted(source_dir.rglob("*.js")) if source_dir.is_dir() else []


def js_source_hash(package_root):
    """Hash of the SDK sources and the build script; must match JavaScript/scripts/build.mjs.

    Files are sorted by package-relative path; SHA-256 runs over "path NUL bytes NUL" for each file.
    """
    files = js_source_files(package_root)
    build_script = package_root / JS_BUILD_SCRIPT
    if build_script.is_file():
        files.append(build_script)
    files.sort(key=lambda p: p.relative_to(package_root).as_posix())
    digest = hashlib.sha256()
    for path in files:
        digest.update(path.relative_to(package_root).as_posix().encode("utf-8") + b"\0")
        digest.update(path.read_bytes() + b"\0")
    return digest.hexdigest()


def check_swift_sources(package_root):
    errors = []
    for path in iter_swift_files(package_root):
        rel = path.relative_to(package_root).as_posix()
        text = path.read_text(encoding="utf-8", errors="replace")
        is_test = rel.startswith("Tests/")
        allowed = ALLOWED_IMPORTS | (TEST_ONLY_IMPORTS if is_test else set())
        for match in IMPORT_LINE.finditer(text):
            module = match.group(1)
            line = line_of(text, match.start())
            if not (module.startswith("HybridWeb") or module in allowed):
                errors.append(f"{rel}:{line}: import {module} is not on the allow-list")
            if module in SWIFTUI_ONLY_IMPORTS and not rel.startswith(SWIFTUI_ROOTS):
                errors.append(
                    f"{rel}:{line}: import {module} is only allowed under "
                    "Sources/HybridWebSwiftUI/ and Tests/HybridWebSwiftUITests/"
                )
            if rel.startswith("Sources/HybridWebCore/") and module in CORE_FORBIDDEN_IMPORTS:
                errors.append(f"{rel}:{line}: HybridWebCore must not import {module}")

        if rel.startswith("Sources/"):
            for match in UNSAFE_CONCURRENCY.finditer(text):
                line_start = text.rfind("\n", 0, match.start()) + 1
                line_end = text.find("\n", match.end())
                line_text = text[line_start:line_end if line_end != -1 else len(text)]
                if ALLOW_MARKER not in line_text:
                    errors.append(
                        f"{rel}:{line_of(text, match.start())}: '{match.group(0)}' needs a "
                        f"`// {ALLOW_MARKER} <reason>` comment on the same line"
                    )
    return errors


def check_manifest(package_root):
    manifest = package_root / "Package.swift"
    if not manifest.is_file():
        return ["Package.swift: missing"]
    text = manifest.read_text(encoding="utf-8")
    return [
        f"Package.swift:{line_of(text, match.start())}: external package dependencies are not allowed"
        for match in PACKAGE_DEPENDENCY.finditer(text)
    ]


def check_js_bundle(package_root):
    bundle = package_root / JS_BUNDLE
    if not bundle.is_file():
        if js_source_files(package_root):
            return [f"{JS_BUNDLE}: missing; run `{JS_BUILD_COMMAND}`"]
        return []
    head = bundle.read_text(encoding="utf-8", errors="replace")[:2048]
    match = SHA_BANNER.search(head)
    if not match:
        return [f"{JS_BUNDLE}: banner has no source-sha256; run `{JS_BUILD_COMMAND}`"]
    if match.group(1) != js_source_hash(package_root):
        return [f"{JS_BUNDLE}: out of date with JavaScript/src; run `{JS_BUILD_COMMAND}`"]
    return []


def main(argv):
    flags = {arg for arg in argv if arg.startswith("--")}
    positional = [arg for arg in argv if not arg.startswith("--")]
    package_root = Path(positional[0]).resolve() if positional else Path(__file__).resolve().parents[1]

    if "--hash" in flags:
        print(js_source_hash(package_root))
        return 0

    errors = check_swift_sources(package_root) + check_manifest(package_root) + check_js_bundle(package_root)
    if errors:
        print(f"HybridWebViewKit package checks: {len(errors)} error(s)", file=sys.stderr)
        for error in errors:
            print(f"  {error}", file=sys.stderr)
        return 1
    print("HybridWebViewKit package checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
