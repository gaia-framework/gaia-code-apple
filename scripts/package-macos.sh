#!/bin/bash
# Package an exported, signed macOS app. Never import, export or print private keys.
set -euo pipefail
umask 077
if [[ $# != 2 || ${1##*/} != GaiaCode.app || ( $2 != --verify-only && $2 != --verify-payload && $2 != --verify-previous-payload && ( $2 != *.pkg || -e $2 || -L $2 ) ) ]]; then
    echo 'Usage: package-macos.sh /path/to/GaiaCode.app {/new/installer.pkg|--verify-only|--verify-payload|--verify-previous-payload}' >&2
    exit 2
fi
: "${GAIA_TEAM_ID:?Expected Apple Developer team ID}"
app=$1
dest=$2
# macOS Bash 3.2 does not honor errexit for a standalone [[ ... ]] expression.
[[ $(uname -s) == Darwin && -d "$app" && ! -L "$app" ]] || exit 2
[[ "$GAIA_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || exit 2
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
pkg="$work/GaiaCode.pkg"
codesign --verify --deep --strict --verbose=2 "$app"
codesign -dvvv "$app" 2> "$work/signature"
grep -Fxq "TeamIdentifier=$GAIA_TEAM_ID" "$work/signature"
grep -Fxq 'Identifier=org.gaiaframework.CodePilot' "$work/signature"
grep -q '^Authority=Developer ID Application: ' "$work/signature"
grep -q '^Timestamp=' "$work/signature"
grep -Eq '^CodeDirectory .*flags=.*runtime' "$work/signature"
# Newer codesign versions print a diagnostic dictionary by default, not a plist.
codesign -d --entitlements - --xml "$app" > "$work/entitlements.plist"
plutil -lint "$work/entitlements.plist"
for key in app-sandbox network.client files.user-selected.read-only; do
    if [[ $(/usr/libexec/PlistBuddy -c "Print :com.apple.security.$key" "$work/entitlements.plist") != true ]]; then
        echo "Missing required entitlement $key" >&2
        exit 1
    fi
done
if [[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$work/entitlements.plist" 2>/dev/null || true) == true ]]; then
    echo 'Refusing a development build with debugging enabled.' >&2
    exit 1
fi
# Only the upgrade rehearsal can inspect a previously released payload without
# the new draft and voice entitlements. That path always exits before packaging.
if [[ "$dest" != --verify-previous-payload ]]; then
    if [[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.device.audio-input' "$work/entitlements.plist" 2>/dev/null || true) != true ]] ||
        [[ -z $(/usr/libexec/PlistBuddy -c 'Print :NSMicrophoneUsageDescription' "$app/Contents/Info.plist" 2>/dev/null || true) ]]; then
        echo 'Expected microphone permission and its usage description for voice calls.' >&2
        exit 1
    fi
    identity=$(/usr/libexec/PlistBuddy -c 'Print :com.apple.application-identifier' "$work/entitlements.plist")
    group=$(/usr/libexec/PlistBuddy -c 'Print :keychain-access-groups:0' "$work/entitlements.plist")
    if [[ ! -s "$app/Contents/embedded.provisionprofile" || ! "$identity" =~ ^[A-Z0-9]{10}\.org\.gaiaframework\.CodePilot$ || "$identity" != "$group" ]] ||
        /usr/libexec/PlistBuddy -c 'Print :keychain-access-groups:1' "$work/entitlements.plist" &>/dev/null; then
        echo 'Expected a Developer ID profile and only the app’s private Keychain group.' >&2
        exit 1
    fi
fi
if [[ "$dest" == --verify-payload || "$dest" == --verify-previous-payload ]]; then
    # Installer writes root-owned files. The build user can read even a broken payload.
    invalid=$(find "$app" \( -type d ! -perm 0755 -o -type f ! -perm 0644 ! -perm 0755 \) -print)
    if [[ -n "$invalid" || ! -x "$app/Contents/MacOS/GaiaCode" ]]; then
        echo 'Invalid application permissions for a system-wide install.' >&2
        exit 1
    fi
fi
if [[ "$dest" == --verify-only || "$dest" == --verify-payload || "$dest" == --verify-previous-payload ]]; then
    echo 'Verified Developer ID application. No submission made.'
    exit 0
fi

: "${GAIA_INSTALLER_IDENTITY:?Developer ID Installer identity required}"
: "${GAIA_NOTARY_PROFILE:?Keychain profile required}"
[[ "$GAIA_INSTALLER_IDENTITY" == "Developer ID Installer: "*" ($GAIA_TEAM_ID)" ]] || exit 2
# Normalize a private copy only. Keep the enclosing directory and signing output private.
staged="$work/GaiaCode.app"
ditto --noacl "$app" "$staged"
find "$staged" -type d -exec chmod 0755 {} +
find "$staged" -type f -perm -0100 -exec chmod 0755 {} +
find "$staged" -type f ! -perm -0100 -exec chmod 0644 {} +
codesign --verify --deep --strict "$staged"
(
    umask 022
    productbuild --component "$staged" /Applications --sign "$GAIA_INSTALLER_IDENTITY" --timestamp "$pkg"
    pkgutil --expand-full "$pkg" "$work/expanded"
)
bash "$0" "$work/expanded/org.gaiaframework.CodePilot.pkg/Payload/GaiaCode.app" --verify-payload
pkgutil --check-signature "$pkg" > "$work/installer.txt"
grep -Fq "1. $GAIA_INSTALLER_IDENTITY" "$work/installer.txt"
notary=(--keychain-profile "$GAIA_NOTARY_PROFILE")
if [[ -n "${GAIA_NOTARY_KEYCHAIN:-}" ]]; then
    notary+=(--keychain "$GAIA_NOTARY_KEYCHAIN")
fi
xcrun notarytool submit "$pkg" "${notary[@]}" --wait --output-format plist > "$work/result.plist"
if [[ $(plutil -extract status raw -o - "$work/result.plist") != Accepted ]]; then
    echo 'Apple did not accept this installer for notarization.' >&2
    exit 1
fi
xcrun stapler staple "$pkg"
xcrun stapler validate "$pkg"
spctl --assess --type install -v "$pkg"
# Publish only after verification. Do not overwrite an existing release.
cp -n "$pkg" "$dest"
cmp "$pkg" "$dest"
shasum -a 256 "$dest"
