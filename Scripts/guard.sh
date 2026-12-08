#!/bin/sh
# Cross-file checks that SwiftLint (one file at a time) cannot do. CI job `guard` runs this; run it locally the same way.
#
# usage: Scripts/guard.sh [--write-allow]   --write-allow re-freezes Scripts/guard-model-conflicts.allow
# exit:  0 all checks pass, 1 a check failed.
#
# Checks:
#   1. Model conflicts: Scripts/check_model_conflicts.sh only prints; its exit code is always 0. This guard reads
#      its two real findings (a Codable/Identifiable type outside TTB/Models, a duplicated type declaration line)
#      and fails on any line not frozen in Scripts/guard-model-conflicts.allow. Existing hits are frozen there.
#      The script's "nested type definitions" section is a no-op (its grep pattern needs a newline, which grep
#      lines never contain), so it is not read.
#   2. Model usage: Scripts/check_model_usage.sh is a listing tool for a human ("review each file listed"), not a
#      check. The guard only proves it still runs and still finds the `Question` model definition.
#   3. Test file names (.claude/rules/testing.md): a file under Tests/ or TTBUITests/ that holds an XCTestCase or a
#      @Test must be named *Tests.swift, and a *Tests.swift file must hold one (Tests/Support/ is exempt).
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
allow=Scripts/guard-model-conflicts.allow
tmp=${TMPDIR:-/tmp}/guard.$$
mkdir -p "$tmp"
trap 'rm -rf "$tmp"' EXIT
status=0

# 1. Model conflicts, as "<section>: <line>" rows, sorted so the order does not depend on the file system.
bash Scripts/check_model_conflicts.sh 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | awk '
  /^Checking for model definitions outside/ { s = 1; next }
  /^Checking for nested/                    { s = 0; next }
  /^Checking for duplicate/                 { s = 2; next }
  /^Model conflict check completed/         { s = 0; next }
  s && NF                                   { print s ": " $0 }' | LC_ALL=C sort > "$tmp/conflicts.now"

if [ "${1:-}" = "--write-allow" ]; then
  cp "$tmp/conflicts.now" "$allow"
  echo "Froze $(wc -l < "$allow" | tr -d ' ') row(s) in $allow"
  exit 0
fi

LC_ALL=C sort "$allow" > "$tmp/conflicts.allowed"
new=$(LC_ALL=C comm -13 "$tmp/conflicts.allowed" "$tmp/conflicts.now")
if [ -n "$new" ]; then
  echo "guard FAIL 1 (model conflicts): new finding(s) from Scripts/check_model_conflicts.sh:"
  echo "$new" | sed 's/^/  /'
  echo "  Section 1 = Codable/Identifiable type outside TTB/Models; section 2 = duplicated type declaration."
  echo "  Fix the code, or if it is intended run Scripts/guard.sh --write-allow and review the diff."
  status=1
else
  echo "guard ok 1: no new model conflicts ($(wc -l < "$tmp/conflicts.now" | tr -d ' ') frozen)"
fi

# 2. Model usage listing still works.
if bash Scripts/check_model_usage.sh Question > "$tmp/usage.out" 2>&1 \
   && sed -n '/^Model Definition:/,/^$/p' "$tmp/usage.out" | grep -q '\.swift'; then
  echo "guard ok 2: check_model_usage.sh runs and finds the Question model"
else
  echo "guard FAIL 2: Scripts/check_model_usage.sh Question failed or found no Question model definition"
  status=1
fi

# 3. Test file names.
bad=""
for f in $(find Tests TTBUITests -name '*.swift' ! -path 'Tests/Support/*' | LC_ALL=C sort); do
  has=0
  grep -qE '^[[:space:]]*(@Test\b|([a-z]+[[:space:]]+)*class[[:space:]]+[A-Za-z0-9_]+[[:space:]]*:[[:space:]]*XCTestCase)' "$f" && has=1
  case "$f" in
    *Tests.swift) [ "$has" -eq 1 ] || bad="$bad
  $f: named *Tests.swift but holds no @Test or XCTestCase" ;;
    *) [ "$has" -eq 0 ] || bad="$bad
  $f: holds a test but is not named *Tests.swift" ;;
  esac
done
if [ -n "$bad" ]; then
  echo "guard FAIL 3 (test file names, .claude/rules/testing.md):$bad"
  status=1
else
  echo "guard ok 3: test files are named *Tests.swift"
fi

[ "$status" -eq 0 ] && echo "guard: all checks pass" || echo "guard: FAILED"
exit "$status"
