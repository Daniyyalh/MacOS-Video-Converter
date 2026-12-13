#!/bin/zsh
set -eu
cd "${0:A:h:h}"
mkdir -p build
swiftc -swift-version 6 -target "$(uname -m)-apple-macosx15.0" Sources/VideoTools.swift Sources/SplitEngine.swift Tests/SmokeTests.swift -o build/SmokeTests
build/SmokeTests "$@"
