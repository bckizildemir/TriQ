#!/usr/bin/env bash
# Sends the dSYMs of a Release archive to Sentry, so a crash report shows file names and line numbers.
#
# Xcode runs it as the app target's last build phase, where it acts only on a Release archive.
# By hand, for an older archive or a test build:
#   Scripts/upload-sentry-dsyms.sh <path to an .xcarchive or a folder with .dSYM bundles>
#
# Token: $SENTRY_AUTH_TOKEN (CI), else the keychain item "sentry-triq-auth-token". Never in the repo.
# An archive stops when the upload cannot happen; SENTRY_UPLOAD_OPTIONAL=YES turns that into a warning.
set -euo pipefail

org=triq
project=triq-ios
keychain_item=sentry-triq-auth-token

if [[ $# -gt 0 ]]; then
  dsyms=$1
else
  [[ "${ACTION:-}" == install && "${CONFIGURATION:-}" == Release ]] || exit 0
  if [[ -z "${SENTRY_DSN:-}" ]]; then
    echo "warning: SENTRY_DSN is empty, so this build reports no crashes; no dSYMs sent to Sentry."
    exit 0
  fi
  dsyms=${DWARF_DSYM_FOLDER_PATH:?}
fi

fail() {
  if [[ "${SENTRY_UPLOAD_OPTIONAL:-NO}" == YES ]]; then
    echo "warning: Sentry dSYM upload skipped: $1"
    exit 0
  fi
  echo "error: Sentry dSYM upload: $1 (Documentation/CRASH_REPORTS.md)" >&2
  exit 1
}

# Xcode's script PATH has no Homebrew.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"

[[ -d "$dsyms" ]] || fail "$dsyms is not a folder."
# The CLI succeeds when it finds nothing to upload, so look for the app's own symbols first.
app_dsym=$(find "$dsyms" -type d -name TTB.app.dSYM -print -quit)
[[ -n "$app_dsym" && "$(dwarfdump --uuid "$app_dsym" 2>/dev/null)" == *UUID:* ]] \
    || fail "no usable TTB.app.dSYM under $dsyms."
command -v sentry >/dev/null || fail "the Sentry CLI is not installed (npm install -g @sentry/cli)."

token=${SENTRY_AUTH_TOKEN:-}
if [[ -z "$token" ]]; then
  token=$(security find-generic-password -s "$keychain_item" -w 2>/dev/null) || token=
fi
[[ -n "$token" ]] || fail "no token in SENTRY_AUTH_TOKEN or in the keychain item $keychain_item."

# --wait: outside CI the CLI otherwise returns before Sentry has processed the files.
SENTRY_AUTH_TOKEN="$token" SENTRY_CLI_NO_TELEMETRY=1 \
  sentry debug-files upload "$org/$project" "$dsyms" --type dsym --wait \
  || fail "the upload failed; see the lines above."
