#!/bin/bash
# Exercise ad hoc signed updates without Mino data, release keys, or external network access.
set -euo pipefail
cd "$(dirname "$0")/.."
sparkle="$PWD/.build/artifacts/sparkle/Sparkle"
frameworks="$sparkle/Sparkle.xcframework/macos-arm64_x86_64"
[[ -x "$sparkle/bin/generate_appcast" ]] || { echo "Run swift package resolve first." >&2; exit 1; }
work="$(mktemp -d "${TMPDIR:-/tmp}/MinoSparkle.XXXXXXXX")"
app="$work/Mino.app"
bundle="app.mino.smoke.$(uuidgen)"
server=""
cleanup() {
    if [[ -n "$server" ]]; then
        kill "$server" 2>/dev/null || true
        wait "$server" 2>/dev/null || true
    fi
    defaults delete "$bundle" >/dev/null 2>&1 || true
    rm -rf "$work" "$HOME/Library/Caches/$bundle"
}
trap cleanup EXIT
mkdir -p "$work/public" "$app/Contents/MacOS" "$app/Contents/Frameworks"
ditto "$frameworks/Sparkle.framework" "$app/Contents/Frameworks/Sparkle.framework"
swiftc -parse-as-library Tests/UpdateSmoke/main.swift Sources/Mino/UpdateController.swift -F "$frameworks" -framework Sparkle \
    -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/Contents/MacOS/Mino"

/usr/bin/python3 - "$work/public" > "$work/port" 2> "$work/requests" <<'PY' &
import http.server, os, sys
os.chdir(sys.argv[1])
class FeedHandler(http.server.SimpleHTTPRequestHandler):
    def end_headers(self):
        self.send_header("Cache-Control", "no-store, no-cache, must-revalidate")
        super().end_headers()
with http.server.HTTPServer(("127.0.0.1", 0), FeedHandler) as server:
    print(server.server_port, flush=True)
    server.serve_forever()
PY
server=$!
for ((i=0; i<100; ++i)); do
    [[ ! -s "$work/port" ]] || break
    sleep 0.05
done
[[ -s "$work/port" ]] || { echo "Failed to start the local server." >&2; exit 1; }
base="http://127.0.0.1:$(cat "$work/port")/"
read -r private public < <(swift -e '
import CryptoKit
let key = Curve25519.Signing.PrivateKey()
print(key.rawRepresentation.base64EncodedString(), key.publicKey.rawRepresentation.base64EncodedString())')
plist="$app/Contents/Info.plist"
cp Resources/Info.plist "$plist"
plutil -replace CFBundleIdentifier -string "$bundle" "$plist"
plutil -replace SUFeedURL -string "${base}appcast.xml" "$plist"
plutil -replace SUPublicEDKey -string "$public" "$plist"
plutil -replace CFBundleVersion -string 2 "$plist"
plutil -replace CFBundleShortVersionString -string 1.0.1 "$plist"
codesign --force --sign - --timestamp=none "$app"
ditto -c -k --sequesterRsrc --keepParent "$app" "$work/public/Mino.zip"
echo "$private" | CFFIXED_USER_HOME="$work" "$sparkle/bin/generate_appcast" \
    --ed-key-file - --download-url-prefix "$base" "$work/public"
unset private
plutil -replace CFBundleVersion -string 1 "$plist"
plutil -replace CFBundleShortVersionString -string 1.0.0 "$plist"
codesign --force --sign - --timestamp=none "$app"
open -Wng "$app" --args --reminder
if [[ ! -s "$work/result" || "$(cat "$work/result")" != presented ]]; then
    cat "$work/result" >&2 || echo "No result from the reminder check." >&2
    exit 1
fi
[[ "$(grep -c 'GET /appcast.xml' "$work/requests")" -ge 2 ]] || { cat "$work/requests"; echo "Stale update session." >&2; exit 1; }
echo "Mino detected a background update, fetched the latest feed again and presented Sparkle on request."
mv "$work/result" "$work/reminder"
open -ng "$app"
for ((i=0; i<500; ++i)); do
    [[ ! -s "$work/result" ]] || break
    sleep 0.1
done
if [[ ! -s "$work/result" || "$(cat "$work/result")" != relaunched ]]; then
    cat "$work/result" >&2 || echo "No result from the test host." >&2
    exit 1
fi
[[ "$(plutil -extract CFBundleVersion raw "$plist")" == 2 ]]
codesign --verify --deep --strict "$app"
echo "Sparkle verified the signed feed, updated 1.0.0 to 1.0.1, and relaunched."
