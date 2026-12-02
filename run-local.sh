#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin ]] || ! xcrun --find swift >/dev/null 2>&1; then
    echo "Run on macOS with Xcode 15 or newer selected." >&2
    exit 1
fi

# `open` drops the environment. Exec the binary so this value reaches the process.
export MITHRIL_BASE_URL="${MITHRIL_BASE_URL:-http://127.0.0.1:4000}"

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
rm -rf "$app/Contents/MacOS/"*.bundle
mkdir -p "$app/Contents/MacOS"
install -m 755 "$bin_path/InstacleanChat" "$app/Contents/MacOS/InstacleanChat"
install -m 644 Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"
# Launch Services has to open the bundle. `open --env` keeps MITHRIL_BASE_URL, which a
# plain exec of the binary does not register well enough for the Google sign-in sheet.
open_args=(--env "MITHRIL_BASE_URL=$MITHRIL_BASE_URL")
if [[ -n "${TWILIO_ACCOUNT_SID:-}" && -n "${TWILIO_AUTH_TOKEN:-}" ]]; then
    open_args+=(--env "TWILIO_ACCOUNT_SID=$TWILIO_ACCOUNT_SID" --env "TWILIO_AUTH_TOKEN=$TWILIO_AUTH_TOKEN")
else
    echo "Twilio credentials were not found, so the WhatsApp numbers cannot be loaded." >&2
fi
open "${open_args[@]}" "$app"
