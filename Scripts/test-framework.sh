# The standalone test binaries are compiled by swiftc, outside SwiftPM.
swift package resolve
frameworks="$PWD/.build/artifacts/sparkle/Sparkle/Sparkle.xcframework/macos-arm64_x86_64"
sparkle_flags=(-F "$frameworks" -Xlinker -rpath -Xlinker "$frameworks")
