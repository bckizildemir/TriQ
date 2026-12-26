# TriQ status

The hand-off file. Read it at session start; update it before the final report.
Every PR or issue number goes with a plain title. Open PRs are not listed here: `gh pr list`.

## Focus

Ship 1.0. The code is merged: PR #393 (release 1.0) went into `main` on 26.12.2026 as merge commit `73e8fe6`
(owner's yes). Nothing is on production yet.

- 1.0 is frozen: after-1.0 work stays out of the release.
- At most 5 open PRs (Dependabot not counted).
- iPhone only. List sharing is off in the app (`TTB/App/ListSharing.swift`); the server part still answers.
- Debug builds and every test talk to staging (`triq-staging-20261217`). Production holds test data only, so there is
  no counter migration and no write pause.

## Last updated

26.12.2026. CI passed on the last release commit `fbb288e`; the "PR verification evidence" check was red on purpose
(result BLOCKED, not required). What was tried in the app, and what was not, is in PR #393.

## Next step

1. Staging, with the owner's yes: deploy **all** functions (34, in 12 groups of at most 3) to
   `triq-staging-20261217`, because the new "deletion was started" answer (`f230ed3`) is used by 20 of them, not only
   the picture ones. Use `--project staging`, so that `functions/.env.staging` is loaded. Then the web pages, to the
   staging site. Then try them.
2. Production, each step with the owner's yes, functions before the app: with the old `toggleQuestionFavorite` the
   star cleanup after a block can put a star back. Before `storage.rules`, the Storage service account needs
   `roles/firebaserules.firestoreServiceAgent`, or every photo upload is refused.
3. Round on a real iPhone, then the store: App Store Connect (privacy answers, support address), TestFlight.

## Waits for the owner

- Yes for the staging deploy, then for the production deploy.
- Legal pages (support, privacy, terms): support mailbox, name of the person or company, effective date. They are
  yellow marks in `Website/`; the pages must not go live with them, and Profile > Feedback and the home page's beta
  button open the support page. Age (13, in the EU 16), reply time (usually 2 working days) and law (Türkiye) are a
  draft: the owner sees them again before the pages go live.
- The store submission.
- Close the seven release leftovers, already in `main` but still open: #378, #380, #381, #382, #385, #389, #390.
- #139 (server copies before launch): decide the copy cap once there is a release date; it needs a deploy.

## Accepted limits in 1.0

- With no network and the app on screen, a block made on another phone does not show until the connection is back or
  the reader returns to the app.
- An answer that could not be saved, with no editor open, whose question's author is then blocked from another phone,
  is only in memory and is lost when the app closes.
- If favorites cannot be written during a guest upgrade and the person signs out and starts a new guest on the same
  phone, the first account's stars can be lost.
- A guest upgrade can leave an account without a username (the app sleeps long or is closed at the wrong moment);
  Edit Profile sets one. A very late "give the name back" request can keep a name taken (server, not proven).
- A deletion that fails after the profile was removed: after a restart the intro cannot be finished for 2 hours.
  A guest whose sign-in the server refused is signed out and cannot retry. A refused session can land on the sign-in
  screen with no message.

## After 1.0

- #305 (list sharing screens, written again), #356 (status notes on the pre-release drafts), #357 (signed evidence
  package in CI), #362 (crash symbols to PostHog) and every Dependabot PR.
- Drafts saved to disk; a report button on AI answers.
- Offline: the 5 second block limit also starts when the connection is lost; the save error shows only after about
  20 seconds; two buttons both say "Yeniden Dene"; one start message says "Onboarding".
- Word filter: capitals without Turkish letters pass; an old app version with a now refused name cannot change the
  photo.
- Upgrade: a pending favorites list per account, a "retry the name only" screen, the order of giving a name back,
  ask an account without a name for one at start, tie Profile closing to the success of that upgrade.
- Largest text: some labels break inside words or are cut.
- Delete account sheet: with the keyboard open the Delete button covers the wrong-password line.
- Comment lines that are not needed.

## Known gaps

- Not provable on a simulator or with one device: #365 (push token per account), #375 (push token cleanup), and a
  second device that still holds a deleted account's token (#363, #389).
- #376 (image retry) is proven by unit tests; no load failed in the trial.
- The new legal version `2026-12` shows the whole intro once more to an existing user; read in the code, not tried.
- A shared question's web page and link preview are always Turkish. About 98 app texts have no Turkish version, most on
  admin or list sharing screens.
- Word filter (`functions/wordFilter.js`, usernames and public answers): letter tricks ("s1k") and unlisted endings pass;
  not tried with a signed-in account.
- PostHog: `error_shown` and the daily-limit event of the Trio and AI screens are not sent; nobody has seen events
  arrive from a Release build. Events queued before a withdrawal may still be sent.
- #223 (answer image paths not proven), #213 and #211 (image viewer limits), #240 (slowest server starts miss the save
  retry), #236 (quick answers return 401 several times), #237 (picture save race proven with fakes only), #244 to #247
  (current-user reader: missing or weak tests).
- #219 and #221 (firebase-admin 14), #21 and #22 (Swift 6 stages 5a and 5b), #44 (keyboard under the image menu).
- #68 (UI tests in CI): one run on GitHub gave 51 of 53 passed; keeping them on is a later decision.
