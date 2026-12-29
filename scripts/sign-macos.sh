#!/bin/bash
# Only for the protected signing job on an ephemeral GitHub-hosted Mac.
set -euo pipefail
umask 077

if [[ $# != 2 || ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! $2 =~ ^[1-9][0-9]*$ ||
      $2 != "${GITHUB_RUN_NUMBER:-}" || "${GITHUB_REPOSITORY:-}" != gaia-framework/gaia-code-apple ||
      "${GITHUB_REF:-}" != refs/heads/main || "${RUNNER_ENVIRONMENT:-}" != github-hosted ||
      "${RUNNER_OS:-}" != macOS || "${GITHUB_EVENT_NAME:-}" != pull_request ]]; then
    echo "Expected an approved macOS release job for main." >&2
    exit 2
fi

: "${GAIA_TEAM_ID:?Missing team}" "${GAIA_INSTALLER_IDENTITY:?Missing installer identity}"
: "${GAIA_MACOS_CERTIFICATES:?Missing certificate bundle}" "${GAIA_MACOS_PASSWORD:?Missing PKCS12 password}"
: "${GAIA_MACOS_PROFILE:?Missing Developer ID profile}" "${GAIA_NOTARY_KEY:?Missing notarization key}"
: "${GAIA_NOTARY_KEY_ID:?Missing key ID}" "${GAIA_NOTARY_ISSUER:?Missing issuer ID}"
: "${RUNNER_TEMP:?Missing runner directory}" "${GITHUB_OUTPUT:?Missing job output file}"
[[ "$GAIA_TEAM_ID" =~ ^[A-Z0-9]{10}$ ]] || exit 2
[[ "$GAIA_INSTALLER_IDENTITY" == "Developer ID Installer: "*" ($GAIA_TEAM_ID)" ]] || exit 2
cd "$(dirname "$0")/.."

work=$(mktemp -d "$RUNNER_TEMP/gaia-sign.XXXXXXXX")
keychain="$work/signing.keychain-db"
profile=""
cleanup() {
    if [[ -n "$profile" ]]; then rm -f "$profile"; fi
    security delete-keychain "$keychain" >/dev/null 2>&1 || true
    rm -rf "$work"
}
trap cleanup EXIT
trap 'exit 1' INT TERM

printf %s "$GAIA_MACOS_CERTIFICATES" | base64 -D > "$work/identities.p12"
printf %s "$GAIA_MACOS_PROFILE" | base64 -D > "$work/app.provisionprofile"
printf %s "$GAIA_NOTARY_KEY" | base64 -D > "$work/notary.p8"
unset GAIA_MACOS_CERTIFICATES GAIA_MACOS_PROFILE GAIA_NOTARY_KEY

security cms -D -i "$work/app.provisionprofile" -o "$work/profile.plist"
uuid=$(python3 eng/macos-release.py profile "$work/profile.plist" "$GAIA_TEAM_ID")
directory="$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
mkdir -p "$directory"
# Claim the exact profile without replacing any other Xcode profile.
ln "$work/app.provisionprofile" "$directory/$uuid.provisionprofile"
profile="$directory/$uuid.provisionprofile"

password=$(openssl rand -hex 32)
security create-keychain -p "$password" "$keychain"
security set-keychain-settings -lut 3600 "$keychain"
security unlock-keychain -p "$password" "$keychain"
security import "$work/identities.p12" -f pkcs12 -P "$GAIA_MACOS_PASSWORD" -k "$keychain" \
    -T /usr/bin/codesign -T /usr/bin/productbuild -T /usr/bin/productsign
unset GAIA_MACOS_PASSWORD
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$password" "$keychain" >/dev/null
unset password
security list-keychains -d user -s "$keychain"
export GAIA_NOTARY_PROFILE=gaia-release GAIA_NOTARY_KEYCHAIN="$keychain"
xcrun notarytool store-credentials "$GAIA_NOTARY_PROFILE" --keychain "$keychain" \
    --key "$work/notary.p8" --key-id "$GAIA_NOTARY_KEY_ID" --issuer "$GAIA_NOTARY_ISSUER"
unset GAIA_NOTARY_KEY_ID GAIA_NOTARY_ISSUER
rm -f "$work/identities.p12" "$work/notary.p8"

xcodebuild -project GaiaCode.xcodeproj -scheme GaiaCode -configuration Release \
    -destination 'generic/platform=macOS' -derivedDataPath "$work/build" \
    MARKETING_VERSION="$1" CURRENT_PROJECT_VERSION="$2" DEVELOPMENT_TEAM="$GAIA_TEAM_ID" \
    CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="Developer ID Application" \
    PROVISIONING_PROFILE_SPECIFIER="$uuid" ENABLE_HARDENED_RUNTIME=YES \
    OTHER_CODE_SIGN_FLAGS=--timestamp ONLY_ACTIVE_ARCH=NO 'ARCHS=arm64 x86_64' build

app="$work/build/Build/Products/Release/GaiaCode.app"
python3 eng/macos-release.py app "$app/Contents/Info.plist" "$1" "$2"
# Some Xcode versions parse the second architecture as another input file.
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/GaiaCode" -verify_arch "$arch"
done
out="$RUNNER_TEMP/macos-release"
mkdir "$out"
package="GaiaCode-$1-macOS.pkg"
bash scripts/package-macos.sh "$app" "$out/$package"
(cd "$out" && shasum -a 256 "$package" > "$package.sha256")
digest=$(cut -d' ' -f1 "$out/$package.sha256")
python3 eng/macos-release.py assets "$out" "apple-v$1" "$1" "$digest"
echo "digest=$digest" >> "$GITHUB_OUTPUT"
