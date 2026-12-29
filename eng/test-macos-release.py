"""Release policy tests. Use synthetic metadata, never certificates or an Apple account."""

from datetime import datetime
import hashlib
from pathlib import Path
import runpy
import tempfile
import unittest


policy = runpy.run_path(Path(__file__).with_name("macos-release.py"))


class SigningInputs(unittest.TestCase):
    def test_profile_is_explicit_current_and_bound_to_team(self):
        team = "A123456789"
        profile = {
            "TeamIdentifier": [team],
            "ApplicationIdentifierPrefix": [team],
            "ProvisionsAllDevices": True,
            "ExpirationDate": datetime.max,
            "UUID": "12345678-ABCD-ABCD-ABCD-0123456789AB",
            "Entitlements": {"com.apple.application-identifier": f"{team}.org.gaiaframework.CodePilot"},
        }
        check = policy["profile_uuid"]
        self.assertEqual(check(profile, team), profile["UUID"])
        for key, value in (
            ("TeamIdentifier", ["B123456789"]),
            ("ProvisionsAllDevices", False),
            ("ExpirationDate", datetime.min),
            ("UUID", "../outside"),
            ("Entitlements", {"com.apple.application-identifier": f"{team}.*"}),
            ("Entitlements", {**profile["Entitlements"], "com.apple.security.get-task-allow": True}),
        ):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check({**profile, key: value}, team)

    def test_inspect_actual_bundle(self):
        info = {
            "CFBundleIdentifier": "org.gaiaframework.CodePilot",
            "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "20",
            "GAIACodeChromeExtensionID": "gdmfihlgaffpcdicfglppceflbikpmhg",
        }
        check = policy["validate_app"]
        check(info, "1.0.0", "20")
        for key in info:
            with self.subTest(key=key), self.assertRaises(ValueError):
                check({**info, key: "unexpected"}, "1.0.0", "20")
        for version, build in [("1.0.0-beta", "20"), ("1.0.0", "0"), ("1.０.0", "20"), ("1.0.0", "2０")]:
            candidate = {**info, "CFBundleShortVersionString": version, "CFBundleVersion": build}
            with self.subTest(version=version, build=build), self.assertRaises(ValueError):
                check(candidate, version, build)

    def test_staged_and_published_installer_are_identical(self):
        check = policy["validate_assets"]
        with tempfile.TemporaryDirectory() as temp:
            directory = Path(temp)
            installer = directory / "GaiaCode-1.0.0-macOS.pkg"
            checksum = installer.with_suffix(".pkg.sha256")
            installer.write_bytes(b"fixture")
            digest = hashlib.sha256(installer.read_bytes()).hexdigest()
            receipt = f"{digest}  {installer.name}\n".encode()
            checksum.write_bytes(receipt)
            inputs = (directory, "apple-v1.0.0", "1.0.0", digest)
            check(*inputs)
            with self.assertRaises(ValueError):
                check(directory, "apple-v2.0.0", "1.0.0", digest)
            extra = directory / "unwanted.txt"
            extra.touch()
            with self.assertRaises(ValueError):
                check(*inputs)
            extra.unlink()
            checksum.write_bytes(b"invalid")
            with self.assertRaises(ValueError):
                check(*inputs)
            checksum.write_bytes(receipt)
            installer.write_bytes(b"changed")
            with self.assertRaises(ValueError):
                check(*inputs)


if __name__ == "__main__":
    unittest.main()
