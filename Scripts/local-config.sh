#!/usr/bin/env bash
# Puts the files git does not hold into this checkout: the two Firebase plists and TTB/Secrets.xcconfig.
# Run it once in every new clone or worktree.
#
# usage: Scripts/local-config.sh                  copy from ~/.config/triq/
#        Scripts/local-config.sh --from-history   first fill ~/.config/triq/ (only the files it lacks), then copy
#        Scripts/local-config.sh --placeholders   keyless examples, for CI and forks (the app cannot run on them)
# exit:  0 the three files are in place, 1 one is missing.
#
# A file that already holds real values is never overwritten.
set -euo pipefail
cd "$(dirname "$0")/.."

store="${TRIQ_CONFIG_DIR:-$HOME/.config/triq}"
# The last commit on main that still tracked the three files.
history_rev=28d844f
placeholder=A-PLACEHOLDER-NOT-A-REAL-KEY
files=(GoogleService-Info-Staging.plist GoogleService-Info-Production.plist Secrets.xcconfig)

example_of() {
  case "$1" in
    *.plist) echo "Config/Firebase/${1%.plist}.example.plist" ;;
    *) echo TTB/Secrets.xcconfig.template ;;
  esac
}
# True when the file exists and is not a copy of the keyless example.
is_real() { [[ -s "$1" ]] && ! grep -q "$placeholder" "$1"; }

mode="${1:-}"
case "$mode" in
  ""|--from-history|--placeholders) ;;
  *) echo "usage: Scripts/local-config.sh [--from-history|--placeholders]" >&2; exit 1 ;;
esac

if [[ "$mode" == --from-history ]]; then
  umask 077
  mkdir -p "$store"
  for name in "${files[@]}"; do
    [[ -e "$store/$name" ]] && continue
    tracked="TTB/$name"
    [[ "$name" == Secrets.xcconfig ]] && tracked=TTB/Secrets.xcconfig.template
    # This checkout's own file first: a Secrets.xcconfig may hold local values history does not have.
    if is_real "TTB/$name"; then
      cp "TTB/$name" "$store/$name"
    else
      git cat-file -e "$history_rev:$tracked" 2>/dev/null \
        || { echo "local-config: $history_rev is not in this clone; run: git fetch --unshallow" >&2; exit 1; }
      git show "$history_rev:$tracked" > "$store/$name"
      [[ "$name" != Secrets.xcconfig ]] || echo "local-config: warning: this checkout has no real Secrets.xcconfig, so the copy
  from history has no local values such as POSTHOG_API_KEY. If another checkout has them, copy its file over
  $store/$name before a release." >&2
    fi
    echo "local-config: saved $store/$name"
  done
  umask 022
fi

missing=0
for name in "${files[@]}"; do
  target="TTB/$name"
  if [[ "$mode" == --placeholders ]]; then
    source=$(example_of "$name")
  else
    source="$store/$name"
  fi
  if is_real "$target"; then
    echo "local-config: kept $target"
  elif [[ -s "$source" ]]; then
    cp "$source" "$target"
    echo "local-config: wrote $target"
  else
    echo "local-config: $source is missing, so $target was not written." >&2
    missing=1
  fi
done

if [[ "$missing" -ne 0 ]]; then
  cat >&2 <<EOF

Fix: run  Scripts/local-config.sh --from-history
(copies the values this repository tracked until $history_rev into $store/), or download the plist of each app
from the Firebase console into $store/ under the names above.
A fork or CI, with no Firebase project: Scripts/local-config.sh --placeholders
EOF
  exit 1
fi
