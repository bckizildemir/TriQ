#!/bin/sh
# Xcode build phase of the TTB target, for every configuration.
#   Debug and Release: the two Firebase plists must not share an API key.
#   Release: stops unless the production plist is the real one, whole, with no part of another project.
# Xcode sets CONFIGURATION, SRCROOT, ACTION and CODE_SIGNING_ALLOWED. Tested by Scripts/test_local_config.sh.
# It never prints a value.
set -eu
# The project number of ttbp-9d652: an identifier, not a key. GOOGLE_APP_ID is 1:<project number>:ios:<id>.
prod_number=905613628399
prod="${SRCROOT:?}/TTB/GoogleService-Info-Production.plist"
staging="$SRCROOT/TTB/GoogleService-Info-Staging.plist"
# A real parser: Xcode also takes a plist on one line or in binary. plutil is on every Mac, python3 on CI's Linux.
value() {
  if [ -x /usr/bin/plutil ]; then
    /usr/bin/plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
  else
    python3 -I -c 'import plistlib, sys; print(plistlib.load(open(sys.argv[1], "rb")).get(sys.argv[2], ""))' "$1" "$2" 2>/dev/null || true
  fi
}
refuse() {
  echo "error: ${CONFIGURATION:?} refused: $1. Put the right files in place with Scripts/local-config.sh --refresh." >&2
  exit 1
}

# The key decides which project sign-in talks to, so a shared one sends Debug to production or Release to staging.
key=$(value "$prod" API_KEY)
staging_key=$(value "$staging" API_KEY)
[ ! -e "$prod" ] || [ -n "$key" ] || refuse "the production plist cannot be read or has no API key"
[ ! -e "$staging" ] || [ -n "$staging_key" ] || refuse "the staging plist cannot be read or has no API key"
case "$key" in
  AIza*) [ "$key" != "$staging_key" ] || refuse "the staging and production plists hold the same API key" ;;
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
value "$prod" GOOGLE_APP_ID | grep -Eq "^1:$prod_number:ios:[0-9a-f]+\$" \
  || refuse "GOOGLE_APP_ID is a placeholder or the app of another project"
[ "$(value "$prod" GCM_SENDER_ID)" = "$prod_number" ] || refuse "GCM_SENDER_ID is of another project"
