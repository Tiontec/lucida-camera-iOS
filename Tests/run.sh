#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
tmpdir=$(mktemp -d)
trap 'rm -rf "$tmpdir"' EXIT
swiftc -swift-version 5 -O Rebuild/Sources/PanoGuide.swift Rebuild/Sources/PanoStitcher.swift Tests/PanoGuideTests.swift -o "$tmpdir/guide"
"$tmpdir/guide"
swiftc -swift-version 5 Rebuild/Sources/LivePreviewPolicy.swift Rebuild/Sources/StudioProfile.swift Rebuild/Sources/StudioCube.swift Rebuild/Sources/VideoStabilization.swift Rebuild/Sources/PersonalPlan.swift Rebuild/Sources/SettingsRegistry.swift Rebuild/Sources/SettingsData.swift Rebuild/Sources/SharedData.swift Tests/PersonalPlanTests.swift -o "$tmpdir/plans"
"$tmpdir/plans"
swiftc -swift-version 5 Rebuild/Sources/LivePreviewPolicy.swift Rebuild/Sources/StudioProfile.swift Tests/LivePreviewTests.swift -o "$tmpdir/preview"
"$tmpdir/preview"
swiftc -swift-version 5 Rebuild/Sources/ZoomMotion.swift Tests/ZoomMotionTests.swift -o "$tmpdir/zoom"
"$tmpdir/zoom"
swiftc -swift-version 5 Rebuild/Sources/AlbumNavigation.swift Tests/AlbumNavigationTests.swift -o "$tmpdir/album"
"$tmpdir/album"
swiftc -swift-version 5 Rebuild/Sources/NightBalance.swift Tests/NightBalanceTests.swift -o "$tmpdir/night"
"$tmpdir/night"
swiftc -swift-version 5 Rebuild/Sources/CinemaFormatPolicy.swift Tests/CinemaFormatTests.swift -o "$tmpdir/cinema"
"$tmpdir/cinema"
