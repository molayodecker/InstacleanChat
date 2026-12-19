#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin ]] || ! xcrun --find swift >/dev/null 2>&1; then
    echo "Run on macOS with Xcode 15 or newer selected." >&2
    exit 1
fi

# The app tries production first and uses the local server when production does not answer.
# Set MITHRIL_BASE_URL before this script to pin one host.
production_base_url="https://api.tryinstaclean.com"
local_base_url="http://127.0.0.1:4000"

# The WhatsApp menu reads Twilio's sender list. The token stays out of the app
# and is only passed into this process when the file is present.
mithril_env="$PWD/../mithril/.env"
if [[ -f "$mithril_env" ]]; then
    while IFS= read -r line || [[ -n "$line" ]]; do
        case "$line" in
            TWILIO_ACCOUNT_SID=*|TWILIO_AUTH_TOKEN=*)
                key="${line%%=*}"
                value="${line#*=}"
                value="${value%\"}"
                value="${value#\"}"
                value="${value%\'}"
                value="${value#\'}"
                if [[ -z "${!key:-}" ]]; then
                    printf -v "$key" '%s' "$value"
                    export "$key"
                fi
                ;;
        esac
    done < "$mithril_env"
fi

swift build --configuration debug --product InstacleanChat
bin_path="$(swift build --configuration debug --show-bin-path)"
app="$PWD/dist/Instaclean Chat.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_path/InstacleanChat" "$app/Contents/MacOS/InstacleanChat"
# HotReloading links @rpath/libSwiftTraceD.dylib. The app's rpath is
# @loader_path, so the dylib has to sit next to the executable or dyld
# aborts at launch.
shopt -s nullglob
for dylib in "$bin_path"/*.dylib; do
    install -m 755 "$dylib" "$app/Contents/MacOS/$(basename "$dylib")"
    codesign --force --sign - "$app/Contents/MacOS/$(basename "$dylib")"
done
install -m 644 Info.plist "$app/Contents/Info.plist"
# Swift's resource bundle is not a signable Mac bundle. Ship the logo as a
# normal resource so the packaged app can draw it.
rm -rf "$app/Contents/MacOS/InstacleanChat_InstacleanChat.bundle"
rm -rf "$app/Contents/Resources/InstacleanChat_InstacleanChat.bundle"
install -m 644 Sources/InstacleanChat/Resources/InstacleanLogo.png "$app/Contents/Resources/InstacleanLogo.png"
codesign --force --sign - "$app"
# Launch Services has to open the bundle. `open --env` keeps variables that a
# plain exec of the binary does not register well enough for the Google sign-in sheet.
open_args=(
    --env "INJECTION_PROJECT_ROOT=$PWD"
    --env "INJECTION_STANDALONE=1"
    --env "INJECTION_DIRECTORIES=$PWD/Sources"
)
if [[ -n "${MITHRIL_BASE_URL:-}" ]]; then
    open_args+=(--env "MITHRIL_BASE_URL=$MITHRIL_BASE_URL")
    echo "Mithril host pinned to $MITHRIL_BASE_URL"
else
    echo "Mithril host: $production_base_url (falls back to $local_base_url)"
fi
if [[ -n "${TWILIO_ACCOUNT_SID:-}" && -n "${TWILIO_AUTH_TOKEN:-}" ]]; then
    open_args+=(--env "TWILIO_ACCOUNT_SID=$TWILIO_ACCOUNT_SID" --env "TWILIO_AUTH_TOKEN=$TWILIO_AUTH_TOKEN")
else
    echo "Twilio credentials were not found. Loading WhatsApp through Mithril." >&2
fi
if [[ -d /Applications/InjectionNext.app ]]; then
    open -g -a InjectionNext
elif [[ -d /Applications/InjectionIII.app ]]; then
    open -g -a InjectionIII
else
    echo "Hot reload needs InjectionNext in /Applications: https://github.com/johnno1962/InjectionNext/releases" >&2
fi
open "${open_args[@]}" "$app"
