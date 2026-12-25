#!/bin/bash
# Publish only a signed feed and ZIP to the binary-only repository. Never push this checkout.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "发布中止：$*" >&2; exit 1; }
usage() {
    echo "用法：./Scripts/release.sh [--dry-run | --confirm] [版本号] [--notes 更新说明.md]"
    echo "不加 --dry-run 会公开发布。未指定版本号时，首发使用项目版本，以后默认递增末位。"
}
dry=false
confirm=false
version=""
notes=""
while (( $# )); do
    case "$1" in
        --dry-run) dry=true ;;
        --confirm) confirm=true ;;
        --notes) shift; notes="${1:?请指定更新说明文件}" ;;
        -h|--help) usage; exit 0 ;;
        -*) usage; exit 1 ;;
        *) [[ -z "$version" ]] || fail "只能指定一个版本。"; version="$1" ;;
    esac
    shift
done

repo=tyuer11/Mino-Releases
url="https://github.com/$repo/releases"
plist=Resources/Info.plist
tools="$PWD/.build/artifacts/sparkle/Sparkle/bin"
value() { plutil -extract "$1" raw "$plist"; }
account="$(value CFBundleIdentifier)"
[[ "$(value SUFeedURL)" == "$url/latest/download/appcast.xml" ]] || fail "应用更新地址与发布仓库不一致。"
[[ "$(uname -m)" == arm64 ]] || fail "当前发布通道只分发 Apple Silicon 版本，请在原生 arm64 终端中运行。"
local_version="$(value CFBundleShortVersionString)"
build="$(value CFBundleVersion)"
valid_version() { [[ "$1" =~ ^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]{0,3})$ ]]; }
version_code() { awk -F. '{printf "%.0f\n", ($1 * 10000 + $2) * 10000 + $3}' <<<"$1"; }
valid_version "$local_version" && [[ "$build" =~ ^[1-9][0-9]*$ ]] || fail "请检查 Info.plist 中的版本号。"
if [[ -n "$version" ]]; then valid_version "$version" || fail "请用 1.3.0 格式的版本号。"; fi

mkdir -p .build
work="$(mktemp -d "$PWD/.build/Release.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
assets="$work/assets"
mkdir "$assets"
swift package resolve
key="$("$tools/generate_keys" --account "$account" -p)" || fail "钥匙串中没有 Mino 原签名密钥，请先从备份恢复。"
[[ "$key" == "$(value SUPublicEDKey)" ]] || fail "签名密钥与应用公钥不匹配，请恢复原密钥。"
verify() { "$tools/sign_update" --account "$account" --verify "$@"; }
xml() { xmllint --nonet --xpath "string($2)" "$1"; }
latest_tag() {
    gh release list --repo "$repo" --exclude-pre-releases --exclude-drafts --limit 1 \
        --json tagName --jq '.[0].tagName // ""'
}

command -v gh >/dev/null || fail "请安装 GitHub CLI 并运行 gh auth login。"
[[ "$(gh api "repos/$repo" --jq '.visibility')" == public ]] || fail "请检查公开仓库和 GitHub 登录状态。"
previous="$(latest_tag)"

suggested="$local_version"
if [[ -n "$previous" ]]; then
    prior="${previous#v}"
    valid_version "$prior" && [[ "$previous" == "v$prior" ]] || fail "上个发布标签格式异常：$previous"
    [[ "$(gh release view --repo "$repo" --json tagName --jq .tagName)" == "$previous" ]] || fail "请先检查 GitHub 最新正式版标记。"
    gh release download "$previous" --repo "$repo" --pattern appcast.xml --dir "$work"
    verify "$work/appcast.xml"
    old_build="$(xml "$work/appcast.xml" '/rss/channel/item[1]/*[local-name()="version"]')"
    [[ "$old_build" =~ ^[1-9][0-9]*$ ]] || fail "上个版本缺少有效构建号。"
    [[ "$(xml "$work/appcast.xml" '/rss/channel/item[1]/*[local-name()="shortVersionString"]')" == "$prior" ]] || fail "上次发布的标签与清单不符。"
    if (( $(version_code "$prior") >= $(version_code "$local_version") )); then
        suggested="${prior%.*}.$((${prior##*.} + 1))"
    fi
fi
version="${version:-$suggested}"
valid_version "$version" || fail "请手动指定下一个版本号。"
(( $(version_code "$version") >= $(version_code "$local_version") )) || fail "不能回退到低于本地的版本。"
if [[ "$version" != "$local_version" ]]; then build=$((build + 1)); fi
if [[ -n "$previous" ]]; then
    (( $(version_code "$version") > $(version_code "$prior") )) || fail "版本必须高于 ${prior}。"
    if (( build <= old_build )); then build=$((old_build + 1)); fi
fi

tag="v$version"
name="Mino-$version"
if [[ -z "$notes" && -f "ReleaseNotes/$version.md" ]]; then notes="ReleaseNotes/$version.md"; fi
if [[ -n "$notes" ]]; then
    [[ -s "$notes" ]] || fail "找不到更新说明或文件为空：$notes"
    cp "$notes" "$assets/$name.md"
else
    printf 'Mino %s 已发布，可在「设置 → 软件更新」中安装。\n' "$version" > "$assets/$name.md"
fi

echo "Mino ${version}（构建 ${build}） · Apple Silicon · macOS 14+"
cat "$assets/$name.md"
if $confirm && ! $dry; then
    echo
    echo "将向 $url 公开发布安装包和以上说明。"
    read -r -p "按回车发布，输入其他内容后回车取消：" reply
    [[ -z "$reply" ]] || { echo "已取消。"; exit 0; }
fi

# Do not touch the running app or change the checkout if packaging or upload fails.
cp "$plist" "$work/Info.plist"
plutil -replace CFBundleShortVersionString -string "$version" "$work/Info.plist"
plutil -replace CFBundleVersion -string "$build" "$work/Info.plist"
MINO_INFO_PLIST="$work/Info.plist" MINO_OUTPUT_DIR="$work" ./Scripts/build.sh
zip="$assets/$name.zip"
feed="$assets/appcast.xml"
ditto -c -k --sequesterRsrc --keepParent "$work/Mino.app" "$zip"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --embed-release-notes \
    --download-url-prefix "$url/download/$tag/" "$assets"
verify "$feed"
[[ "$(xml "$feed" '/rss/channel/*[local-name()="bundleIdentifier"]')" == "$account" ]] || fail "应用标识不匹配。"
[[ "$(xml "$feed" '/rss/channel/item/*[local-name()="version"]')" == "$build" ]] || fail "构建号不匹配。"
[[ "$(xml "$feed" '/rss/channel/item/enclosure/@url')" == "$url/download/$tag/$name.zip" ]] || fail "下载链接不匹配。"
verify "$zip" "$(xml "$feed" '/rss/channel/item/enclosure/@*[local-name()="edSignature"]')"

if $dry; then
    out="$PWD/output/preview/$tag"
    mkdir -p "$out"
    cp "$zip" "$feed" "$out/"
    echo "本机预演成功，未发布。文件位于 $out"
    exit 0
fi
rechecked="$(latest_tag)"
[[ "$rechecked" == "$previous" ]] || fail "打包时有人发布了新版本，请重新运行。"
gh release create "$tag" "$zip" "$feed" --repo "$repo" --latest \
    --title "Mino $version" --notes-file "$assets/$name.md"
cp "$work/Info.plist" "$plist"
echo "已发布 $url/tag/$tag"
if curl -fsSL --proto '=https' --retry 2 --max-time 45 "$(value SUFeedURL)" -o "$work/public.xml" &&
   cmp -s "$feed" "$work/public.xml"; then
    echo "已确认公开更新地址返回本次签名清单。"
else
    echo "版本已发布，暂未确认公开更新地址。请稍后检查 GitHub 最新正式版，无需重复发布。" >&2
fi
