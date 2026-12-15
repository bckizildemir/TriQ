#!/bin/bash
# Archive and export one app for App Store Connect, under the machine-wide xcb build lock.
# Usage: archive.sh <purrtine|triq> <checkout or worktree path> <out dir>
# Result: <out dir>/<Name>-export/<Scheme>.ipa. Logs: <out dir>/<Name>-archive.log, <Name>-export.log.
set -u
[[ $# -eq 3 ]] || { echo "usage: archive.sh <purrtine|triq> <checkout path> <out dir>"; exit 2; }
case "$1" in
  purrtine) NAME=Purrtine; PROJ=Purrtine.xcodeproj; SCHEME=Purrtine; CN=Purrtine ;;
  triq)     NAME=TriQ;     PROJ=TTB.xcodeproj;      SCHEME=TTB;      CN=TTB ;;
  *) echo "unknown app: $1"; exit 2 ;;
esac
SRC="$2"; OUT="$3"
CACHE="$HOME/Library/Caches/xcb"; LOCK="$CACHE/build.lock"
mkdir -p "$OUT" "$CACHE"
cat > "$OUT/ExportOptions.plist" <<'P'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>method</key><string>app-store-connect</string>
<key>teamID</key><string>A355549DDD</string>
<key>signingStyle</key><string>automatic</string>
<key>destination</key><string>export</string>
</dict></plist>
P
# Same lock as Scripts/xcb.sh: one build at a time on this Mac.
waited=0
until mkdir "$LOCK" 2>/dev/null; do
  holder="$(cat "$LOCK/pid" 2>/dev/null || true)"
  if [[ -n "$holder" ]] && ! kill -0 "$holder" 2>/dev/null; then rm -rf "$LOCK"; continue; fi
  sleep 10; waited=$((waited+10)); (( waited < 3600 )) || { echo "LOCK TIMEOUT"; exit 1; }
done
echo $$ > "$LOCK/pid"; echo "testflight-release archive ($NAME)" > "$LOCK/owner"
trap '[[ "$(cat "$LOCK/pid" 2>/dev/null)" == "$$" ]] && rm -rf "$LOCK"' EXIT

echo "=== $NAME archive $(date +%T)"
xcodebuild -project "$SRC/$PROJ" -scheme "$SCHEME" -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$OUT/$NAME.xcarchive" \
  -derivedDataPath "$CACHE/$CN/DerivedData" -clonedSourcePackagesDirPath "$CACHE/$CN/SourcePackages" \
  -jobs 4 -hideShellScriptEnvironment COMPILER_INDEX_STORE_ENABLE=NO -allowProvisioningUpdates \
  archive > "$OUT/$NAME-archive.log" 2>&1
rc=$?; echo "$NAME archive exit $rc"
if (( rc != 0 )); then grep -E "error:|\*\* ARCHIVE" "$OUT/$NAME-archive.log" | head -20; exit $rc; fi
xcodebuild -exportArchive -archivePath "$OUT/$NAME.xcarchive" -exportPath "$OUT/$NAME-export" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates > "$OUT/$NAME-export.log" 2>&1
rc=$?; echo "$NAME export exit $rc"; (( rc == 0 )) || { tail -15 "$OUT/$NAME-export.log"; exit $rc; }
ls "$OUT/$NAME-export"/*.ipa
/usr/libexec/PlistBuddy -c "Print :ApplicationProperties" "$OUT/$NAME.xcarchive/Info.plist" | grep -E "Version|Identifier"
