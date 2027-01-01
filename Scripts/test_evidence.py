#!/usr/bin/env python3
"""Tests of evidence.py and evidence-run.sh. Run: bash Scripts/test_evidence-gate.sh

Shared by TriQ and Purrtine: keep both copies identical. Every refusal starts from a package that
the gate accepts and breaks one thing, so a refusal always has one cause.
"""
import contextlib
import copy
import datetime
import io
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

sys.dont_write_bytecode = True

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import evidence  # noqa: E402

CFG = evidence.load_config(os.path.join(HERE, "evidence-config.json"))
APP = CFG["app"]
CODE_DIR = CFG["protected"][0]
SCREEN = CFG["screen"][0] + "HomeView.swift"
LOGIC = CODE_DIR + "Models/Rule.swift"
RUN = "2026-12-22-101500-a1b2"
NOW = datetime.datetime(2026, 12, 22, 9, 0, tzinfo=datetime.timezone.utc)
FENCE = "```"


def sh(cwd, *args, **kw):
    return subprocess.run(args, cwd=cwd, check=True, stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kw).stdout.decode()


class Base(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.mkdtemp()
        cls.keys = {}
        for name in ("mac", "stranger"):
            key = os.path.join(cls.tmp, name)
            subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", "t", "-f", key], check=True)
            cls.keys[name] = key
        kind, blob = evidence.read_text(cls.keys["mac"] + ".pub").split()[:2]
        cls.signers = '# trusted\nverifier namespaces="verify-evidence" %s %s\n' % (kind, blob)

    @classmethod
    def tearDownClass(cls):
        shutil.rmtree(cls.tmp)

    def package(self, **changes):
        base = {
            "schema": 1, "app": APP, "run": RUN,
            "code": {"commit": "a" * 40, "digest": "d" * 64, "clean": True},
            "device": {"model": "iPhone 12", "os": "27.0", "lang": "en", "backend": ""},
            "started": "2026-12-22T07:15:00Z", "built": "2026-12-22T07:20:00Z", "finished": "2026-12-22T07:31:00Z",
            "app_end": {"running": True, "healthy": True, "crashes": 0},
            "checks": [
                {"name": "Cancel keeps the item in the list", "result": "PASS", "by": "script", "attempts": 1,
                 "has": ["Feed Luna"], "missing": ["Delete Task"], "evidence": ["01-cancel.png", "02-cancel.json"]},
                {"name": "The new badge has the right color", "result": "PASS", "by": "agent", "attempts": 1,
                 "evidence": ["03-badge.png"]}],
            "files": [{"name": "01-cancel.png", "sha256": "1" * 64, "bytes": 900},
                      {"name": "02-cancel.json", "sha256": "2" * 64, "bytes": 80},
                      {"name": "03-badge.png", "sha256": "3" * 64, "bytes": 901}],
            "result": "PASS"}
        base.update(changes)
        return base

    def body(self, package=None, key="mac", edit=None):
        package = package or self.package()
        signature = evidence.sign(package, self.keys[key])
        if edit:
            package = copy.deepcopy(package)
            edit(package)
        return "## Summary\nChange.\n\n" + evidence.section(package, signature) + "\n## Notes\nMore."

    def judge(self, body, files=(SCREEN,), digest="d" * 64, signers=None):
        return evidence.judge(body, list(files), digest, CFG, self.signers if signers is None else signers, NOW)

    def refused(self, part, *args, **kw):
        with self.assertRaises(evidence.Refused) as caught:
            self.judge(*args, **kw)
        self.assertIn(part, str(caught.exception))


class PackageTests(Base):
    def test_good_package_passes(self):
        status, message = self.judge(self.body())
        self.assertEqual(status, "pass")
        self.assertIn("Cancel keeps the item in the list  [read by the script]", message)
        self.assertIn('shows "Feed Luna"; no longer shows "Delete Task"', message)

    def test_survives_what_github_does_to_a_body(self):
        self.assertEqual(self.judge(self.body().replace("\n", "\r\n"))[0], "pass")

    def test_two_languages(self):
        second = self.package(run="2026-12-22-103300-c3d4")
        extra = evidence.section(second, evidence.sign(second, self.keys["mac"]))
        body = self.body().replace("\n## Notes", extra.split("\n", 5)[5] + "\n## Notes")
        self.assertIn("c3d4", self.judge(body)[1])
        broken = self.package(run="2026-12-22-103300-c3d4", result="FAIL")
        broken["checks"][0]["result"] = "FAIL"
        extra = evidence.section(broken, evidence.sign(broken, self.keys["mac"]))
        self.refused("is FAIL", self.body().replace("\n## Notes", extra.split("\n", 5)[5] + "\n## Notes"))

    def test_folder_name_alone(self):
        self.refused("needs the signed evidence package",
                     "## Verification\nResult: PASS\nEvidence: ~/verify-evidence/%s/%s/" % (APP, RUN))

    def test_other_code(self):
        self.refused("drove other app code", self.body(), digest="e" * 64)

    def test_edited_after_signing(self):
        self.refused("does not fit", self.body(edit=lambda p: p["code"].update(digest="e" * 64)), digest="e" * 64)

    def test_failed_check_turned_to_pass_by_hand(self):
        failed = self.package(result="FAIL")
        failed["checks"][0]["result"] = "FAIL"

        def polish(p):
            p["result"] = p["checks"][0]["result"] = "PASS"
        self.refused("does not fit", self.body(failed, edit=polish))

    def test_strange_key(self):
        self.refused("unknown key", self.body(key="stranger"))

    def test_no_trusted_key_yet(self):
        self.refused("no signing key is trusted yet", self.body(), signers="# none\n")

    def test_no_signature(self):
        body = self.body()
        start, end = body.index("-----BEGIN"), body.index("-----END SSH SIGNATURE-----") + 27
        self.refused("no signature", body[:start] + body[end:])

    def test_signed_but_wrong(self):
        def checks(**kw):
            p = self.package()
            p["checks"][0].update(kw)
            return p["checks"]
        cases = [
            ("drove a checkout with uncommitted", dict(code={"commit": "a" * 40, "digest": "d" * 64, "clean": False})),
            ("which code", dict(code={"commit": "HEAD", "digest": "d" * 64, "clean": True})),
            ("another app", dict(app="other")),
            ("not running", dict(app_end={"running": False, "healthy": True, "crashes": 0})),
            ("not running and healthy", dict(app_end={"running": True, "healthy": False, "crashes": 0})),
            ("crashed", dict(app_end={"running": True, "healthy": True, "crashes": 1})),
            ("out of order", dict(built="2026-12-22T07:40:00Z")),
            ("in the future", dict(finished="2026-12-23T07:31:00Z")),
            ("not UTC", dict(started="2026-12-22 07:15")),
            ("kept no evidence", dict(files=[])),
            ("checked nothing", dict(checks=[])),
            ("is BLOCKED", dict(checks=checks(result="BLOCKED"))),
            ("no evidence file", dict(checks=checks(evidence=["09-gone.png"]))),
            ("has no screenshot", dict(checks=checks(evidence=["02-cancel.json"]))),
            ("only the agent's word", dict(checks=checks(by="agent"))),
            ("does not say what the script read", dict(checks=checks(has=[]))),
            ("ended BLOCKED", dict(result="BLOCKED")),
            ("unknown package version", dict(schema=2)),
        ]
        for part, change in cases:
            with self.subTest(part):
                body = self.body(self.package(**change)).replace("Result: BLOCKED", "Result: PASS")
                self.refused(part, body.replace("verify-evidence/other/", "verify-evidence/%s/" % APP))

    def test_evidence_line_names_another_run(self):
        self.refused("names run", self.body().replace("/%s/\n" % RUN, "/2026-01-01-000000-ffff/\n", 1))

    def test_same_run_twice(self):
        body = self.body()
        block = "\n" + body[body.index("- PASS"):body.index("<details>")] + body[body.index(FENCE + "verify-evidence"):body.index("</details>")]
        self.refused("attached twice", body.replace("</details>", block + "</details>", 1))

    def test_example_in_comment_is_no_package(self):
        body = self.body()
        block = body[body.index("<details>"):body.index("</details>") + 10]
        self.refused("needs the signed", body.replace(block, "<!--\n" + block + "\n-->"))

    def test_unreadable_package(self):
        self.refused("not readable JSON", self.body().replace('"schema":1', '"schema":'))
        self.refused("not readable JSON", self.body().replace('"schema":1', '"schema":' + "[" * 100000))

    def test_typed_list_must_be_the_signed_list(self):
        self.refused("not the signed list", self.body().replace("\n- PASS:", "\n- PASS: Purchases work in the store\n- PASS:", 1))
        self.refused("not the signed list", self.body().replace("\n- PASS: The new badge", "\n- The new badge", 1))

    def test_notes_around_the_declaration(self):
        body = self.body().replace("\n## Notes", "\n### Unit tests\n- Result: 412 passed\n\n## Notes")
        self.assertEqual(self.judge("Hides `<!--` in text.\n\n" + body)[0], "pass")


class DeclarationTests(Base):
    skip = "## Verification\nResult: not-needed\nReason: Only a log line changes, no screen can show it."

    def test_unprotected(self):
        for files in ([], ["docs/a.md"], [CODE_DIR[:-1] + "ish/App.swift", "functions-old/index.js", "docs/firestore.rules"]):
            self.assertEqual(self.judge("", files)[0], "not-applicable")

    def test_dependency_manifests(self):
        self.assertEqual(self.judge("", ["functions/package.json", "functions/package-lock.json"])[0], "not-applicable")
        self.refused("exactly one", "", ["functions/package.json", "functions/index.js"])

    def test_not_needed(self):
        self.assertEqual(self.judge(self.skip, [LOGIC, "functions/index.js"])[0], "not-needed")
        self.assertEqual(self.judge(self.skip.replace("\n", "\r\n"), [LOGIC])[0], "not-needed")
        self.assertEqual(self.judge(self.skip + "\nEvidence:", [LOGIC])[0], "not-needed")
        self.assertEqual(self.judge("## Verification ##\n- Result: not-needed\n- Reason: Only a log line changes, no screen can show it.",
                                    [LOGIC])[0], "not-needed")

    def test_not_needed_on_a_screen(self):
        self.refused("not accepted when a screen changes", self.skip, [LOGIC, SCREEN])

    def test_empty_reasons(self):
        for reason in ("", "x", "docs", "n/a n/a n/a n/a n/a n/a", "<why simulator verification is not needed>", "." * 40):
            self.refused("", "## Verification\nResult: not-needed\nReason: " + reason, [LOGIC])

    def test_malformed(self):
        line = "Evidence: ~/verify-evidence/%s/%s/" % (APP, RUN)
        for body in ("No verification", "", "### Verification\nResult: PASS\n" + line, "## Verification\nResult: pass\n" + line,
                     "## Verification\nResult: PASS\nEvidence: /tmp/unrelated", "## Verification\nResult: PASS\n## Notes\n" + line,
                     "## Verification\nResult: PASS\nEvidence: ~/verify-evidence/%s/<run-folder>/" % APP,
                     self.skip + "\n## Verification\nResult: PASS", self.skip + "\nResult: FAIL", self.skip + "\n" + line,
                     "<!--\n" + self.skip + "\n-->", "~~~~\n~~~\n" + self.skip + "\n~~~~", "## Verification\nResult: FAIL\n" + line,
                     "## Verification\nResult: BLOCKED\n" + line):
            with self.subTest(body):
                self.refused("the PR itself says" if "\nResult: FAIL\nE" in body or "BLOCKED" in body else "include", body, [LOGIC])

    def test_command_line(self):
        def run(files, body, *extra):
            with open(os.path.join(self.tmp, "f"), "w") as f:
                f.write(files)
            with open(os.path.join(self.tmp, "b"), "w") as f:
                f.write(body)
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                return evidence.main(["gate", "--files-file", os.path.join(self.tmp, "f"), "--body-file", os.path.join(self.tmp, "b")] + list(extra))
        self.assertEqual(run(json.dumps([LOGIC]), self.skip), 0)
        self.assertEqual(run(json.dumps([LOGIC]), ""), 1)
        for files in ("{", '{"path":"a"}', '["a",null]', "[] []", '[""]'):
            self.assertEqual(run(files, self.skip), 2)


class DigestTests(Base):
    def setUp(self):
        self.repo = tempfile.mkdtemp(dir=self.tmp)
        sh(self.repo, "git", "init", "-q", "-b", "main")
        for k, v in (("user.name", "t"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")):
            sh(self.repo, "git", "config", k, v)
        self.write(LOGIC, "".join("line %d\n" % i for i in range(60)))
        self.commit("start")
        sh(self.repo, "git", "checkout", "-q", "-b", "work")
        self.edit(LOGIC, "line 30\n", "line 30 changed\n")
        self.commit("work")

    def write(self, path, text):
        full = os.path.join(self.repo, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as f:
            f.write(text)

    def edit(self, path, old, new):
        with open(os.path.join(self.repo, path)) as f:
            text = f.read()
        self.assertIn(old, text)
        self.write(path, text.replace(old, new, 1))

    def commit(self, message):
        sh(self.repo, "git", "add", "-A")
        sh(self.repo, "git", "commit", "-q", "-m", message)

    def digest(self, head="work"):
        return evidence.code_digest(self.repo, "main", head, CFG)

    def on_main(self, change):
        sh(self.repo, "git", "checkout", "-q", "main")
        change()
        self.commit("main moves")
        sh(self.repo, "git", "checkout", "-q", "work")

    def test_main_merged_in_keeps_it(self):
        before = self.digest()
        self.on_main(lambda: (self.edit(LOGIC, "line 2\n", "line 2\nnew above\n"), self.write(SCREEN, "other")))
        self.assertEqual(self.digest(), before)
        sh(self.repo, "git", "merge", "-q", "--no-edit", "main")
        self.assertEqual(self.digest(), before)

    def test_docs_and_tests_keep_it(self):
        before = self.digest()
        self.write("docs/a.md", "x")
        self.write("Tests/ATests.swift", "x")
        self.commit("docs")
        self.assertEqual(self.digest(), before)

    def test_app_edits_change_it(self):
        before = self.digest()
        for label, change in (
                ("one word", lambda: self.edit(LOGIC, "line 30 changed", "line 30 altered")),
                ("only spaces", lambda: self.edit(LOGIC, "line 30 changed", "line 30  changed")),
                ("same line, other place", lambda: (self.edit(LOGIC, "line 30 changed\n", "line 30\n"),
                                                    self.edit(LOGIC, "line 40\n", "line 30 changed\n"))),
                ("new file", lambda: self.write(SCREEN, "x")),
                ("build setting", lambda: self.write(CFG["build_inputs"][0] + "project.pbxproj", "x")),
                ("mode", lambda: os.chmod(os.path.join(self.repo, LOGIC), 0o755)),
                ("deleted", lambda: os.remove(os.path.join(self.repo, LOGIC)))):
            with self.subTest(label):
                sh(self.repo, "git", "checkout", "-q", "-B", "try", "work")
                change()
                self.commit(label)
                self.assertNotEqual(self.digest("try"), before)

    def test_same_lines_in_another_type(self):
        block = "struct %s: Rule {\n" + "    a\n" * 8 + "}\n"
        self.write(LOGIC, block % "One" + block % "Two")
        self.commit("two types")
        sh(self.repo, "git", "branch", "-q", "-f", "main", "work")
        values = []
        for place in (5, 15):
            sh(self.repo, "git", "checkout", "-q", "-B", "try", "work")
            lines = (block % "One" + block % "Two").split("\n")
            self.write(LOGIC, "\n".join(lines[:place] + ["    b"] + lines[place:]))
            self.commit("edit")
            values.append(self.digest("try"))
        self.assertNotEqual(*values)

    def test_string_catalog_goes_by_key(self):
        path = CODE_DIR + "Localizable.xcstrings"

        def catalog(**strings):
            return json.dumps({"sourceLanguage": "en", "strings": strings, "version": "1.0"}, indent=2)
        self.write(path, catalog(a="1", b="1", c="1"))
        self.commit("catalog")
        sh(self.repo, "git", "branch", "-q", "-f", "main", "work")
        self.write(path, catalog(a="1", b="2", c="1"))
        self.commit("translate b")
        before = self.digest()
        self.on_main(lambda: self.write(path, catalog(a="5", b="1", c="1")))
        self.assertEqual(self.digest(), before)
        self.write(path, catalog(a="1", b="1", c="2"))
        self.commit("the text moved to c")
        self.assertNotEqual(self.digest(), before)

    def test_views_are_found_by_what_they_declare(self):
        self.write(CODE_DIR + "Utilities/Glow.swift", "import SwiftUI\nstruct Glow: ViewModifier {}\n")
        for text in (b"extension View { func a() {} }", b"func card() -> some View {", b"struct A: Equatable, View {"):
            self.assertTrue(evidence.SCREEN_TYPE.search(text))
        self.assertFalse(evidence.SCREEN_TYPE.search(b"struct Viewer: Codable { let view: Int }"))
        self.commit("modifier")
        files = evidence.changed_files(self.repo, "main", "work")
        self.assertEqual(evidence.screen_files(files, CFG, self.repo, ("main", "work")), [CODE_DIR + "Utilities/Glow.swift"])

    def test_binary_and_odd_names(self):
        path = os.path.join(self.repo, CODE_DIR, "Görsel [1].png")
        for data in (b"\x89PNG\x00\x01\nx", b"\x89PNG\x00\x02\nx"):
            with open(path, "wb") as f:
                f.write(data)
            self.commit("image")
            value = self.digest()
            self.assertNotIn(value, getattr(self, "seen", []))
            self.seen = [value]

    def test_user_git_config_does_not_matter(self):
        before = self.digest()
        for k, v in (("diff.noprefix", "true"), ("diff.context", "0"), ("diff.algorithm", "patience"), ("core.quotePath", "false"),
                     ("diff.mnemonicPrefix", "true"), ("color.ui", "always"), ("diff.interHunkContext", "9")):
            sh(self.repo, "git", "config", k, v)
        self.assertEqual(self.digest(), before)

    def test_dirty_checkout_is_named(self):
        self.assertTrue(evidence.code_identity(self.repo, "main", CFG)["clean"])
        self.write("notes.txt", "scratch outside the app")
        self.assertTrue(evidence.code_identity(self.repo, "main", CFG)["clean"])
        self.write(SCREEN, "untracked app file")
        self.assertFalse(evidence.code_identity(self.repo, "main", CFG)["clean"])
        os.remove(os.path.join(self.repo, SCREEN))
        self.edit(LOGIC, "line 1\n", "line 1 edited\n")
        self.assertFalse(evidence.code_identity(self.repo, "main", CFG)["clean"])

    def test_gate_reads_the_repository(self):
        package = self.package()
        package["code"] = evidence.code_identity(self.repo, "main", CFG)
        body, signers = os.path.join(self.tmp, "body"), os.path.join(self.tmp, "signers")
        with open(body, "w") as f:
            f.write(self.body(package))
        with open(signers, "w") as f:
            f.write(self.signers)

        def gate():
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                return evidence.main(["gate", "--repo", self.repo, "--base", "main", "--head", "work", "--body-file", body,
                                      "--signers", signers, "--now", "2026-12-22T09:00:00Z"])
        self.assertEqual(gate(), 0)
        self.edit(LOGIC, "line 30 changed", "line 30 changed again")
        self.commit("late edit")
        self.assertEqual(gate(), 1)


class BodyTests(Base):
    def test_replace_section(self):
        new = "## Verification\n\nResult: PASS\n"
        old = "## Summary\nA\n\n## Verification\n<!--\n## Verification\nhelp\n-->\nResult:\n\n" + FENCE + "\n## not a heading\n" + FENCE + "\n\n## Other tests\nB"
        self.assertEqual(evidence.replace_section(old, new), "## Summary\nA\n\n## Verification\n\nResult: PASS\n\n## Other tests\nB")
        self.assertEqual(evidence.replace_section("Text", new), "Text\n\n## Verification\n\nResult: PASS\n")
        twice = evidence.replace_section(evidence.replace_section(old, self.body()), new)
        self.assertEqual(twice.count("## Verification"), 1)


class AttachTests(Base):
    def test_two_folders_and_the_limit(self):
        folders = []
        for run in (RUN, "2026-12-22-103300-c3d4"):
            package = self.package(run=run)
            folders.append(os.path.join(tempfile.mkdtemp(dir=self.tmp), run))
            os.makedirs(folders[-1])
            with open(os.path.join(folders[-1], "verification.md"), "w") as f:
                f.write(evidence.section(package, evidence.sign(package, self.keys["mac"])))
        sent, was, before = [], evidence.gh, "## Summary\nA\n\n## Verification\nResult:\n\n## Notes\nB"

        def fake(*args, **kw):
            sent.append(kw.get("input"))
            return before
        try:
            evidence.gh = fake
            command = ["attach", "--pr", "7", "--folder", folders[0], "--folder", folders[1]]
            with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(io.StringIO()):
                self.assertEqual(evidence.main(command), 0)
                before = "x" * evidence.BODY_LIMIT
                self.assertEqual(evidence.main(command), 2)
        finally:
            evidence.gh = was
        self.assertEqual(len([s for s in sent if s]), 1)
        self.assertEqual(self.judge(json.loads(sent[1])["body"])[0], "pass")


class RunTests(Base):
    """evidence-run.sh with a fake simulator: `axe` prints $TREE, `xcrun` writes a picture."""

    def setUp(self):
        self.dir = tempfile.mkdtemp(dir=self.tmp)
        self.lock, self.home = os.path.join(self.dir, "lock"), os.path.join(self.dir, "home")
        self.folder = os.path.join(self.dir, "verify-evidence", APP, RUN)
        for path in (os.path.join(self.lock, "app", "Demo.app"), self.home, self.folder, os.path.join(self.dir, "bin"),
                     os.path.join(self.home, "Library/Logs/DiagnosticReports")):
            os.makedirs(path)
        self.repo = os.path.join(self.dir, "repo")
        origin = os.path.join(self.dir, "origin")
        sh(self.dir, "git", "init", "-q", "-b", "main", "repo")
        for k, v in (("user.name", "t"), ("user.email", "t@example.com"), ("commit.gpgsign", "false")):
            sh(self.repo, "git", "config", k, v)
        os.makedirs(os.path.join(self.repo, "Scripts"))
        for name in ("evidence.py", "evidence-run.sh", "evidence-config.json"):
            shutil.copy(os.path.join(HERE, name), os.path.join(self.repo, "Scripts", name))
        sh(self.repo, "git", "add", "-A"); sh(self.repo, "git", "commit", "-q", "-m", "start")
        sh(self.dir, "git", "clone", "-q", "--bare", "repo", origin)
        sh(self.repo, "git", "remote", "add", "origin", origin)
        os.makedirs(os.path.dirname(os.path.join(self.repo, SCREEN)))
        with open(os.path.join(self.repo, SCREEN), "w") as f:
            f.write("view\n")
        sh(self.repo, "git", "add", "-A"); sh(self.repo, "git", "commit", "-q", "-m", "work")
        self.stub("axe", 'cat "$TREE"')
        self.stub("xcrun", 'case "$*" in *screenshot*) for p; do :; done; printf "png %s %s" "$RANDOM" "$p" > "$p" ;;\n'
                           '*launchctl*) [ -n "${DEAD:-}" ] || echo "42 0 UIKitApplication:demo.app[1]" ;; esac')
        for name, text in (("udid", "UDID-1"), ("evidence", self.folder), ("os", "27.0"), ("lang", "en")):
            with open(os.path.join(self.lock, name), "w") as f:
                f.write(text + "\n")
        with open(os.path.join(self.folder, "run.txt"), "w") as f:
            f.write("device=iPhone 12\n")
        key = os.path.join(self.home, ".config", "verify-evidence")
        os.makedirs(key)
        shutil.copy(self.keys["mac"], os.path.join(key, "signing-key"))
        os.chmod(os.path.join(key, "signing-key"), 0o600)
        self.tree("Feed Luna")

    def stub(self, name, text):
        path = os.path.join(self.dir, "bin", name)
        with open(path, "w") as f:
            f.write("#!/bin/bash\n" + text + "\n")
        os.chmod(path, 0o755)

    def tree(self, *labels):
        with open(os.path.join(self.dir, "tree"), "w") as f:
            f.write("[ " + ", ".join('{\n  "AXLabel" : "%s"\n}' % x for x in labels) + " ]")

    def run_steps(self, steps, **env):
        script = ('set -euo pipefail\nLOCK_DIR=%s REPO_ROOT=%s BUNDLE_ID=demo.app\n' % (self.lock, self.repo) +
                  'fail() { echo "error: $*" >&2; exit 1; }\nsay() { echo "$*"; }\nneed_run() { :; }\n'
                  'state() { cat "$LOCK_DIR/$1" 2>/dev/null || true; }\ncmd_doctor() { [ -z "${SICK:-}" ]; }\nsleep() { command sleep 0.05; }\n'
                  'next_evidence_name() { local n; n=$(find "$1" -maxdepth 1 -type f -name "[0-9]*-*" | wc -l | tr -d " ");'
                  ' printf "%s/%02d-%s" "$1" $((n + 1)) "$2"; }\n'
                  'source "$REPO_ROOT/Scripts/evidence-run.sh"\n' + steps)
        return subprocess.run(["bash", "-c", script], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                              env=dict(os.environ, HOME=self.home, TREE=os.path.join(self.dir, "tree"),
                                       PATH=os.path.join(self.dir, "bin") + ":" + os.environ["PATH"], **env))

    REBUILD = "evidence_before_build\nevidence_after_build\n"
    BUILD = "evidence_started\n" + REBUILD + "evidence_installed\n"

    def result(self):
        with open(os.path.join(self.folder, "package.json")) as f:
            return json.load(f)

    def test_whole_run_reaches_the_gate(self):
        done = self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna" --missing "Old"\n'
                              'cmd_mark "The badge is green on the card" pass\ncmd_finish\n')
        self.assertEqual(done.returncode, 0, done.stdout.decode())
        self.assertEqual(self.result()["result"], "PASS")
        with open(os.path.join(self.folder, "verification.md")) as f:
            body = f.read()
        digest = evidence.code_digest(self.repo, "origin/main", "HEAD", CFG)
        now = datetime.datetime.now(datetime.timezone.utc)
        self.assertEqual(evidence.judge(body, [SCREEN], digest, CFG, self.signers, now)[0], "pass")
        with self.assertRaises(evidence.Refused):
            evidence.judge(body, [SCREEN], "0" * 64, CFG, self.signers, now)

    def test_a_missing_element_fails_the_run(self):
        done = self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Tom" || true\ncmd_finish\n')
        self.assertIn(b"not on screen: Feed Tom", done.stdout)
        self.assertEqual(self.result()["result"], "FAIL")

    def test_the_last_try_counts_and_is_counted(self):
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Tom" || true\n'
                       'cmd_expect "The new task is in the list" --has "Feed Luna"\ncmd_finish\n')
        self.assertEqual([(c["result"], c["attempts"]) for c in self.result()["checks"]], [("PASS", 2)])

    def test_the_agent_cannot_overrule_the_script(self):
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Tom" || true\n'
                       'cmd_mark "The new task is in the list" pass\ncmd_finish\n')
        self.assertEqual([(c["result"], c["by"], c["attempts"]) for c in self.result()["checks"]], [("FAIL", "script", 2)])

    def commit_edit(self):
        return "echo more >> %s; git -C %s commit -qam more\n" % (os.path.join(self.repo, SCREEN), self.repo)

    def test_new_code_drops_the_old_checks(self):
        check = 'cmd_expect "The new task is in the list" --has "Feed Luna"\n'
        self.run_steps(self.BUILD + check + self.commit_edit() + self.REBUILD + "evidence_installed\ncmd_finish\n")
        self.assertEqual((self.result()["result"], self.result()["checks"]), ("BLOCKED", []))
        self.run_steps(self.REBUILD + "evidence_installed\n" + check + "cmd_finish\n")
        self.assertEqual(self.result()["result"], "PASS")
        self.run_steps(self.REBUILD + "evidence_installed\ncmd_finish\n")
        self.assertEqual(self.result()["result"], "PASS")

    def test_a_build_that_was_not_installed(self):
        done = self.run_steps(self.BUILD + self.commit_edit() + self.REBUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna"\n')
        self.assertIn(b"not a build that names its code", done.stdout)
        self.assertNotEqual(done.returncode, 0)

    def test_app_state_at_the_end_decides_too(self):
        steps = self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna"\n'
        self.run_steps(steps + "cmd_finish\n", DEAD="1")
        self.assertEqual(self.result()["result"], "FAIL")
        self.run_steps(steps + "cmd_finish\n", SICK="1")
        self.assertEqual(self.result()["result"], "FAIL")
        self.run_steps(steps + 'touch -t 202001010000 "$LOCK_DIR/started_at"; echo "path UDID-1 x" > "$HOME/Library/Logs/DiagnosticReports/Demo-1.ips"\n'
                       'echo "other device" > "$HOME/Library/Logs/DiagnosticReports/Demo-2.ips"\ncmd_finish\n')
        self.assertEqual((self.result()["result"], self.result()["app_end"]["crashes"]), ("FAIL", 1))

    def test_a_hung_app_fails_the_check(self):
        self.stub("axe", "exec sleep 5")
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna" || true\ncmd_finish\n')
        self.assertEqual((self.result()["result"], self.result()["app_end"]["healthy"]), ("FAIL", False))

    def test_a_check_after_finish_voids_the_package(self):
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna"\ncmd_finish\n'
                       'cmd_expect "The dialog closes after cancel" --has "Closed" || true\n')
        self.assertFalse(os.path.exists(os.path.join(self.folder, "verification.md")))

    def test_checks_on_an_unnamed_build_are_not_recorded(self):
        done = self.run_steps("evidence_started\nevidence_before_build\necho late >> %s\nevidence_after_build\nevidence_installed\n"
                              'cmd_expect "The new task is in the list" --has "Feed Luna"\n' % os.path.join(self.repo, SCREEN))
        self.assertNotEqual(done.returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(self.folder, "checks.jsonl")))

    def test_an_app_that_answers_late(self):
        folder = os.path.join(self.folder, "09-empty.json")
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna"\n: > %s\ncmd_finish\n' % folder)
        self.assertEqual(self.result()["result"], "PASS")
        self.assertNotIn("09-empty.json", [f["name"] for f in self.result()["files"]])

    def test_the_apps_name_proves_nothing(self):
        path = os.path.join(self.dir, "t.json")
        with open(path, "w") as f:
            f.write('[{"type": "Application", "AXLabel": "Demo", "children": [{"type": "Button", "AXLabel": "Save"}]}]')
        self.assertIsNone(evidence.tree_problem(path, ["Save"], []))
        self.assertIn("not on screen", evidence.tree_problem(path, ["Demo"], []))

    def test_blocked_and_unchecked_runs_are_no_pass(self):
        self.run_steps(self.BUILD + "cmd_finish\n")
        self.assertEqual(self.result()["result"], "BLOCKED")
        self.run_steps(self.BUILD + 'cmd_expect "The new task is in the list" --has "Feed Luna"\n'
                       'cmd_mark "Push arrives on the phone" blocked "no push on a simulator"\ncmd_finish\n')
        self.assertEqual(self.result()["result"], "BLOCKED")

    def test_edit_during_the_build(self):
        done = self.run_steps("evidence_started\nevidence_before_build\necho late >> %s\nevidence_after_build\ncmd_finish\n"
                              % os.path.join(self.repo, SCREEN))
        self.assertIn(b"changed during the build", done.stdout)
        self.assertNotEqual(done.returncode, 0)
        self.assertFalse(os.path.exists(os.path.join(self.folder, "package.json")))

    def test_no_remote_still_builds_but_proves_nothing(self):
        sh(self.repo, "git", "remote", "remove", "origin")
        done = self.run_steps(self.BUILD + "echo built\ncmd_finish\n")
        self.assertIn(b"built\n", done.stdout)
        self.assertIn(b"nothing to prove", done.stdout)

    def test_finish_needs_a_build_and_a_key(self):
        self.assertIn(b"nothing to prove", self.run_steps("evidence_started\ncmd_finish\n").stdout)
        os.remove(os.path.join(self.home, ".config/verify-evidence/signing-key"))
        done = self.run_steps(self.BUILD + "cmd_finish\n")
        self.assertIn(b"no signing key", done.stdout)
        self.assertNotEqual(done.returncode, 0)


if __name__ == "__main__":
    unittest.main()
