#!/bin/bash
# Build both Apple platforms in isolated DerivedData. No signing account needed.
set -euo pipefail

if [[ $# != 2 || ! $1 =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! $2 =~ ^[1-9][0-9]*$ ]]; then
    echo 'Usage: bash scripts/verify-apple.sh 0.1.0 1' >&2
    exit 2
fi

cd "$(dirname "$0")/.."
version=$1
build=$2
results="${GAIA_APPLE_RESULTS:-$(mktemp -d)}"
mkdir -p "$results"
echo "Apple results in $results"

if [[ ! -f ../ios/Package.swift ]]; then
    echo 'Check out the SDK listed in SDK_REVISION at ../ios first.' >&2
    exit 1
fi

args=(-project GaiaCode.xcodeproj -scheme GaiaCode
      "MARKETING_VERSION=$version" "CURRENT_PROJECT_VERSION=$build")

check_plist() {
    local file=$1
    python3 eng/macos-release.py app "$file" "$version" "$build"
    if [[ "$file" == */Contents/Info.plist ]]; then
        [[ $(plutil -extract CFBundleIconFile raw "$file") == AppIcon ]]
        [[ -s "$(dirname "$file")/Resources/AppIcon.icns" ]]
    else
        for key in CFBundleIcons 'CFBundleIcons~ipad'; do
            [[ $(plutil -extract "$key.CFBundlePrimaryIcon.CFBundleIconName" raw "$file") == AppIcon ]]
        done
    fi
    echo "Verified version, build, Chrome Store ID and app icons in $file."
}

xcodebuild -version
xcodebuild "${args[@]}" -destination 'platform=macOS' -configuration Release \
    -derivedDataPath "$results/mac" CODE_SIGNING_ALLOWED=NO build analyze \
    | tee "$results/mac.log"
check_plist "$results/mac/Build/Products/Release/GaiaCode.app/Contents/Info.plist"

# Pick an installed simulator runtime supported by both the app and Xcode.
sdk=$(xcrun --sdk iphonesimulator --show-sdk-version)
simulator=$(xcrun simctl list devices available -j | python3 -c '
import json, re, sys
sdk = tuple(map(int, sys.argv[1].split(".")[:2]))
phones = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"\.iOS-(\d+)-(\d+)", runtime)
    if match:
        version = tuple(map(int, match.groups()))
        if (18, 6) <= version <= sdk:
            # A dedicated test phone can be renamed. Match its hardware type.
            phones.extend((version, d["udid"]) for d in devices
                          if "iPhone" in d.get("deviceTypeIdentifier", d["name"])
                          and (not sys.argv[2] or d["udid"] == sys.argv[2]))
if not phones:
    sys.exit("Install a compatible iPhone simulator runtime in Xcode Settings.")
print(max(phones)[1])
' "$sdk" "${SIMULATOR_ID:-}")

ios=(-destination "platform=iOS Simulator,id=$simulator" -derivedDataPath "$results/ios" CODE_SIGN_IDENTITY=-)
xcodebuild "${args[@]}" "${ios[@]}" -configuration Debug \
    -parallel-testing-enabled NO -resultBundlePath "$results/Tests.xcresult" \
    -only-testing:GaiaCodeTests \
    -only-testing:GaiaCodeUITests/SharedBrowserUITests/testChromeSetupRefreshOnlyDiscoversDestinations \
    test | tee "$results/tests.log"
xcodebuild "${args[@]}" "${ios[@]}" -configuration Release build | tee "$results/ios.log"
check_plist "$results/ios/Build/Products/Release-iphonesimulator/GaiaCode.app/Info.plist"
