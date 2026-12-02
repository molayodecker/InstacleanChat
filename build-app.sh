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
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin_path/InstacleanChat" "$app/Contents/MacOS/InstacleanChat"
install -m 644 Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "$app"
