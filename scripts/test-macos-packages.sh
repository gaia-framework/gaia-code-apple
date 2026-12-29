#!/bin/bash
# Test signed productbuild payloads on a disposable volume, without installing them.
set -euo pipefail
umask 077
[[ $(uname -s) == Darwin && "$EUID" != 0 && $# == 2 ]] || exit 64
: "${GAIA_TEAM_ID:?Expected Developer ID team}"
root=$(cd "$(dirname "$0")" && pwd -P)
work=$(mktemp -d "${TMPDIR:-/tmp}/gaia-code-lifecycle.XXXXXXXX")
work=$(cd "$work" && pwd -P)
volume="$work/volume"
mkdir "$volume"
cleanup() {
    if mount | grep -Fq " on $volume ("; then
        diskutil eject "$volume" || return 1
    fi
    rmdir "$volume" || return 1
    rm -rf -- "$work"
}
trap cleanup EXIT
hdiutil create -quiet -size 1g -type SPARSE -fs APFS -volname GAIA-Code-Test "$work/scratch.sparseimage"
hdiutil attach -quiet -nobrowse -mountpoint "$volume" "$work/scratch.sparseimage"
diskutil info -plist "$volume" | plutil -extract MountPoint raw - | grep -Fxq "$volume"
mkdir "$volume/Applications"
app="$volume/Applications/GaiaCode.app"
uuidgen > "$work/state"
cp "$work/state" "$volume/retained"
cp "$work/state" "$volume/Applications/LocalAgent.fixture"

verify() {
    local expected="$1" mode="$2"
    bash "$root/package-macos.sh" "$app" "$mode" || return 1
    [[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" == "$expected" ]] || return 1
}

for i in 1 2; do
    package="${!i}"
    xcrun stapler validate "$package"
    spctl --assess --type install -v "$package"
    pkgutil --check-signature "$package" | grep -F "Developer ID Installer: " | grep -F "($GAIA_TEAM_ID)"
    (umask 022 && pkgutil --expand-full "$package" "$work/$i")
    component="$work/$i/org.gaiaframework.CodePilot.pkg"
    payload="$component/Payload/GaiaCode.app"
    mode=--verify-payload
    if [[ $i == 1 ]]; then mode=--verify-previous-payload; fi
    bash "$root/package-macos.sh" "$payload" "$mode"
    info="$payload/Contents/Info.plist"
    build=$(plutil -extract CFBundleVersion raw "$info")
    version=$(plutil -extract CFBundleShortVersionString raw "$info")
    [[ "$build" =~ ^[1-9][0-9]{0,8}$ ]] || exit 1
    [[ "$(xmllint --xpath 'string(/pkg-info/@version)' "$component/PackageInfo")" == "$version" ]] || exit 1
    [[ "$(xmllint --xpath 'string(/pkg-info/@install-location)' "$component/PackageInfo")" == /Applications ]] || exit 1
    if [[ $i == 1 ]]; then
        original=$build
        previous=$version
    else
        [[ $build -gt $original && "$previous" != "$version" ]] || exit 1
        [[ "$(printf '%s\n' "$previous" "$version" | sort -V | tail -1)" == "$version" ]] || exit 1
        mv "$app" "$volume/previous"
    fi
    ditto "$payload" "$app"
    verify "$build" "$mode"
    echo "PASS signed APFS payload $version ($build)"
done
if verify "$original" --verify-payload; then
    echo 'Expected failed health check for the previous build number' >&2
    exit 1
fi
mv "$app" "$volume/rejected"
mv "$volume/previous" "$app"
verify "$original" --verify-previous-payload
mv "$app" "$volume/removed"
[[ ! -e "$app" ]] || exit 1
cmp "$work/state" "$volume/retained"
cmp "$work/state" "$volume/Applications/LocalAgent.fixture"
echo 'PASS signed payload rollback, removal and sibling data retention'
