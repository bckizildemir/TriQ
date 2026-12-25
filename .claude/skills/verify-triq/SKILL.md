---
name: verify-triq
description: Drive the real TriQ (TTB) iOS app on a fresh, private simulator and capture proof of what a user sees — screenshots and accessibility trees of the sign-in, guest onboarding, Home feed and other mapped journeys, in English or Turkish. The verifier only runs a validated TriQ staging build; a production or unknown target is blocked. Use when a PR needs a verify-triq proof, after every server deploy or user-facing merge (the check loop), when asked to check a change in the running app, or when CLAUDE.md's "Verify trial" asks for a simulator check.
---

# verify-triq

Prove a user-visible change in the real app: a Debug build, launched with no arguments, on a
simulator this run creates and deletes, with data entered only through screens a user has. The
evidence survives the run in `~/verify-evidence/triq/`.

Everything goes through one helper, `.claude/skills/verify-triq/scripts/vt.sh`. Below, `$V` is
short for that path. Type the full relative path from the repo root in each command: the permission
allow rule matches that path, and a worktree session refuses a command name held in a variable
(2026-10-21). Write the UDID out in full for the same reason.

`$V` with no argument lists the subcommands. The run state lives in `/tmp/verify-triq.lock/`
(`udid`, `evidence`, `owner`, …), so each new shell finds the same run:
`cat /tmp/verify-triq.lock/udid`.

## Rules (owner decisions, 2026-10-13 to 2026-10-15)

- Build only with `Scripts/xcb.sh` (`$V build` calls it). No bare `xcodebuild`, no xcodebuildmcp
  `build_*`/`build_run_sim`, no `Scripts/run-ios.sh`: they skip the machine-wide build lock.
- Launch with **no launch arguments**: never a `-ui-test-*` flag from `TTB/App/UITestLaunchOptions.swift`.
  Those harnesses skip Firebase and run on fixtures, so they prove nothing about the real app. A
  feature that only a harness can reach is not verifiable here: say so.
- Data only through user screens. Not a harness: the XCUITest suite `TTBUITests`.
- Drive with `axe` (through `$V`) and `xcrun simctl` only: axe is the one driver for TriQ and
  Purrtine (owner, 2026-11-12). XcodeBuildMCP is only for `open_sim` on an empty tree. Never osascript, never scripted mouse clicks: the owner works on
  the same Mac.
- One fresh slim simulator per run, one driver (owner, 2026-10-27). `$V start` clones the
  project's pristine SimSlim template `iPhone 12 slim tmpl (TriQ)` (profile
  `Scripts/simslim-profile.json`: everything off except `photos`, `store` (push), `web` (universal
  links) and `telemetry` (App Attest)), so each run starts as a brand-new user: no app, no data.
  Never boot the template, install on it, or touch any other simulator. Never `xcrun simctl
  shutdown all`. One run per project at a time (`/tmp/verify-triq.lock`); a Purrtine run can drive
  at the same time. Machine-wide at most `SLIM_SIM_MAX` verify clones exist (default 2, shared with
  Purrtine): `$V start` waits for a free slot.
- Device: **iPhone 12, iOS 27.0** (owner, 2026-10-15; `--os 26.5` for an older runtime).

## Staging Firebase (required before you drive)

- This verifier never uses production. A checkout without the staging Debug bootstrap (for
  example, main before the staging change lands) is **BLOCKED**. Do not fall back to the
  old script, point staging at a different project, or substitute a legacy App Check token.
- The supported target is `triq-staging-20261217` with the iOS bundle ID
  `app.berke.can.kizildemir.ttb.staging`. Save the independently downloaded registration plist
  for that app at `~/.config/verify-triq/GoogleService-Info-Staging.plist` (mode 600).
  The working checkout needs the matching staging config through its own setup. The verifier
  compares the whole configuration in the built and installed app against the trusted copy;
  a matching project name alone is not sufficient. Do not copy this reference from a build.
- Launch and drive through the guarded `vt` entry points. Older feature recipes may refer to
  live-data classes and previous evidence. Those labels are historical, not permission to use
  production. Exercise write journeys only with disposable staging accounts/data. Record what
  changed as `staging=…` in `run.txt`. Do not include test credentials.
- Do not open production URLs or query production logs or Storage. Real AI calls on staging are approved
  below. Other paid/external features still need their isolated staging setup.
  Use `vt openurl` for the in-app `ttbp://` question/list route on the checked staging app.
  Mark hosted links, push, or external-provider behavior **BLOCKED** if their isolated staging
  setup cannot be established. A staging result is not evidence that production works.

**AI (owner decision, 2026-12-22).** Staging uses the real configured AI provider and model, spending
the production provider quota. Tap each AI feature once per run. A card opened by a journey may call
`suggestQuickAnswers` by itself, as it does for a user; do not open extra cards for nothing. Before opening a
card or driving AI, confirm the staging environment has the approved real provider configured.
Record the call in `run.txt`; if the setup cannot be verified, mark the journey blocked.

### A run's own account (a permanent account)

The Trio composer and the signed-in profile open only for a permanent account. **Owner decision
(2026-10-21): each run that needs one makes its own account** by an upgrade of the run's guest
([Profile and guest upgrade](features/profile.md)). Reuse of an earlier run's account is not the
recipe. Before the upgrade, write the run's credentials file (mode 600) and type the values from it:

```bash
umask 077; mkdir -p ~/.config/verify-triq/accounts
# file ~/.config/verify-triq/accounts/<run-id>, three lines:
#   username=verifytriq-<run-id>            (Latin letters, digits, . _ - ; at most 64)
#   email=verifytriq-<run-id>@example.com
#   password=<16 random letters and digits>Aa1
```

`<run-id>` is the evidence folder's name (for example `2026-10-21-140704-1396`). The password stays
out of every shot, tree, `run.txt`, PR and report. Record the username and the uid in a `staging=` line.

- **Password fields (iOS 27, #99):** first tap each "Show password" eye button, then tap the field. A
  focused secure field opens the system "Use Strong Password?" popup: it runs out of process, axe
  cannot see it, it drops the typed text and it can leave every later tap dead until the device
  reboots (2026-10-21). With an eye open the field shows the password in plain text: take no
  `shot` or `tree` until the sheet is closed. Users hit the same popup: #99 tracks the app fix.
- Use disposable staging identities; the verifier does not delete backend data during cleanup.

### App Check (a separately registered staging debug token)

A staging debug token must be registered against the staging app and stored at
`~/.config/verify-triq/appcheck-staging-debug-token` (mode 600). The verifier does not read
the old production token or its override variable. Do not print, commit or share any token.
If it is missing, stop and ask the owner to provision the staging token. Do not reuse the
production token. Do not attempt to activate Firebase services as part of verification.

## Launch

```bash
.claude/skills/verify-triq/scripts/vt.sh start                       # verify lock, fresh device, English; add --lang tr for Turkish
.claude/skills/verify-triq/scripts/vt.sh build                       # Scripts/xcb.sh build against this device; copies TTB.app
.claude/skills/verify-triq/scripts/vt.sh install
.claude/skills/verify-triq/scripts/vt.sh launch                      # prints "app.berke.can.kizildemir.ttb.staging: <pid>"
.claude/skills/verify-triq/scripts/vt.sh doctor                      # must exit 0
```

- `start` takes a verify slot, clones the template as `verify-triq-<run-id>` with
  `Scripts/slim-sim.sh clone` (iPhone 12, iOS 27.0; `VT_DEVICE`/`--device` and `VT_OS`/`--os` make a
  template for that device or runtime on first use), boots it, writes its system language, reboots
  it, checks it with `simslim verify`, and makes the evidence folder
  `~/verify-evidence/triq/<YYYY-MM-DD>-<run-id>/` with `run.txt` (device, language, `slim=`, git
  rev). It takes about 55 s alone and about 1:45 when a Purrtine run starts at the same moment
  (measured 2026-10-27). A failed `start` cleans up after itself.
- `build` needs `TTB/Secrets.xcconfig`. A new worktree has none: `cp TTB/Secrets.xcconfig.template
  TTB/Secrets.xcconfig` first, never commit it. `build` stops with that message when it is missing.
- `build` can wait up to an hour for the xcb build lock. Run it in the background
  (`run_in_background`) and read its output when it finishes. It keeps the verify lock fresh while
  it waits; SIGINT and SIGTERM stop that heartbeat and exit non-zero. A SIGKILL cannot be trapped:
  run `$V cleanup` afterwards.
- `launch` waits up to 30 s until axe reads a labelled tree.
- Ready means usable: `$V ui` lists the sign-in screen with `Button | Continue as Guest`. A fresh
  device always starts there (no automatic guest sign-in). The Simulator window need not be open:
  on 2026-10-15 axe read the full tree with no Simulator window.
- Teardown is `$V cleanup` (see Cleanup).

### Optional hold

`$V hold` takes the machine-wide xcb build lock (`~/Library/Caches/xcb/build.lock`, its `pid` and
`owner` files), owned by a watcher process, so other sessions' builds and tests wait while you
drive. Skip it by default: `Scripts/xcb.sh` never shuts down a simulator it did not boot, and slim
clones let a Purrtine run drive at the same time. Use it only when the owner asks, or when a
checkout with an old `xcb.sh` that shuts down other simulators is in use. Take it after `build` —
`build` needs that lock itself. It ends at `$V cleanup`, or after 30 minutes
(`VT_HOLD_MAX=<seconds>`).

**Owner decision (2026-10-28):** hold is off by default; slim clones and the new xcb.sh made it
unnecessary. It replaces the 2026-10-14 decision.
A change to the lock format in `Scripts/xcb.sh` must update `vt.sh` in the same PR. When a hold was
taken, `$V status` and `$V doctor` report whether the watcher is alive.

## Doctor

`$V doctor` is read-only. It prints the run owner, the device state, whether the app is installed
and running, the app's command line (and fails on any `-ui-test` argument), the device language, the
number of labelled accessibility elements, the installed staging project, the hold state and other booted
simulators. Exit 0 means worth driving. Run it first whenever anything looks off.

- `FAIL device is not booted` → another session shut it down. `$V revive` boots it and relaunches
  the app; the app's data on the device stays. Redo the step that was in flight.
- `FAIL the app is hung` → the app shows fewer than 3 labelled elements and runs at 90 % CPU or more
  in 3 samples 1 s apart (a SwiftUI layout loop, 2026-10-21). `$V revive` ends the app and launches
  it again in about 5 s. Doctor reads the tree for 15 s at most (then TERM, then KILL after 2 s),
  because axe waits on a hung app for over a minute.
- `FAIL the app … exited during doctor` → `$V launch`, then doctor again.
- Every tap is dead but swipes work, after a system popup → shut down and boot **this run's**
  device only (`xcrun simctl shutdown <UDID>`, `xcrun simctl boot <UDID>`), then `$V launch`.
- `WARN app is not running` → `$V launch`.
- `WARN slim: the device does not match` → the clone lost its SimSlim profile. Run `$V cleanup` and
  start again; if it repeats, `Scripts/slim-sim.sh template` repairs the template.
- `WARN another simulator is booted` → owner decision: warn and continue. The run never shuts down a
  device it did not create.
- `WARN the hold watcher … is not running` → only after you took `$V hold`: the 30 minutes ran out or it died. Take it again only if you still need it.
- `WARN empty accessibility tree` → call xcodebuildmcp `open_sim`, then retry.
- `staging bundle check failed` → do not launch; rebuild the Debug staging app with the trusted config.

## Drive

`axe` is on `PATH` (`/opt/homebrew/bin/axe`, 1.8.0). Read before every action, act, read again:

```bash
.claude/skills/verify-triq/scripts/vt.sh ui                                             # Type | Label | Id | Value | frame [disabled]
.claude/skills/verify-triq/scripts/vt.sh tap --once --label 'Continue as Guest' --element-type Button   # writes to staging: no retap
.claude/skills/verify-triq/scripts/vt.sh tap --id onboarding-continue-button
axe type 'coffee' --udid <UDID>                   # after a tap on the field
axe tap -x 195 -y 420 --tap-style physical --udid <UDID>   # only when an element has no id or label
axe swipe --start-x 195 --start-y 600 --end-x 195 --end-y 250 --udid <UDID>   # scroll down
```

`<UDID>` is the literal value from `/tmp/verify-triq.lock/udid`, never another device. Raw `axe` calls skip
`vt tap`'s checks; they are safe only because `install` and `launch` put nothing but the checked staging
app on that device. Never run raw `axe` on a device the run did not create.

- Prefer `--id` (identifiers do not change with the language), then `--label` with
  `--element-type`. The sign-in screen and the tab bar have no identifiers; use labels.
- Use `$V tap`, not a bare `axe tap`. `axe tap` exits 0 even when nothing happened. `$V tap` taps
  with `--tap-style physical --wait-timeout 10`, waits up to 8 s for the tree to change, and taps
  once more only when it did not; it exits 1 when the screen still did not change. Never retap blindly.
  "screen changed" means only that the tree changed (a toast or an animation can do that): read
  `$V ui` for the element you expect.
- **A tap that writes to staging uses `$V tap --once`** (no second tap): "Continue as Guest", Save, Publish,
  a signed-in favorite. A slow server call can take longer than 8 s, and a second tap would write
  twice (a second guest user) or undo the first. After a `--once` warning, read `$V ui`; do not tap again.
- System alerts show in `$V ui` as SpringBoard elements (the notification and photo permission
  prompts appear only on the last onboarding step, and only when the user taps Allow on that card).

The recipes are in `features/` — read `features/README.md`, then the feature's file.
[Guest onboarding](features/guest-onboarding.md) comes first: every other feature starts on Home.

## Evidence

```bash
.claude/skills/verify-triq/scripts/vt.sh shot login                   # PNG  -> <evidence>/NN-login.png
.claude/skills/verify-triq/scripts/vt.sh tree login                   # JSON -> <evidence>/NN-login.json
echo "feature=guest-onboarding entry=first-launch result=pass" >> <evidence>/run.txt   # the literal path in /tmp/verify-triq.lock/evidence
```

### Checks and the evidence package

The PR gate reads no folder names. It accepts only the package that `finish` signs:

```bash
.claude/skills/verify-triq/scripts/vt.sh expect "Cancel keeps the task in the list" --has "Feed Luna" --missing "Delete Task"   # the script reads the app and decides
.claude/skills/verify-triq/scripts/vt.sh mark "The badge is green on the card" pass                                             # only for what the tree cannot show
.claude/skills/verify-triq/scripts/vt.sh finish                                                                                 # before cleanup: result, code digest, hashes, signature
python3 Scripts/evidence.py attach --pr <number> --folder <evidence>                       # puts the package in the PR; repeat --folder for a second language
```

- Commit before `build`: a run of uncommitted app code proves no commit, and the gate refuses it.
- Write each check as the sentence the owner would read: what must be true on screen. One check per acceptance point,
  and at least one `expect`. Text matches a whole label, id or value; `"*part*"` matches a part.
- You do not write the result. `finish` derives it: any FAIL, a crash report, or an app that is gone or hung is
  FAIL; no check or a `blocked` one is BLOCKED. A check run again under the same name replaces the first try,
  and the package shows the count; `mark` cannot replace an `expect` that failed. New code needs `build`, `install`, `launch` and all its checks again.
- A stacked PR: `VERIFY_BASE=<base branch>` before `build`.
- The package text is public with the PR: check names, `--has`/`--missing` texts and file names (`shot`, `tree`). No personal names,
  accounts or typed private data in them. The screenshots stay on the Mac. `attach` replaces the whole `## Verification` section:
  put notes in a section of their own.
- `finish` needs this Mac's signing key. Without it, report BLOCKED: the owner makes it once with `python3 Scripts/evidence.py keygen`.

Proof standards:

- Real user path only: no launch flags, no harness, no test-only screen.
- Capture the action and the result: a shot before the step that matters and after it, plus a tree
  for every state you assert on.
- Prove a save from a second view (a list, Home, Profile), not from the sheet that closed.
- Side effects on the server: a successful tap does not prove a staging Firestore write. Prove a write from a
  second screen that reads it back, and say which server effects you did not see.
- The photo pickers (`ImagePicker.swift` PHPicker, `EditProfileView` PhotosPicker) run out of
  process; axe sees none of their cells. Pick by coordinate instead: `xcrun simctl addmedia <UDID>
  <file>`, open the picker, take a shot, tap the first cell (about x 63, y 351 on iPhone 12) with
  `axe tap -x <x> -y <y> --tap-style physical --udid <UDID>`. The first cell is the first photo added.
  Prove the pick from the field or card shot, then from a relaunch.
- Add a `feature=… entry=… result=…` line to `run.txt` for each feature you drove, and a
  `staging=…` line that names what the run wrote to the server.
- In the PR: `evidence.py attach`; put the key screenshots in a `## Screenshots` section, name the evidence folder and the feature files you followed.

## Cleanup

```bash
.claude/skills/verify-triq/scripts/vt.sh cleanup
```

It terminates the app, shuts down and deletes **this run's** clone (only a device named
`verify-triq-*` that the lock records) and frees its verify slot (`Scripts/slim-sim.sh release`),
releases the xcb hold and the verify lock, keeps the
evidence folder, and prints `du -sh ~/verify-evidence/triq`. Put that line in your report, so the
owner knows when to clean the folder. A failed `simctl delete` prints a warning and cleanup goes on.
Run cleanup after a failed attempt too. Cleanup does not touch the server: a guest user or any data
the run wrote stays there.

A crashed run leaves `/tmp/verify-triq.lock`. The next `$V start` treats it as stale when its device
no longer exists or nobody touched it for 45 minutes (`VT_STALE_MINUTES`), deletes that stale
`verify-triq-*` device, and goes on. The hold watcher ends by itself when the verify lock goes.
A slot whose run lock is gone or has a heartbeat older than 45 minutes is freed (and its clone
deleted) by the next `start` of either project. `Scripts/slim-sim.sh slots` lists the slots.

## Gotchas

- **`xcb.sh` prints the wrong .app.** Its `xcb: app` line names the first `.app` in the products
  folder, which can be `TTBUITests-Runner.app`. `$V build` takes `TTB.app` by name.
- **Shared DerivedData.** Every worktree builds into one DerivedData. `$V build` copies the app into
  the lock folder at once and fails when a newer TTB build log exists; run it again.
- **A fresh device copies the Mac's languages** (`en-TR`, `tr-TR`). `$V start` writes the device
  language (`en-US` or `tr-TR`) and reboots. The app's source language is Turkish; one language per
  device, a change needs a fresh run.
- **Autocorrect and Turkish letters.** A save takes the keyboard's suggestion (Purrtine saw `Tarcin`
  saved as `Tar in`), and axe cannot type `ç` or `ı`. Type real English dictionary words. The
  answer fields capitalise the first letter (`coffee` saves as `Coffee`), and on 2026-10-21
  `axe type 'tea'` was dropped again and again while `milk`, `coffee` and `water` worked: read the
  field's value after each `axe type`.
- **The floating tab bar covers the bottom of the screen** (y ≥ 761 on iPhone 12). A tap there hits
  a tab. Scroll until the element you want has a frame above y = 735.
- **A full-screen cover hides nothing from the tree.** `vt ui` and `vt tap --label` also see the Home tree under a
  card cover or the Trio disclosure, so a tap meant for a tab lands on the cover (a "Best Of" tap opened the
  guest "Create Free Account" sheet). Close every cover before you tap a tab or a Home element.
- **Find Image runs on the server.** If the staging-safe fixture is unavailable or the card
  shows `INTERNAL` or `UNAVAILABLE`, report what the staging UI showed. Do not query production
  logs or use a live provider to make the verification pass.
- **`/tmp/verify-triq.lock/evidence` holds only the evidence path.** Appending notes to it breaks `vt shot`; write
  notes to `run.txt` in the evidence folder.
- **Tabs keep their stack.** A tab reopens on its last pushed screen. Read `$V ui` and tap
  `BackButton` before you use a tab's root.
- **Staging fixtures can change.** Question text, categories and counts come from the isolated staging data. Assert on identifiers and structure, not on a question's text.
- **App Check.** See "Staging Firebase": without the registered token nothing loads; with it, AI
  calls succeed. A Firestore "Missing or insufficient permissions" in the device log
  (`xcrun simctl spawn <UDID> log show --last 5m --predicate 'process == "TTB"'`) means first check
  `$V doctor`'s `appcheck` line.
- **Labels collide.** The category chip `Home` and the tab `Home` share a label. Tap tabs with
  `--element-type RadioButton`.
- **An optional hold blocks every build on the Mac.** Keep a held drive short.
- **Slim services.** The profile keeps `photos`, `store` (apsd: remote push), `web` (swcd:
  universal links) and `telemetry` (devicecheckd: App Attest); keychain, location and local
  notifications are never disabled. A feature that needs another category (Siri, iCloud, Contacts)
  fails on the clone: add the category to `Scripts/simslim-profile.json` in a PR (the template is
  re-slimmed on the next `start`), do not drive it on a stock device.
- **iOS 27.0 boot.** On 2026-10-13 a shared iOS 27.0 device's SpringBoard crashed about 11 times in
  2 minutes at boot, then ran stable (Purrtine). If `start` or `launch` hangs or `doctor` shows an
  empty tree, run `$V cleanup` and start again; if it repeats, use `$V start --os 26.5` and say so.
- **A screenshot with no device names the wrong one.** With several simulators booted (2026-10-27),
  xcodebuildmcp `screenshot` with no `simulatorId` captured another simulator. Take evidence with
  `$V shot` only.
- **`vt ui` prints covered screens too** (2026-11-12). Under a full-screen cover or a sheet (the Trio
  disclosure, a card, a New List sheet) it still lists the Home tree. Read the lines after the sheet's own
  identifier (`vt ui | awk '/<id>/{f=1} f'`) or look at `vt shot`.
- **After a scroll the tab bar minimizes** and the Home toolbar's Profile button leaves the tree: swipe
  down before you tap a tab or Profile (`features/home-feed.md`).
- **A tap on an off-screen chip lands elsewhere.** A chip with x beyond 390 opened another category by
  `--id`; make it visible first (`features/home-feed.md`).
- **axe types and deletes.** `axe key 42` does nothing; use `axe key-sequence --keycodes 42,42,…`
  (Backspace, 100 a call). A button under the keyboard needs a coordinate tap on its visible part.
- **Gestures: `axe gesture pinch` works** (AXe 2.0.4 spike 2026-11-18, 10 of 10, recipes in
  `features/question-card.md` `image-viewer`; this replaces the 2026-11-16 "no pinch" note). That spike predates
  the viewer gesture rewrite (#210, 2026-11-18 09:17): re-prove pinch, double tap and pan on the viewer before you
  claim them. A slow interactive drag stays unproved.
- **A true double tap is two parallel `axe touch` processes.** Start two
  `axe touch -x X -y Y --down --up --udid <UDID> &` at the same instant, then `wait` on both PIDs. Two
  parallel `axe tap` calls and `axe batch` taps never register as a double tap (2026-11-16, PR #184: four
  runs read that as an app bug). The recipe toggles about 1 in 2 to 4 in 6 times: shot after each try and
  retry until the state changes. Tell zoomed from 1× by the shot's file size or by eye; `cmp` always
  differs (the clock).
- **`axe touch --down --up` beats `axe tap` in full-screen covers.** In the answer image viewer, bare
  `axe tap --tap-style physical` calls were dropped silently, five in a row; `axe touch` always landed.
  A fast `axe swipe` needs `--delta 5`, or it can arrive as no drag at all.
- **Read app logs by start time.** `log show --start "<local time>"` from a mark taken before the action;
  `--last 4s` misses lines written during a slow screenshot.
- **Video is variable frame rate.** `xcrun simctl io <UDID> recordVideo` drops the first frames: sleep
  3 s after starting it, before the action. Cut with `ffmpeg -ss <a> -to <b> -fps_mode passthrough`
  so frames keep their real times. `vt shot` lags the screen by about 0.5 s: wait before a shot of an
  animation's end state.
- **macOS has no `timeout`.** Bound a step with a background PID and `kill <pid>`. With a recorder
  running, wait on PIDs (`wait $pid`), not `%N` job numbers, which point at the wrong job.
- **Hidden-eye password field = dead taps.** See `features/profile.md`, Gotchas: shut down and boot this
  run's device, `vt launch`; the session survives.
- **`build` passes the run's OS to xcb** (`XCB_OS`). xcb finds `XCB_SIMULATOR` by name only on that
  runtime; without it an iOS 27 device is not found.

## Helpers

- `Scripts/slim-sim.sh` (repo root, shared with Purrtine) — `template`, `test-sim`, `clone`,
  `release`, `slots`. `$V start` and `$V cleanup` call it; run `slots` to see who holds the slots.
- `scripts/vt.sh` — the run: `start [--device NAME] [--lang en|tr]`, `build`, `hold`, `install`,
  `launch`, `openurl URL`, `doctor`, `ui`, `tap [--once] AXE-TAP-ARGS…`, `shot NAME`, `tree NAME`, `revive` (boot
  the device if needed, end the app, launch it again), `cleanup`, `status`. `$V` alone prints this list.

## After a deploy or a merge (the check loop)

Run this after every server deploy and every merge a user can feel (#138). Nobody asks the owner to
test; the loop is the proof. It drives the same commit on staging: it is not proof that the production
deploy works, so say that in the report.

1. **What changed.** `git diff --name-only <before>..<after>` (for a deploy: the last deployed
   commit to the deployed one; the deploy's function list). For each path or function, find the
   journeys in [`features/changes.md`](features/changes.md). Done when every changed path has a
   journey, or a line saying why none is drivable (admin only, no entry point).
2. **Drive.** One run: `start`, `build`, `install`, `launch`, `openurl URL`, `doctor`, guest onboarding, then each
   picked journey as each account kind the map names (guest first, then the upgrade to the run's
   own account, then the account journeys). Follow the feature files; evidence as in "Evidence".
3. **Staging server evidence.** Use only staging-specific evidence. Capture a read-back in the UI
   and a relevant staging log only where that is separately authorized. Never substitute production
   logs. Say when server behavior could not be verified.
4. **Verdict.** PASS only when every picked journey passed on each account kind and any required staging
   server evidence is available and clean. Otherwise FAIL with the journey, the step and the evidence path.
   A journey with no feature
   file: drive it from the screens, then add its feature file in a PR or record the gap in
   `STATUS.md`.
5. **Report** to the owner in plain words: what changed, what was driven on which account kind, the
   verdict, the evidence folder, what could not be driven and why. `cleanup` after the last drive.

Under load (a Mac load average far above the core count, 2026-11-12: about 45 from other jobs)
`vt ui`, `doctor` and `axe type` can take a minute or hang, and a tap can report "screen changed"
when nothing happened. Run slow steps in the background, `vt revive` a stuck app, and before any
relaunch check prove the save from the screen itself (for a card: `question-card-fullscreen-save` is
gone from `vt ui`). First proof: run `2026-11-12-004718-1aa9` (#131 deploy, PASS).

Through the `sim-verifier` subagent, name this section, the journeys from step 1 and the account
kinds in its prompt; the coordinator does step 1 and reads the verdict.

## Maintenance pass (`/maintain-verification-skill`)

The owner starts it by typing it; an agent cannot. A pass drives **every** feature on **one**
device, in one language, in one run: `start`, `build` (background), `install`, `launch`,
`doctor`, then guest onboarding first and the other features in the order of `features/README.md`.
Writes and AI calls follow the staging restrictions above. Teardown (`$V cleanup`) happens once, after the last drive. A full pass
took about 45 minutes on 2026-10-21 (the favorites cap alone about 10).

Keep the map honest as the app changes with `/maintain-verification-skill`.
