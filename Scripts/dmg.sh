#!/bin/bash
# Build a read-only Finder installer without touching Finder preferences.
set -euo pipefail
fail() { echo "DMG 打包失败：$*" >&2; exit 1; }
[[ $# == 2 ]] || fail "用法：./Scripts/dmg.sh Mino.app output/Mino-版本号.dmg"
app="$(cd "$1" && pwd -P)"
[[ "$2" == *.dmg ]] || fail "输出文件须以 .dmg 结尾。"
mkdir -p "$(dirname "$2")"
out="$(cd "$(dirname "$2")" && pwd -P)/$(basename "$2")"
[[ ! -d "$out" && ! -L "$out" ]] || fail "请选择普通文件作为输出。"
cd "$(dirname "$0")/.."
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && -x "$app/Contents/MacOS/Mino" ]] || fail "请选择完整的 Mino.app。"
codesign --verify --deep --strict "$app"
mkdir -p .build
work="$(mktemp -d "$PWD/.build/Installer.XXXXXXXX")"
mount="$work/volume"
mounted=false
cleanup() {
    # Never remove a directory tree if a volume could still be mounted there.
    if $mounted; then
        hdiutil detach -quiet "$mount" || { echo "请弹出 $mount 后再清理 $work" >&2; return; }
    fi
    rm -rf "$work"
}
trap cleanup EXIT
attach_image() {
    hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$@"
    mounted=true
}
eject_image() {
    hdiutil detach -quiet "$mount"
    mounted=false
}
swiftc -parse-as-library Scripts/InstallerArt.swift Sources/Mino/{Model,Checklist,IslandCat,IslandPixelCat}.swift -o "$work/paint"
"$work/paint" "$work"
tiffutil -cathidpicheck "$work/mino.png" "$work/mino@2x.png" -out "$work/mino.tiff"
# Use the same application as the Sparkle ZIP. Preserve frameworks and signatures.
app_kb="$(du -sk "$app" | cut -f1)"
hdiutil create -quiet -nospotlight -size "$((app_kb + 32768))k" -fs HFS+ -volname "Mino $version" "$work/rw.dmg"
attach_image "$work/rw.dmg"
ditto "$app" "$mount/Mino.app"
ln -s /Applications "$mount/Applications"
mkdir "$mount/.background"
cp "$work/mino.tiff" "$mount/.background/mino.tiff"
cp "$app/Contents/Resources/Mino.icns" "$mount/.VolumeIcon.icns"
SetFile -a C "$mount"
./Scripts/dmg-layout.py "$mount"
eject_image

hdiutil convert -quiet "$work/rw.dmg" -format UDZO -imagekey zlib-level=9 -o "$work/Mino.dmg"
hdiutil verify -quiet "$work/Mino.dmg"
attach_image -readonly "$work/Mino.dmg"
[[ "$(readlink "$mount/Applications")" == /Applications && -s "$mount/.DS_Store" && -s "$mount/.background/mino.tiff" ]] || fail "布局或应用程序链接缺失。"
codesign --verify --deep --strict "$mount/Mino.app"
git diff --no-index --quiet -- "$app" "$mount/Mino.app" || fail "映像内的应用与输入不一致。"
eject_image
mv -f "$work/Mino.dmg" "$out"
echo "DMG 已校验：$out"
