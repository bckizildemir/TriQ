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
    "TTB/GoogleService-Info-Staging.plist",
    "TTB/GoogleService-Info-Production.plist",
    "TTB/TTB-Staging.entitlements",
    "Scripts/check_firebase_environment.py",
)


class FirebaseWiringTests(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for rel in FILES:
            target = self.root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(ROOT / rel, target)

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

    def test_debug_rejects_prod_storage_bucket(self):
        target = self.root / FILES[2]
        cfg = plistlib.loads(target.read_bytes())
        cfg["STORAGE_BUCKET"] = "ttbp-9d652.firebasestorage.app"
        target.write_bytes(plistlib.dumps(cfg))
        self.run_guard(1, "non-staging Storage bucket")

    def test_debug_cannot_register_prod_links(self):
        target = self.root / FILES[4]
        cfg = plistlib.loads(target.read_bytes())
        cfg["com.apple.developer.associated-domains"].append("applinks:triq.web.app")
        target.write_bytes(plistlib.dumps(cfg))
        self.run_guard(1, "must not register production links")


if __name__ == "__main__":
    unittest.main()
