#!/bin/sh
# Lint with the repo's SwiftLint config (.swiftlint.yml) against the frozen baseline.
# One entry point for a developer and CI (the editor hook runs the same swiftlint flags on one file, without the version pin).
#
# usage: Scripts/lint.sh                      lint the whole repo (Swift files under TTB, Tests, TTBUITests)
#        Scripts/lint.sh path/File.swift ...  lint only these files (absolute or relative paths are fine)
#        Scripts/lint.sh --write-baseline     freeze every current violation into .swiftlint-baseline.json
# exit:  0 clean, 1 new violation, 2 setup problem (SwiftLint missing or not the pinned version).
#
# Baseline and paths: SwiftLint 0.65.1 writes baseline paths relative to the directory it runs in and
# matches them the same way, so a baseline made on a Mac also holds on the Linux CI runner, but only if
# SwiftLint always runs from the repo root with root-relative paths. This script does that: it cd's to
# the root and turns any absolute path you pass into a root-relative one. A bare `swiftlint` from another
# directory does not match the baseline and reports every frozen violation again.
set -eu

PIN=0.65.1
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
baseline=.swiftlint-baseline.json

if ! command -v swiftlint >/dev/null 2>&1; then
  echo "lint.sh: swiftlint is not on PATH. Install SwiftLint $PIN (brew install swiftlint, or the release zip). Lint NOT run." >&2
  exit 2
fi
have=$(swiftlint --version)
if [ "$have" != "$PIN" ]; then
  echo "lint.sh: SwiftLint $have found, this repo pins $PIN. Install $PIN so local, hook and CI agree. Lint NOT run." >&2
  exit 2
fi

write=0
if [ "${1:-}" = "--write-baseline" ]; then
  write=1
  shift
fi

# Make every path root-relative.
args=""
for p in "$@"; do
  case "$p" in
    "$root"/*) p=${p#"$root"/} ;;
  esac
  args="$args
$p"
done

LOG="$(mktemp)"; rc=0
if [ "$write" -eq 1 ]; then
  # A baseline with absolute paths would not match on another machine.
  swiftlint lint --quiet --write-baseline "$baseline" >/dev/null 2>&1 || true
  if grep -q '"file":"/' "$baseline"; then
    echo "lint.sh: the baseline holds an absolute path; it would not match on another machine." >&2
    exit 2
  fi
  echo "Baseline written: $baseline ($(grep -o '"ruleIdentifier"' "$baseline" | wc -l | tr -d ' ') frozen violation(s))"
  exit 0
fi

# shellcheck disable=SC2086
if [ -n "$args" ]; then
  # Word-split on newlines only, so a path with a space survives.
  old_ifs=$IFS
  IFS='
'
  # shellcheck disable=SC2086
  set -- $args
  IFS=$old_ifs
  swiftlint lint --quiet --baseline "$baseline" -- "$@" 2>"$LOG" || rc=$?
else
  swiftlint lint --quiet --baseline "$baseline" 2>"$LOG" || rc=$?
fi
# A SwiftLint without SourceKit silently skips custom_rules and reports ok (seen on the plain Linux runner,
# 09.12.2026). Treat that warning as a failure so lint can never pass by doing nothing.
cat "$LOG" >&2
if grep -q "Skipping enabled rule" "$LOG"; then echo "lint: custom_rules were skipped (no SourceKit); not a pass" >&2; exit 2; fi
exit $rc
