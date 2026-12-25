#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
source Scripts/test-framework.sh
swiftc -swift-version 5 -warnings-as-errors -parse-as-library -D MINO_TEST \
    "${sparkle_flags[@]}" \
    Sources/Mino/*.swift Tests/MinoTests/*.swift -o .build/MinoTests
.build/MinoTests
