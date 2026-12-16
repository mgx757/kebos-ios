#!/bin/sh
# Xcode Cloud runs this after cloning. The Xcode project is generated from
# project.yml, so regenerate it to pick up added, moved or deleted files.
set -e

if ! command -v xcodegen >/dev/null 2>&1; then
    HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
fi

cd "$CI_PRIMARY_REPOSITORY_PATH"
xcodegen generate
