# TriQ status

The hand-off file. Read it at session start; update it before the final report.
Every PR or issue number goes with a plain title. Open PRs are not listed here: `gh pr list`.

## Focus

Release 1.0 (owner, 2026-12-25): one branch, `release/1.0`, merged once with one release PR.

- Merge the release PR with "Create a merge commit", never squash: the three `formal-*` skills name sync commits that
  exist only on the branch.
- No new PR until it is in. After that at most 5 open ones (Dependabot not counted).
- iPhone only. List sharing is off in the app (`TTB/App/ListSharing.swift`); the server part still answers.
- Debug builds and every test talk to staging (`triq-staging-20261217`). Production holds test data only, so there is
  no counter migration and no write pause.

## Last updated

2026-12-26: `release/1.0` made from `report-screens` (`fd34f7a`: the tried trial version `dcca08e` plus the report, block
and AI permission screens), the last heads of ten PRs, `support-page` (support, privacy and terms pages) and `server-prep` (Turkish letters
on the web pages, one live index kept).
What was tried, and what stayed BLOCKED, is in the release PR.

## Next step

1. Try the final commit of `release/1.0` in the app (the release PR says what is untried).
2. Owner's yes for the merge.
3. Production deploy, each step with the owner's yes. The functions go before the app: with the old
   `toggleQuestionFavorite` the star cleanup after a block can put a star back. Before `storage.rules`: the Storage service account needs the role
   `roles/firebaserules.firestoreServiceAgent`, or every photo upload is refused.
4. Round on a real iPhone, then App Store Connect (privacy answers, support address).

After 1.0: #305 (list sharing screens, will be written again), #356 (status notes on the pre-release drafts), #357 (signed
evidence package in CI), #362 (crash symbols to PostHog) and every Dependabot PR.

## Known gaps

- Block, unblock and the blocked list with a person in it are proven by unit tests only, not in the app.
- Not provable on a simulator or with one device: #365 (push token per account), #375 (push token cleanup), and a second
  device that still holds a deleted account's token (#363, #389).
- #376 (image retry) is proven by unit tests; no load failed in the trial.
- The new legal version `2026-12` shows the whole intro once more to an existing user; read in the code, not tried.
- A shared question's web page and link preview are always Turkish. About 98 app texts have no Turkish version, most on
  admin or list sharing screens.
- The fixes for the five Codex blockers (AI and block code, review at `f36430b`) are proven by unit tests only. The retry
  notice, the hidden-question notice and the block alert were not seen on a screen, and Codex has not read the fixes.
- "Save my answer and block": if that save fails, the answer is lost when the app closes.
- Word filter (`functions/wordFilter.js`, usernames and public answers): letter tricks ("s1k") and unlisted endings pass;
  not tried with a signed-in account.
- PostHog: `error_shown` and the daily-limit event of the Trio and AI screens are not sent; nobody has seen events
  arrive from a Release build. Events queued before a withdrawal may still be sent.
- #223 (answer image paths not proven), #213 and #211 (image viewer limits), #240 (slowest server starts miss the save
  retry), #236 (quick answers return 401 several times), #237 (picture save race proven with fakes only), #244 to #247
  (current-user reader: missing or weak tests).

## Waits for the owner

- Support, privacy and terms pages: support mailbox, name of the person or company, effective date (release
  day). They are yellow marks in `Website/`; the pages must not go live with them, and
  Profile > Feedback and the home page's beta button now open the support page. Age (13, in the EU 16), reply time (usually 2 working days) and
  law (Türkiye) are filled in as a draft: the owner sees them again before the pages go live.
- #139 (server copies before launch): decide the copy cap once there is a release date; it needs a deploy.
- #219 and #221 (firebase-admin 14), #21 and #22 (Swift 6 stages 5a and 5b), #44 (keyboard under the image menu).
- #68 (UI tests in CI): one run on GitHub gave 51 of 53 passed; keeping them on is a later decision.
