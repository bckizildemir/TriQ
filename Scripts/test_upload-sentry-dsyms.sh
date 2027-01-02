#!/usr/bin/env bash
# Tests upload-sentry-dsyms.sh with fake `sentry` and `security` commands: nothing leaves the machine.
set -uo pipefail
cd "$(dirname "$0")/.."

script="$PWD/Scripts/upload-sentry-dsyms.sh"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work/bin" "$work/dsyms/TTB.app.dSYM" "$work/other/Other.framework.dSYM"

cat > "$work/bin/sentry" <<'FAKE'
#!/usr/bin/env bash
echo "token=${SENTRY_AUTH_TOKEN:-none} args=$*" >> "$CALLS"
exit "${FAKE_SENTRY_STATUS:-0}"
FAKE
cat > "$work/bin/security" <<'FAKE'
#!/usr/bin/env bash
[[ -n "${FAKE_KEYCHAIN_TOKEN:-}" ]] && echo "$FAKE_KEYCHAIN_TOKEN"
FAKE
cat > "$work/bin/dwarfdump" <<'FAKE'
#!/usr/bin/env bash
[[ -n "${FAKE_NO_UUID:-}" ]] || echo "UUID: 11111111-2222-3333-4444-555555555555 (arm64) $2"
FAKE
chmod +x "$work/bin/sentry" "$work/bin/security" "$work/bin/dwarfdump"

failures=0
# run <name> <expected exit> <expected call, or ""> [VAR=value ...] [-- script args]
run() {
  local name=$1 want=$2 call=$3
  shift 3
  local vars=()
  while [[ $# -gt 0 && "$1" != -- ]]; do vars+=("$1"); shift; done
  [[ $# -gt 0 ]] && shift
  : > "$work/calls"
  env -i PATH="$work/bin:/usr/bin:/bin" CALLS="$work/calls" ${vars[@]+"${vars[@]}"} \
    bash "$script" "$@" > "$work/out" 2>&1
  local got=$? seen
  seen=$(cat "$work/calls")
  if [[ $got -eq $want && "$seen" == "$call" ]]; then
    echo "ok   $name"
  else
    echo "FAIL $name: exit $got (want $want), call '$seen' (want '$call')"
    sed 's/^/     /' "$work/out"
    failures=$((failures + 1))
  fi
}

archive=(ACTION=install CONFIGURATION=Release SENTRY_DSN=https://k@h/1 DWARF_DSYM_FOLDER_PATH="$work/dsyms")
sent="token=tok args=debug-files upload triq/triq-ios $work/dsyms --type dsym --wait"

run "a normal build does nothing" 0 "" ACTION=build CONFIGURATION=Release SENTRY_DSN=x FAKE_KEYCHAIN_TOKEN=tok
run "a Debug archive does nothing" 0 "" ACTION=install CONFIGURATION=Debug SENTRY_DSN=x FAKE_KEYCHAIN_TOKEN=tok
run "an archive without a DSN warns and sends nothing" 0 "" ACTION=install CONFIGURATION=Release FAKE_KEYCHAIN_TOKEN=tok
run "a Release archive uploads with the keychain token" 0 "$sent" "${archive[@]}" FAKE_KEYCHAIN_TOKEN=tok
run "the environment token wins" 0 "$sent" "${archive[@]}" SENTRY_AUTH_TOKEN=tok FAKE_KEYCHAIN_TOKEN=other
run "no token stops the archive" 1 "" "${archive[@]}"
run "no token is only a warning when optional" 0 "" "${archive[@]}" SENTRY_UPLOAD_OPTIONAL=YES
run "a folder without the app's dSYM stops the archive" 1 "" "${archive[@]}" FAKE_KEYCHAIN_TOKEN=tok DWARF_DSYM_FOLDER_PATH="$work/other"
run "an app dSYM without a UUID stops the archive" 1 "" "${archive[@]}" FAKE_KEYCHAIN_TOKEN=tok FAKE_NO_UUID=1
run "a failed upload stops the archive" 1 "$sent" "${archive[@]}" FAKE_KEYCHAIN_TOKEN=tok FAKE_SENTRY_STATUS=1
run "by hand, with a folder" 0 "$sent" FAKE_KEYCHAIN_TOKEN=tok -- "$work/dsyms"
run "by hand, with a missing folder" 1 "" FAKE_KEYCHAIN_TOKEN=tok -- "$work/nothing"

# The token must never be printed.
: > "$work/calls"
env -i PATH="$work/bin:/usr/bin:/bin" CALLS="$work/calls" FAKE_KEYCHAIN_TOKEN=secret-token-value \
  bash "$script" "$work/dsyms" > "$work/out" 2>&1
if grep -q secret-token-value "$work/out"; then
  echo "FAIL the token is printed"; failures=$((failures + 1))
else
  echo "ok   the token is not printed"
fi

[[ $failures -eq 0 ]] || { echo "$failures failed"; exit 1; }
