#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
swiftc -swift-version 5 -O Rebuild/Sources/PanoGuide.swift Rebuild/Sources/PanoStitcher.swift Tests/PanoGuideTests.swift -o "$tmpdir/guide"
"$tmpdir/guide"
