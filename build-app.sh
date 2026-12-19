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
install -m 644 Info.plist "$app/Contents/Info.plist"
# Swift's resource bundle is not a signable Mac bundle. Ship the logo as a
# normal resource so a moved app can draw it without Bundle.module.
rm -rf "$app/Contents/MacOS/InstacleanChat_InstacleanChat.bundle"
rm -rf "$app/Contents/Resources/InstacleanChat_InstacleanChat.bundle"
logo="$bin_path/InstacleanChat_InstacleanChat.bundle/InstacleanLogo.png"
if [[ -f "$logo" ]]; then
    install -m 644 "$logo" "$app/Contents/Resources/InstacleanLogo.png"
fi
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
