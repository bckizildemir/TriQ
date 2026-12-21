#!/bin/bash
# Run every formal skill's own check and fail if any fails.
#   Scripts/formal-skills.sh              every skill
#   Scripts/formal-skills.sh <filter>     only skills whose folder name contains <filter>
#
# Scripts/formal.sh only model-checks the saved .cfg files, so it stays green when the code moves
# away from a model. A skill's run.sh (or check.sh) also checks the model against the code: flags
# read from the code, the real code replayed, known findings that must still break. Its exit status
# is the gate (0 = the known result).
#
# A skill with only a check.sh needs the /statechart tool (STATECHART=<its script>). Without it the
# skill is listed as skipped, not failed. CI checks out a pinned copy of the tool and sets STATECHART.
#
# Staleness: each skill lists the files its model describes in covered.txt, and its SKILL.md names the
# sync commit (`Sync commit: `<sha>``) at which the model was last confirmed against them. When a covered
# file changed after the sync commit, the skill fails as STALE: re-read the change against the model
# (fix the model if it no longer describes the code), then move the sync commit forward in the same PR.
# A skill without covered.txt or a sync commit, or a covered file that is gone, also fails.
# FORMAL_STALE=warn turns STALE into a warning, for a local run while you are re-syncing a model.
#
# Needs Java 11+, node, `npm ci` in functions/ (for the replays), and TLA2TOOLS pointing at
# tla2tools.jar 1.7.4 (Scripts/formal.sh downloads it). FORMAL_SKILLS_DIR overrides the skills
# folder (tests).
set -uo pipefail
cd "$(dirname "$0")/.."
SKILLS_DIR="${FORMAL_SKILLS_DIR:-.claude/skills}"
FILTER="${1:-}"
export TLA2TOOLS="${TLA2TOOLS:-$HOME/.cache/tla2tools/1.7.4/tla2tools.jar}"

fail=0
count=0

# stale_check DIR NAME: 0 when the model's sync commit is current for every covered file.
stale_check() {
  local dir="$1" name="$2" sync files=() missing=0 line changed
  if [ ! -f "$dir/covered.txt" ]; then
    echo "FAIL  $name: no covered.txt (the files this model describes)"
    return 1
  fi
  sync="$(sed -n 's/^Sync commit: `\([0-9a-f]\{7,40\}\)`.*/\1/p' "$dir/SKILL.md" 2>/dev/null | head -1)"
  if [ -z "$sync" ] || ! git cat-file -e "${sync}^{commit}" 2>/dev/null; then
    echo "FAIL  $name: SKILL.md names no sync commit this clone has (\`Sync commit: \`<sha>\`\`)"
    return 1
  fi
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    if [ ! -e "$line" ]; then
      echo "FAIL  $name: covered file $line is gone; update covered.txt and the model"
      missing=1
    fi
    files+=("$line")
  done < "$dir/covered.txt"
  [ "$missing" -eq 0 ] || return 1
  [ "${#files[@]}" -gt 0 ] || { echo "FAIL  $name: covered.txt lists no file"; return 1; }
  changed="$(git log --oneline "$sync..HEAD" -- "${files[@]}")"
  [ -z "$changed" ] && return 0
  local msg="$name: covered code changed since sync commit ${sync:0:7}; re-read it against the model, then move the sync commit (SKILL.md)"
  if [ "${FORMAL_STALE:-fail}" = warn ]; then
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$msg"; else echo "WARN  $msg"; fi
    printf '%s\n' "$changed" | sed 's/^/      /'
    return 0
  fi
  echo "STALE $msg"
  printf '%s\n' "$changed" | sed 's/^/      /'
  [ -n "${GITHUB_ACTIONS:-}" ] && echo "::error::$msg"
  return 1
}
for dir in "$SKILLS_DIR"/formal-*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  case "$name" in *"$FILTER"*) ;; *) continue ;; esac
  [ -f "$dir/run.sh" ] || [ -f "$dir/check.sh" ] || continue
  # Staleness needs only git, so it is checked even when the tool for check.sh is missing.
  if ! stale_check "$dir" "$name"; then
    fail=1
  fi
  if [ -f "$dir/run.sh" ]; then
    script="$dir/run.sh"
  elif [ -f "$dir/check.sh" ]; then
    if [ -z "${STATECHART:-}" ]; then
      echo "skip  $name: check.sh needs STATECHART (the /statechart tool), not set"
      continue
    fi
    script="$dir/check.sh"
  fi
  count=$((count + 1))
  shell="$(head -1 "$script" | sed -n 's|^#! *\(/[^ ]*/\)*\([a-z]*\).*|\2|p')"
  [ -n "$shell" ] || shell=sh
  if ! command -v "$shell" >/dev/null; then
    echo "FAIL  $name: $shell not found ($(basename "$script") needs it)"
    fail=1
    continue
  fi
  out="$(mktemp)"
  start=$(date +%s)
  "$shell" "$script" >"$out" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  if [ "$rc" -eq 0 ]; then
    echo "ok    $name ($secs s)"
  else
    echo "FAIL  $name (exit $rc, $secs s)"
    grep -vE '^Picked up JAVA_TOOL_OPTIONS' "$out" | tail -20 | sed 's/^/      /'
    fail=1
  fi
  rm -f "$out"
done

if [ "$count" -eq 0 ] && [ "$fail" -eq 0 ]; then echo "formal-skills: no runnable check found under $SKILLS_DIR" >&2; exit 2; fi
exit "$fail"
