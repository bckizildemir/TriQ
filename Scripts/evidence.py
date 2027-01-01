#!/usr/bin/env python3
"""evidence.py - make and check the evidence package of a verify run.

A verify run (vt.sh / vp.sh) writes a package that says which code it drove, what it checked, what
came out, and the hash of every screenshot. It signs the package. The PR carries the package as text;
the screenshots stay on the Mac. The CI gate recomputes the code digest from the PR and refuses a
package that is missing, changed by hand, not signed, not a PASS, or made for other code.

Shared by TriQ and Purrtine: keep both copies identical. Project values are in evidence-config.json,
trusted public keys in evidence-signers (one line per Mac that may sign).

  gate    CI: judge a PR body against the PR's code                 exit 0 valid, 1 refused, 2 bad input
  digest  print the digest of the app code a branch changes
  code    producer: digest plus commit, refuses a dirty checkout
  expect  producer: test an accessibility tree, record PASS or FAIL
  mark    producer: record what only an eye can judge, or a blocked check
  pack    producer: write and sign package.json, print the PR section
  attach  producer: put the signed section into the PR body
  keygen  once per Mac: make the signing key, print the line for evidence-signers

Python standard library, git and ssh-keygen only. Works with the Python 3.9 of the Xcode tools.
"""
import argparse
import datetime
import hashlib
import json
import os
import re
import subprocess
import sys
import tempfile

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
NAMESPACE = "verify-evidence"
PRINCIPAL = "verifier"
DEFAULT_KEY = os.path.join(os.path.expanduser("~"), ".config", "verify-evidence", "signing-key")
RESULTS = ("PASS", "FAIL", "BLOCKED")
RUN_ID = r"[A-Za-z0-9][A-Za-z0-9._-]*"
SHA256 = re.compile(r"^[0-9a-f]{64}$")
COMMIT = re.compile(r"^[0-9a-f]{40}$")
FILE_NAME = re.compile(r"^[0-9]{2,}-[A-Za-z0-9._-]+\.(png|json|plist|txt)$")
# Shown on a public PR and kept in Markdown: one plain line, no markup.
CHECK_NAME = re.compile(r"^[^\x00-\x1f\x7f<>`|]{8,140}$")


class BadInput(Exception):
    pass


class Refused(Exception):
    pass


# --- code digest -------------------------------------------------------------------------------

def git(repo, *args):
    env = {k: v for k, v in os.environ.items() if k != "GIT_DIFF_OPTS"}
    done = subprocess.run(["git", "-C", repo] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=env)
    if done.returncode != 0:
        raise BadInput("git %s failed: %s" % (args[0], done.stderr.decode("utf-8", "replace").strip()[:300]))
    return done.stdout


def is_under(path, prefixes):
    """A prefix that ends in / is a folder; anything else is one exact file."""
    return any(path.startswith(p) if p.endswith("/") else path == p for p in prefixes)


def merge_base(repo, base, head):
    return git(repo, "merge-base", base, head).decode().strip()


def changed_files(repo, base, head):
    out = git(repo, "diff", "--no-ext-diff", "--no-renames", "--name-only", "-z", merge_base(repo, base, head), head, "--")
    return [p for p in out.decode("utf-8", "surrogateescape").split("\0") if p]


def code_digest(repo, base, head, cfg):
    """SHA-256 of what the branch changes in the app, or None when it changes nothing protected.

    The digest covers the branch's own patch, not the whole tree: merging main into the branch keeps
    it, an edit to the branch's app code changes it. Build settings that sit outside the app folder
    count too once the app changes.
    """
    start = merge_base(repo, base, head)
    changed = changed_files(repo, base, head)
    total = hashlib.sha256()
    if any(is_under(p, cfg["protected"]) for p in changed):
        for name in sorted(p for p in changed if is_under(p, cfg["protected"] + cfg["build_inputs"])):
            body = catalog_patch(repo, start, head, name) or text_patch(repo, start, head, name)
            total.update(b"%d %d\n" % (len(name.encode("utf-8", "surrogateescape")), len(body)))
            total.update(name.encode("utf-8", "surrogateescape") + b"\n" + body)
    return total.hexdigest()


def text_patch(repo, start, head, name):
    """The file's patch without line numbers and blob ids, which move with main.

    Three lines of context and the enclosing type's declaration stay in, so the same line in another
    type, or with other lines around it, differs. Every option that a user's git config could change is set here.
    """
    patch = git(
        repo, "-c", "core.quotePath=true", "-c", "core.attributesFile=/dev/null", "-c", "diff.noprefix=false", "-c", "diff.mnemonicPrefix=false",
        "-c", "diff.suppressBlankEmpty=false", "diff", "--no-ext-diff", "--no-textconv", "--no-renames", "--no-color", "--text",
        "-U3", "--inter-hunk-context=0", "--diff-algorithm=myers", "--indent-heuristic", "--full-index",
        "--src-prefix=a/", "--dst-prefix=b/", start, head, "--", ":(literal)" + name)
    kept, in_hunk = [], False
    for line in patch.split(b"\n"):
        if line.startswith(b"@@ "):
            in_hunk = True
            kept.append(b"@@" + line.split(b" @@", 1)[-1])
        elif in_hunk or not line.startswith(b"index "):
            kept.append(line)
    return b"\n".join(kept)


def catalog_patch(repo, start, head, name):
    """For a string catalog: each changed key with its old and new value. Lines alone would not say which key they belong to."""
    if not name.endswith(".xcstrings"):
        return None
    sides = []
    for ref in (start, head):
        try:
            data = json.loads(git(repo, "show", "%s:%s" % (ref, name)).decode("utf-8"))
            strings = data.pop("strings")
            sides.append(dict({"string " + k: v for k, v in strings.items()}, **{"catalog " + k: v for k, v in data.items()}))
        except (BadInput, ValueError, KeyError, AttributeError):
            return None
    old, new = sides
    changes = [[k, old.get(k), new.get(k)] for k in sorted(set(old) | set(new)) if old.get(k) != new.get(k) or (k in old) != (k in new)]
    return json.dumps(changes, sort_keys=True, ensure_ascii=True).encode()


DRAWS = rb"(?:View|ViewModifier|App|Scene|ButtonStyle|ToolbarContent|UIViewRepresentable|UIViewControllerRepresentable)\b"
SCREEN_TYPE = re.compile(rb":\s*(?:some\s+)?(?:\w+\s*,\s*)*" + DRAWS + rb"|extension\s+" + DRAWS + rb"|->\s*some\s+" + DRAWS)


def screen_files(files, cfg, repo=None, refs=()):
    """Changed app files that can draw: in a screen folder, or Swift that declares a view."""
    found = []
    for path in files:
        if not is_under(path, cfg["protected"]) or is_under(path, cfg["screen_except"]):
            continue
        drawn = is_under(path, cfg["screen"])
        if not drawn and repo and path.endswith(".swift"):
            for ref in refs:
                try:
                    drawn = drawn or bool(SCREEN_TYPE.search(git(repo, "show", "%s:%s" % (ref, path))))
                except BadInput:
                    pass  # added or deleted: the file exists on one side only
        if drawn:
            found.append(path)
    return found


# --- signature ---------------------------------------------------------------------------------

def canonical(package):
    return json.dumps(package, sort_keys=True, separators=(",", ":"), ensure_ascii=True).encode()


def sign(package, key):
    if not os.path.isfile(key):
        raise BadInput("no signing key at %s (run once: evidence.py keygen)" % key)
    with tempfile.TemporaryDirectory() as tmp:
        data = os.path.join(tmp, "package")
        with open(data, "wb") as f:
            f.write(canonical(package))
        done = subprocess.run(["ssh-keygen", "-q", "-Y", "sign", "-f", key, "-n", NAMESPACE, data],
                              stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        if done.returncode != 0:
            raise BadInput("ssh-keygen could not sign: %s" % done.stderr.decode("utf-8", "replace").strip()[:300])
        with open(data + ".sig") as f:
            return f.read().strip()


def signature_ok(package, signature, signers):
    if not signature.startswith("-----BEGIN SSH SIGNATURE-----"):
        return False
    with tempfile.TemporaryDirectory() as tmp:
        sig, allowed = os.path.join(tmp, "sig"), os.path.join(tmp, "signers")
        with open(sig, "w") as f:
            f.write(signature.strip() + "\n")
        with open(allowed, "w") as f:
            f.write(signers)
        try:
            done = subprocess.run(["ssh-keygen", "-Y", "verify", "-f", allowed, "-I", PRINCIPAL, "-n", NAMESPACE, "-s", sig],
                                  input=canonical(package), stdout=subprocess.PIPE, stderr=subprocess.PIPE)
        except OSError as error:
            raise BadInput("ssh-keygen is not available: %s" % error)
        return done.returncode == 0


# --- PR body -----------------------------------------------------------------------------------

def walk_body(body):
    """Yield (kind, line, info) for each line: text, comment, open, code or close (info: the fence's word)."""
    fence, comment = "", False
    for line in body.replace("\r\n", "\n").replace("\r", "\n").split("\n"):
        opened = re.match(r"^ {0,3}(~{3,}|`{3,})[ \t]*([^\s`]*)", line)
        if fence:
            closed = re.match(r"^ {0,3}" + re.escape(fence[0]) + "{" + str(len(fence)) + r",}[ \t]*$", line)
            fence = "" if closed else fence
            yield ("close" if closed else "code"), line, ""
        elif comment or re.match(r"^ {0,3}<!--", line):
            comment = "-->" not in line
            yield "comment", line, ""
        elif opened:
            fence = opened.group(1)
            yield "open", line, opened.group(2)
        else:
            yield "text", line, ""


SECTION = re.compile(r"^ {0,3}##[ \t]+Verification([ \t]+#+)?[ \t]*$")
NEXT_SECTION = re.compile(r"^ {0,3}#{1,2}([ \t]|$)")


def read_body(body):
    """Return the ## Verification sections as (visible lines, package blocks).

    Comments and fenced blocks are not declarations: a copied example proves nothing. The one fenced
    block that counts is ```verify-evidence.
    """
    sections, current, block = [], None, None
    for kind, line, info in walk_body(body):
        if kind == "open":
            block = [] if info == NAMESPACE else None
        elif kind == "code" and block is not None:
            block.append(line)
        elif kind == "close" and block is not None:
            if current is not None:
                current[1].append("\n".join(block))
            block = None
        elif kind == "text" and SECTION.match(line):
            current = ([], [])
            sections.append(current)
        elif kind == "text" and NEXT_SECTION.match(line):
            current = None
        elif kind == "text" and current is not None:
            current[0].append(re.sub(r"<!--.*?-->", "", line))
    return sections


def values(lines, label):
    """The label's values before the first ### heading; notes under one are not the declaration."""
    end = next((i for i, line in enumerate(lines) if re.match(r"^ {0,3}#{3,6}[ \t]", line)), len(lines))
    lines = lines[:end]
    found = [re.match(r"^ {0,3}(?:[-*+][ \t]+)?" + label + r":[ \t]*(.*)$", line) for line in lines]
    return [m.group(1).strip() for m in found if m]


def split_block(block):
    head, mark, tail = block.partition("-----BEGIN SSH SIGNATURE-----")
    try:
        package = json.loads(head)
    except (ValueError, RecursionError):
        raise Refused("the evidence package is not readable JSON. Paste it with `evidence.py attach`, not by hand.")
    if not isinstance(package, dict):
        raise Refused("the evidence package is not a JSON object.")
    return package, (mark + tail).strip()


# --- the judgement -----------------------------------------------------------------------------

def need(condition, message):
    if not condition:
        raise Refused(message)


def parse_time(text):
    try:
        return datetime.datetime.strptime(text, "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    except (TypeError, ValueError):
        raise Refused("the package holds a time that is not UTC like 2026-12-22T06:00:00Z.")


def judge_package(package, signature, cfg, digest, signers, now):
    need(signature, "the evidence package has no signature. Only a verify run on the Mac can make one.")
    need(re.search(r"^[^#\s]", signers, re.M), "no signing key is trusted yet: add the Mac's line to Scripts/evidence-signers (`evidence.py keygen`).")
    need(signature_ok(package, signature, signers),
         "the signature does not fit the package: it was edited after the run, or signed with an unknown key.")
    need(package.get("schema") == 1, "unknown package version.")
    need(package.get("app") == cfg["app"], "the package is for another app (%s)." % package.get("app"))
    run = package.get("run")
    need(isinstance(run, str) and re.match("^" + RUN_ID + "$", run), "the package names no run.")

    code = package.get("code")
    need(isinstance(code, dict) and SHA256.match(str(code.get("digest"))) and COMMIT.match(str(code.get("commit"))),
         "the package does not say which code it drove.")
    need(code.get("clean") is True, "run %s drove a checkout with uncommitted changes, so it proves no commit." % run)
    need(code["digest"] == digest,
         "run %s drove other app code (commit %s). The PR's app code changed after it: verify again. "
         "If you did not change it, merge the base branch into the PR first." % (run, code["commit"][:7]))

    app = package.get("app_end")
    need(isinstance(app, dict) and app.get("running") is True and app.get("healthy") is True,
         "the app was not running and healthy at the end of run %s." % run)
    need(app.get("crashes") == 0, "the app crashed during run %s." % run)

    started, built, finished = (parse_time(package.get(k)) for k in ("started", "built", "finished"))
    need(started <= built <= finished, "the times of run %s are out of order." % run)
    need(finished <= now + datetime.timedelta(minutes=10), "run %s ends in the future." % run)

    files = package.get("files")
    need(isinstance(files, list) and files, "run %s kept no evidence files." % run)
    names = set()
    for item in files:
        need(isinstance(item, dict) and FILE_NAME.match(str(item.get("name"))) and SHA256.match(str(item.get("sha256")))
             and isinstance(item.get("bytes"), int) and item["bytes"] > 0, "run %s lists an unusable evidence file." % run)
        need(item["name"] not in names, "run %s lists %s twice." % (run, item["name"]))
        names.add(item["name"])

    checks = package.get("checks")
    need(isinstance(checks, list) and checks, "run %s checked nothing." % run)
    seen = set()
    for check in checks:
        need(isinstance(check, dict) and CHECK_NAME.match(str(check.get("name"))) and check.get("result") in RESULTS
             and check.get("by") in ("script", "agent"), "run %s holds an unusable check." % run)
        need(check["name"] not in seen, 'run %s lists the check "%s" twice.' % (run, check["name"]))
        seen.add(check["name"])
        need(check["result"] == "PASS", 'run %s: "%s" is %s.' % (run, check["name"], check["result"]))
        proof = check.get("evidence")
        need(isinstance(proof, list) and proof and all(p in names for p in proof),
             'run %s: "%s" points to no evidence file.' % (run, check["name"]))
        need(check["by"] != "script" or (isinstance(check.get("has"), list) and check["has"]),
             'run %s: "%s" does not say what the script read.' % (run, check["name"]))
        need(any(p.endswith(".png") for p in proof), 'run %s: "%s" has no screenshot.' % (run, check["name"]))
    need(any(c["by"] == "script" for c in checks),
         "run %s holds only the agent's word. At least one check must be read from the app by the script (`expect`)." % run)
    need(package.get("result") == "PASS", "run %s ended %s." % (run, package.get("result")))
    return run


def judge(body, files, digest, cfg, signers, now, screens=None):
    """Return (status, message). Raises Refused with the reason."""
    screens = screen_files(files, cfg) if screens is None else screens
    touched = [p for p in files if is_under(p, cfg["protected"])]
    if not touched:
        return "not-applicable", "no protected paths changed."
    if all(is_under(p, cfg["dependency_manifests"]) for p in touched):
        return "not-applicable", "only dependency manifests changed; the functions tests cover them."
    sections = read_body(body)
    need(len(sections) == 1, "include exactly one ## Verification section in the PR description.")
    lines, blocks = sections[0]
    results, evidence, reasons = (values(lines, k) for k in ("Result", "Evidence", "Reason"))
    how = ("include Result: PASS, Evidence: ~/verify-evidence/%s/<run-folder> and the run's evidence package, "
           "or Result: not-needed and a real Reason:." % cfg["app"])

    if results == ["not-needed"]:
        need(evidence in ([], [""]) and not blocks and len(reasons) == 1, how)
        reason = reasons[0]
        need(len(reason) >= 20 and len(re.findall(r"\w{2,}", reason)) >= 4 and not re.match(r"^<[^>]+>$", reason),
             "Reason: must say in a sentence why the running app cannot show a difference.")
        need(not screens, "not-needed is not accepted when a screen changes (%s). Verify it, or report it as blocked." % ", ".join(screens[:1]))
        return "not-needed", "valid verification (not-needed): %s" % reason

    need(results not in (["FAIL"], ["BLOCKED"]), "the PR itself says that its verification is %s." % "".join(results))
    need(results == ["PASS"] and len(evidence) == 1 and reasons in ([], [""]), how)
    named = re.match(r"^(?:~/|/)?(?:[^\s<>:`]+/)?verify-evidence/" + re.escape(cfg["app"]) + "/(" + RUN_ID + ")/?$",
                     re.sub(r"^`([^`]+)`$", r"\1", evidence[0]))
    need(named, how)
    need(blocks, "Result: PASS needs the signed evidence package of the run (`evidence.py attach`). A folder name proves nothing.")
    need(digest is not None, "the code digest of this PR is unknown.")
    packages = [split_block(b) for b in blocks]
    runs = [judge_package(p, s, cfg, digest, signers, now) for p, s in packages]
    need(len(set(runs)) == len(runs), "the same run is attached twice.")
    need(named.group(1) in runs, "Evidence: names run %s, but the attached package is %s." % (named.group(1), ", ".join(runs)))
    typed = sorted(m.group(1) for m in (re.match(r"^ {0,3}[-*+][ \t]+((?:PASS|FAIL|BLOCKED): .*?)[ \t]*$", line) for line in lines) if m)
    signed = sorted("%s: %s" % (c["result"], c["name"]) for p, _ in packages for c in p["checks"])
    need(typed == signed, "the list of checks in the PR is not the signed list. Run `evidence.py attach` again; do not edit it.")
    table = ["valid verification (pass) for app code %s." % digest[:12]]
    for package, _ in packages:
        for check in package["checks"]:
            tries = check.get("attempts", 1)
            read = ["shows %s" % json.dumps(t, ensure_ascii=False) for t in check.get("has", [])]
            read += ["no longer shows %s" % json.dumps(t, ensure_ascii=False) for t in check.get("missing", [])]
            table.append("  PASS  %s  [%s%s]  %s%s" % (
                check["name"], "read by the script" if check["by"] == "script" else "judged by the agent",
                ", try %s" % tries if tries != 1 else "", package["run"], "\n          " + "; ".join(read) if read else ""))
    return "pass", "\n".join(table)


# --- commands ----------------------------------------------------------------------------------

def read_text(path):
    try:
        with open(path, encoding="utf-8") as f:
            return f.read()
    except (OSError, UnicodeDecodeError) as error:
        raise BadInput("could not read %s: %s" % (path, error))


def load_config(path):
    try:
        cfg = json.loads(read_text(path))
    except ValueError as error:
        raise BadInput("%s is not JSON: %s" % (path, error))
    for key in ("protected", "build_inputs", "screen", "screen_except", "dependency_manifests"):
        if not isinstance(cfg.get(key), list):
            raise BadInput("%s needs a list %s" % (path, key))
    if not cfg.get("app"):
        raise BadInput("%s needs app" % path)
    return cfg


def cmd_gate(args):
    cfg = load_config(args.config)
    digest = screens = None
    if args.files_file:
        try:
            files = json.loads(read_text(args.files_file))
        except ValueError as error:
            raise BadInput("files must be a JSON array of changed paths: %s" % error)
        if not isinstance(files, list) or any(not isinstance(p, str) or not p for p in files):
            raise BadInput("files must be a JSON array of nonempty path strings.")
        digest = args.digest
    elif args.base and args.head:
        files = changed_files(args.repo, args.base, args.head)
        digest = code_digest(args.repo, args.base, args.head, cfg)
        screens = screen_files(files, cfg, args.repo, (merge_base(args.repo, args.base, args.head), args.head))
    else:
        raise BadInput("gate needs --base and --head, or --files-file")
    signers = read_text(args.signers) if os.path.exists(args.signers) else ""
    now = parse_time(args.now) if args.now else datetime.datetime.now(datetime.timezone.utc)
    try:
        status, message = judge(read_text(args.body_file), files, digest, cfg, signers, now, screens)
    except Refused as refusal:
        status, message = "refused", str(refusal)
    print("Evidence gate: %s" % message, file=sys.stderr if status == "refused" else sys.stdout)
    if args.summary:
        with open(args.summary, "a", encoding="utf-8") as f:
            f.write("### Evidence: %s\n\n```text\n%s\n```\n" % (status, message))
    return 1 if status == "refused" else 0


def cmd_digest(args):
    print(code_digest(args.repo, args.base, args.head, load_config(args.config)))
    return 0


def code_identity(repo, base, cfg):
    dirty = git(repo, "status", "--porcelain", "--untracked-files=no").decode().strip()
    untracked = [p for p in git(repo, "ls-files", "--others", "--exclude-standard", "-z").decode("utf-8", "replace").split("\0")
                 if p and is_under(p, cfg["protected"] + cfg["build_inputs"])]
    return {"commit": git(repo, "rev-parse", "HEAD").decode().strip(),
            "digest": code_digest(repo, base, "HEAD", cfg),
            "clean": not dirty and not untracked}


def cmd_code(args):
    code = code_identity(args.repo, args.base, load_config(args.config))
    print(json.dumps(code, sort_keys=True))
    if not code["clean"]:
        print("evidence: the checkout has uncommitted changes; the gate will refuse this run. Commit first.", file=sys.stderr)
    return 0


def tree_texts(nodes):
    for node in nodes if isinstance(nodes, list) else [nodes]:
        if isinstance(node, dict):
            for key in ("AXLabel", "AXUniqueId", "AXValue"):
                # The app's own name is on every screen, so it proves none.
                if node.get("type") != "Application" and node.get(key) not in (None, ""):
                    yield str(node[key])
            for text in tree_texts(node.get("children") or []):
                yield text


def tree_problem(path, has, missing):
    """Why the tree does not show what is expected, or None. Matches a whole label, id or value, or a part with *."""
    try:
        texts = list(tree_texts(json.loads(read_text(path))))
    except ValueError:
        return "the accessibility tree is not readable"
    if not texts:
        return "the accessibility tree is empty"

    def found(wanted):
        part = wanted.startswith("*") and wanted.endswith("*") and len(wanted) > 2
        return any(wanted[1:-1] in t if part else wanted == t for t in texts)

    for wanted in has:
        if not found(wanted):
            return "not on screen: %s" % wanted
    for wanted in missing:
        if found(wanted):
            return "still on screen: %s" % wanted
    return None


def checks_path(folder):
    return os.path.join(folder, "checks.jsonl")


def record(folder, name, result, by, evidence, note="", **read):
    name = name.strip()
    if not CHECK_NAME.match(name):
        raise BadInput("a check name is one plain line of 8 to 140 characters without < > ` |")
    for item in evidence:
        if os.path.basename(item) != item or not FILE_NAME.match(item) or not os.path.isfile(os.path.join(folder, item)):
            raise BadInput("no such evidence file in this run: %s" % item)
    # A package made before this check no longer tells the whole story: `finish` has to run again.
    for old in ("package.json", "verification.md"):
        if os.path.exists(os.path.join(folder, old)):
            os.remove(os.path.join(folder, old))
    with open(checks_path(folder), "a", encoding="utf-8") as f:
        f.write(json.dumps({"name": name, "result": result, "by": by, "evidence": evidence, "note": note, **read}) + "\n")
    print("evidence: %s  %s%s" % (result, name, "  (%s)" % note if note else ""))


def cmd_expect(args):
    if not args.has:
        raise BadInput("expect needs --has TEXT: what is gone proves nothing until the screen shows what should be there")
    problem = tree_problem(os.path.join(args.folder, args.tree), args.has, args.missing)
    if args.probe:
        return 1 if problem else 0
    record(args.folder, args.name, "FAIL" if problem else "PASS", "script", [args.shot, args.tree], problem or "",
           has=args.has, missing=args.missing)
    return 1 if problem else 0


def cmd_mark(args):
    record(args.folder, args.name, args.result.upper(), "agent", args.evidence, args.note)
    return 0


def read_checks(folder):
    """The last try of each check counts and the package says how many tries it took.

    An agent's word never replaces what the script read as FAIL.
    """
    checks = {}
    if os.path.exists(checks_path(folder)):
        for line in read_text(checks_path(folder)).splitlines():
            item = json.loads(line)
            item.pop("note", None)
            before = checks.get(item["name"], {"attempts": 0})
            if before.get("by") == "script" and before["result"] != "PASS" and item["by"] == "agent":
                item = dict(before)
            item["attempts"] = before["attempts"] + 1
            checks[item["name"]] = item
    return list(checks.values())


def overall(checks, app_end):
    if not app_end["running"] or not app_end["healthy"] or app_end["crashes"]:
        return "FAIL"
    results = [c["result"] for c in checks]
    if "FAIL" in results:
        return "FAIL"
    return "BLOCKED" if not results or "BLOCKED" in results else "PASS"


def section(package, signature):
    lines = ["## Verification", "", "Result: %s" % package["result"],
             "Evidence: ~/verify-evidence/%s/%s/" % (package["app"], package["run"]), ""]
    lines += ["- %s: %s" % (c["result"], c["name"]) for c in package["checks"]]
    lines += ["", "<details><summary>Evidence package (made and signed by the verify run)</summary>", "",
              "```" + NAMESPACE, canonical(package).decode(), signature, "```", "", "</details>", ""]
    return "\n".join(lines)


def cmd_pack(args):
    cfg = load_config(args.config)
    checks = read_checks(args.folder)
    files = []
    for name in sorted(os.listdir(args.folder)):
        path = os.path.join(args.folder, name)
        if FILE_NAME.match(name) and os.path.isfile(path):
            with open(path, "rb") as f:
                data = f.read()
            if data:  # an app that did not answer leaves an empty tree file
                files.append({"name": name, "sha256": hashlib.sha256(data).hexdigest(), "bytes": len(data)})
    app_end = {"running": args.running == "yes", "healthy": args.healthy == "yes", "crashes": args.crashes}
    package = {"schema": 1, "app": cfg["app"], "run": os.path.basename(os.path.abspath(args.folder)),
               "code": json.loads(read_text(args.code_file)), "started": args.started, "built": args.built,
               "device": {"model": args.device, "os": args.os, "lang": args.lang, "backend": args.backend},
               "finished": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
               "app_end": app_end, "checks": checks, "files": files, "result": overall(checks, app_end)}
    signature = sign(package, args.key)
    with open(os.path.join(args.folder, "package.json"), "w", encoding="utf-8") as f:
        f.write(json.dumps(package, indent=1, sort_keys=True) + "\n")
    with open(os.path.join(args.folder, "verification.md"), "w", encoding="utf-8") as f:
        f.write(section(package, signature))
    print("evidence: %s (%d checks, %d files). PR section: %s"
          % (package["result"], len(checks), len(files), os.path.join(args.folder, "verification.md")))
    return 0


def replace_section(body, new):
    """Swap the ## Verification section of a PR body for a new one; add it at the end when there is none."""
    out, skipping, done = [], False, False
    for kind, line, _ in walk_body(body):
        if kind == "text" and SECTION.match(line):
            skipping = True
            if not done:
                out += new.rstrip("\n").split("\n") + [""]
                done = True
        elif kind == "text" and NEXT_SECTION.match(line):
            skipping = False
        if not skipping:
            out.append(line)
    if not done:
        out += ["", new.rstrip("\n"), ""]
    return "\n".join(out)


BODY_LIMIT = 65536  # GitHub refuses a longer PR body


def gh(*args, **kw):
    try:
        done = subprocess.run(["gh", "api"] + list(args), stdout=subprocess.PIPE, stderr=subprocess.PIPE, **kw)
    except OSError as error:
        raise BadInput("gh is not available: %s" % error)
    if done.returncode != 0:
        raise BadInput("gh api failed: %s" % done.stderr.decode("utf-8", "replace").strip()[:300])
    return done.stdout.decode("utf-8")


def cmd_attach(args):
    parts = [read_text(os.path.join(folder, "verification.md")) for folder in args.folder]
    # The second run of a PR adds its checks and package under the first one's declaration.
    new = "\n".join([parts[0]] + [re.split(r"^Evidence:.*$", p, maxsplit=1, flags=re.M)[-1].strip("\n") + "\n" for p in parts[1:]])
    url = "repos/{owner}/{repo}/pulls/%d" % args.pr
    body = replace_section(gh(url, "--jq", '.body // ""').rstrip("\n"), new)
    if len(body) > BODY_LIMIT:
        raise BadInput("the PR body would have %d characters; GitHub takes %d. Shorten the rest of the body or split the run."
                       % (len(body), BODY_LIMIT))
    if args.dry_run:
        print(body)
        return 0
    gh("-X", "PATCH", url, "--input", "-", "--silent", input=json.dumps({"body": body}).encode())
    print("evidence: PR #%d now carries the package of %s" % (args.pr, ", ".join(os.path.basename(os.path.abspath(f)) for f in args.folder)))
    return 0


def cmd_keygen(args):
    if not os.path.exists(args.key):
        os.makedirs(os.path.dirname(args.key), mode=0o700, exist_ok=True)
        subprocess.run(["ssh-keygen", "-q", "-t", "ed25519", "-N", "", "-C", NAMESPACE, "-f", args.key], check=True)
    kind, blob = read_text(args.key + ".pub").split()[:2]
    print('%s namespaces="%s" %s %s' % (PRINCIPAL, NAMESPACE, kind, blob))
    return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--config", default=os.path.join(HERE, "evidence-config.json"))
    sub = parser.add_subparsers(dest="command", required=True)

    p = sub.add_parser("gate"); p.set_defaults(run=cmd_gate)
    p.add_argument("--body-file", required=True)
    p.add_argument("--repo", default=".")
    p.add_argument("--base"); p.add_argument("--head")
    p.add_argument("--files-file"); p.add_argument("--digest"); p.add_argument("--now")
    p.add_argument("--signers", default=os.path.join(HERE, "evidence-signers"))
    p.add_argument("--summary")

    p = sub.add_parser("digest"); p.set_defaults(run=cmd_digest)
    p.add_argument("--repo", default="."); p.add_argument("--base", required=True); p.add_argument("--head", default="HEAD")

    p = sub.add_parser("code"); p.set_defaults(run=cmd_code)
    p.add_argument("--repo", default="."); p.add_argument("--base", required=True)

    p = sub.add_parser("expect"); p.set_defaults(run=cmd_expect)
    p.add_argument("--folder", required=True); p.add_argument("--name", default="")
    p.add_argument("--tree", required=True); p.add_argument("--shot", default="")
    p.add_argument("--has", action="append", default=[]); p.add_argument("--missing", action="append", default=[])
    p.add_argument("--probe", action="store_true", help="only test, record nothing")

    p = sub.add_parser("mark"); p.set_defaults(run=cmd_mark)
    p.add_argument("--folder", required=True); p.add_argument("--name", required=True)
    p.add_argument("--result", required=True, choices=["pass", "fail", "blocked"])
    p.add_argument("--evidence", action="append", default=[]); p.add_argument("--note", default="")

    p = sub.add_parser("pack"); p.set_defaults(run=cmd_pack)
    p.add_argument("--folder", required=True); p.add_argument("--key", default=DEFAULT_KEY)
    for name in ("--code-file", "--device", "--os", "--lang", "--backend", "--started", "--built"):
        p.add_argument(name, required=True)
    p.add_argument("--running", required=True, choices=["yes", "no"]); p.add_argument("--healthy", required=True, choices=["yes", "no"])
    p.add_argument("--crashes", required=True, type=int)

    p = sub.add_parser("attach"); p.set_defaults(run=cmd_attach)
    p.add_argument("--pr", type=int, required=True); p.add_argument("--folder", action="append", required=True)
    p.add_argument("--dry-run", action="store_true")

    p = sub.add_parser("keygen"); p.set_defaults(run=cmd_keygen)
    p.add_argument("--key", default=DEFAULT_KEY)

    args = parser.parse_args(argv)
    try:
        return args.run(args)
    except BadInput as error:
        print("Evidence: %s" % error, file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
