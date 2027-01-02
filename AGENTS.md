# Repository Guidelines

`AGENTS.md` is the single rules file for every coding agent (Claude Code, Codex). `CLAUDE.md` imports it with
`@AGENTS.md` and holds only the Claude Code-only lines. Edit rules here, never in `CLAUDE.md`.

## Swift skills are mandatory

Before you write or edit a Swift file under `TTB/`, `Tests/`, or `TTBUITests/`, invoke the
matching skill, then edit. This applies to one-line changes too: a small change to a `body` or an
`async` call is where these skills catch the most problems.

| You are touching                                          | Invoke                  |
| --------------------------------------------------------- | ----------------------- |
| Any SwiftUI view, layout, or `@State`/`@Observable` code   | `swiftui-pro`           |
| A new screen or component; tab, route, or sheet structure  | `swiftui-ui-patterns`   |
| `async`/`await`, `Task`, actors, `Sendable`, `@MainActor`  | `swift-concurrency-pro` |
| Any test file — UI tests stay on XCTest                    | `swift-testing-pro`     |
| `glassEffect`, `GlassEffectContainer`, iOS 26 chrome       | `swiftui-liquid-glass`  |
| Navigation titles, toolbars, `ToolbarSpacer`               | `ios-navigation-chrome` |
| Anything perf-shaped: scroll, memory, launch, image decode | `ios-memory-perf`       |
| Any Swift file — modern-API choice over legacy, naming, structure | `swift-style-guide` |
| Any SwiftUI view — Apple's own SwiftUI guidance (with `swiftui-pro`) | `swiftui-specialist` |
| iOS 27 SwiftUI API: `reorderable`, swipe actions outside `List`, toolbar overflow, `@State` macro errors | `swiftui-whats-new-27` |
| An XCTest file, or moving a test to Swift Testing (with `swift-testing-pro`) | `modernize-tests`   |
| Profiling with Instruments or `xctrace` (with `ios-memory-perf`)  | `xctrace`           |
| App Intents, Shortcuts, Siri, widget configuration intents        | `app-intents-specialist`, `app-intents-whats-new-27` |

The five rows above under the style-guide row are Apple's own skills, exported from Xcode 27 with
`xcrun mcpbridge run-agent skills export` into `~/.claude/skills/` (2026-11-11). Their text says it supersedes
older training; when one disagrees with a community skill above, follow Apple's. Re-export after each Xcode update
(`--replace-existing`).

**Newer-iOS APIs go through `Backport`.** The deployment target is iOS 18.2, and `swiftui-whats-new-27`,
`app-intents-whats-new-27` and the Liquid Glass skills teach iOS 26/27-only API. Wrap each such API in the
existing backport system: `TTB/Utilities/Backport.swift` (`view.backport.<name>(…)`, or `Backport.<Name>` for
toolbar content), one `TTB/Utilities/Backport+<Feature>.swift` per API, with `if #available(iOS 26.0, *)` (or
27.0) inside it and a fallback for older iOS (the old look, or nothing when the feature is cosmetic). Do
not add a new `#available` check in a view; reuse or add a `Backport+` file. Example: `Backport+ToolbarSpacer.swift`.

More than one row can apply — invoke each that does, and `swift-style-guide` applies to every Swift
edit. `ios-memory-perf` is the one exception to
"load it before you edit": it is measure-first, so run it on a reported symptom, a deliberate perf
pass, or a review of image loading or body-read computed properties. `swiftdata-pro` does not
apply: this app persists through Firestore, not SwiftData.

## The code is the only source

The code, its tests and the checks in CI say how the app works. This repository holds no status file, no decision
records (ADR), no plans and no change notes: do not add one, and do not take an old one from git history as today's
truth. Open work is in GitHub issues and PRs. The owner's goals and decisions live outside the repository.
(owner, 26.12.2026: "repolarda kaynağın sadece kod olmasını istiyorum")

## Safe merges

The owner (2026-11-11) keeps routine PRs off their list. Once CI is green and GitHub shows the PR
`MERGEABLE`, an agent squash-merges these itself and deletes the branch:

- docs-only PRs (Markdown and `Documentation/` only);
- Dependabot patch and minor bumps.

App code, config, a major bump and every server change still wait for the owner. A merged bump in
`functions/` still needs a deploy, and the deploy needs the owner's yes: ask once, in the same message
that reports the merges, with the full list of server changes (see "Firebase deploys" in the iOS Dev
home AGENTS.md).

## Project Structure & Module Organization
- `Documentation/` keeps the deployment and setup runbooks and the `flows/` statechart reports. Architecture, AI, migration and badge notes, the PRD, plans and audits moved to the owner's notes (private).

## Build, Test, and Development Commands
```bash
open TTB.xcodeproj
Scripts/xcb.sh build
Scripts/xcb.sh test --scheme TTBTests                                   # fast local loop: unit tests only
Scripts/xcb.sh test --scheme TTBTests --only TTBTests/FavoriteStoreTests # changed area
```
- Use the first command for day-to-day development in Xcode.
- Agents build and test through `Scripts/xcb.sh`, never a bare `xcodebuild`. The script holds a machine-wide lock, so builds from every worktree and from Purrtine queue one at a time on this 16GB Mac; it shares one DerivedData and package checkout across worktrees, so Firebase compiles once. A run can wait minutes for the lock: give it a long Bash timeout or run it in the background. `Scripts/xcb.sh --help` lists the options.
- Two schemes. `TTBTests` is the inner loop: it builds the app and the unit test bundle only and skips the UI test target. `TTB` is the full run with unit and UI tests. The schemes collect no coverage locally; CI collects it (`-enableCodeCoverage YES`) in the `TTBTests` run and enforces the floor in `Scripts/coverage-floor.txt` with `Scripts/check_coverage.sh` (step "Enforce app coverage floor", inside the required check `Build app and tests`). Ratchet: when coverage is 1.0 point or more above the floor the script prints a `::warning::`; a PR that raises coverage by 1+ point raises the floor in the same PR, and the floor is never lowered without the owner's yes. `bash Scripts/test_check_coverage.sh` tests the script with a fake `xcrun`.
- Run locally only the tests you added or changed, plus the suites of the files you changed (`--scheme TTBTests --only`). CI (`.github/workflows/ci.yml`) runs the full `TTBTests` unit suite on every PR and is the gate; read its result. The full local run queues behind the build lock and repeats CI. List the tests you ran in the PR body.
- **PR verification:** Changes under `TTB/` or `functions/`, or to `firestore.rules` or `storage.rules`, need a `## Verification` section. Use `Result: PASS` and `Evidence: ~/verify-evidence/triq/<run-folder>/` from a successful run of the isolated, non-production `verify-triq` flow, or `Result: not-needed` and a nonempty `Reason:` when runtime verification is genuinely unnecessary. If required verification is blocked, document the blocker; do not use `not-needed` to clear the check. The evidence gate does not authorize production access; if an approved isolated verifier is unavailable, report verification as blocked. An old green check is not current after the PR base moves; confirm the current head and base have a fresh evidence check before a merge. The check verifies the declaration format, not the evidence contents.
- `Scripts/xcb.sh` prints errors only. Compiler warnings are in its log: `~/Library/Caches/xcb/<Project>/logs/`.
- **Verify trial** (owner, 2026-10-15). UI tests, simulator checks and iOS-version passes are paused while the owner tries the verification skill, the same as in Purrtine. Prove what a user sees with `verify-triq` (`.claude/skills/verify-triq/`): a fresh simulator, no launch flags, the verified staging Firebase project, evidence in `~/verify-evidence/triq/`. The skill's "Staging Firebase" section controls all journeys and takes precedence over historical recipe labels. If the staging bootstrap, trusted configuration, or necessary isolation is missing, report BLOCKED; do not use production as a fallback. Run the check through the `sim-verifier` subagent (`~/.claude/agents/sim-verifier.md`, user-level: a fresh clone or Codex has no such agent, so drive the skill yourself there): name `verify-triq`, the feature files, the language and any writes the owner already approved in its prompt. The subagent cannot ask the owner: when it hands back `NEEDS OWNER YES`, ask the owner each listed step with AskUserQuestion, then continue the same subagent with SendMessage and the answers. It returns PASS, FAIL, BLOCKED or NEEDS OWNER YES with evidence paths; you attach the key screenshots to the PR. The paused rules are parked outside the repo at `~/.claude/parked/2026-10-15-verify-trial-triq/`; they do not apply during the trial. `/maintain-verification-skill` keeps the skill current; only the owner can start it.
- A new clone or worktree has no `TTB/Secrets.xcconfig` and no Firebase plists (gitignored), and the build fails without them. Run `Scripts/local-config.sh` before the first `Scripts/xcb.sh` run: it copies them from `~/.config/triq/`, turns on the secret scan before each commit, and says what to do when a file is missing. Do not commit them.
- **Simulators** (owner, 2026-10-27). The baseline is iPhone 12 on iOS 27.0 (owner, 2026-10-15), slimmed by SimSlim with `Scripts/simslim-profile.json` (all background services off except `photos`, `store` for remote push, `web` for universal links and `telemetry` for App Attest). `Scripts/slim-sim.sh` makes the devices: a pristine template `iPhone 12 slim tmpl (TriQ)` that nobody boots or installs on; a persistent test device `iPhone 12 slim test (TriQ)` that `Scripts/xcb.sh` and `Scripts/run-ios.sh` use by default (made from the template on first use; xcb shuts it down after a test that booted it and never shuts down any other simulator); and one `verify-triq-*` clone per verify run. At most `SLIM_SIM_MAX` verify clones run at once across TriQ and Purrtine (default 2). The shared stock `iPhone 12 (iOS 27)` is no longer used by these scripts. A feature that needs a disabled category (iCloud, Siri, Contacts) needs that category added to the profile in a PR.
- `Scripts/xcb.sh` and `Scripts/slim-sim.sh` are shared with Purrtine; keep each pair identical. `Scripts/simslim-profile.json` is this project's own.

```bash
# Seeds staging: the key file decides the project. Never use serviceAccountKey.json (production) without the owner's yes.
cd Scripts/seed_questions && npm install && TRIQ_SERVICE_ACCOUNT_FILE="$PWD/serviceAccountKey.staging.json" npm run seed
bash Scripts/check_model_conflicts.sh
bash Scripts/check_model_usage.sh Question
```
- These manage Firestore seed data and model-impact checks.

## Re-check everything

Two steps prove the app without the owner. Run both after a server deploy or a merge a user can feel; run step 1
alone after a change to code a formal check covers (each `formal-*` skill's description names its files).

1. **All three formal checks** (guest upgrade identity, question list sharing, AI quota pools), from the repo root,
   about 2 minutes. They are local and free. A new worktree needs `npm ci --prefix functions` once, for the replays.

   ```sh
   STATECHART=~/.claude/skills/statechart/scripts/statechart .claude/skills/formal-guest-upgrade-identity/check.sh \
     && STATECHART=~/.claude/skills/statechart/scripts/statechart .claude/skills/formal-question-list-sharing/check.sh --replay \
     && .claude/skills/formal-ai-quota-pools/run.sh
   ```

   Pass: each script exits 0 and prints no `NOTE`. A `NOTE` says covered code changed since the model's sync
   commit: follow that skill's "Keep it in step" / "When the code changed" section. A broken rule: replay it as the
   skill says; a real bug becomes an issue, a wrong model gets a model fix. `STATECHART` is the script of the
   user-level `/statechart` skill; on a machine without it, load `/statechart` to find the path.
2. **The verify-triq check loop**: dispatch the `sim-verifier` subagent with `verify-triq` and the section "After a
   deploy or a merge (the check loop)" of `.claude/skills/verify-triq/SKILL.md`, plus the commit range or the
   deployed function list. See "Verify trial" above for the hand-back rules.

## Coding Style & Naming Conventions
- Follow Swift conventions: 4-space indentation, `PascalCase` for types, `camelCase` for properties/functions.
- Keep naming consistent with existing patterns: `*View` for SwiftUI views, `*Model` for state/models, `*Service` for external/data operations.
- `*Store` is the accepted name for a state type that owns a seam behind an injected protocol and coordinates async writes against it — `FavoriteStore`, `AnswerDraftStore`, `QuestionModerationStore`. Use `*Model` for state with no seam of its own.
- Prefer `async/await`, and keep UI-observed model types `@MainActor` when they mutate published state.
- Rely on Xcode formatting and existing file style; there is no SwiftFormat config. `.swiftlint.yml` holds only the regex rules named below ("enforced by"), run through `Scripts/lint.sh` (CI job `lint`; existing hits are frozen in `.swiftlint-baseline.json`, so only new violations fail). `Scripts/guard.sh` (CI job `guard`) checks what lint cannot: model conflicts and test file names. `Scripts/formal.sh` (CI job `formal`) runs every TLA+ config. `Scripts/formal-skills.sh` (same job) runs each formal skill's `run.sh`, which checks its model against the code, and fails a model whose covered code (`covered.txt`) changed after the sync commit in its `SKILL.md`: a PR that changes covered code re-reads the change against the model and moves the sync commit in the same PR; a skill with only a `check.sh` needs `STATECHART` set (CI uses a copy of pstack's `/statechart` pinned in the `formal` job; without it the skill is skipped).

## Testing Guidelines
Testing rules load from `.claude/rules/testing.md` when you work in `Tests/` or `TTBUITests/`. Read them before you write a test.

- **No tautological tests.** Assert observable behavior against an independently defined expectation. Do not copy the implementation or merely assert a value the test itself set.
- **Prove new checks can fail.** Before relying on a new test, lint rule, or CI check, run it against an intentionally broken version and confirm it fails for the intended reason. Include the failing result and the passing result after restoring the fix in the PR.

CI (`.github/workflows/ci.yml`) builds once with `build-for-testing` on scheme `TTB`, then runs the `TTBTests` unit tests with `test-without-building` and uploads `TestResults.xcresult` after the build step runs, pass or fail. It skips the iOS job for docs-only changes (`Documentation/`, `docs/`, `.claude/`, and Markdown in the repo root or `Scripts/`) and runs the `functions` job only for `functions/`, the Firestore and Storage rules, `firestore.indexes.json`, or `firebase.json`. The Release device build runs on push to `main` only. CI does not run UI tests.

Before you add or edit a live Firebase adapter — a type that calls the Firebase SDK — read `.claude/skills/ttb-live-adapter-tests/SKILL.md`.

## Commit & Pull Request Guidelines
- Current history follows mostly Conventional Commit prefixes: `feat:`, `fix:`, `fix(scope):`, `chore:`, `refactor:`.
- Keep commits small and single-purpose; use imperative summaries (example: `fix(badges): persist progress on answer save`).
- PRs should include: concise description, linked issue/task, validation steps run, and screenshots for UI changes.
- Explicitly call out Firebase-impacting changes (rules/indexes/seeding) in the PR description.

## Agent skills

### Project skills

Thirteen project skills live in `.claude/skills/` and ship with this repository. The Firestore database is fixed: `(default)`, Standard edition, `eur3`. Run `firebase-security-rules-auditor` after each `firestore.rules` change.

`.claude/skills/README.md` records the origin and the refresh policy of each of these 13 skills, names the one upstream snapshot commit behind the six vendored skills, and gives the commands that detect local edits since the import. The policy column is a decision, not a fact any command re-derives. Read that file before you refresh a vendored skill.

Every Swift skill in the table above is a personal skill. `swift-style-guide` was written for iOS 26 / Swift 6.2; this project reports `IPHONEOS_DEPLOYMENT_TARGET = 18.2` and `SWIFT_VERSION = 6.0` (Swift 6 language mode since #20, verified 2026-10-21), so its Swift rules apply as written; treat its iOS version numbers as the target for new code and flag any API that iOS 18.2 can't support. Each machine installs them in `~/.claude/skills`, and this repository does not ship them.

`CODING_STANDARDS.md` points review agents (for example `code-review`, whose standards agent reads that file) at this file's conventions and the Swift skills.

### Issue tracker

Issues live as GitHub issues in the public `bckizildemir/TriQ` repo, managed via the `gh` CLI.

### Triage labels

The five canonical triage roles, each label string equal to its name (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`).

### Domain words

`GLOSSARY.md` names the words the code uses. It is not a decision log.

## Firebase environments

No test, run or agent touches production (owner, 2026-12-18; for builds and tests enforced by `Scripts/guard.sh` check 4), except one command the owner has just
said yes to.

| Build or tool | Firebase project |
| --- | --- |
| Debug (simulator, the owner's phone, verify-triq, every agent run) | staging: `TTB/GoogleService-Info-Staging.plist`, bundle `app.berke.can.kizildemir.ttb.staging`, "TriQ Staging" |
| Release (TestFlight, App Store) | production `ttbp-9d652`: `TTB/GoogleService-Info-Production.plist` |
| Unit tests, functions tests, security rules tests | none: test doubles and the local emulator (`demo-ttb-rules`) |

- `TTB/App/FirebaseEnvironment.swift` picks the plist and stops a Debug launch that would load production.
  Never call `FirebaseApp.configure()` yourself; never add a plain `GoogleService-Info.plist`. (enforced by
  `Scripts/guard.sh` check 4)
- The two plists are local files, not in git; `Config/Firebase/` holds keyless examples, which CI builds and tests on.
  A Release build stops unless the production plist is the real one (build phase `Scripts/check_release_config.sh`).
- `.firebaserc` has no `default` alias: every CLI command names `--project staging` or `--project prod`. A
  deploy to staging needs the owner's yes like any deploy; an agent uses `--project prod` only after
  the owner's explicit yes to that exact command.
- AI on staging uses the configured real provider, model and production provider quota (owner, 2026-12-22).
  Verify-triq makes at most one call per AI feature per run. Tests and the emulator can explicitly select
  `AI_PROVIDER=fake` (`functions/aiFakeProvider.js`), fixed text with no key or provider quota; it refuses production.
- Reset staging: `cd Scripts/seed_questions && node reset_staging.js --project triq-staging-20261217` (dry run), then
  `--commit`. It needs `serviceAccountKey.staging.json` and refuses every project except staging.
- What a Linux or cloud agent can check: `Scripts/guard.sh`, `bash Scripts/test_check_coverage.sh`,
  `node --test Scripts/seed_questions/stagingGuard.test.js`, `functions` (`npm ci && npm test`, then the rules
  emulator command in `.github/workflows/ci.yml`), `Scripts/formal.sh` (Java). Swift builds and tests need
  macOS: on a Mac `Scripts/xcb.sh`, from the cloud the CI run of the PR.
- Why a CI unit test run failed is in the job log ("Why the unit tests failed", from `Scripts/ci-test-report.sh`:
  each failing test with its message, or the crash reason) and in the check run's annotations
  (`gh api repos/bckizildemir/triq/check-runs/<id>/annotations`). The `.xcresult` is the `test-results` artifact.

## Firebase objects

Fetch a Firebase object (`Firestore.firestore()`, `Functions.europeWest1`, `Storage.storage()`) inside the method that uses it, in every Swift file under `TTB/`. Do not store it: a stored one is pinned to the actor of its type and cannot be sent out, and the SDK returns a cached instance, so fetching again costs nothing. (enforced by `ttb_firebase_handle_not_stored` for a stored or computed property with a type or an access modifier; a bare member `let db = Firestore.firestore()` is not caught, so review for it)

## Security & Configuration Tips
- `TTB/Secrets.xcconfig` holds non-secret client configuration (see the template); `Scripts/local-config.sh` puts it in place (build section above).
- Never commit secrets or service account files (for example `Scripts/seed_questions/serviceAccountKey.json`).
- `Scripts/secret-scan.sh` (gitleaks, pinned version and sha256) runs in the CI job `secrets` on every PR and on `main`,
  and before each commit: `Scripts/local-config.sh` turns the hook on. Never set `core.hooksPath`: it switches off the
  hooks already in `.git/hooks`. A finding means: take the value out. `.gitleaksignore` lists old findings by
  fingerprint; do not add to it, and do not add an allowlist, without the owner's yes. A real key that was pushed must
  also be revoked. Where each kind of key lives: `Documentation/API_KEY_SETUP.md`.
- Every deploy and seed command names its project (`--project staging` or `--project prod`); see "Firebase environments".
