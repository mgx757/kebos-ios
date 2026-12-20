#!/bin/sh
# Xcode Cloud runs this after cloning. The Xcode project is generated from
# project.yml, so regenerate it to pick up added, moved or deleted files.
set -e

if ! command -v xcodegen >/dev/null 2>&1; then
    HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen generate

# Xcode Cloud does not resolve packages by itself, so the generated project
# gets the pins of every package the app uses (kept in ci_scripts/Package.resolved:
# swift-crypto, swift-asn1, swift-argument-parser and SwiftTerm). When a package
# is added or its version changes in project.yml or Package.swift, update that file.
resolved="IShell.xcodeproj/project.xcworkspace/xcshareddata/swiftpm"
mkdir -p "$resolved"
cp ci_scripts/Package.resolved "$resolved/Package.resolved"
