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
cp "$root/Scripts/local-config.sh" "$root/Scripts/check_release_config.sh" "$scratch/repo/Scripts/"
cd "$scratch/repo"
export TRIQ_CONFIG_DIR="$scratch/store"
fail() { echo "FAIL: $1" >&2; exit 1; }
prod=TTB/GoogleService-Info-Production.plist

out=$(Scripts/local-config.sh 2>&1) && fail "passed with no stored files"
[[ "$out" == *--from-history* ]] || fail "the error does not say what to do: $out"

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
sed 's/A-PLACEHOLDER-NOT-A-REAL-KEY-0*/AIza-made-up/; s/1:000000000000:/1:123:/' "$prod" > "$scratch/real.plist"
cp "$scratch/real.plist" "$prod"
release >/dev/null || fail "Release refused a complete production plist"
CONFIGURATION=Debug SRCROOT=/nonexistent sh Scripts/check_release_config.sh || fail "Debug was checked"

# The compile-only override works only for an unsigned build that is not an archive.
cp Config/Firebase/GoogleService-Info-Production.example.plist "$prod"
release build NO YES >/dev/null || fail "the CI compile check was refused"
refused "production project" build YES YES
refused "production project" install NO YES
refused "production project" build NO

# A real file is never overwritten; a placeholder is replaced by the stored file.
mkdir -p "$scratch/store"
cp "$scratch/real.plist" "$scratch/store/GoogleService-Info-Production.plist"
cp "$scratch/real.plist" "$scratch/store/GoogleService-Info-Staging.plist"
echo "KEY = stored" > "$scratch/store/Secrets.xcconfig"
Scripts/local-config.sh >/dev/null || fail "copy from the store failed"
cmp -s "$prod" "$scratch/real.plist" || fail "the placeholder was not replaced"
echo "KEY = mine" > TTB/Secrets.xcconfig
Scripts/local-config.sh --placeholders >/dev/null
[[ "$(cat TTB/Secrets.xcconfig)" == "KEY = mine" ]] || fail "a real file was overwritten"
echo "local-config tests: missing files and Release on placeholder or staging fail; a real plist passes"
