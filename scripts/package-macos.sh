#!/bin/bash
# Package an exported, signed macOS app. Never import, export or print private keys.
set -euo pipefail
umask 077
if [[ $# != 2 || ${1##*/} != GaiaCode.app || $2 != *.pkg || -e $2 || -L $2 ]]; then
    echo 'Usage: package-macos.sh /path/to/GaiaCode.app /new/installer.pkg' >&2
    exit 2
fi
: "${GAIA_TEAM_ID:?Expected Apple Developer team ID}"
: "${GAIA_INSTALLER_IDENTITY:?Developer ID Installer identity required}"
: "${GAIA_NOTARY_PROFILE:?Keychain profile required}"
app=$1
dest=$2
[[ $(uname -s) == Darwin && -d "$app" && ! -L "$app" ]]
[[ "$GAIA_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]
[[ "$GAIA_INSTALLER_IDENTITY" == "Developer ID Installer: "*" ($GAIA_TEAM_ID)" ]]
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
codesign -d --entitlements - "$app" > "$work/entitlements.plist"
if [[ -s "$work/entitlements.plist" ]]; then
    plutil -lint "$work/entitlements.plist"
    if [[ $(/usr/libexec/PlistBuddy -c 'Print :com.apple.security.get-task-allow' "$work/entitlements.plist" 2>/dev/null || true) == true ]]; then
        echo 'Refusing a development build with debugging enabled.' >&2
        exit 1
    fi
fi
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
