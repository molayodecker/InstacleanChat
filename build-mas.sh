#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ "$(uname -s)" != Darwin ]] || ! xcrun --find swift >/dev/null 2>&1; then
    echo "Build on macOS with Xcode 15 or newer selected." >&2
    exit 1
fi

profile="${INSTACLEAN_CHAT_MAS_PROFILE:-$PWD/secrets/Instaclean_Chat_Mac_App_Store.provisionprofile}"
app_identity="${INSTACLEAN_CHAT_MAS_APP_IDENTITY:-3rd Party Mac Developer Application: INSTACLEAN, INCORPORATED (82PYANC4C9)}"
installer_identity="${INSTACLEAN_CHAT_MAS_INSTALLER_IDENTITY:-3rd Party Mac Developer Installer: INSTACLEAN, INCORPORATED (82PYANC4C9)}"

if [[ ! -f "$profile" ]]; then
    echo "Missing Mac App Store provisioning profile at $profile" >&2
    exit 1
fi
if [[ ! -f Sources/InstacleanChat/Resources/AppIcon.icns ]]; then
    echo "Missing Sources/InstacleanChat/Resources/AppIcon.icns" >&2
    exit 1
fi

configuration=release
swift build --configuration "$configuration" --product InstacleanChat
bin_path="$(swift build --configuration "$configuration" --show-bin-path)"
app="$PWD/dist/Instaclean Chat.app"
pkg="$PWD/dist/Instaclean Chat.pkg"
rm -rf "$app" "$pkg"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
install -m 755 "$bin_path/InstacleanChat" "$app/Contents/MacOS/InstacleanChat"
shopt -s nullglob
needed_dylibs="$(otool -L "$app/Contents/MacOS/InstacleanChat" | awk '/@rpath\/.*\.dylib/ { sub("@rpath/", "", $1); print $1 }')"
for dylib in "$bin_path"/*.dylib; do
    name="$(basename "$dylib")"
    if printf '%s\n' "$needed_dylibs" | grep -qx "$name"; then
        install -m 755 "$dylib" "$app/Contents/MacOS/$name"
    fi
done
install -m 644 Info.plist "$app/Contents/Info.plist"
printf 'APPL????' > "$app/Contents/PkgInfo"
rm -rf "$app/Contents/MacOS/InstacleanChat_InstacleanChat.bundle"
rm -rf "$app/Contents/Resources/InstacleanChat_InstacleanChat.bundle"
install -m 644 Sources/InstacleanChat/Resources/InstacleanLogo.png "$app/Contents/Resources/InstacleanLogo.png"
install -m 644 Sources/InstacleanChat/Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
if [[ -d "$bin_path/Sentry_SentryObjCInternal.bundle" ]]; then
    rm -rf "$app/Contents/Resources/Sentry_SentryObjCInternal.bundle"
    cp -R "$bin_path/Sentry_SentryObjCInternal.bundle" "$app/Contents/Resources/"
fi
dsymutil "$bin_path/InstacleanChat" -o "$bin_path/InstacleanChat.dSYM"
if command -v sentry >/dev/null 2>&1; then
    sentry debug-files upload --org instaclean-inc --project instaclean-chat --type dsym --wait "$bin_path/InstacleanChat.dSYM" || true
fi
install -m 644 "$profile" "$app/Contents/embedded.provisionprofile"
# App Store rejects packages that still carry the download quarantine flag.
xattr -cr "$app"

sign_item() {
    codesign --force --timestamp --options runtime --entitlements InstacleanChat.mas.entitlements --sign "$app_identity" "$1"
}

for dylib in "$app/Contents/MacOS/"*.dylib; do
    sign_item "$dylib"
done
sign_item "$app"
codesign --verify --strict "$app"
productbuild --component "$app" /Applications --sign "$installer_identity" "$pkg"
pkgutil --check-signature "$pkg"
echo "$pkg"
echo "Signed with $app_identity"
