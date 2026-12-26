#!/bin/bash
# Tests Scripts/upload-dsyms.sh with a real compiled binary and dSYM, and a fake PostHog uploader. No network.
# usage: bash Scripts/test_upload-dsyms.sh   (macOS only: needs clang, dsymutil, dwarfdump)
set -uo pipefail
script="$(cd "$(dirname "$0")" && pwd)/upload-dsyms.sh"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
failed=0

make_archive() { # <dir> <return value: a different value gives a different build id>
  local app="$1/Products/Applications/Demo.app"
  mkdir -p "$app" "$1/dSYMs"
  echo "int main(void) { return $2; }" >"$tmp/main.c"
  xcrun clang -g -c "$tmp/main.c" -o "$tmp/main.o" && xcrun clang -g "$tmp/main.o" -o "$app/Demo" || exit 1
  xcrun dsymutil "$app/Demo" -o "$1/dSYMs/Demo.app.dSYM" || exit 1
  local pair; for pair in CFBundleExecutable=Demo CFBundleIdentifier=test.demo CFBundleShortVersionString=1.2 CFBundleVersion=34; do
    /usr/libexec/PlistBuddy -c "Add :${pair%%=*} string ${pair#*=}" "$app/Info.plist" >/dev/null
  done
}
expect() { # <name> <exit code> <text in output> <command...>
  local name="$1" code="$2" text="$3" out rc; shift 3
  out="$("$@" 2>&1)"; rc=$?
  if [[ $rc -eq $code && "$out" == *"$text"* ]]; then echo "ok   $name"
  else echo "FAIL $name: exit $rc, output: $out"; failed=1; fi
}

make_archive "$tmp/good dir.xcarchive" 1
make_archive "$tmp/other.xcarchive" 2
cat >"$tmp/uploader.sh" <<'U'
echo "host=$HOG_HOST id=$PRODUCT_BUNDLE_IDENTIFIER v=$MARKETING_VERSION b=$CURRENT_PROJECT_VERSION conf=${CONFIGURATION-unset} dir=$(basename "$(dirname "$DWARF_DSYM_FOLDER_PATH")")"
exit "${FAKE_EXIT:-0}"
U
export POSTHOG_UPLOAD_SCRIPT="$tmp/uploader.sh"; unset HOG_HOST
good="$tmp/good dir.xcarchive"

expect "check passes and uploads nothing" 0 "dSYM ok: test.demo 1.2 (34)" env POSTHOG_UPLOAD_SCRIPT=/nonexistent bash "$script" --check "$good"
expect "upload gets the EU host and the release" 0 "host=https://eu.posthog.com id=test.demo v=1.2 b=34 conf=unset dir=good dir.xcarchive" env CONFIGURATION=Debug bash "$script" "$good"
expect "HOG_HOST can be overridden" 0 "host=https://example.test" env HOG_HOST=https://example.test bash "$script" "$good"
expect "a failed upload fails the script" 1 "PostHog did not take the dSYMs" env FAKE_EXIT=1 bash "$script" "$good"
expect "a missing uploader fails" 1 "uploader not found" env POSTHOG_UPLOAD_SCRIPT=/nonexistent bash "$script" "$good"
expect "a missing archive fails" 1 "archive not found" bash "$script" "$tmp/none.xcarchive"
expect "no argument is wrong use" 2 "usage:" bash "$script"

rm -rf "$tmp/other.xcarchive/dSYMs/Demo.app.dSYM"
expect "a missing dSYM fails" 1 "no dSYM for the app" bash "$script" --check "$tmp/other.xcarchive"
cp -R "$good/dSYMs/Demo.app.dSYM" "$tmp/other.xcarchive/dSYMs/"
expect "a dSYM of another build fails" 1 "not from this build" bash "$script" --check "$tmp/other.xcarchive"
exit "$failed"
