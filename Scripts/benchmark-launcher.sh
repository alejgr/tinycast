#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
if [ "$#" -gt 1 ]; then
    echo "Usage: $0 [baseline.json]" >&2
    exit 2
fi

derived="$PWD/build/launcher-benchmark"
xcodebuild -project Tinycast.xcodeproj -scheme Tinycast -configuration LauncherBenchmark \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$derived" \
    CODE_SIGN_IDENTITY=- CODE_SIGNING_ALLOWED=YES -quiet build >&2

"$derived/Build/Products/LauncherBenchmark/Tinycast Launcher Benchmark.app/Contents/MacOS/Tinycast Launcher Benchmark" "$@"
