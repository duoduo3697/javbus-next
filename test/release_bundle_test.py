"""Release metadata regression tests; all IPA contents are fictional fixtures."""

import copy
import json
from pathlib import Path
import plistlib
import subprocess
import sys
import tempfile
import unittest
import zipfile

from tool.release_bundle import BUNDLE_ID, make_source, metadata_from_ipa, validate_source


ROOT = Path(__file__).resolve().parents[1]


class ReleaseBundleTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory(prefix="jnext-release-test-")
        self.addCleanup(self.directory.cleanup)
        self.root = Path(self.directory.name)
        self.ipa = self.root / "jnext-1.2.3-ios-arm64.ipa"
        self.template = json.loads((ROOT / "distribution/altstore-source.template.json").read_text())
        self.info = {
            "CFBundleIdentifier": BUNDLE_ID,
            "CFBundleShortVersionString": "1.2.3",
            "CFBundleVersion": "4",
            "CFBundleSupportedPlatforms": ["iPhoneOS"],
            "MinimumOSVersion": "15.0",
            "NSPhotoLibraryAddUsageDescription": "Save an explicitly selected image.",
        }

    def write_ipa(self, info=None, extra=None):
        with zipfile.ZipFile(self.ipa, "w", zipfile.ZIP_DEFLATED) as archive:
            archive.writestr("Payload/Runner.app/Info.plist", plistlib.dumps(info or self.info))
            archive.writestr("Payload/Runner.app/Runner", b"fictional executable fixture")
            if extra:
                archive.writestr(extra, b"fictional extra entry")
        metadata = metadata_from_ipa(self.ipa)
        metadata["entitlements"] = []
        return metadata

    def source(self, metadata):
        return make_source(self.template, metadata, "2026-01-01T00:00:00Z", "Fixture notes")

    def test_source_uses_exact_ipa_version_size_digest_and_privacy(self):
        metadata = self.write_ipa()
        source = self.source(metadata)
        app = source["apps"][0]
        version = app["versions"][0]
        self.assertEqual(version["version"], "1.2.3")
        self.assertEqual(version["buildVersion"], "4")
        self.assertEqual(version["size"], self.ipa.stat().st_size)
        self.assertEqual(version["sha256"], metadata["sha256"])
        self.assertEqual(app["appPermissions"]["privacy"], metadata["privacy"])
        self.assertEqual(self.template["apps"][0]["versions"], [])
        self.assertNotIn("marketplaceID", app)

    def test_rejects_appledouble_and_unsafe_paths(self):
        for path in ["Payload/._Runner.app", "Payload/Runner.app/._Info.plist", "Payload/../escape"]:
            with self.subTest(path=path), self.assertRaises(ValueError):
                self.write_ipa(extra=path)

    def test_rejects_simulator_and_different_bundle(self):
        for override in [{"CFBundleSupportedPlatforms": ["iPhoneSimulator"]},
                         {"CFBundleIdentifier": "example.fixture.other"}]:
            with self.subTest(override=override), self.assertRaises(ValueError):
                self.write_ipa(info={**self.info, **override})

    def test_new_version_preserves_previous_source_without_mutating_it(self):
        metadata = self.write_ipa()
        previous = self.source(metadata)
        before = copy.deepcopy(previous)
        new = {**metadata, "version": "1.2.4", "buildVersion": "5",
               "file": "jnext-1.2.4-ios-arm64.ipa"}
        source = make_source(self.template, new, "2026-01-02", "Next", previous)
        self.assertEqual(previous, before)
        self.assertEqual(source["apps"][0]["versions"][1:], before["apps"][0]["versions"])

    def test_version_and_build_both_have_to_increase(self):
        metadata = self.write_ipa()
        previous = self.source(metadata)
        for change in [{}, {"buildVersion": "5"},
                       {"version": "1.2.4", "file": "jnext-1.2.4-ios-arm64.ipa"}]:
            with self.subTest(change=change), self.assertRaises(ValueError):
                make_source(self.template, {**metadata, **change}, "2026-01-02", "Next", previous)

    def test_rejects_foreign_authenticated_or_mismatched_asset_urls(self):
        source = self.source(self.write_ipa())
        for url in ["https://example.invalid/app.ipa",
                    "https://token@github.com/duoduo3697/javbus-next/releases/download/v1.2.3/jnext-1.2.3-ios-arm64.ipa",
                    "https://github.com/duoduo3697/javbus-next/releases/download/v1.2.4/jnext-1.2.3-ios-arm64.ipa",
                    "https://github.com/duoduo3697/javbus-next/releases/download/v1.2.3/jnext-1.2.3-ios-arm64.ipa?token=fixture"]:
            candidate = copy.deepcopy(source)
            candidate["apps"][0]["versions"][0]["downloadURL"] = url
            with self.subTest(url=url), self.assertRaises(ValueError):
                validate_source(candidate)

    def test_cli_refuses_metadata_from_a_different_ipa(self):
        metadata = self.write_ipa()
        metadata["sha256"] = "0" * 64
        file = self.root / "metadata.json"
        file.write_text(json.dumps(metadata))
        output = self.root / "source.json"
        result = subprocess.run([
            sys.executable, str(ROOT / "tool/release_bundle.py"), "source",
            "--ipa", str(self.ipa), "--metadata", str(file),
            "--template", str(ROOT / "distribution/altstore-source.template.json"),
            "--date", "2026-01-01", "--notes", "Fixture", "--output", str(output),
        ], capture_output=True, text=True)
        self.assertNotEqual(result.returncode, 0)
        self.assertFalse(output.exists())

    def test_date_matches_altstore_iso8601_formatter(self):
        metadata = self.write_ipa()
        for date in ["2026-01-01", "2026-01-01T12:34:56Z"]:
            make_source(self.template, metadata, date, "Fixture")
        for date in ["2026-01-01T12:34:56.123Z", "2026-01-01T12:34:56", "2026-02-30"]:
            with self.subTest(date=date), self.assertRaises(ValueError):
                make_source(self.template, metadata, date, "Fixture")

    def test_source_identity_and_url_are_stable(self):
        source = self.source(self.write_ipa())
        for key, value in [("identifier", "fixture.other"), ("sourceURL", "https://example.com/fixture")]:
            candidate = copy.deepcopy(source)
            candidate[key] = value
            with self.subTest(key=key), self.assertRaises(ValueError):
                validate_source(candidate)


if __name__ == "__main__":
    unittest.main()
