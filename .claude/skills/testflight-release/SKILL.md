---
name: testflight-release
description: Ship a new Purrtine or TriQ build to TestFlight — bump the build number, archive, export, upload with the asc CLI, and send it to the external testers through Beta App Review. Use when the owner asks to release, ship, upload a build, update TestFlight or App Store Connect, or change an app's store name.
---

# TestFlight release (Purrtine and TriQ)

| | Purrtine | TriQ (Xcode project `TTB`) |
|---|---|---|
| ASC app ID | `6761329008` | `6760952229` |
| Scheme / project | `Purrtine` / `Purrtine.xcodeproj` | `TTB` / `TTB.xcodeproj` |
| ipa name | `Purrtine.ipa` | `TTB.ipa` |
| External Testers group | `a6d6763f-f04a-46f7-a531-03a45170f5e5` | `7f060b53-a082-46d6-a09e-cb1dde097df2` |
| Ignored file a worktree needs | `Purrtine/GoogleService-Info.plist` | Firebase plists and `TTB/Secrets.xcconfig` (`Scripts/local-config.sh`) |
| Build number occurrences in `project.pbxproj` | 6 | 6 |

Team `A355549DDD`. Internal tester groups get every `VALID` build by themselves. External testers
get a build only when it is sent to their group, so a release that stops at the upload leaves them
on the old build.

A request to update or release on TestFlight covers the upload **and** the external testers of both
asked apps; an upload alone leaves the external testers on the old build. A push to `main` still needs the owner's yes.

## Steps

1. **Real state first.** `asc builds list --app <id> --limit 3`. The next build number is Apple's
   newest + 1, not the number in `project.pbxproj` (they drift). To parse it, read only the first
   output line (`| head -1`): a paging warning follows the JSON and breaks a JSON parser.
2. **Bump** `CURRENT_PROJECT_VERSION` in a worktree from `origin/main`, open a PR. Put the ignored
   files in the worktree, or the archive fails (Purrtine: copy from the main checkout; TriQ: run
   `Scripts/local-config.sh`; its Release build refuses a placeholder or staging production plist).
3. **Archive and export** from that worktree, in the background (10-20 minutes):
   `~/.claude/skills/testflight-release/scripts/archive.sh <purrtine|triq> "<worktree>" "$CLAUDE_JOB_DIR/tmp/release"`
   It holds the same build lock as `Scripts/xcb.sh`. A bare `xcodebuild archive` is right here:
   `xcb.sh` does not archive.
   - "cannot find X in scope" only in Release: a `#if DEBUG` symbol used from an ungated call site
     (Purrtine: a `#Preview` that calls `PreviewHost`). Wrap every such call site, not only the first.
4. **Check Apple is up** before the upload: `asc system-status`. An "App Store Connect" or
   "App Processing" incident means uploads fail with `status 500` and upload state
   `AWAITING_UPLOAD`. Then retry every 10 minutes in one
   background loop; change nothing else.
   - "A required agreement is missing or has expired": the Account Holder accepts it at
     https://appstoreconnect.apple.com/agreements (a work network's TLS proxy can break that page; use a phone).
     To see if the block is gone, retry the upload itself every 3 minutes in one background loop. `asc apps list`
     and even `asc builds list` can pass while the upload is still refused (writes can come back about
     30 minutes after reads).
5. **Upload**, in the background: `asc builds upload --app <id> --ipa <path> --wait`.
   Done when `asc builds list --app <id> --limit 2` shows the new build `VALID`.
6. **External testers**, right after the build is `VALID`:
   `asc publish testflight --app <id> --build-id <build-id> --group <external group> --test-notes "<what changed for a tester, since the last external build>" --locale en-US --submit --confirm`.
   Done when the output has `"betaReviewSubmitted":true` (ran on asc 6.6.1 for both apps, 2026-11-13).
   Report it as "sent to Apple's beta review", not "testers have it": Apple reviews first.
   A 403 "API key in use does not allow this request" is the key's role: tell the owner (finish
   in the web UI, or a key with App Manager role). Do not try other routes.
7. Merge the bump PR (owner), remove the worktree, run `~/.claude/scripts/xcode-junk-clean.sh --apply`.

## Store name

`asc localizations update --app <id> --type app-info --locale <locale> --name "<name>"` (ran on
2026-11-13 for TriQ, whose only locale is `tr`). `asc apps list` shows the result.
The Home Screen name is separate: `INFOPLIST_KEY_CFBundleDisplayName` in `project.pbxproj`.

## Export compliance

Both apps set `INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO` (builds show `exempt`). A build
that asks anyway: `asc builds update --build-id <id> --uses-non-exempt-encryption=false`.
