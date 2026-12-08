#!/bin/sh
# Check every TLA+ model with TLC: each .cfg is run against the one .tla in its own folder.
# Searched: .claude/skills/formal-*/ and Documentation/flows/. CI job `formal` runs this.
#
# usage: Scripts/formal.sh                run every .cfg
#        Scripts/formal.sh path/a.cfg ... run only these configs
# env:   TLA2TOOLS=<jar>  skip the download;  JAVA=<java binary>
# exit:  0 every config passes (no invariant violated, no deadlock, no TLC error), 1 a config fails,
#        2 setup problem (no Java, jar download or checksum failed, a folder without exactly one .tla).
#
# Every config here is expected to pass (measured 2026-12-09, all under 12 s). A config that is meant to
# show a counterexample must not live in these folders, or it fails the job. This runs the .cfg files as
# written. It does not run each skill's run.sh/check.sh, which also overwrite flags from the code
# (AI quota pools) or replay the real code, and so need node and the statechart tool.
set -u

root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"
java=${JAVA:-java}

tla_version=1.7.4
tla_sha=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
jar=${TLA2TOOLS:-$HOME/.cache/tla2tools/$tla_version/tla2tools.jar}

sha256() { if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi; }

if ! command -v "$java" >/dev/null 2>&1; then
  echo "formal.sh: Java 11+ is required ($java not found). Formal checks NOT run." >&2
  exit 2
fi
if [ ! -f "$jar" ]; then
  mkdir -p "$(dirname "$jar")"
  echo "Downloading tla2tools.jar $tla_version ..."
  if ! curl -fsSL -o "$jar.part" "https://github.com/tlaplus/tlaplus/releases/download/v$tla_version/tla2tools.jar"; then
    echo "formal.sh: download failed." >&2; rm -f "$jar.part"; exit 2
  fi
  if [ "$(sha256 "$jar.part")" != "$tla_sha" ]; then
    echo "formal.sh: tla2tools.jar checksum differs from the pinned $tla_sha." >&2; rm -f "$jar.part"; exit 2
  fi
  mv "$jar.part" "$jar"
elif [ "$(sha256 "$jar")" != "$tla_sha" ]; then
  echo "formal.sh: $jar does not match the pinned checksum $tla_sha." >&2
  exit 2
fi

out=${TMPDIR:-/tmp}/formal.$$
mkdir -p "$out"
trap 'rm -rf "$out"' EXIT

if [ "$#" -gt 0 ]; then
  cfgs=$(printf '%s\n' "$@")
else
  cfgs=$(find .claude/skills Documentation/flows -name '*.cfg' \( -path '.claude/skills/formal-*' -o -path 'Documentation/flows/*' \) 2>/dev/null | LC_ALL=C sort)
fi
[ -n "$cfgs" ] || { echo "formal.sh: no .cfg found." >&2; exit 2; }

status=0
total=0
failed=0
IFS='
'
for cfg in $cfgs; do
  dir=$(dirname "$cfg")
  n=$(find "$dir" -maxdepth 1 -name '*.tla' | wc -l | tr -d ' ')
  if [ "$n" -ne 1 ]; then
    echo "formal.sh: $dir holds $n .tla files; expected exactly one to pair with $cfg." >&2
    exit 2
  fi
  tla=$(find "$dir" -maxdepth 1 -name '*.tla')
  total=$((total + 1))
  log="$out/$total.out"
  start=$(date +%s)
  "$java" -XX:+UseParallelGC -cp "$jar" tlc2.TLC -workers auto -cleanup \
    -metadir "$out/meta-$total" -config "$cfg" "$tla" > "$log" 2>&1
  rc=$?
  secs=$(( $(date +%s) - start ))
  if [ "$rc" -eq 0 ] && grep -q "No error has been found" "$log"; then
    states=$(sed -n 's/^[0-9]* states generated, \([0-9]*\) distinct states found.*/\1/p' "$log" | tail -1)
    printf 'PASS %-70s %3ss  %s distinct states\n' "$cfg" "$secs" "${states:-?}"
  else
    failed=$((failed + 1)); status=1
    printf 'FAIL %-70s %3ss  (TLC exit %s)\n' "$cfg" "$secs" "$rc"
    # The violated rule and the trace, so the job log explains the failure.
    grep -E '^Error:|^State [0-9]+:' "$log" | head -40 | sed 's/^/     /'
    [ "$rc" -ne 0 ] && [ -z "$(grep -E '^Error:' "$log")" ] && tail -15 "$log" | sed 's/^/     /'
  fi
done

echo "formal: $((total - failed))/$total config(s) pass"
exit "$status"
