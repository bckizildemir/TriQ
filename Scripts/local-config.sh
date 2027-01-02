#!/usr/bin/env bash
# Puts the files git does not hold into this checkout: the two Firebase plists and TTB/Secrets.xcconfig.
# It also turns on the secret scan before each commit. Run it once in every new clone or worktree.
#
# usage: Scripts/local-config.sh                 copy from ~/.config/triq/; a file with real values is kept
#        Scripts/local-config.sh --refresh       the same, and replace every file (after a key changed)
#        Scripts/local-config.sh --placeholders  keyless examples, for CI and forks (the app cannot run on them)
# exit:  0 the three files are in place, 1 one is missing or incomplete.
set -euo pipefail
cd "$(dirname "$0")/.."

store="${TRIQ_CONFIG_DIR:-$HOME/.config/triq}"
placeholder=A-PLACEHOLDER-NOT-A-REAL-KEY
pin=TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY
files=(GoogleService-Info-Staging.plist GoogleService-Info-Production.plist Secrets.xcconfig)

mode="${1:-}"
case "$mode" in
  ""|--refresh|--placeholders) ;;
  *) echo "usage: Scripts/local-config.sh [--refresh|--placeholders]" >&2; exit 1 ;;
esac

example_of() {
  case "$1" in
    *.plist) echo "Config/Firebase/${1%.plist}.example.plist" ;;
    *) echo TTB/Secrets.xcconfig.template ;;
  esac
}
# True when the file exists and is not a copy of the keyless example.
is_real() { [[ -s "$1" ]] && ! grep -q "$placeholder" "$1"; }

bad=0
for name in "${files[@]}"; do
  target="TTB/$name"
  if [[ "$mode" == --placeholders ]]; then
    source=$(example_of "$name")
  else
    source="$store/$name"
  fi
  if [[ "$mode" != --refresh ]] && is_real "$target"; then
    echo "local-config: kept $target"
  elif [[ "$mode" == --placeholders && -s "$source" ]] || is_real "$source"; then
    cp "$source" "$target"
    echo "local-config: wrote $target"
  else
    echo "local-config: $source is missing or a placeholder, so $target was not written." >&2
    bad=1
  fi
done

# A Secrets.xcconfig from before the staging key was pinned builds, but the Debug app stops at launch.
if [[ -s TTB/Secrets.xcconfig ]] && ! grep -Eq "^$pin[[:space:]]*=[[:space:]]*[^[:space:]]" TTB/Secrets.xcconfig; then
  echo "local-config: TTB/Secrets.xcconfig has no $pin. Add it to $store/Secrets.xcconfig, then run with --refresh." >&2
  bad=1
fi

# The files matter more than the hook: CI scans every PR anyway.
[[ "$mode" == --placeholders ]] || Scripts/install-git-hook.sh || echo "local-config: no secret scan before commits" >&2

if [[ "$bad" -ne 0 ]]; then
  cat >&2 <<EOF

Fix: fill $store/ as Documentation/API_KEY_SETUP.md says ("A new machine"), then run this again.
A fork or CI, with no Firebase project: Scripts/local-config.sh --placeholders
EOF
  exit 1
fi
