import json
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = "Scripts/build_staging_site.sh"
AASA = ".well-known/apple-app-site-association"
PROD_APP = "A355549DDD.app.berke.can.kizildemir.ttb"
STAGING_APP = "A355549DDD.app.berke.can.kizildemir.ttb.staging"


class StagingSiteTests(unittest.TestCase):
    def setUp(self):
        (ROOT / "build").mkdir(exist_ok=True)
        temp = tempfile.TemporaryDirectory(dir=ROOT / "build")
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        (self.root / "Scripts").mkdir()
        shutil.copyfile(ROOT / SCRIPT, self.root / SCRIPT)
        shutil.copyfile(ROOT / "firebase.json", self.root / "firebase.json")
        shutil.copytree(ROOT / "Website", self.root / "Website")
        self.output = self.root / "build/staging-site"

    def run_build(self):
        return subprocess.run(["bash", str(self.root / SCRIPT)], capture_output=True, text=True)

    def test_clean_staging_site_preserves_pages_assets_and_hosting(self):
        # Include a host reference even when the checked-in pages have none.
        page = self.root / "Website" / "host-test.html"
        page.write_text('<a href="https://triq.web.app/q/demo">Open</a>')
        original_aasa = (self.root / "Website" / AASA).read_bytes()
        original_config = (self.root / "firebase.json").read_bytes()
        self.output.mkdir(parents=True)
        (self.output / "stale.txt").write_text("old build")
        result = self.run_build()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertFalse((self.output / "stale.txt").exists())

        config = json.loads((self.output / "firebase.json").read_text())
        self.assertEqual(set(config), {"hosting"})
        hosting = config["hosting"]
        self.assertEqual(hosting["site"], "triq-staging-20261217")
        self.assertEqual(hosting["public"], "public")
        self.assertNotIn("target", hosting)
        self.assertEqual(hosting["ignore"], [
            "firebase.json", "**/.*", "!public/.well-known",
            "!public/.well-known/**", "**/node_modules/**",
        ])
        main = next(entry for entry in json.loads(original_config)["hosting"] if entry["target"] == "main")
        self.assertEqual(hosting["headers"], main["headers"])
        self.assertEqual(hosting["rewrites"], main["rewrites"])

        public = self.output / "public"
        association = json.loads((public / AASA).read_text())
        self.assertEqual(association["applinks"]["details"][0]["appIDs"], [STAGING_APP])
        self.assertEqual(len(association["applinks"]["details"]), 1)
        self.assertEqual(association["webcredentials"]["apps"], [STAGING_APP])
        self.assertEqual(
            [component["/"] for component in association["applinks"]["details"][0]["components"]],
            ["/q/*", "/share/lists/*", "/l/*"],
        )
        self.assertEqual((public / "host-test.html").read_text(),
                         '<a href="https://triq-staging-20261217.web.app/q/demo">Open</a>')
        source = self.root / "Website"
        self.assertEqual(
            {file.relative_to(public) for file in public.rglob("*") if file.is_file()},
            {file.relative_to(source) for file in source.rglob("*") if file.is_file()},
        )
        self.assertEqual((public / "assets/launch-logo.png").read_bytes(),
                         (source / "assets/launch-logo.png").read_bytes())
        self.assertEqual((source / AASA).read_bytes(), original_aasa)
        self.assertEqual((self.root / "firebase.json").read_bytes(), original_config)
        self.assertIn(PROD_APP, original_aasa.decode())
        self.assertNotIn(STAGING_APP, original_aasa.decode())

    def test_leaked_production_references_fail_build(self):
        leak = self.root / "Website" / "leak.txt"
        for reference in [b"ttbp-9d652", PROD_APP.encode(), b"\xfftriq.web.app"]:
            with self.subTest(reference=reference):
                leak.write_bytes(reference)
                result = self.run_build()
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Production reference in public/leak.txt", result.stderr)


if __name__ == "__main__":
    unittest.main()
