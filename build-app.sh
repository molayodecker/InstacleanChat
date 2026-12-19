#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin ]] || ! xcrun --find swift >/dev/null 2>&1; then
    echo "Build on macOS with Xcode 15 or newer selected." >&2
    exit 1
fi

configuration=release
swift build --configuration "$configuration" --product InstacleanChat
bin_path="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/dist/Instaclean Chat.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_path/InstacleanChat" "$app/Contents/MacOS/InstacleanChat"
shopt -s nullglob
for dylib in "$bin_path"/*.dylib; do
    install -m 755 "$dylib" "$app/Contents/MacOS/$(basename "$dylib")"
    codesign --force --sign - "$app/Contents/MacOS/$(basename "$dylib")"
done
install -m 644 Info.plist "$app/Contents/Info.plist"
# Swift's resource bundle is not a signable Mac bundle. Ship the logo as a
# normal resource so a moved app can draw it without Bundle.module.
rm -rf "$app/Contents/MacOS/InstacleanChat_InstacleanChat.bundle"
rm -rf "$app/Contents/Resources/InstacleanChat_InstacleanChat.bundle"
install -m 644 Sources/InstacleanChat/Resources/InstacleanLogo.png "$app/Contents/Resources/InstacleanLogo.png"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
