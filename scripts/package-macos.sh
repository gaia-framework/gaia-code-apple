#!/bin/bash
# Package an exported, signed macOS app. Never import, export or print private keys.
set -euo pipefail
umask 077
if [[ $# != 2 || ${1##*/} != GaiaCode.app || ( $2 != --verify-only && ( $2 != *.pkg || -e $2 || -L $2 ) ) ]]; then
    echo 'Usage: package-macos.sh /path/to/GaiaCode.app {/new/installer.pkg|--verify-only}' >&2
    exit 2
fi
: "${GAIA_TEAM_ID:?Expected Apple Developer team ID}"
app=$1
dest=$2
[[ $(uname -s) == Darwin && -d "$app" && ! -L "$app" ]]
[[ "$GAIA_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]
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
if [[ "$dest" == --verify-only ]]; then
    echo 'Verified Developer ID application. No submission made.'
    exit 0
fi

: "${GAIA_INSTALLER_IDENTITY:?Developer ID Installer identity required}"
: "${GAIA_NOTARY_PROFILE:?Keychain profile required}"
[[ "$GAIA_INSTALLER_IDENTITY" == "Developer ID Installer: "*" ($GAIA_TEAM_ID)" ]]
productbuild --component "$app" /Applications --sign "$GAIA_INSTALLER_IDENTITY" --timestamp "$pkg"
pkgutil --check-signature "$pkg"
xcrun notarytool submit "$pkg" --keychain-profile "$GAIA_NOTARY_PROFILE" --wait --output-format plist > "$work/result.plist"
[[ $(plutil -extract status raw -o - "$work/result.plist") == Accepted ]]
xcrun stapler staple "$pkg"
xcrun stapler validate "$pkg"
spctl --assess --type install -v "$pkg"
# Publish only after verification. Do not overwrite an existing release.
cp -n "$pkg" "$dest"
cmp "$pkg" "$dest"
shasum -a 256 "$dest"
