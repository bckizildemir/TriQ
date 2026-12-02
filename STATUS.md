# TriQ status

The hand-off file. Read it at session start; update it before the final report.
Every PR or issue number goes with a plain title.

## PostHog analytics (branch `feat/posthog-analytics`, 2026-12-02, not pushed, refs #256 privacy manifest)

Opt-in, anonymous product analytics on the EU host. Nothing is sent before the user taps Allow (onboarding step or the
one-time Home sheet; Profile switch revokes). No identify, no free text; session replay off; GeoIP off; Release builds
only (Debug, tests and UI harnesses get the no-op service). Key and host come from `Secrets.xcconfig`
(`POSTHOG_API_KEY`, `POSTHOG_HOST`). 25 of the 26 events are wired; the identifier audit is done (the quick-answer
chip id is its position now). Not done yet: `error_shown` (the toast center has no analytics seam) and the daily-limit
event for the Trio composer and the AI query screen; `card_shared` counts the tap on a ShareLink (it reports no
completion); the app privacy answers in App Store Connect; a Release-build check that events arrive in PostHog; the
final privacy policy text (Website/privacy.html has a draft paragraph).

## Focus

Finish the answer image viewer (owner, 2026-11-17), in this order. Done 3/3 (item 3 closed with #186 on 2026-11-19).
1. Done 2026-11-18: gesture tool spike. Every AXe 2.0.4 gesture (double tap both ways, pinch in and out, slow pan,
   fast flick) registered 10 of 10 in the viewer, run `~/verify-evidence/triq/2026-11-18-005411-711c`; recipe in
   verify-triq `features/question-card.md` (`image-viewer`). The two earlier BLOCKED runs were a closed Google Cloud
   billing account (Find Image and AI quick answers returned HTTP 500 "billing is disabled"), not the company
   network; the owner reopened it on 2026-11-18. Memory: 4 slim clones at once kept at least 33% free, so
   `SLIM_SIM_MAX=4` is set in `~/.claude/settings.json`.
2. Done 2026-11-18: #188 (answer image viewer: four known gesture limits), fixed by #210, merged on the owner's yes
   with every known limit listed. Follow-ups the owner accepted for later: #211 (shrink-to-card close, edge
   rubber-band, glide feel, sharper photo) and #213 (remaining limits: real-finger pinch+pan and finger lift
   unproven, review-fix commit not re-reviewed, ~0.3 s black-tap delay, zoom spring not interruptible, 60 Hz glide,
   no iPad trackpad pan, no glide with Reduce Motion).
3. #186 (answer image shows late after a Find Image pick and on the Home card). Fix in PR #216 (owner chose both
   parts 2026-11-18: Home shows the held image right after Save; field thumbnail retries, then "Image couldn't
   load" / "Try again" / X), review fixes in 14b784a. Proven on a Pexels-blocking network: retry, error, Try again,
   X, second pick (run `~/verify-evidence/triq/2026-11-18-100828-230e`); editor labels "Open image" / "Delete image"
   (run `2026-11-18-103645-6037`). Save half PASS on 2026-11-19 (run `2026-11-19-003250-6e64`, home network,
   main session drove it; the Save tap needed no prompt): Home shows image A at once after Save; replacing A with
   B shows B on Home at once, on reopen, after close and after a relaunch, never A; server log clean. Unproven
   paths filed as #223 (library pick, failure paths in the UI, slow-network reopen, flash-free swap on video,
   signed-in account, 14b784a not re-reviewed). PR #216 merged on the owner's yes 2026-11-19 (#186 closed).
   The owner then asked for an end-to-end library pick: it FAILS, older than #216 (run
   `2026-11-19-005949-5fe4`, photo added with `simctl addmedia`, picker cell tapped by coordinate, which works).
   The server refuses the client's Storage download URL because it carries `:443`; every library-picked answer
   image is lost. Tracked in #225. The owner chose the app fix: PR #227 (`ImageService.normalizedDownloadURL`
   drops `:443` from Storage download URLs, for answer and profile images) merged on the owner's yes 2026-11-19
   (#225 closed). Proven on f064d9c (run `2026-11-19-015823-2940`): a library photo shows on Home at 0 s and
   10 s, on reopen and after a relaunch; both `saveQuestionAnswers` calls 200. Known limits: no code review;
   already installed builds keep failing until they update (the server still refuses `:443`); guest only; a
   profile photo upload not driven (an old cached profile photo misses the cache once). The first save in that
   run hit a Cloud Run 500 (no free instance), filed as #228; the retry passed.

Previous focus, done 1/1: #168 (client writes of server-owned answer stats are refused by the security rules),
chosen by the owner 2026-11-16, fixed with option A in #173 (merged 2026-11-16, issue closed). The triage below is
kept for reference; it describes `origin/main` at `44e8551`, before the fix:
- The rule: the `users/{userId}` owner update allowlist (`firestore.rules:202-207`) lists no stats field
  (`totalAnswered`, `dailyAnswers`, `weeklyAnswers`, `completedQuestionIds`, `categoryAnswers`, `currentStreak`,
  `badgeProgress`, `unlockedBadges`). The server writes them (`functions/questionMutations.js:204-242`).
- Write 1, live: `QuestionService.backfillBadgeProgressIfNeeded` (`TTB/Services/QuestionService.swift:327`, write
  `setData(updates, merge: true)` at `:422`). `AuthModel.handleAuthenticatedUser` awaits it at
  `TTB/Models/AuthModel.swift:166`, before `authState = .authenticated`. It runs for every permanent account whose
  doc has `totalAnswered == 0`, no `completedQuestionIds` or no `badgeProgress`: a new user with no answers pays one
  `userAnswers` collection-group query per sign-in; a user with answers also reads the whole `questions` collection,
  then the write is refused. What the user sees: no error (the catch only logs "Badge backfill error"); sign-in
  waits for those reads every time; the stats and badges never get the backfill.
- Write 2, live: `ProfileModel.applyStatistics` (`TTB/Models/ProfileModel.swift:264-268`) writes `totalAnswered`
  from the legacy `totalAnswers` with `try?`. Refused, error dropped. The screen still shows the legacy total, so
  the user sees nothing; the doc is never migrated. The server already reads `totalAnswered || totalAnswers`
  (`functions/questionMutations.js:204`), so the next answer fixes the total anyway.
- Write 3, dead code: `BadgeModel.checkBadgeProgress` (`TTB/Models/BadgeModel.swift:157`, writes at `:210`, `:217`)
  and `incrementAnswerCountIfNeeded` (`:242`, write at `:283`) have no caller in `TTB/` or `Tests/` (only
  `:309`, inside `incrementAnswerCountIfNeeded`). Nothing refused at run time; delete them.

Fix options (no rule widening: a user could then forge their own stats):
- A (recommended), delete the client writes, as #126 (stop patching server-owned stats on old user documents)
  did for #116: remove `backfillBadgeProgressIfNeeded` and its `badgeBackfillService` wiring (`QuestionService`,
  `AuthModel`, `AuthModelDependencies`, `UITestAuthMocks`, their tests), the `setData` in
  `ProfileModel.applyStatistics` (keep the legacy read), and the dead `BadgeModel` transaction paths and the
  `BadgeStoring` methods only they use. Swift only, no deploy. Risk low: an old account with missing
  `completedQuestionIds`/`categoryAnswers`/badges keeps them missing until it answers again; it never got them
  before either. Also makes sign-in faster. Size: small, mostly deletions, one PR.
- B, move the backfill to the server: a callable (or a one-time Admin SDK migration) that recomputes the stats
  from `userAnswers`, plus the client call. Needs a Cloud Functions deploy, or a script that writes live
  Firestore: both need the owner's yes. Risk medium: new server code, idempotency, read cost of the whole
  `questions` collection, abuse limits. Size: medium. Worth it only if real accounts lack the fields; nobody has
  counted them (a read-only query of live `users` would tell).

Previous focus, done 3/3: #151 (guest upgrade username) fixed in #161; #152 (old share link; late reply) fixed in
#159; #153 (AI daily limit at midnight / after delete) fixed in #160.

## Last updated

2026-12-03

Last session:
- 2026-12-03 (docs refresh from live GitHub, branch `docs/status-refresh-0312`, committed, not pushed):
  Merged since 2026-11-30 (GitHub): #242 docs: AGENTS.md is the single rules file; CLAUDE.md imports it;
  #249 chore: fix verify-triq drift (gesture note, Groq 401 = BLOCKED, photo pick); #254 docs: add photo-picker
  steps to verify-triq question-card (refs #223); #260 TriQ web address: triq.web.app everywhere, privacy and terms
  links, TTB naming (#255, #259, #134); #261 chore(functions): bump websocket-driver to fix critical audit advisory;
  #267 chore(deps): bump websocket-driver from 0.7.5 to 0.8.3 in /Scripts/seed_questions; #268 PostHog analytics:
  opt-in consent, 25 events, PrivacyInfo (#256); #269 Email change verifies first, username sign-in keeps working,
  guest sign-out warning (#262, #263); #270 Question count says 1 question, not 1 questions (#265); #275 chore(deps):
  bump fast-xml-parser from 5.12.0 to 5.12.1 in /functions; #276 chore(deps): bump fast-xml-parser from 5.12.0 to
  5.12.1 in /Scripts/seed_questions; #280 verify-triq: prove deep-links, list-share-receive, account-sign-in,
  answer-edit; #281 fix(onboarding): hold list invites until onboarding ends (#279); #303 feat(share-page): Turkish
  list share page, closed-list privacy, preview questions (Lane B); #310 Share server calls: preview read only,
  accept gets App Check and daily limit (#294, #295). Issue #294 closed.
  Open PRs and open issues: see the end of "Waits for the owner".
- 2026-11-30: PR #241 (build number 13) merged, CI green. `AGENTS.md` is now the single rules file;
  `CLAUDE.md` is `@AGENTS.md` plus the Claude Code only lines (this PR). Edit `AGENTS.md`, no copy step.
- 2026-11-29 (from the iOS lead): PR #220 (GitHub Actions major bump, CI only) merged on the owner's go. #219 and
  #221 wait (see Waits for the owner).
- 2026-11-18: Google Cloud billing for `ttbp-9d652` was found closed (every Cloud Function returned "billing is
  disabled"; live Find Image and AI suggestions were down); the owner reopened it. Gesture spike done (AXe 2.0.4,
  10/10 each). #210 merged (answer image viewer works like Photos: down-only close at 1×, pinch and pan together,
  touch stops the glide, whole-screen gestures, zoom around fingers and tap point; UIKit gesture layer
  `ImageViewerGestureLayer` + pure reducer `ImageViewerInteraction`). Proof: PASS 9/9 rows, run
  `~/verify-evidence/triq/2026-11-18-022659-05ec`; swift-reviewer findings fixed in 3a8889e (not re-reviewed). Not
  proven by tool: real-finger pinch+pan and finger lift (unit tests only). Research on free backend alternatives:
  `iOS Dev/research/2026-11-18-free-backend-alternatives.md` (outside the repo); the owner keeps Firebase.
  Next: #186 (repro run started).
- 2026-11-18 (CI, from a Purrtine session): #192 (CI quick pack) merged on the owner's go. Dependabot's first run
  opened 14 major or Firebase-internal PRs (#196-#209); all closed on the owner's go. PR #214 makes Dependabot
  propose minor and patch only, and Swift only `firebase-ios-sdk` and `nuke`; it waits for the owner.
- 2026-11-17 (CI, from a Purrtine session; paused by the owner): a read-only CI audit of both apps (last 60 runs;
  TriQ: no failures, build+tests ~8.5 min, the unit-test step is ~4 min of which the 310-338 tests take 8-27 s).
  The owner approved a quick pack: PR #192 (branch `ci/simulator-boot-pins`, worktree `../wt-t-ci`), CI green, waits
  for the owner's merge. It adds `Scripts/ci-pick-simulator.sh` (numeric runtime sort, prefers iPhone 17/16/15;
  `--self-test` runs in CI), pins Xcode to 26.6, pins every action to a commit SHA, adds `.github/dependabot.yml`
  (github-actions, npm `/functions` and `/Scripts/seed_questions`, swift `/`: may open Firebase SDK PRs that edit
  `project.pbxproj`; delete that block if unwanted), pins `firebase-tools` to 15.36.0, and makes `Scripts/xcb.sh` and
  `Scripts/slim-sim.sh` byte-identical to Purrtine's. Tried and dropped: booting the simulator during the build made
  "Build app and test targets" 2-3x slower (225 s → 566-685 s). Purrtine's twin is Purrtine PR #171.
- 2026-11-17 (latest): #184 (pan a zoomed-in answer image) and #183 (shared Motion tokens) merged, squash, owner's
  yes for each, in that order; #183 resolved its conflict with #184 by a merge commit (tokens only where the value
  is identical; #184's new springs stay literal). Proof of both together: PASS, run
  `~/verify-evidence/triq/2026-11-17-113514-1273` (zoom, pan inside edges, tap while zoomed does nothing, back to
  1×, swipe-down close, star, tabs, carousel, launch fade). Not proved: pinch, the toast, a fast sideways flick at
  1×. Known limits of #184, OPEN, not accepted (the merge question left them out; the owner found out later):
  tracked in #188 (at 1× a drag over 100 pt in any direction can close the viewer, older than #184; pinch and
  pan don't run together; grabbing mid-glide jumps to the glide's end; gestures start only on the image). AXe
  upgraded to 2.0.4 on the owner's yes; XcodeBuildMCP points at it through `XCODEBUILDMCP_AXE_PATH` in
  `~/.claude/settings.json`. #186 opened (answer image shows late after a Find Image pick and on the Home
  card; probably older). Research on simulator test tools:
  `iOS Dev/research/2026-11-17-simulator-test-tools.md` (outside the repo): AXe 2.0.4 adds double tap and pinch.
- 2026-11-16/17: the parked audit leftovers, started on the owner's go after the usage reset.
  - #182 (verify-triq: simulator tool traps) merged (docs). Plans 001-010 marked DONE in
    `animation-audits/TriQ-2026-11-16/plans/README.md` (outside the repo).
  - #183 (shared Motion tokens, audit finding 11): 18 tokens in `TTB/Utilities/Motion.swift`, values unchanged at
    all 23 sites (swift-reviewer checked each), `MotionTests` compare real values. CI green. Waits for the owner's
    merge. No simulator run: no visible change.
  - #184 (pan a zoomed-in answer image; owner's yes from #177): double tap 1×↔2.5×, pinch keeps its zoom up to 5×,
    zoomed one-finger drag pans inside the screen edges with a glide, never closes; black tap closes at 1× and does
    nothing while zoomed. Three fix rounds after two swift-reviewer reviews and simulator runs. Final proof PASS on
    c34e1ec (`~/verify-evidence/triq/2026-11-16-235701-1e8a`). Not proved: pinch (one-finger tool). Waits for the
    owner's merge. #183 and #184 both touch `QuestionCardExpandedView.swift`; whichever merges second rebases.
  - Lesson: four simulator runs read "double tap does nothing" as an app bug; it was the tool (`axe tap` pairs are
    no double tap). A control run on the old commit found it. Recorded in verify-triq Gotchas.

Last session:
- 2026-11-16 (latest): the owner approved the rest of the 2026-11-16 animation audit (outside the repo,
  `iOS Dev/animation-audits/TriQ-2026-11-16/`). Three PRs, each reviewed, fixed after review, CI green and proved
  on the simulator (iOS 27); none merged yet (app code: owner's merge):
  - #177 (answer image viewer zooms out of its thumbnail, a flick closes it, the zoom eases back; plans 004 + 008).
    Runs `2026-11-16-151446-0cd5`, `2026-11-16-154714-24ec`. Not proved: pinch (axe has one finger), iOS 18.5.
    Gap found, not in scope: a zoomed-in image cannot be panned (no pan code).
  - #178 (Trio suggestions keep their full row height while they type in; plan 007). Run `2026-11-16-152838-22f2`.
    The run's account `verifytriq-152838-22f2` stays on the server for pre-release cleanup.
  - #179 (onboarding steps slide in the direction you move, softer Profile press, calmer page dots, AI disclosure
    stagger; plans 009, 010, findings 12, 13). Runs `2026-11-16-161722-2f1c`, `2026-11-16-162736-2e7c`.
  - All three merged later the same day (owner's yes), squash, order #178, #179, #177.
  - Left from the audit: finding 11 (shared Motion tokens), after #177-#179 merge, since it touches their files.
- 2026-11-16 (later, owner's yes for each after `/code-review`): merged, squash, in this order: #174 (five motion
  fixes from the 2026-11-16 audit; review findings checked by a judge, none blocking), #173 (fix #168, see below;
  the review found one more refused write, `ensureBadgeUserDocument`, removed before merge), #175 (a tapped
  question card zooms into the answer editor; branch updated after #173/#174, CI green). #175 proof: with typed,
  unsaved text a swipe-down keeps the editor open with the text; with no text it closes. PASS on iOS 27.0
  (`~/verify-evidence/triq/2026-11-16-102231-1fba`) and iOS 18.5 (`2026-11-16-103258-2f95`), fast flick only
  (`axe swipe ... --duration 0.25 --delta 5`); a slow interactive drag was not proved. Open follow-ups (minor, no
  issue yet): #174 plays no save haptic in the iOS 27 dismissal dialog's Save path; #175 `DraftDismissalStyle`
  `dialogAvailable: false` is never passed by app code. No deploy.
  Check loop after the merges (range `b11da3c..4423778`): PASS, run `2026-11-16-104818-466d` (iOS 27.0, English):
  launch logo hand-off with no flicker, card zoom open/close, Favorites remove animation with no gap, Profile badges
  screen loads ("0 / 30", no error) on a permanent account; server log clean. Not proved: haptics (simulator), the
  absence of the sign-in backfill (only that sign-in works), answer save. Live writes: one guest and the account
  `verifytriq-104818-466d` (not deleted; clean before release).
- 2026-11-16 (#168 fix, option A, merged as #173): PR deletes the badge backfill at sign-in, the `totalAnswered` migration write in
  `ProfileModel`, and the dead `BadgeModel` transaction paths with their `BadgeStoring` methods, plus
  `BadgeModel.ensureBadgeUserDocument` (a refused merge write that made the badge screen show `badge.error.load`
  for an old user document), `AnswerStreakCalculator`, `BadgeProgressCalculator` and two unused strings. Swift only,
  no rules change, no deploy, no simulator run.
- 2026-11-16: merged #166 (docs: apply the prompt audit's high-priority fixes, `983afde`) and #169 (formal: sync
  commits and line references after the #159/#160/#161 fixes, `44e8551`), squash, owner's yes for both. Owner chose
  #168 as the focus; triage above. No build, no deploy.
- 2026-11-14 (verification upkeep, finished): #170 (docs: one place for the command that re-runs all formal checks
  and the check loop) merged. The three formal checks ran again on the branch of #169 (formal: sync commits and line
  references after the fixes): each exits 0, no `NOTE`, no broken rule. #169 and #166 stay open for the owner
  (see below). #168 (client writes of server-owned answer stats are refused by the rules) was checked against
  `origin/main` at `09a6029`: both writes it names still exist.
- 2026-11-13 (verification upkeep): all three formal checks (guest upgrade identity, question list sharing, AI
  quota pools) pass on `origin/main` after the fixes #159, #160, #161; no new bug. #169 (formal: sync commits and
  line references after the fixes) moves the models' bookkeeping forward; it waits for the owner because it holds a
  `.tla` file. `CLAUDE.md` has a new section "Re-check everything": the one command for all formal checks and the
  verify-triq check loop step. #168 opened (client writes of server-owned answer stats are refused by the rules:
  badge backfill, `totalAnswered` migration). #167 (STATUS.md, build 11 went to the external testers) merged.
- 2026-11-13: #163 merged: the app shows as "TriQ" on the Home Screen (display name, photo permission text,
  3 strings), build number 11. App Store Connect name is now "TriQ: Answers in Threes". Left as "TTB": the
  `"TTB user"` fallback name in 5 Swift files and the list-share web page text in `functions/` (needs a deploy).
  TestFlight: build 11 is uploaded, `VALID`, and sent to the External Testers group and Apple's beta review
  (waits for Apple). The `## Open PRs` section left this file: GitHub is the only
  list of open PRs (`gh pr list`, or `/where`), so the file cannot go stale on it.
- Late 2026-11-12: merged #159, #160, #161 (closes #151-#153). Owner decisions: a guest's mid-upgrade name hold is
  10 minutes; after an account delete today's AI counter (counts only) stays until the next day. Deployed 14
  functions in 5 named groups (claimUsername, releaseUsername, acceptQuestionListShare, sendQuestionListShareReply,
  createQuestionListShare, deleteOwnAccountData, askAIQuestion, suggestAIAnswers, suggestQuickAnswers,
  generateQuestionPrompt, generateQuestionVariations, generateTrioQuestionSuggestions, suggestAnswerImages,
  saveSuggestedAnswerImage): all Successful, 32/32 services ready. Check loop PASS (run `2026-11-12-215651-3efb`):
  guest, upgrade, card + wand + Find Image, lists + share link, Trio ideas, both deletes; no server errors.
  Not driven: share receive (needs a second account). To look at: a question list may stay on the server after
  its owner deletes the account; one Find Image pick saved right after picking was not stored. #158 opened
  (Home scroll hides the Profile button).
- Owner decisions: the jump to Home after a guest upgrade is intended (#136, closed; recorded in
  verify-triq `features/profile.md`). `CONTEXT.md` renamed to `GLOSSARY.md` (#143).
- Merged: #149 (verify-triq check loop after deploys and merges + `features/changes.md`, closes #138),
  #150 (user-flow statecharts in `Documentation/flows/`), #148 (an "AI can make mistakes" notice on every
  AI result, closes #144; proved on the simulator, run `2026-11-12-013055-7ec4`), and three formal checks:
  #145 (guest upgrade identity), #146 (question list sharing), #147 (AI quota pools).
- The formal checks found bugs, now issues: #151 (guest upgrade: a username can get stuck, shown twice or
  lost), #152 (an old share link still admits after Regenerate; a reply lands after Remove or Revoke),
  #153 (the per-user AI daily limit can be beaten at midnight or by deleting the account).
- Owner rules: AI calls are allowed while the models are free (live check 2026-11-12: `AI_PROVIDER=groq`);
  axe is the only simulator driver. Image suggestions are a Pexels photo search, not AI: no AI notice
 .
- verify-triq maintenance pass done (#156, run `2026-11-12-180550-18bb`): every feature driven, a new
  `features/question-lists.md`. Formal checks re-run in sync (#155). Possible bug to look at: after a Home
  scroll the Profile button and the tab bar leave the screen. A pending Trio question from the run is left on the server.

## Next step

1. Focus item 1, the gesture tool spike, once the owner is off the company network (see Focus).
2. After the focus: release readiness (#139, test account cleanup, the question-list cleanup on account delete). #158 (Home scroll hides Profile and shrinks the
   tab bar) is closed: the owner made both on purpose (2026-11-13).
3. CI, later (owner, 2026-11-17: quick pack now, the rest later; #192 merged 2026-11-18; start trigger: the owner
   picks one): major upgrades as planned tasks (Firebase iOS SDK 11 → 13, Nuke 12 → 13, firebase-admin 13 → 14,
   actions on Node 20); a test summary on the PR page and `::error` annotations from `xcresulttool`, artifact `retention-days`;
   code coverage (none today) with a floor; move `npm audit` out of the required job; try a DerivedData cache
   (measure first); keep `Scripts/xcb.sh`/`slim-sim.sh` identical with Purrtine (a check that compares them).

## Waits for the owner

- PR #239 (merged 2026-11-29 per GitHub; answer-save retry waits 3 s instead of 1.5 s, matching the ~2.5 s server start-up). Owner yes
  2026-11-30. Limits: the slowest ~5% of start-ups (3.0-3.3 s) can still miss the retry, filed as #240; no
  separate review (one constant); not simulator-checked (the retry can't be triggered live).
- Open from PR #235 (merged 2026-11-30, fixed #234): #236 (suggestQuickAnswers returns 401 several times per
  session), #237 (answer picture save race proven only with test fakes).
- Open from PR #243 (merged 2026-11-30, fixed #238, current-user read behind a seam): #244 (the live Firebase
  current-user reader has no test), #245 (two checks in the user-switch save test always pass), #246 (a test that
  forgets the user-ID provider silently acts signed out), #247 (`cache(_:for:)` still reads Firebase directly).
- #139 (server copies before launch), owner decisions 2026-11-29: (1) wait for a release date, then raise the copy
  cap on the 2-3 busy functions only (free when idle; needs a deploy and the owner's yes); (2) no warm copy for now
  (~$8.21/month per function): first see whether the app retry is enough with build 13 testers; ask again with the
  exact price if wake-up errors show in the logs; (3) app retry wait 1.5 s → 3 s (answer-save wake-up is ~2.5 s), app
  only, no deploy. Facts: ~7 requests/day since 2026-11-10, peak ~2 at once, 20 vCPU regional quota.

- Dependabot majors on hold (owner, 2026-11-29; start trigger: the owner picks the firebase-admin 13 → 14
  upgrade from Next step 3): PR #221 (functions: firebase-admin 14, firebase, rules-unit-testing; CI red, the
  account-delete and users-rules emulator tests fail) and PR #219 (firebase-admin 14 in `Scripts/seed_questions`;
  green, but CI skips that path).

- #21, #22 (Swift 6 stages 5a/5b, investigate then decide) and #44 (keyboard stays up under the image menu, flaky UI test): `ready-for-human`.
- #68 (run the UI tests in CI): needs a grilling round.

- PostHog (live GitHub, 2026-12-03): PR #268 (PostHog analytics: opt-in consent, 25 events, PrivacyInfo, refs #256)
  is merged, so the branch note at the top of this file is stale. Issue #317 (PostHog: check why $autocapture is
  missing from the event list; also check autocapture is not sent before consent) is open; the owner postponed it
  until after the release.

Open PRs (live `gh pr list --state open`, 2026-12-03):
- #316 xcb.sh: --configuration option for Release builds
- #305 feat(list-sharing): sender screens, confirmations and Turkish text (Lane A)
- #250 chore(deps): bump github.com/kean/nuke from 12.9.0 to 14.0.0
- #248 chore: move notes out of the repo (stage A)
- #221 chore(deps): bump the functions-npm-major group across 1 directory with 3 updates (on hold, see above)
- #219 chore(deps): bump firebase-admin from 13.10.0 to 14.5.1 in /Scripts/seed_questions in the seed-questions-npm-major group across 1 directory (on hold, see above)
- No open chips PR or website PR was found live; the open website issue is #130 (Prototype the TriQ website with Emil's design skills).

Open issues (live, 2026-12-03):
- #317 PostHog: check why $autocapture is missing from the event list (postponed until after release)
- #315 Upgrade form: 'Passwords do not match' label stays after the fields match
- #314 Email change: no warning that the user will be signed out; app shows the old email until relaunch
- #313 Sign-in by username fails right after an email change until the user signs in once with the new email
- #312 A device where App Attest fails cannot view a shared list and sees 'Sign in to accept this shared list.'
- #311 Share owner name goes stale after the owner renames
- #309 Firebase sign-in emails say 'ttbp-9d652 team' and are English only
- #308 Formal list-sharing model sync at 37303d7 must be confirmed; replay prints a NOTE
- #307 The question page /q/** has Turkish without Turkish letters
- #306 markQuestionListShareReplySeen throws a raw Firestore not-found for a missing recipient doc
- #298 Share links on the new triq.web.app host were never tested to open the app
- #288 Every tap on Share creates a new live link, even when the share sheet is cancelled
- #277 Share List spinner never stops after the server answers
