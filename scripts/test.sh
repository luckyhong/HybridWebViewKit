#!/bin/sh
# Runs the package's XCTest suites on an iOS Simulator (no application host needed),
# followed by the JavaScript SDK tests when node is installed.
#
# Usage (from any directory):
#   scripts/test.sh                       all tests on the lowest installed iOS version
#   scripts/test.sh --os 18.3             a specific iOS version (prefix match: 18, 18.3, 26.0)
#   scripts/test.sh --only HybridWebCoreTests[/Class[/method]]   (repeatable)
#   scripts/test.sh --all-os              once on every installed iOS version
#
# Set TEST_RUNNER_HYBRIDWEB_TEST_TIMEOUT_SCALE=<n> to multiply the tests' wait timeouts on slow machines.
# Set HYBRIDWEB_SIM_LOG=1 to save the simulator's WebKit, RunningBoard and ExtensionKit log of each run to
# .build/test-logs/ios-<version>-sim.log.gz, for stalls that only happen on CI runners.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
PACKAGE_DIR=$(CDPATH= cd -- "$SCRIPT_DIR/.." && pwd -P)
DERIVED_DATA="$PACKAGE_DIR/.build/xcode"

OS_FILTER=""
ONLY=""
ALL_OS=0
while [ $# -gt 0 ]; do
    case "$1" in
        --os) OS_FILTER="$2"; shift 2 ;;
        --only) ONLY="$ONLY $2"; shift 2 ;;
        --all-os) ALL_OS=1; shift ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
        *) echo "error: unknown argument $1" >&2; exit 2 ;;
    esac
done

# Prints "<udid> <iOS version> <name>" for one available iPhone per iOS version, oldest first.
list_simulators() {
    xcrun simctl list devices available -j | python3 -c '
import json, re, sys
data = json.load(sys.stdin)["devices"]
picked = []
for runtime, devices in data.items():
    match = re.search(r"iOS-(\d+)-(\d+)", runtime)
    if not match:
        continue
    phones = [d for d in devices if d["name"].startswith("iPhone")]
    if phones:
        version = (int(match.group(1)), int(match.group(2)))
        picked.append((version, phones[0]["udid"], phones[0]["name"]))
for version, udid, name in sorted(picked):
    print(udid, "%d.%d" % version, name)
'
}

# Runs xcodebuild with the given action and options against simulator $udid.
xcodebuild_on() {
    (cd "$PACKAGE_DIR" && xcodebuild "$@" -scheme HybridWebViewKit-Package -destination "id=$udid" \
        -derivedDataPath "$DERIVED_DATA" -parallel-testing-enabled NO -collect-test-diagnostics never \
        -test-timeouts-enabled YES -default-test-execution-time-allowance 120 -maximum-test-execution-time-allowance 300)
}

# Prints the host's load averages, so slow runs can be told apart from busy machines.
report_load() {
    echo "    $1: $(sysctl -n vm.loadavg) load average, $(sysctl -n hw.ncpu) CPUs"
}

# With HYBRIDWEB_SIM_LOG=1, saves the log of the WebKit processes, RunningBoard and ExtensionKit since $3.
save_simulator_log() {
    [ "${HYBRIDWEB_SIM_LOG:-}" = "1" ] || return 0
    sim_log="$PACKAGE_DIR/.build/test-logs/ios-$2-sim.log.gz"
    xcrun simctl spawn "$1" log show --start "$3" --style compact --predicate \
        '(process == "xctest" OR process BEGINSWITH "com.apple.WebKit" OR process == "runningboardd") AND (subsystem BEGINSWITH "com.apple.WebKit" OR subsystem BEGINSWITH "com.apple.runningboard" OR subsystem BEGINSWITH "com.apple.extensionkit")' \
        2>/dev/null | gzip -c >"$sim_log" || true
    echo "    simulator log: $sim_log"
}

run_on() {
    udid="$1"; version="$2"; shift 2; name="$*"
    echo "==> iOS $version · $name"
    run_started=$(date '+%Y-%m-%d %H:%M:%S')
    # Boot first and wait until the simulator is ready, so the first web view does not race the boot.
    xcrun simctl bootstatus "$udid" -b >/dev/null
    mkdir -p "$PACKAGE_DIR/.build/test-logs"
    report_load "booted"
    log="$PACKAGE_DIR/.build/test-logs/ios-$version.log"
    warmup_log="$PACKAGE_DIR/.build/test-logs/ios-$version-warmup.log"
    if ! xcodebuild_on build-for-testing >"$log" 2>&1; then
        grep -E "error:|\*\* TEST BUILD" "$log" || true
        echo "error: build failed for iOS $version; full log: $log" >&2
        return 1
    fi

    # The first page load after the simulator boots pays a one-time cost while WebKit's networking process
    # starts for the first time: several seconds on a developer Mac, and on hosted CI runners it can stall
    # for over a minute without reaching the local server. Pay it in a throwaway test process so that no
    # real test is the first load. The outcome is reported but does not count.
    report_load "warm-up starts"
    warmup_started=$(date +%s)
    if xcodebuild_on test-without-building -only-testing:HybridWebRuntimeTests/HostlessWebKitSmokeTests \
        >"$warmup_log" 2>&1; then
        warmup_result="done"
    else
        warmup_result="failed (ignored)"
    fi
    echo "    WebKit warm-up $warmup_result in $(($(date +%s) - warmup_started))s; log: $warmup_log"

    set -- test-without-building
    if [ "${CI:-}" = "true" ]; then
        # Safety net for hosted runners; failed attempts stay in the log. A test that fails all three
        # attempts is a real failure.
        set -- "$@" -retry-tests-on-failure -test-iterations 3
    fi
    for target in $ONLY; do
        set -- "$@" "-only-testing:$target"
    done
    report_load "tests start"
    if xcodebuild_on "$@" >>"$log" 2>&1; then status=0; else status=$?; fi
    save_simulator_log "$udid" "$version" "$run_started"
    grep -E "error:|Test Case '.*' failed|\*\* TEST" "$log" || true
    # Count from XCTest's summary of each test bundle ("Test Suite 'X.xctest' passed" followed by
    # "Executed N tests, with F failures"), not from "Test Case ... passed" lines: the simulator's log can
    # be printed into the middle of a test case line, and grep then misses that test.
    # A test that crashes or exceeds its time allowance gets no summary: xcodebuild restarts the test
    # process without it, and only lists it under "Failing tests:". Those restarts and that list are
    # counted too, so a crash is reported as a failure.
    read -r executed failures bundles listed restarts <<EOF
$(awk '
        /^Test Suite .*\.xctest. (passed|failed) at/ { pending = 1; next }
        pending && /Executed [0-9]+ tests?, with [0-9]+ failures?/ {
            match($0, /Executed [0-9]+ tests?, with [0-9]+ failures?/)
            split(substr($0, RSTART, RLENGTH), words, " ")
            executed += words[2]; failures += words[5]; bundles += 1; pending = 0
        }
        /Restarting after unexpected exit/ { restarts += 1 }
        /^Failing tests:$/ { in_list = 1; next }
        in_list && /^\t/ { if (!($0 in failing)) { failing[$0] = 1; listed += 1 }; next }
        in_list { in_list = 0 }
        END { printf "%d %d %d %d %d", executed, failures, bundles, listed, restarts }
    ' "$log")
EOF
    failed=$failures
    [ "$listed" -gt "$failed" ] && failed=$listed
    bundle_noun="test bundles"
    [ "$bundles" -eq 1 ] && bundle_noun="test bundle"
    echo "    passed: $((executed - failures)), failed: $failed (executed $executed in $bundles $bundle_noun)"
    if [ "$restarts" -gt 0 ]; then
        echo "    restarted $restarts time(s) after a crash or timeout; tests run before a restart are not counted"
    fi
    if [ "$status" -ne 0 ]; then
        echo "error: tests failed on iOS $version; full log: $log" >&2
        return 1
    fi
}

SIMULATORS=$(list_simulators)
if [ -z "$SIMULATORS" ]; then
    echo "error: no iPhone simulator available; install an iOS runtime in Xcode → Settings → Components." >&2
    exit 1
fi

if [ "$ALL_OS" -eq 1 ]; then
    # Read from a here-document: a piped while loop runs in a subshell and would lose the exit status.
    FAILED=0
    while read -r udid version name; do
        run_on "$udid" "$version" "$name" || FAILED=1
    done <<SIMULATOR_LIST
$SIMULATORS
SIMULATOR_LIST
    [ "$FAILED" -eq 0 ] || exit 1
else
    if [ -n "$OS_FILTER" ]; then
        LINE=$(echo "$SIMULATORS" | awk -v os="$OS_FILTER" 'index($2, os) == 1 { print; exit }')
    else
        LINE=$(echo "$SIMULATORS" | head -n 1)
    fi
    if [ -z "$LINE" ]; then
        echo "error: no iPhone simulator for iOS $OS_FILTER; installed versions:" >&2
        echo "$SIMULATORS" | awk '{ print "  " $2 }' >&2
        exit 1
    fi
    # shellcheck disable=SC2086
    run_on $LINE
fi

if [ -z "$ONLY" ]; then
    # The SDK has no dependencies; node's built-in test runner is enough.
    if command -v node >/dev/null 2>&1; then
        echo "==> JavaScript SDK tests"
        node --test "$PACKAGE_DIR"/JavaScript/test/*.test.mjs
    else
        echo "warning: node not found, skipping the JavaScript SDK tests." >&2
    fi
fi
echo "Done."
