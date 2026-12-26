#!/bin/sh
# Shows that the rules added for the retry, Cancel and late answers can tell right from wrong.
# Each line changes a copy of the model and runs TLC with one rule; the model in this folder is not touched.
#   TLA2TOOLS=<tla2tools.jar> .claude/skills/formal-guest-upgrade-identity/mutants.sh
# Exit 0: every copy gave the expected result.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
jar=${TLA2TOOLS:-$HOME/.cache/tla2tools/1.7.4/tla2tools.jar}
status=0

# run <label> <rule> <breaks|holds> <python statements that edit s>
run() {
  work=$(mktemp -d "${TMPDIR:-/tmp}/mutant.XXXXXX")
  python3 - "$here/GuestUpgradeIdentity.tla" "$work/GuestUpgradeIdentity.tla" "$4" <<'PY'
import sys
src, dst, edit = sys.argv[1:]
s = open(src).read()

def sub(action, old, new):
    """Replaces old inside one action; fails when the model no longer has it."""
    global s
    a = s.index("\n" + action + " ==") + 1
    b = s.index("\n\n", a)
    assert old in s[a:b], (action, old)
    s = s[:a] + s[a:b].replace(old, new, 1) + s[b:]

def drop(action):
    """The action never happens."""
    global s
    head = "\n" + action + " ==\n"
    assert head in s, action
    s = s.replace(head, head + "  /\\ FALSE\n", 1)

exec(edit)
open(dst, "w").write(s)
PY
  printf 'SPECIFICATION Spec\nINVARIANT %s\n' "$2" > "$work/GuestUpgradeIdentity.cfg"
  if (cd "$work" && java -cp "$jar" tlc2.TLC -config GuestUpgradeIdentity.cfg GuestUpgradeIdentity.tla > tlc.out 2>&1); then
    got=holds
  elif grep -q "Invariant $2 is violated" "$work/tlc.out"; then
    got=breaks
  else
    got=error
  fi
  if [ "$got" = "$3" ]; then echo "ok    $2 $3: $1"; else echo "FAIL  $2 $got, wanted $3: $1 ($work/tlc.out)"; status=1; fi
}

# Rules that hold on the code: each breaks on a broken copy.
run "a retry links again" LinkOnlyAGuest breaks \
  'sub("RetryTaps", "up\x27 = \"retry\"", "up\x27 = \"link\"")'
run "a retry makes a new account" OneAccountPerForm breaks \
  'sub("RetryTaps", "/\\ up\x27 = \"retry\"", "/\\ up\x27 = \"retry\" /\\ device\x27 = \"s\""); sub("RetryTaps", "<<device, ", "<<")'
run "Cancel is off while a call runs" FormCanBeLeft breaks \
  'sub("CancelForm", "/\\ form\n", "/\\ form /\\ up = \"idle\"\n")'

# Rules the code breaks: each holds once its cause is taken away, so the cause is the stated one.
run "as the code is" FinishedUpgradeHasItsName breaks 'pass'
run "without the sleep and the late release" FinishedUpgradeHasItsName holds \
  'drop("TakenWhileSuspended"); drop("LateReleaseSameName")'
run "as the code is" LostNameIsRemembered breaks 'pass'
run "kill after the link alone" LostNameIsRemembered breaks \
  'drop("LinkCommitsAnswerLost"); drop("LateReleaseSameName"); drop("Claim2Fails")'
run "without kill, lost link answer, late release, silent claim 2 failure" LostNameIsRemembered holds \
  'drop("AppKilled"); drop("LinkCommitsAnswerLost"); drop("LateReleaseSameName"); drop("Claim2Fails")'
run "as the code is" HeldNameIsShown breaks 'pass'
run "without the late release of an earlier name" HeldNameIsShown holds 'drop("LateReleaseOtherName")'

# The retry is really walked: "no retry ever saves a name" must be false.
run "a retry can finish the account" NoRetrySaves breaks \
  's = s.replace("\nTypeOK ==", "\nNoRetrySaves == up # \"retry\" \\/ ~FreeFor(\"g\")\n\nTypeOK ==", 1)'
exit $status
