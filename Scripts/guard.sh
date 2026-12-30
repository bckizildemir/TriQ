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
#   4. Firebase environments (docs/adr/0014): Debug builds and every test talk to staging, never to production.
#      git tracks no real plist or Secrets.xcconfig; local ones name the right project and bundle; no plain GoogleService-Info.plist exists (a bare FirebaseApp.configure() would read it); no Swift file
#      calls FirebaseApp.configure() outside TTB/App/FirebaseEnvironment.swift; .firebaserc has no "default"
#      alias, so every deploy names --project; no web host is written in TTB/ outside TTB/App/AppWebHost.swift.
#      A local staging plist must be the registered one, with its app id in the template and its key in
#      TTB/Secrets.xcconfig. The Release build phase (Scripts/check_release_config.sh) must stay in the project.
#   5. Devices: TriQ is an iPhone app (owner decision, 2026-12-25). Every TARGETED_DEVICE_FAMILY in the project is 1.
#      Apple does not let an app drop a device it once shipped for, so iPad must not come back by accident.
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

# 4. Firebase environments.
prod_id=ttbp-9d652
plist_value() { # plist_value <file> <key>: the <string> right after <key>, or nothing
  sed -n "/<key>$2<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$1" 2>/dev/null | head -1
}
bad=""
[ -e TTB/GoogleService-Info.plist ] && bad="$bad
  TTB/GoogleService-Info.plist exists: a bare FirebaseApp.configure() would load it"
# The real plists and Secrets.xcconfig are local files (Scripts/local-config.sh): git must not hold them.
tracked=$(git ls-files 'TTB/GoogleService-Info*' TTB/Secrets.xcconfig 2>/dev/null)
[ -n "$tracked" ] && bad="$bad
  git tracks a local config file: $(echo "$tracked" | tr '\n' ' ')"
# A staging file must never name production, whatever else it holds. A checkout without one (CI) is fine here;
# Scripts/check_firebase_environment.py checks the examples and every local file that exists.
[ "$(plist_value TTB/GoogleService-Info-Staging.plist PROJECT_ID)" = "$prod_id" ] && bad="$bad
  TTB/GoogleService-Info-Staging.plist names the production project $prod_id"
calls=$(grep -rnE 'FirebaseApp\.configure\(' TTB --include='*.swift' | grep -v '^TTB/App/FirebaseEnvironment\.swift:' \
  | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
[ -n "$calls" ] && bad="$bad
  FirebaseApp.configure() outside TTB/App/FirebaseEnvironment.swift (use FirebaseConfigurator):
$(echo "$calls" | sed 's/^/    /')"
hosts=$(grep -rnE 'triq\.web\.app|ttbp-9d652\.(web\.app|firebaseapp\.com)' TTB --include='*.swift' --include='*.plist' \
  | grep -v '^TTB/App/AppWebHost\.swift:' | grep -vE '^[^:]+:[0-9]+:[[:space:]]*//' || true)
[ -n "$hosts" ] && bad="$bad
  a web host written outside TTB/App/AppWebHost.swift (a Debug build would link to production):
$(echo "$hosts" | sed 's/^/    /')"
grep -qE '"default"[[:space:]]*:' .firebaserc && bad="$bad
  .firebaserc has a \"default\" alias: every deploy must name --project prod or --project staging"
if ! python3 -I Scripts/check_firebase_environment.py; then
  bad="$bad
  Pinned Firebase environment wiring failed"
fi
if [ -n "$bad" ]; then
  echo "guard FAIL 4 (Firebase environments, docs/adr/0014):$bad"
  status=1
else
  echo "guard ok 4: Debug and tests stay off production"
fi

# 5. iPhone only.
project=TTB.xcodeproj/project.pbxproj
families=$(grep -nE 'TARGETED_DEVICE_FAMILY[[:space:]]*=' "$project" || true)
other=$(echo "$families" | grep -vE '=[[:space:]]*"?1"?;' || true)
if [ -z "$families" ] || [ -n "$other" ]; then
  echo "guard FAIL 5 (devices): $project must set TARGETED_DEVICE_FAMILY = 1 (iPhone) everywhere:"
  echo "${other:-no TARGETED_DEVICE_FAMILY found}" | sed 's/^/  /'
  status=1
else
  echo "guard ok 5: iPhone only ($(echo "$families" | wc -l | tr -d ' ') build settings)"
fi

[ "$status" -eq 0 ] && echo "guard: all checks pass" || echo "guard: FAILED"
exit "$status"
