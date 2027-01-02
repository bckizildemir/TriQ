#!/usr/bin/env bash
# Tests Scripts/local-config.sh and the Release guard Scripts/check_release_config.sh in a throwaway tree.
# Every value here is made up.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
scratch=$(mktemp -d)
trap 'rm -rf "${scratch:?}"' EXIT
mkdir -p "$scratch/repo/Scripts" "$scratch/repo/TTB" "$scratch/repo/Config"
cp -R "$root/Config/Firebase" "$scratch/repo/Config/"
cp "$root/TTB/Secrets.xcconfig.template" "$scratch/repo/TTB/"
cp "$root/Scripts/local-config.sh" "$root/Scripts/check_release_config.sh" \
  "$root/Scripts/install-git-hook.sh" "$scratch/repo/Scripts/"
cd "$scratch/repo"
git init -q
export TRIQ_CONFIG_DIR="$scratch/store"
fail() { echo "FAIL: $1" >&2; exit 1; }
prod=TTB/GoogleService-Info-Production.plist

out=$(Scripts/local-config.sh 2>&1) && fail "passed with no stored files"
[[ "$out" == *API_KEY_SETUP.md* ]] || fail "the error does not say what to do: $out"

release() { env CONFIGURATION=Release SRCROOT="$PWD" ACTION="${1:-build}" CODE_SIGNING_ALLOWED="${2:-YES}" \
  TRIQ_ALLOW_PLACEHOLDER_FIREBASE="${3:-}" sh Scripts/check_release_config.sh 2>&1; }
refused() { # refused <reason> [release args]
  local reason=$1 out; shift
  out=$(release "$@") && fail "Release accepted: $reason"
  [[ "$out" == *"Release refused"*"$reason"* ]] || fail "wrong refusal for '$reason': $out"
}

refused "is missing"
Scripts/local-config.sh --placeholders >/dev/null
refused "production project"
cp TTB/GoogleService-Info-Staging.plist "$prod"
refused "production project"
# Right project, still the placeholder key.
sed 's/triq-production-placeholder/ttbp-9d652/g' Config/Firebase/GoogleService-Info-Production.example.plist > "$prod"
refused "no real API key"
# Made-up keys, put together here so that no file holds one.
key() { printf 'AIza%s' "$1_made_up_key_made_up_key_made_up_key_" | cut -c1-39; }
plist() { # plist <environment> <project> <project number> <key>
  sed "s/triq-[a-z]*-placeholder/$2/g; s/A-PLACEHOLDER-NOT-A-REAL-KEY-0*/$4/; s/000000000000</$3</; s/1:000000000000:/1:$3:/" \
    "Config/Firebase/GoogleService-Info-$1.example.plist"
}
staging_number=$(sed -n 's/^TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID *= *1:\([0-9]*\):.*/\1/p' TTB/Secrets.xcconfig.template)
staging=TTB/GoogleService-Info-Staging.plist
# The production project number is pinned in the guard, as the staging one is in the template.
number=$(sed -n 's/^prod_number=//p' Scripts/check_release_config.sh)
plist Production ttbp-9d652 "$number" "$(key prod)" > "$scratch/real.plist"
plist Staging triq-staging-20261217 "$staging_number" "$(key stage)" > "$scratch/staging.plist"
cp "$scratch/staging.plist" "$staging"
cp "$scratch/real.plist" "$prod"
release >/dev/null || fail "Release refused a complete production plist"

# A production plist with parts of another project.
for other in "$staging_number" 123456789012; do
  plist Production ttbp-9d652 "$other" "$(key prod)" > "$prod"
  refused "app of another project"
done
sed 's/:ios:[0-9a-f]*</:ios:</' "$scratch/real.plist" > "$prod"
refused "app of another project"
sed 's/ttbp-9d652.firebasestorage.app/other.firebasestorage.app/' "$scratch/real.plist" > "$prod"
refused "Storage bucket"
sed "s/<string>$number</<string>999999999999</" "$scratch/real.plist" > "$prod"
refused "GCM_SENDER_ID"
plist Production ttbp-9d652 "$number" AIza-short > "$prod"
refused "no real API key"

# One key in both files: a Debug build would talk to production, or a Release build to staging.
debug() { env CONFIGURATION=Debug SRCROOT="$PWD" sh Scripts/check_release_config.sh 2>&1; }
cp "$scratch/real.plist" "$prod"
debug >/dev/null || fail "Debug refused two separate plists"
plist Staging triq-staging-20261217 "$staging_number" "$(key prod)" > "$staging"
out=$(debug) && fail "Debug accepted the production key in the staging plist"
[[ "$out" == *"same API key"* ]] || fail "wrong refusal: $out"
refused "same API key"
# The same file in the other forms Xcode accepts: one line, and binary.
for form in compact binary; do
  python3 -I - "$form" "$staging" "$prod" <<'PY'
import plistlib, sys
for path in sys.argv[2:]:
    data = plistlib.load(open(path, "rb"))
    if sys.argv[1] == "binary":
        raw = plistlib.dumps(data, fmt=plistlib.FMT_BINARY)
    else:
        raw = b"".join(line.strip() for line in plistlib.dumps(data).splitlines())
    open(path, "wb").write(raw)
PY
  out=$(debug) && fail "Debug accepted one key in both plists ($form)"
  [[ "$out" == *"same API key"* ]] || fail "wrong refusal ($form): $out"
done
echo "not a plist" > "$staging"
out=$(debug) && fail "Debug accepted a staging plist it cannot read"
[[ "$out" == *"cannot be read"* ]] || fail "wrong refusal: $out"
Scripts/local-config.sh --placeholders >/dev/null
cp Config/Firebase/GoogleService-Info-Staging.example.plist "$staging"
cp Config/Firebase/GoogleService-Info-Production.example.plist "$prod"
debug >/dev/null || fail "Debug refused the placeholders, which CI and forks build on"

# The compile-only override works only for an unsigned build that is not an archive.
cp Config/Firebase/GoogleService-Info-Production.example.plist "$prod"
release build NO YES >/dev/null || fail "the CI compile check was refused"
refused "production project" build YES YES
refused "production project" install NO YES
refused "production project" build NO

# A real file is never overwritten; a placeholder is replaced by the stored file.
mkdir -p "$scratch/store"
cp "$scratch/real.plist" "$scratch/store/GoogleService-Info-Production.plist"
cp "$scratch/staging.plist" "$scratch/store/GoogleService-Info-Staging.plist"
secrets=TTB/Secrets.xcconfig
echo "TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY = stored" > "$scratch/store/Secrets.xcconfig"
Scripts/local-config.sh >/dev/null || fail "copy from the store failed"
cmp -s "$prod" "$scratch/real.plist" || fail "the placeholder was not replaced"
[[ -x .git/hooks/pre-commit ]] || fail "the secret scan hook was not installed"
echo "TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY = mine" > "$secrets"
Scripts/local-config.sh --placeholders >/dev/null
Scripts/local-config.sh >/dev/null
grep -q mine "$secrets" || fail "a real file was overwritten"
Scripts/local-config.sh --refresh >/dev/null || fail "--refresh failed"
grep -q stored "$secrets" || fail "--refresh kept an old file"

# A Secrets.xcconfig from before the pin, and a placeholder in the store, are both reported.
echo "POSTHOG_HOST = x" > "$secrets"
out=$(Scripts/local-config.sh 2>&1) && fail "passed without the staging key pin"
[[ "$out" == *"has no TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY"* ]] || fail "wrong message: $out"
cp Config/Firebase/GoogleService-Info-Staging.example.plist "$scratch/store/GoogleService-Info-Staging.plist"
out=$(Scripts/local-config.sh --refresh 2>&1) && fail "took a placeholder from the store"
[[ "$out" == *"missing or a placeholder"* ]] || fail "wrong message: $out"
echo "local-config tests: missing files and Release on placeholder or staging fail; a real plist passes"
