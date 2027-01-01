import json
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
FILES = (
    ".firebaserc",
    "TTB.xcodeproj/project.pbxproj",
    "Config/Firebase/GoogleService-Info-Staging.example.plist",
    "Config/Firebase/GoogleService-Info-Production.example.plist",
    "TTB/TTB-Staging.entitlements",
    "TTB/Secrets.xcconfig.template",
    "Scripts/check_firebase_environment.py",
)
# Made-up stand-ins for the local files, which git does not hold.
STAGING_PLIST = "TTB/GoogleService-Info-Staging.plist"
PRODUCTION_PLIST = "TTB/GoogleService-Info-Production.plist"
FAKE_KEY = "fixture-staging-key"


class FirebaseWiringTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for rel in FILES:
            target = self.root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, target)

    def local_files(self):
        app_id = next(
            line.split("=")[1].strip() for line in (self.root / FILES[5]).read_text().splitlines()
            if line.startswith("TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID")
        )
        for target, example, values in (
            (STAGING_PLIST, FILES[2], {"PROJECT_ID": "triq-staging-20261217",
                                       "STORAGE_BUCKET": "triq-staging-20261217.firebasestorage.app",
                                       "GOOGLE_APP_ID": app_id, "API_KEY": FAKE_KEY}),
            (PRODUCTION_PLIST, FILES[3], {"PROJECT_ID": "ttbp-9d652", "API_KEY": "fixture-prod-key"}),
        ):
            cfg = plistlib.loads((self.root / example).read_bytes()) | values
            (self.root / target).write_bytes(plistlib.dumps(cfg))
        (self.root / "TTB/Secrets.xcconfig").write_text(f"TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY = {FAKE_KEY}\n")

    def edit_plist(self, rel, **values):
        target = self.root / rel
        target.write_bytes(plistlib.dumps(plistlib.loads(target.read_bytes()) | values))

    def run_guard(self, expected, text=None):
        result = subprocess.run(
            [sys.executable, "-I", str(self.root / FILES[-1])], text=True, capture_output=True
        )
        self.assertEqual(result.returncode, expected, result.stdout + result.stderr)
        if text is not None:
            self.assertIn(text, result.stderr)

    def test_checked_in_build_wiring(self):
        self.run_guard(0)

    def test_legacy_production_default_is_refused(self):
        target = self.root / ".firebaserc"
        cfg = json.loads(target.read_text())
        cfg["projects"]["default"] = cfg["projects"]["prod"]
        target.write_text(json.dumps(cfg))
        self.run_guard(1, "without a default")

    def test_staging_alias_cannot_point_to_prod(self):
        target = self.root / ".firebaserc"
        cfg = json.loads(target.read_text())
        cfg["projects"]["staging"] = cfg["projects"]["prod"]
        target.write_text(json.dumps(cfg))
        self.run_guard(1, "pinned prod and staging aliases")

    def test_debug_cannot_embed_prod_plist(self):
        target = self.root / FILES[1]
        target.write_text(target.read_text().replace(
            'EXCLUDED_SOURCE_FILE_NAMES = "GoogleService-Info-Production.plist";',
            'EXCLUDED_SOURCE_FILE_NAMES = "GoogleService-Info-Staging.plist";', 1
        ))
        self.run_guard(1, "Debug bundle, plist exclusion")

    def test_debug_cannot_register_prod_links(self):
        target = self.root / FILES[4]
        cfg = plistlib.loads(target.read_bytes())
        cfg["com.apple.developer.associated-domains"].append("applinks:triq.web.app")
        target.write_bytes(plistlib.dumps(cfg))
        self.run_guard(1, "must not register production links")

    def test_local_files_that_match_pass(self):
        self.local_files()
        self.run_guard(0)

    def test_placeholder_copies_pass(self):
        shutil.copyfile(self.root / FILES[2], self.root / STAGING_PLIST)
        shutil.copyfile(self.root / FILES[3], self.root / PRODUCTION_PLIST)
        self.run_guard(0)

    def test_debug_rejects_prod_storage_bucket(self):
        self.local_files()
        self.edit_plist(STAGING_PLIST, STORAGE_BUCKET="ttbp-9d652.firebasestorage.app")
        self.run_guard(1, "non-staging Storage bucket")

    def test_a_staging_plist_of_production_is_refused(self):
        self.local_files()
        shutil.copyfile(self.root / PRODUCTION_PLIST, self.root / STAGING_PLIST)
        self.run_guard(1, "pinned staging project")

    def test_a_production_plist_of_staging_is_refused(self):
        self.local_files()
        shutil.copyfile(self.root / STAGING_PLIST, self.root / PRODUCTION_PLIST)
        self.run_guard(1, "production project and app")

    def test_staging_plist_must_match_the_pinned_registration(self):
        self.local_files()
        for key, text in (("API_KEY", "Secrets.xcconfig"), ("GOOGLE_APP_ID", "APP_ID does not match")):
            with self.subTest(key=key):
                original = (self.root / STAGING_PLIST).read_bytes()
                self.edit_plist(STAGING_PLIST, **{key: "another-registration"})
                self.run_guard(1, text)
                (self.root / STAGING_PLIST).write_bytes(original)

    def test_real_staging_plist_without_secrets_is_refused(self):
        self.local_files()
        (self.root / "TTB/Secrets.xcconfig").unlink()
        self.run_guard(1, "local-config.sh")

    def test_an_example_with_a_key_is_refused(self):
        self.edit_plist(FILES[2], API_KEY="something-real")
        self.run_guard(1, "keyless placeholder")

    def test_a_template_with_a_key_is_refused(self):
        target = self.root / FILES[5]
        target.write_text(target.read_text().replace("= A-PLACEHOLDER", "= something-real"))
        self.run_guard(1, "placeholder API key")

    def test_the_release_build_phase_cannot_be_removed(self):
        target = self.root / FILES[1]
        target.write_text("".join(
            line for line in target.read_text().splitlines(True)
            if not line.strip().endswith("/* Check Release Firebase config */,")
        ))
        self.run_guard(1, "build phase")


if __name__ == "__main__":
    unittest.main()
