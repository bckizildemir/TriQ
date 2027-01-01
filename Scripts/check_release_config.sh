#!/bin/sh
# Xcode build phase of the TTB target: a Release build stops unless the production plist is the real one.
# Xcode sets CONFIGURATION, SRCROOT, ACTION and CODE_SIGNING_ALLOWED. Tested by Scripts/test_local_config.sh.
set -eu
[ "${CONFIGURATION:?}" = Release ] || exit 0

# CI compiles Release without signing to find Debug-only calls. Nothing unsigned or not archived can ship.
if [ "${TRIQ_ALLOW_PLACEHOLDER_FIREBASE:-}" = YES ] && [ "${CODE_SIGNING_ALLOWED:-}" = NO ] \
   && [ "${ACTION:-}" != install ]; then
  echo "warning: Release compile check on the placeholder Firebase config; this build cannot ship"
  exit 0
fi

plist="${SRCROOT:?}/TTB/GoogleService-Info-Production.plist"
value() { sed -n "/<key>$1<\/key>/{n;s/.*<string>\(.*\)<\/string>.*/\1/p;}" "$plist" 2>/dev/null | head -1; }
refuse() {
  echo "error: Release refused: $1. Put the production plist in place with Scripts/local-config.sh." >&2
  exit 1
}

[ -s "$plist" ] || refuse "TTB/GoogleService-Info-Production.plist is missing"
[ "$(value PROJECT_ID)" = ttbp-9d652 ] || refuse "the plist does not name the production project ttbp-9d652"
[ "$(value BUNDLE_ID)" = app.berke.can.kizildemir.ttb ] || refuse "the plist is not for the production bundle id"
case "$(value API_KEY)" in
  AIza*) ;;
  *) refuse "the plist has no real API key (placeholder)" ;;
esac
case "$(value GOOGLE_APP_ID)" in
  ""|1:000000000000:*) refuse "the plist has no real GOOGLE_APP_ID (placeholder)" ;;
esac
