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
# A check that says the covered code changed since the model's sync commit is reported as a
# warning (a GitHub annotation in CI), not a failure: re-reading the model is a person's or an
# agent's job, and the flag and replay checks still fail on a change the model relies on.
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
for dir in "$SKILLS_DIR"/formal-*/; do
  [ -d "$dir" ] || continue
  name="$(basename "$dir")"
  case "$name" in *"$FILTER"*) ;; *) continue ;; esac
  if [ -f "$dir/run.sh" ]; then
    script="$dir/run.sh"
  elif [ -f "$dir/check.sh" ]; then
    if [ -z "${STATECHART:-}" ]; then
      echo "skip  $name: check.sh needs STATECHART (the /statechart tool), not set"
      continue
    fi
    script="$dir/check.sh"
  else
    continue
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
  if grep -qi "covered code changed since" "$out"; then
    msg="$name: covered code changed since the model's sync commit; re-read the model (see its SKILL.md)"
    if [ -n "${GITHUB_ACTIONS:-}" ]; then echo "::warning::$msg"; else echo "WARN  $msg"; fi
  fi
  if [ "$rc" -eq 0 ]; then
    echo "ok    $name ($secs s)"
  else
    echo "FAIL  $name (exit $rc, $secs s)"
    grep -vE '^Picked up JAVA_TOOL_OPTIONS' "$out" | tail -20 | sed 's/^/      /'
    fail=1
  fi
  rm -f "$out"
done

if [ "$count" -eq 0 ]; then echo "formal-skills: no runnable check found under $SKILLS_DIR" >&2; exit 2; fi
exit "$fail"
