"""Check the release inputs before signing and bind downloads to the signing job."""

from datetime import datetime, timezone
import hashlib
from pathlib import Path
import plistlib
import re
import sys


BUNDLE = "org.gaiaframework.CodePilot"


def validate_version(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version, re.ASCII):
        raise ValueError("Expected a stable marketing version.")


def profile_uuid(profile, team):
    entitlements = profile["Entitlements"]
    identifier = entitlements["com.apple.application-identifier"]
    if (profile["TeamIdentifier"] != [team]
            or not re.fullmatch(r"[A-Z0-9]{10}", team)
            or identifier not in [f"{prefix}.{BUNDLE}" for prefix in profile["ApplicationIdentifierPrefix"]]
            or profile.get("ProvisionsAllDevices") is not True
            or entitlements.get("com.apple.security.get-task-allow")
            or profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc)):
        raise ValueError("Expected an unexpired Developer ID profile for the app and signing team.")
    uuid = profile["UUID"]
    if not re.fullmatch(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}", uuid):
        raise ValueError("Invalid provisioning profile UUID.")
    return uuid


def validate_app(info, version, build):
    validate_version(version)
    if not re.fullmatch(r"[1-9]\d*", build, re.ASCII):
        raise ValueError("Expected a positive build number.")
    expected = {
        "CFBundleIdentifier": BUNDLE,
        "CFBundleShortVersionString": version,
        "CFBundleVersion": build,
        "GAIACodeChromeExtensionID": "gdmfihlgaffpcdicfglppceflbikpmhg",
    }
    if any(info.get(key) != value for key, value in expected.items()):
        raise ValueError("Mac release bundle, version, build or Chrome extension ID mismatch.")


def validate_assets(directory, tag, version, digest):
    validate_version(version)
    if tag != f"apple-v{version}" or not re.fullmatch(r"[0-9a-f]{64}", digest):
        raise ValueError("Release tag or signing job checksum mismatch.")
    package = directory / f"GaiaCode-{version}-macOS.pkg"
    checksum = package.with_suffix(".pkg.sha256")
    if set(directory.iterdir()) != {package, checksum} or any(
            path.is_symlink() or not path.is_file() for path in (package, checksum)):
        raise ValueError("Expected only the regular installer and checksum files.")
    sha = hashlib.sha256()
    with package.open("rb") as stream:
        while block := stream.read(1024 * 1024):
            sha.update(block)
    if not package.stat().st_size or sha.hexdigest() != digest or checksum.read_bytes() != (
            f"{digest}  {package.name}\n".encode()):
        raise ValueError("The downloaded files do not match the approved signing job.")


if __name__ == "__main__":
    mode, path, *args = sys.argv[1:]
    if mode == "assets":
        validate_assets(Path(path), *args)
    elif mode == "profile":
        print(profile_uuid(plistlib.loads(Path(path).read_bytes()), *args))
    elif mode == "app":
        validate_app(plistlib.loads(Path(path).read_bytes()), *args)
    else:
        sys.exit("Expected profile, app or assets.")
