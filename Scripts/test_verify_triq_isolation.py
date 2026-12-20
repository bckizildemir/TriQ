#!/usr/bin/env python3
"""Exercise the verify-triq staging bundle guard without starting a simulator or Firebase."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
GUARD = ROOT / ".claude/skills/verify-triq/scripts/check-staging-bundle.py"
PROJECT = "triq-staging-20261217"
BUNDLE = "app.berke.can.kizildemir.ttb.staging"
PLIST = "GoogleService-Info-Staging.plist"


class StagingBundleTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.app = Path(temporary.name) / "TTB.app"
        self.app.mkdir()
        self.config = {
            "PROJECT_ID": PROJECT,
            "BUNDLE_ID": BUNDLE,
            "GCM_SENDER_ID": "22222",
            "GOOGLE_APP_ID": "1:22222:ios:f00d",
            "API_KEY": "must-not-enter-evidence",
            "STORAGE_BUCKET": f"{PROJECT}.firebasestorage.app",
        }
        self.write("Info.plist", {"CFBundleIdentifier": BUNDLE})
        self.write(PLIST, self.config)
        self.reference = self.app.parent / PLIST
        self.reference.write_bytes((self.app / PLIST).read_bytes())

    def write(self, name, data):
        with (self.app / name).open("wb") as stream:
            plistlib.dump(data, stream, fmt=plistlib.FMT_BINARY)

    def guard(self):
        result = subprocess.run(
            [sys.executable, str(GUARD), str(self.app), str(self.reference)],
            check=False,
            capture_output=True,
            text=True,
        )
        self.assertNotIn(self.config["API_KEY"], result.stderr + result.stdout)
        return result

    def blocked(self, message):
        result = self.guard()
        self.assertEqual(result.returncode, 1, result.stdout + result.stderr)
        self.assertIn(message, result.stderr)

    def test_staging_bundle(self):
        result = self.guard()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), f"staging Firebase: {PROJECT}")

    def test_generic_legacy_config(self):
        self.write("GoogleService-Info.plist", self.config)
        self.blocked("GoogleService-Info.plist")

    def test_production_resource(self):
        self.write("GoogleService-Info-Production.plist", self.config)
        self.blocked("GoogleService-Info-Production.plist")

    def test_production_bundle_id(self):
        self.write("Info.plist", {"CFBundleIdentifier": BUNDLE.removesuffix(".staging")})
        self.blocked("app does not have the pinned TriQ staging bundle identifier")

    def test_wrong_firebase_bundle_id(self):
        self.write(PLIST, self.config | {"BUNDLE_ID": BUNDLE.removesuffix(".staging")})
        self.blocked("Firebase configuration does not match")

    def test_wrong_firebase_project(self):
        for project in ("ttbp-9d652", "triq-staging-placeholder", "triq-other-staging"):
            with self.subTest(project=project):
                self.write(PLIST, self.config | {"PROJECT_ID": project})
                self.blocked("Firebase project must be")

    def test_wrong_bucket(self):
        self.write(PLIST, self.config | {"STORAGE_BUCKET": "other-project.appspot.com"})
        self.blocked("storage bucket")

    def test_different_auth_key(self):
        self.write(PLIST, self.config | {"API_KEY": "another-environment-key"})
        self.blocked("does not match the trusted staging reference")

    def test_reference_cannot_be_bundled_config(self):
        self.reference = self.app / PLIST
        self.blocked("the staging reference must be saved separately")

    def test_missing_reference(self):
        self.reference.unlink()
        self.blocked("missing or not a regular bundle file")

    def test_realtime_database_override(self):
        self.write(PLIST, self.config | {"DATABASE_URL": "https://other-project.invalid"})
        self.blocked("Realtime Database URL")

    def test_conflicting_sender(self):
        self.write(PLIST, self.config | {"GCM_SENDER_ID": "11111"})
        self.blocked("app and sender identifiers")

    def test_missing_or_broken_config(self):
        (self.app / PLIST).unlink()
        self.blocked("missing or not a regular bundle file")
        (self.app / PLIST).write_text("must-not-enter-evidence")
        self.blocked("could not be read as a plist")

    def test_localized_production_config(self):
        (self.app / "en.lproj").mkdir()
        with (self.app / "en.lproj/GoogleService-Info.plist").open("wb") as stream:
            plistlib.dump({**self.config, "PROJECT_ID": "ttbp-9d652"}, stream)
        self.blocked("another Firebase config")

    def test_renamed_production_config(self):
        with (self.app / "Prod.plist").open("wb") as stream:
            plistlib.dump({**self.config, "PROJECT_ID": "ttbp-9d652"}, stream)
        self.blocked("non-staging Firebase config")

    def test_unrelated_plist_is_allowed(self):
        (self.app / "Base.lproj").mkdir()
        with (self.app / "Base.lproj/Settings.plist").open("wb") as stream:
            plistlib.dump({"Key": "value"}, stream)
        result = self.guard()
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_disallowed_symlink(self):
        (self.app / PLIST).rename(self.app / "elsewhere.plist")
        (self.app / PLIST).symlink_to(self.app / "elsewhere.plist")
        self.blocked("missing or not a regular bundle file")


class RecipeTextTests(unittest.TestCase):
    """The skill text must not point a run at production or grant a live-write standing yes."""

    SKILL_DIR = ROOT / ".claude/skills/verify-triq"
    # The production Firebase project, the old production App Check token file, and the
    # wording that once granted standing permission to write to the live project.
    FORBIDDEN = (
        "ttbp-9d652",
        "appcheck-debug-token",
        "standing yes",
        "writes live",
        "Live Firebase",
        "triq.web.app",
    )

    def test_no_production_target_in_skill_text(self):
        hits = []
        for path in sorted(self.SKILL_DIR.rglob("*")):
            if not path.is_file() or path.suffix not in {".md", ".sh", ".py"}:
                continue
            text = path.read_text(encoding="utf-8").lower()
            for needle in self.FORBIDDEN:
                if needle.lower() in text:
                    hits.append(f"{path.relative_to(ROOT)}: {needle}")
        self.assertEqual(hits, [], "verify-triq text still names a production target:\n" + "\n".join(hits))


class FeatureMapTests(unittest.TestCase):
    """Keep the verify-triq feature and change maps from going stale silently."""

    FEATURES = ROOT / ".claude/skills/verify-triq/features"

    def test_every_function_export_is_mapped(self):
        index = (ROOT / "functions/index.js").read_text(encoding="utf-8")
        exports = sorted(set(re.findall(r"^exports\.([A-Za-z0-9_]+)\s*=", index, re.MULTILINE)))
        self.assertTrue(exports, "found no exports in functions/index.js")
        changes = (self.FEATURES / "changes.md").read_text(encoding="utf-8")
        missing = [name for name in exports if f"`{name}`" not in changes]
        self.assertEqual(missing, [], "functions/index.js exports missing from features/changes.md")

    def test_every_named_source_path_exists(self):
        missing = []
        for page in sorted(self.FEATURES.glob("*.md")):
            text = page.read_text(encoding="utf-8")
            for raw in re.findall(r"`((?:TTB|functions|Tests)/[^`\s]+)`", text):
                path = raw.split(":", 1)[0].rstrip("/")
                if "*" in path:
                    found = any(ROOT.glob(path))
                else:
                    found = (ROOT / path).exists()
                if not found:
                    missing.append(f"{page.name}: {raw}")
        self.assertEqual(missing, [], "feature map names paths that no longer exist")


if __name__ == "__main__":
    unittest.main()
