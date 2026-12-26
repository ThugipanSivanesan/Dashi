#!/usr/bin/env bash
# Single gate, run locally and by the CI `test` job: format-lint, swiftlint, build, test, coverage.
set -euo pipefail

# `swift test` needs XCTest, which ships with full Xcode rather than the Command Line Tools.
# If the active toolchain lacks it, fall back to a full Xcode install when present.
if ! xcrun --find xctest >/dev/null 2>&1; then
    if [ -d "/Applications/Xcode.app/Contents/Developer" ]; then
        export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
    fi
fi

echo "==> swift format lint --strict"
swift format lint --strict --recursive Sources Tests Package.swift

echo "==> swiftlint lint --strict"
if command -v swiftlint >/dev/null 2>&1; then
    swiftlint lint --strict
else
    echo "SKIPPED: swiftlint not installed (brew install swiftlint). CI still runs it."
fi

echo "==> swift test (builds every target)"
swift test --enable-code-coverage

echo "==> coverage report (DashiCore only, no threshold)"
BIN="$(swift build --show-bin-path)"
# The bundle is named after the package or after the test target, depending on the toolchain.
for NAME in DashiCoreTests DashiPackageTests; do
    TESTS="$BIN/$NAME.xctest/Contents/MacOS/$NAME"
    [ -f "$TESTS" ] && break
done
xcrun llvm-cov report "$TESTS" \
    -instr-profile "$BIN/codecov/default.profdata" \
    -ignore-filename-regex='.build|Tests/'

echo "All checks passed."
