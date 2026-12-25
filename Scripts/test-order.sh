#!/bin/bash
# Optional WindowServer test. Run in a desktop session while the keyboard is idle.
# The sidebar and editor briefly take keyboard focus. All clicks and drags are local to this test.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d "${TMPDIR:-/tmp}/MinoOrderProbe.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
source Scripts/test-framework.sh
swiftc -swift-version 5 -warnings-as-errors -parse-as-library -D MINO_TEST -D MINO_ORDER_TEST \
    "${sparkle_flags[@]}" \
    Sources/Mino/*.swift Tests/MinoTests/OrderProbe.swift -o "$work/MinoOrderProbe"
cp "$work/MinoOrderProbe" "$work/Cover"
"$work/MinoOrderProbe" open
"$work/MinoOrderProbe" create
"$work/MinoOrderProbe" drop
