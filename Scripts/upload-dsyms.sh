#!/bin/bash
# Send the dSYMs of one release archive to PostHog, so crash reports show file names and lines, not addresses.
# Run it after the archive is made and before the build goes to TestFlight.
#
# usage: Scripts/upload-dsyms.sh [--check] <path to .xcarchive>
#   --check   only test the archive (dSYM there, same build as the app). Sends nothing, needs no login.
#
# Needs once per Mac: PostHog's CLI `hog`, and `hog auth login`. No key belongs in this repository.
# HOG_HOST defaults to the EU host, because TriQ's analytics go there; hog's own default is the US host.
# POSTHOG_UPLOAD_SCRIPT overrides the path of the uploader that ships with the posthog-ios package.
# exit: 0 done, 1 a check or the upload failed, 2 wrong use.
set -uo pipefail

fail() { echo "upload-dsyms: $*" >&2; exit 1; }
usage() { echo "usage: Scripts/upload-dsyms.sh [--check] <path to .xcarchive>" >&2; exit 2; }

check_only=0
if [[ "${1:-}" == "--check" ]]; then check_only=1; shift; fi
[[ $# -eq 1 ]] || usage
archive="${1%/}"
[[ -d "$archive" ]] || fail "archive not found: $archive"

app="$(find "$archive/Products/Applications" -maxdepth 1 -name '*.app' -print -quit 2>/dev/null)"
[[ -n "$app" ]] || fail "no app in $archive/Products/Applications"
info() { /usr/libexec/PlistBuddy -c "Print :$1" "$app/Info.plist" 2>/dev/null; }
executable="$(info CFBundleExecutable)"
bundle_id="$(info CFBundleIdentifier)"
version="$(info CFBundleShortVersionString)"
build="$(info CFBundleVersion)"
[[ -n "$executable" && -n "$bundle_id" && -n "$version" && -n "$build" ]] || fail "the app's Info.plist lacks a name, id, version or build"

# A dSYM of another build uploads without an error and then never matches a crash, so compare the ids first.
uuids() { xcrun dwarfdump --uuid "$1" 2>/dev/null | awk '/^UUID: /{print $2}' | sort; }
dwarf="$archive/dSYMs/$(basename "$app").dSYM/Contents/Resources/DWARF/$executable"
[[ -s "$dwarf" ]] || fail "no dSYM for the app: $dwarf (Release needs DEBUG_INFORMATION_FORMAT = dwarf-with-dsym)"
app_uuids="$(uuids "$app/$executable")"
[[ -n "$app_uuids" ]] || fail "cannot read the build id of $app/$executable"
[[ "$app_uuids" == "$(uuids "$dwarf")" ]] || fail "the dSYM is not from this build of the app"
echo "dSYM ok: $bundle_id $version ($build), $(tr '\n' ' ' <<<"$app_uuids")"
(( check_only )) && exit 0

uploader="${POSTHOG_UPLOAD_SCRIPT:-$HOME/Library/Caches/xcb/TTB/SourcePackages/checkouts/posthog-ios/build-tools/upload-symbols.sh}"
[[ -f "$uploader" ]] || fail "PostHog's uploader not found: $uploader (build the app once with Scripts/xcb.sh)"

# CONFIGURATION and the Xcode dSYM names stay unset: PostHog's script then uploads every dSYM in the folder.
env -u CONFIGURATION -u DEBUG_INFORMATION_FORMAT -u INFOPLIST_FILE \
  HOG_HOST="${HOG_HOST:-https://eu.posthog.com}" \
  DWARF_DSYM_FOLDER_PATH="$archive/dSYMs" DWARF_DSYM_FILE_NAME="$(basename "$app").dSYM" \
  PRODUCT_BUNDLE_IDENTIFIER="$bundle_id" MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
  bash "$uploader" || fail "PostHog did not take the dSYMs; its message is above"
echo "upload-dsyms: sent $version ($build)"
