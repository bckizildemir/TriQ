#!/bin/sh
# Xcode build phase of the TTB target, for every configuration.
#   Debug and Release: the two Firebase plists must not share an API key.
#   Release: stops unless the production plist is the real one, whole, with no part of another project.
# Xcode sets CONFIGURATION, SRCROOT, ACTION and CODE_SIGNING_ALLOWED. Tested by Scripts/test_local_config.sh.
# It never prints a value.
set -eu
prod="${SRCROOT:?}/TTB/GoogleService-Info-Production.plist"
staging="$SRCROOT/TTB/GoogleService-Info-Staging.plist"
value() { sed -n "/<key>$2<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$1" 2>/dev/null | head -1; }
refuse() {
  echo "error: ${CONFIGURATION:?} refused: $1. Put the right files in place with Scripts/local-config.sh --refresh." >&2
  exit 1
}

# The key decides which project sign-in talks to, so a shared one sends Debug to production or Release to staging.
key=$(value "$prod" API_KEY)
case "$key" in
  AIza*) [ "$key" != "$(value "$staging" API_KEY)" ] || refuse "the staging and production plists hold the same API key" ;;
esac
[ "$CONFIGURATION" = Release ] || exit 0

# CI compiles Release without signing to find Debug-only calls. Nothing unsigned or not archived can ship.
if [ "${TRIQ_ALLOW_PLACEHOLDER_FIREBASE:-}" = YES ] && [ "${CODE_SIGNING_ALLOWED:-}" = NO ] \
   && [ "${ACTION:-}" != install ]; then
  echo "warning: Release compile check on the placeholder Firebase config; this build cannot ship"
  exit 0
fi

[ -s "$prod" ] || refuse "TTB/GoogleService-Info-Production.plist is missing"
[ "$(value "$prod" PROJECT_ID)" = ttbp-9d652 ] || refuse "the plist does not name the production project ttbp-9d652"
[ "$(value "$prod" BUNDLE_ID)" = app.berke.can.kizildemir.ttb ] || refuse "the plist is not for the production bundle id"
case "$(value "$prod" STORAGE_BUCKET)" in
  ttbp-9d652.firebasestorage.app|ttbp-9d652.appspot.com) ;;
  *) refuse "the plist has the Storage bucket of another project" ;;
esac
printf '%s\n' "$key" | grep -Eq '^AIza[0-9A-Za-z_-]{35}$' || refuse "the plist has no real API key (placeholder or cut off)"

# GOOGLE_APP_ID is 1:<project number>:ios:<id>, and GCM_SENDER_ID is the same project number.
number=$(value "$prod" GOOGLE_APP_ID | sed -n 's/^1:\([0-9]*\):ios:[0-9a-f]*$/\1/p')
case "$number" in
  ""|000000000000) refuse "the plist has no real GOOGLE_APP_ID (placeholder)" ;;
esac
[ "$number" = "$(value "$prod" GCM_SENDER_ID)" ] || refuse "GOOGLE_APP_ID and GCM_SENDER_ID name different projects"
staging_number=$(sed -n 's/^TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID *= *1:\([0-9]*\):.*/\1/p' "$SRCROOT/TTB/Secrets.xcconfig.template")
[ "$number" != "$staging_number" ] || refuse "the plist registers the staging app"
