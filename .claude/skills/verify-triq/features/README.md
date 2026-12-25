# TriQ verification map

Use this index to select the journeys affected by a PR, then read the linked recipe. Source and
recipe inventory reviewed on 2026-12-19 against main at `85d1727` and rechecked on 2026-12-20 at
`8ebb9f8` (no app, rules or function source changed in between). The dates below describe **prior
recorded simulator evidence**, not a rerun on this commit. [changes.md](./changes.md) maps source
changes to journeys.

## Before running a recipe

- Use the staging build for verification (`vt.sh` accepts only the staging app). Confirm the actual Firebase target
  before launching or signing in. If it cannot be confirmed, report **blocked** and stop.
- Some historical recipes describe the old live-Firebase setup, hostnames or standing approvals.
  They are evidence of what a past run did, not permission to run it again. Do not follow their
  live setup, run them against production, or substitute a launch flag to claim real-flow evidence.
- **Blocked on safe staging** means the recipe is historical and cannot be run as written. Before a
  new run, confirm a staging build (or equivalent emulator for the checks it supports), adapt every
  link, CLI command and backend dependency to that target, and stop if any would still reach production.
- On a safe test target, see [the skill](../SKILL.md) for the `vt.sh` harness and use the run's own
  simulator. Match identifiers first, then labels. Inspect `vt ui` after each action; for a write,
  use a single tap so retries do not duplicate side effects. Assert structure, not volatile feed data.
- Record the target, account type, commit and outcome separately. A source-only path is a candidate
  to test, not a pass. A historic simulator pass is not current signed-device or Universal Link proof.

## Features

| Feature | Test data / dependencies | Last recorded evidence |
| --- | --- | --- |
| [Guest onboarding](./guest-onboarding.md) | Anonymous Auth and profile; fresh account for intro; unknown username lookup on the sign-in form | Guest entry proved 2026-10-21; sign-in form and legal links 2026-11-12 |
| [Account sign-in and sign-up](./account-sign-in.md) | Existing account plus separate sign-up account; Firebase Auth and username registry | Partial 2026-12-02: sign-out, username sign-in, wrong password, several sign-up validation paths, successful sign-up; email sign-in, reserved names, weak password and guest sign-out not driven in that run |
| [Home feed](./home-feed.md) | Seeded questions/categories; Today and All Time have different data preconditions | Navigation and scrolled category chip re-proved 2026-11-12; a populated Today ranking was not driven |
| [Guest favorites](./guest-favorites.md) | Guest favorites local; permanent account for migration and account writes | Guest cap proved 2026-10-21; upgrade strip and account star re-driven 2026-11-12, cap not re-driven |
| [Question card](./question-card.md) | AI suggestions when enabled, image lookup/storage and answer writes | First save proved 2026-10-21; wand, Find Image, Save and Close re-driven 2026-11-12; picker recipe updated 2026-12-02 |
| [Answer editing](./answer-edit.md) | Already-answered question; edit text, add/remove image, reopen after save | Text and image edit/save/relaunch/removal proved 2026-12-02 as guest; permanent-account parity not claimed. **Blocked on safe staging**: the old Storage CLI proof names the production bucket. |
| [Profile and guest upgrade](./profile.md) | Guest and permanent test account; upload/edit/delete only disposable test data | Upgrade/profile/delete recorded 2026-11-12; newer verified-email-change flow is source-only here |
| [Trio question composer](./trio-composer.md) | Permanent account, AI ideas if enabled; submitted question stays pending moderation | Composer and submission re-driven 2026-11-12; publication into the feed was not covered |
| [Question lists](./question-lists.md) | Permanent account, seeded questions; also check guest gate | Own-list create/add/rename/delete and share sheet proved 2026-11-12; receiving now has a separate recipe |
| [List share and receive](./list-share-receive.md) | Two separate permanent accounts; A shares, B previews/accepts/answers, A sees the reply | Partial 2026-12-02 on one simulator with sequential sessions: create, preview, accept, Shared tab, reply, owner compare; guest preview, share-sheet Copy and cleanup deletes not driven. **Blocked on safe staging**: the recipe assumes live writes and extracts production-host links. |
| [Deep links](./deep-links.md) | Known and missing question IDs; bogus and real list codes; warm and cold app | Custom URL, queueing and bogus-list cases recorded 2026-12-02 with a historical web-path check; current canonical-host and signed-device association need independent retest. **Blocked on safe staging** for the historical web steps with production URLs. |

For a broad pass: guest entry → Home and categories → favorites → question save/edit → profile and upgrade
→ account auth → Trio and own lists → deep links and two-account share → disposable-account deletion last.
A real share link needs two test accounts; it is no longer classified as unreachable. In the share pass,
exercise **immediate** reply from the accepted-list screen as well as reopening from Shared. Historical
one-device evidence does not replace verification across two signed-in devices.

## Explicit coverage gaps

- For a new share run, verify Auth, Functions and Firestore isolation and use only links generated
  for that test target. For answer editing, also verify the Storage bucket and image provider or fake;
  inspect only the test user's object, never the historical production bucket. A successful app build
  or sign-in alone does not unblock either recipe.
- For a failed username claim or guest upgrade, see [Username rollback](./changes.md#username-rollback).
  This is separate from the ordinary successful auth and upgrade routes.
- Use seeded data for populated Today, filled category chips, and a repeatable missing/available
  question. Do not count an empty Today tab as ranking coverage. The AI daily-limit state and seeded
  Trio draft were not verified with the normal verification flow.
- Test pending shared-list routing during first-run onboarding, current public-host Universal Links,
  unresolved/disabled/revoked links, sender link management, and recipient leave separately. Do not
  infer these from a successful share receipt.
- Verified email change and username sign-in afterward has source paths in [the change map](./changes.md),
  but no current recorded end-to-end proof in this map. Analytics consent across onboarding, Home and
  Profile was proved on 2026-12-23 ([Guest onboarding](./guest-onboarding.md)); switching it in Profile,
  Allow on the Home sheet and what a Release build sends were not.
