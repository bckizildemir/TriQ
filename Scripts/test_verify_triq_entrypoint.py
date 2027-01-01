#!/usr/bin/env python3
"""Exercise the actual vt.sh dispatch against disposable bundles and fake simulator tools."""
from pathlib import Path
import os
import plistlib
import shutil
import subprocess
import tempfile
import unittest


SOURCE = Path(__file__).resolve().parents[1]
SCRIPTS = Path(".claude/skills/verify-triq/scripts")
PROJECT = "triq-staging-20261217"
BUNDLE = "app.berke.can.kizildemir.ttb.staging"
PLIST = "GoogleService-Info-Staging.plist"


class VerifierEntrypointTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.repo = self.root / "repo"
        self.repo.mkdir()
        subprocess.run(["git", "init", "-q", str(self.repo)], check=True)
        self.repo = Path(subprocess.check_output(
            ["git", "-C", str(self.repo), "rev-parse", "--show-toplevel"], text=True
        ).strip())
        scripts = self.repo / SCRIPTS
        scripts.mkdir(parents=True)
        self.vt = scripts / "vt.sh"
        for name in ("vt.sh", "check-staging-bundle.py"):
            shutil.copy(SOURCE / SCRIPTS / name, scripts / name)
        (self.repo / "Scripts").mkdir()
        shutil.copy(SOURCE / "Scripts" / "evidence-run.sh", self.repo / "Scripts" / "evidence-run.sh")

        self.home = self.root / "home"
        config_dir = self.home / ".config" / "verify-triq"
        config_dir.mkdir(parents=True)
        self.reference = config_dir / PLIST
        self.token = config_dir / "appcheck-staging-debug-token"
        self.token.write_text("fixture-staging-token")
        self.legacy_token = config_dir / "appcheck-debug-token"
        self.legacy_token.write_text("fixture-production-token")
        self.config = {
            "PROJECT_ID": PROJECT,
            "BUNDLE_ID": BUNDLE,
            "GCM_SENDER_ID": "22222",
            "GOOGLE_APP_ID": "1:22222:ios:f00d",
            "API_KEY": "fixture-staging-key",
            "STORAGE_BUCKET": f"{PROJECT}.firebasestorage.app",
        }
        self.plist(self.reference, self.config)
        self.lock = self.root / "run"
        self.lock.mkdir()
        for filename, data in {
            "backend": PROJECT,
            "repo_root": str(self.repo),
            "udid": "FIXTURE-UDID",
            "device_name": "verify-triq-fixture",
            "os": "27.0",
        }.items():
            (self.lock / filename).write_text(data)
        self.copied = self.lock / "app" / "TTB.app"
        self.installed = self.root / "installed" / "TTB.app"
        self.product = self.root / "products" / "TTB.app"
        for path in (self.copied, self.installed, self.product):
            self.bundle(path)
        self.logs = self.root / "fixture-commands.log"
        self.logs.touch()
        fake = self.root / "bin"
        fake.mkdir()
        self.make_executable(fake / "xcrun", """#!/bin/bash
set -eu
printf 'xcrun %s\\n' "$*" >> "$TEST_LOG"
[[ "$1" == simctl ]] || exit 99
case "$2" in
  get_app_container)
    if [[ "$4" == app.berke.can.kizildemir.ttb ]]; then
      [[ "$TEST_PROD_INSTALLED" == yes ]] || exit 1
    fi
    printf '%s\\n' "$TEST_INSTALLED" ;;
  list)
    printf '%s\\n' '{"devices":{"iOS":[{"udid":"FIXTURE-UDID","state":"Booted"}]}}' ;;
  launch|openurl)
    [[ -z "${SIMCTL_CHILD_UNSAFE_TEST:-}" ]] || { echo "inherited child environment leaked"; exit 98; } ;;
  install|spawn|terminate) exit 0 ;;
  *) exit 97 ;;
esac
""")
        self.make_executable(fake / "axe", """#!/bin/bash
set -eu
printf 'axe %s\\n' "$*" >> "$TEST_LOG"
case "$1" in
  describe-ui) printf '[{ "AXLabel" : "Fixture" }]\\n' ;;
  tap) exit 0 ;;
  *) exit 99 ;;
esac
""")
        self.env = os.environ | {
            "HOME": str(self.home),
            "PATH": f"{fake}:{os.environ['PATH']}",
            "VT_LOCK_DIR": str(self.lock),
            "VT_APP_CHECK_TOKEN_FILE": str(self.legacy_token),
            "SIMCTL_CHILD_UNSAFE_TEST": "must-not-be-forwarded",
            "TEST_LOG": str(self.logs),
            "TEST_INSTALLED": str(self.installed),
            "TEST_PRODUCT": str(self.product),
            "TEST_PRODUCT_LOG": str(self.root / "xcb.log"),
            "TEST_PROD_INSTALLED": "no",
        }
        (self.root / "xcb.log").touch()
        self.staging_checkout()

    @staticmethod
    def make_executable(path, text):
        path.write_text(text)
        path.chmod(0o755)

    @staticmethod
    def plist(path, data):
        path.write_bytes(plistlib.dumps(data, fmt=plistlib.FMT_BINARY))

    def bundle(self, path):
        path.mkdir(parents=True)
        self.plist(path / "Info.plist", {"CFBundleIdentifier": BUNDLE})
        self.plist(path / PLIST, self.config)

    def staging_checkout(self):
        app = self.repo / "TTB" / "App"
        app.mkdir(parents=True)
        self.plist(self.repo / "TTB" / PLIST, self.config)
        (app / "FirebaseEnvironment.swift").write_text("// offline fixture")
        (app / "TTBApp.swift").write_text("FirebaseConfigurator.configureDefaultApp(allowsPlaceholder: false)")
        (self.repo / "TTB" / "Secrets.xcconfig").touch()
        scripts = self.repo / "Scripts"
        scripts.mkdir(exist_ok=True)
        self.make_executable(scripts / "xcb.sh", """#!/bin/bash
printf 'xcb %s\\n' "$*" >> "$TEST_LOG"
printf 'xcb: app %s\\nxcb: log %s\\n' "$TEST_PRODUCT" "$TEST_PRODUCT_LOG"
""")

    def vt_run(self, *args, success=False):
        # Intentionally execute outside the git checkout. The runner must use its own repo.
        result = subprocess.run(
            ["/bin/bash", str(self.vt), *args],
            cwd=self.root,
            env=self.env,
            check=False,
            capture_output=True,
            text=True,
            timeout=15,
        )
        self.assertEqual(result.returncode == 0, success, result.stdout + result.stderr + self.logs.read_text())
        return result.stdout + result.stderr

    def test_legacy_checkout_cannot_start(self):
        shutil.rmtree(self.repo / "TTB")
        self.assertIn("lacks the TriQ staging bootstrap", self.vt_run("start"))
        self.assertEqual(self.logs.read_text(), "")

    def test_legacy_checkout_cannot_build(self):
        shutil.rmtree(self.repo / "TTB")
        self.assertIn("lacks the TriQ staging bootstrap", self.vt_run("build"))
        self.assertEqual(self.logs.read_text(), "")

    def test_build_forces_debug_and_checks_copied_bundle(self):
        self.plist(self.product / "GoogleService-Info.plist", self.config)
        self.env["XCB_CONFIGURATION"] = "Release"
        self.assertIn("contains GoogleService-Info.plist", self.vt_run("build"))
        self.assertIn("xcb build --configuration Debug", self.logs.read_text())

    def test_install_never_uses_wrong_bundle_or_legacy_token(self):
        self.plist(self.copied / PLIST, self.config | {"API_KEY": "foreign-fixture"})
        self.assertIn("trusted staging reference", self.vt_run("install"))
        self.assertEqual(self.logs.read_text(), "")
        self.plist(self.copied / PLIST, self.config)
        self.token.unlink()
        self.assertIn("no staging App Check debug token", self.vt_run("install"))
        self.assertEqual(self.logs.read_text(), "")

    def test_install_cannot_read_symlinked_legacy_token(self):
        self.token.unlink()
        self.token.symlink_to(self.legacy_token)
        self.assertIn("no staging App Check debug token", self.vt_run("install"))
        self.assertEqual(self.logs.read_text(), "")

    def test_install_rechecks_installed_bundle_before_setting_token(self):
        self.plist(self.installed / PLIST, self.config | {"PROJECT_ID": "fixture-production"})
        self.assertIn("Firebase project must be", self.vt_run("install"))
        self.assertIn("simctl install", self.logs.read_text())
        self.assertNotIn("defaults write", self.logs.read_text())

    def test_install_stores_only_staging_token(self):
        self.vt_run("install", success=True)
        logs = self.logs.read_text()
        self.assertIn("GACAppCheckDebugToken fixture-staging-token", logs)
        self.assertNotIn("fixture-production-token", logs)

    def test_launch_revive_and_tap_gate_installed_identity(self):
        self.plist(self.installed / PLIST, self.config | {"API_KEY": "foreign-fixture"})
        for args in (("launch",), ("revive",), ("doctor",), ("tap", "--id", "save-button")):
            with self.subTest(args=args):
                self.assertIn("trusted staging reference", self.vt_run(*args))
        logs = self.logs.read_text()
        self.assertNotIn("simctl launch", logs)
        self.assertNotIn("simctl terminate", logs)
        self.assertNotIn("simctl boot", logs)
        self.assertNotIn("axe tap", logs)

    def test_launch_staging_uses_no_external_child_environment(self):
        self.vt_run("launch", success=True)
        self.assertIn(f"simctl launch FIXTURE-UDID {BUNDLE}", self.logs.read_text())

    def test_tap_rejects_caller_device_override(self):
        self.assertIn("do not pass --udid", self.vt_run("tap", "--udid", "OTHER-DEVICE"))
        self.assertNotIn("axe tap", self.logs.read_text())

    def test_openurl_rejects_web_and_production_installs(self):
        self.assertIn("web URLs are not allowed", self.vt_run("openurl", "https://example.invalid/q/fixture"))
        self.assertEqual(self.logs.read_text(), "")
        self.env["TEST_PROD_INSTALLED"] = "yes"
        self.assertIn("production app is installed", self.vt_run("openurl", "ttbp://q/fixture"))
        self.assertNotIn("simctl openurl", self.logs.read_text())

    def test_tap_and_launch_fail_if_production_is_on_the_device(self):
        self.env["TEST_PROD_INSTALLED"] = "yes"
        self.assertIn("production app is installed", self.vt_run("tap", "--id", "save"))
        self.assertIn("production app is installed", self.vt_run("launch"))
        logs = self.logs.read_text()
        self.assertNotIn("axe tap", logs)
        self.assertNotIn("simctl launch", logs)

    def test_openurl_only_dispatches_validated_in_app_link(self):
        self.vt_run("openurl", "ttbp://l/fixture", success=True)
        self.assertIn("simctl openurl FIXTURE-UDID ttbp://l/fixture", self.logs.read_text())

    def test_legacy_lock_never_drives(self):
        (self.lock / "backend").unlink()
        self.assertIn("not a staging run", self.vt_run("launch"))
        self.assertEqual(self.logs.read_text(), "")

    def test_lock_from_another_checkout_never_drives(self):
        (self.lock / "repo_root").write_text(str(self.root / "other-checkout"))
        self.assertIn("not a staging run", self.vt_run("launch"))
        self.assertEqual(self.logs.read_text(), "")


if __name__ == "__main__":
    unittest.main()
