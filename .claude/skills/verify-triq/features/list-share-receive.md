# List share and receive (two accounts on one device)

Account A shares a question list with a link; account B opens the link on the same device, accepts the list, sees it
under Profile → Question Lists → "Shared", answers and sends its answers back; A sees the reply. A guest opening the
link sees the preview and cannot accept. This replaces the old "verified-unreachable" receive path: one device holds
both accounts one after the other (sign out A, sign up B).
Status: partly proved 2026-12-02 (run `2026-12-02-104235-5ff5`, iOS 27.0, English): share create, preview, accept, Shared tab, reply, owner compare. Not driven: guest preview, the share-sheet Copy, the cleanup deletes.

**Live-data class: writes live.** Callables: `claimUsername` (A upgrade, B sign-up), `createQuestionList`,
`setQuestionInList` (`question-lists.md`), `saveQuestionAnswers` (A and B), `createQuestionListShare` (App Check,
daily quota `shareWrites`: 5 guest / 50 account, `functions/aiUsageLimit.js:34`), `previewQuestionListShare` (B, the
guest), `acceptQuestionListShare`, `sendQuestionListShareReply` (App Check, same quota),
`markQuestionListShareReplySeen` (A), `resolveUsername` (sign-in by username), `deleteOwnAccountData` (each account
and the extra guest), plus Auth sign-up of B and an anonymous Auth user for the extra guest. Opening a card is an AI
call (`suggestQuickAnswers`). All covered by the standing yeses (`../SKILL.md`); write each account, uid, list and
share id in `live=` lines. Account deletion removes A's lists and shares and B's recipient document
(`functions/accountDeletion.js:47-52,206-215`).

## Sub-features

- `share-create` A: list detail → `question-list-detail-share-button` → sheet `question-list-share-sheet` ("Share
  List"; a header with the list name and "N questions", the toggle "Include my text answers" on, and a big
  full-width "Share link" button pinned at the bottom: `QuestionListShareSheet` in `SharedQuestionListViews`).
  The button keeps the id `question-list-share-toolbar-share-button` (it is no longer a toolbar icon); a spinner shows
  inside it while `createQuestionListShare` runs and it stays disabled while the system share sheet is up. A second tap
  reuses the first link when the toggle and the list are unchanged (#288), so one run makes one share. Then the system
  share sheet with the text `@<A> shared "<list>" with 1 question on TriQ.` (Turkish on a Turkish device:
  `@<A> TriQ'da 1 soruluk "<list>" listesini paylaştı.`) and the link `https://triq.web.app/share/lists/<code>`
  (`QuestionListShare.shareURL(for:)`, `QuestionListShareActivityPayload.make`). "Copy" → toast
  `question-list-copy-link-toast` "Copied". The share sheet's rows are out of process: expected, unproved (as
  in [Share question](./share-question.md)).
- `share-link` `xcrun simctl pbpaste <UDID>` holds the text and the link (two items: the first string item is expected
  to be the text with the link on its last line: unproved). Take the link with `grep -oE`.
- `signup-b` A signs out (`ProfileView.swift:480`: no confirmation), the sign-in screen shows, "Don't have an
  account?" pushes Sign Up (`RegistrationView.swift`): Username, Email, Password, Confirm password, two eyes, "Sign
  Up". It creates the Auth user, claims the username, then the root loads onboarding for the new uid
  (`AuthenticatedRootView.swift:28-37`, `OnboardingViewModel.swift:73-95`): the five-step intro runs again, then Home.
- `receive-preview` B opens the link: sheet "Shared List" with the list name, "@<A> shared 1 question." (plural
  forms since #270), "Answers are included after you accept." and "Accept List"
  (`shared-list-accept-button`, enabled for a permanent account).
- `receive-accept` `shared-list-accept-button` (`acceptQuestionListShare`) dismisses the sheet and pushes
  `accepted-shared-list-detail` on Home (`routeToAcceptedShare`, `HomeView`, `MainTabView`):
  title = list name, "@<A> shared 1 question.", a comparison card (column titles `@<A>` and `You`, three answer rows,
  "-" for an empty one), a trash "Remove Shared List" and a bottom-bar `shared-list-send-answers-button` ("Send
  Answers").
- `receive-tab` Profile → Question Lists → "Shared" (`RadioButton`): `question-list-shares-hub` with a "Received"
  section and the row `shared-list-received-row-<shareId>` ("<list>", "@<A> · 1 question", badge "Open", then
  "Replied"). An empty hub says "No Shared Lists".
- `reply-send` B answers the question (tap the comparison card: it opens the question card), then "Send Answers" →
  popover "Send answers?" ("Your current answers for this shared list will be sent back to the list owner.", buttons
  "Send Answers" and "Cancel", no identifiers) → `sendQuestionListShareReply` → toast `shared-list-reply-sent-toast`
  "Answers sent".
- `reply-see` A (signed in again): "Shared" → "Sent" section, row `shared-list-sent-row-<shareId>` with badge
  "Awaiting" before and "Compare" after B accepted, an unread dot after B replied (no accessibility label) →
  `owned-shared-list-detail`: the comparison `@<A>` vs `@<B>` with B's answers; opening it calls
  `markQuestionListShareReplySeen`. With no recipient yet the detail shows a "Waiting for replies" section
  (`owned-shared-list-waiting`). The "Share Options" menu (`ellipsis.circle`: Share Link, Copy Link, Details,
  Disable Link, Regenerate Link, Revoke Share) → "Details" opens `sent-share-details-sheet`: "1 questions · 1/25
  accepted" and "Link active". Disable Link, Regenerate Link and Revoke Share each open a confirmation dialog on the
  menu (title, a one-line consequence, the action button `owned-share-confirm-disable|regenerate|revoke`, and
  `owned-share-confirm-cancel`); nothing changes until the action button is tapped. Not driven yet.
- `guest-preview` a guest who opens the link sees the preview with "Accept List" `[disabled]`, the text "Sign in with
  a permanent account to accept shared question lists." and a "Create Account" button that opens `guest-upgrade-sheet`
  (`SharedQuestionListSheetView`). No server write.

## How to get to it (user POV)

- A: Home or Profile → Question Lists → a list → "Share List" → the "Share link" button. B: a tapped link (Messages, Safari).
- B later: Profile → Question Lists → "Shared".

## Driving it with axe

Preconditions: [Guest onboarding](./guest-onboarding.md) done; the guest saved all three answers for one question
`<qid>` ([Question card](./question-card.md)); the guest is upgraded to A ([Profile](./profile.md)); Home on screen.
Credentials, two files (`../SKILL.md`, "A run's own account"): `~/.config/verify-triq/accounts/<run-id>` for A and
`~/.config/verify-triq/accounts/<run-id>-b` for B (`username=verifytriq-<run-id>-b`,
`email=verifytriq-<run-id>-b@example.com`, `password=<16 random letters and digits>Aa1`, mode 600). Passwords stay out
of every shot, tree and `run.txt`; tap the eye of every password field before the field; no shot while an eye is open.

1. **A makes the list from the card** (this also covers `list-from-card` of [Question lists](./question-lists.md)):
   `vt tap --id question-card-list-home.today-<qid>` (the card's id; if the answered card is in another section use
   that id). Expect the sheet "Question Lists" ("No Question Lists", "Create"). `vt tap --label Create --element-type
   Button`, `axe type 'Movies' --udid <UDID>`, `vt tap --once --label 'Create and Add' --element-type Button`. The
   sheet closes. Profile → Question Lists → expect `question-list-row-<listId>` "Movies, 1 questions". `vt shot
   lsr-list`.
2. **A shares:** `vt tap --id question-list-row-<listId>`, `vt tap --once --id question-list-detail-share-button`,
   expect `question-list-share-sheet` and the toggle on. `echo vt-marker | xcrun simctl pbcopy <UDID>`. `vt tap --once
   --id question-list-share-toolbar-share-button`; wait up to 10 s for the share sheet (`vt shot lsr-share-sheet`, `vt
   ui | grep -iE 'copy|close'`). Tap "Copy" (label, else by coordinate from the shot). Expect the toast
   `question-list-copy-link-toast`. Then take the link:

   ```bash
   LINK=$(xcrun simctl pbpaste <UDID> | grep -oE 'https://triq.web.app/share/lists/[A-Za-z0-9_-]+' | head -1)
   CODE=${LINK##*/}
   ```

   An empty `LINK` is BLOCKED (share sheet), not FAIL. Write `LINK` in `run.txt`. `vt tap --id
   question-list-share-dismiss-button`, then `vt tap --label Shared --element-type RadioButton` (back on the list
   screen: `vt tap --id BackButton` first). Expect the "Sent" section and `shared-list-sent-row-<shareId>` with
   "Awaiting". `vt shot lsr-sent-awaiting`.
3. **A signs out:** close Profile's pushed screens (`BackButton`), `vt tap --label 'Sign Out' --element-type Button`.
   Expect the sign-in screen (`Welcome`, `Continue as Guest`). No confirmation shows.
4. **B signs up:** `vt tap --label "Don't have an account?"` (Sign Up screen), tap both "Show password" eyes first,
   then type Username, Email, Password, Confirm password from the `-b` file (field labels "Username field", "Email
   field", "Password field", "Confirm password field"). Scroll or hide the keyboard so the "Sign Up" button is above
   the keys, then `vt tap --once --label 'Sign Up' --element-type Button` (the title "Sign Up" is also a label:
   `--element-type Button` picks the button). Wait ~5 s. Expect the onboarding intro (`Onboarding progress` 20
   percent), not Home: four `onboarding-continue-button` taps, the legal toggle, `See Today's Questions` ([Guest
   onboarding](./guest-onboarding.md)). Expect Home. Dismiss the system "Save Password?" popup if it shows
   (`profile.md`, Gotchas). Record the username in `live=`.
5. **B previews and accepts:** `xcrun simctl openurl <UDID> "ttbp://l/$CODE"` (the https `LINK` may open Safari: try
   it once and say which; `ttbp://l/<code>` is the same route). A SpringBoard "Open in “TTB”?" may need "Open". Expect
   the sheet "Shared List": `Movies`, `@verifytriq-<run-id> shared 1 question.`, "Answers are included after you
   accept.", `shared-list-accept-button` enabled. `vt shot lsr-preview`, `vt tree lsr-preview`. `vt tap --once --id
   shared-list-accept-button`. Expect the sheet to close and `accepted-shared-list-detail` on Home (title `Movies`,
   the comparison card with `@verifytriq-<run-id>` answers in the left column and `-` on the right). If the Profile
   cover was open, the push is hidden behind it: open links from Home. `vt shot lsr-accepted`, `vt tree lsr-accepted`.
6. **B in the Shared tab:** `vt tap --id BackButton` (the detail), Profile → Question Lists → `vt tap --label Shared
   --element-type RadioButton`. Expect `shared-list-received-row-<shareId>` with "Open". `vt shot lsr-received`. Tap
   the row: it opens the same detail.
7. **B replies:** tap the comparison card (by its label, the question text) → the question card opens
   (`question-card-fullscreen-root`, AI call). Fill `question-card-input-0..2`, `vt tap --once --id
   question-card-fullscreen-save`, wait ~7 s. Back in the detail the right column ("You") shows B's answers. Tap `vt
   tap --id shared-list-send-answers-button`; expect the popover "Send answers?". Tap the popover's "Send Answers"
   button (`vt ui` lists two lines labelled "Send Answers": the one with an empty Id column is the popover's; tap it
   by its frame). Expect the toast `shared-list-reply-sent-toast`. Wait ~3 s. Profile → Question Lists → Shared: the
   row badge reads "Replied". `vt shot lsr-replied`.
8. **Guest preview (an extra guest):** B signs out (`Sign Out`), `vt tap --once --label 'Continue as Guest'`, the
   intro, Home. `xcrun simctl openurl <UDID> "ttbp://l/$CODE"`. Expect the sheet with `shared-list-accept-button`
   `[disabled]`, "Sign in with a permanent account to accept shared question lists." and "Create Account". `vt shot
   lsr-guest-preview`. Tap "Create Account": expect `guest-upgrade-sheet` ("Upgrade Account"); `vt tap --label Cancel
   --element-type Button`, then close the preview (`vt tap --label Close --element-type Button`). Delete this guest:
   Profile → "Delete Account" → "Delete Guest Account" ([Profile](./profile.md), Delete account). Expect the sign-in
   screen. Record the guest uid.
9. **A reads the reply:** sign in as A with the username ([Account sign-in](./account-sign-in.md)). Profile → Question
   Lists → "Shared": the "Sent" row `shared-list-sent-row-<shareId>` has the badge "Compare". `vt tap --id
   shared-list-sent-row-<shareId>`. Expect `owned-shared-list-detail`: `@verifytriq-<run-id>` and
   `@verifytriq-<run-id>-b` columns with B's answers in the right one. `vt shot lsr-owner-compare`. Open "Share
   Options" (`vt tap --label 'Share Options'`) → "Details": `sent-share-details-sheet` shows "1 questions · 1/25
   accepted" and "Link active"; close with "Done".
10. **Cleanup:** as A: Profile → Edit Profile → "Delete Account" (the sheet `profile-delete-password-sheet`, eye
    first; [Profile](./profile.md), Delete account). Then sign in as B (username, then email is an alternative), open
    Profile → Question Lists → Shared: the received row is gone or shows "Shared List Not Found" (A's shares are
    deleted with A; expected, unproved), then delete B the same way. Update the `live=` lines (deleted).
- Record: `feature=list-share-receive entry=share+signup+accept+reply+compare+guest-preview result=pass` and `live=`
  lines for both accounts and the extra guest (username, uid when known), the list and share ids and the callables
  above. Server check (read-only): the count query of `../SKILL.md` (step 3) must show `createquestionlistshare`,
  `previewquestionlistshare`, `acceptquestionlistshare`, `sendquestionlistsharereply`,
  `markquestionlistsharereplyseen` with 200.

## Gotchas

- B's Sign Up runs the whole onboarding again (a new uid has no completed onboarding); A and a returning B go straight
  to Home. Budget about 3 minutes for it.
- The preview sheet and the share sheet are presented from the topmost controller: they show over Profile, but the
  accepted detail is pushed on Home, behind a Profile cover. Close Profile before you open a link.
- `shared-list-send-answers-button` is in the bottom bar; the popover's "Send Answers" has no identifier.
- The share URL host is `triq.web.app` (`QuestionListShare.shareURL(for:)`); the router still accepts the old
  `ttbp-9d652.web.app` and `ttbp-9d652.firebaseapp.com`. A `grep` for the old host returns an empty `LINK`.
- The share sheet's "Copy" and the `pbpaste` text are unproved (out of process). `LINK` holds the https form; the app
  scheme form `ttbp://l/<code>` reaches the same screen without relying on the AASA.
- A link can be used by up to 25 permanent accounts; the recipe uses one. A guest never accepts (no server call).
- `SharedQuestionListSheetView` shows "This shared list link is no longer accepting recipients." for a code that does
  not exist ([Deep links](./deep-links.md)).
- After sign-out the sign-in screen shows at once: take no shot with an eye open; B's and A's passwords come only from
  their files.

## Gotchas (run 2026-12-02-104235-5ff5)

- **The system share sheet never rendered on the slim clone.** `createQuestionListShare` returned 200 and the app called
  the share sheet, but its remote UI did not show and the spinner stayed on. Take the link from the app log instead:
  `xcrun simctl spawn <UDID> log show --last 3m --predicate 'process == "TTB"' | grep -oE 'https://triq.web.app/share/lists/[A-Za-z0-9_-]+' | head -1`.
  Then `vt revive`. (This run saw the spinner stay on. The button's spinner now stops as soon as the link exists, but
  that change does not fix #277: the freeze is the main thread blocking inside the system share sheet on iOS 27.0, so
  keep `vt revive` as the workaround until a device run shows otherwise.) The links of this run were made on the old
  host `ttbp-9d652.web.app`; the app now makes `triq.web.app` links. The Sent row `shared-list-sent-row` reads "Movies, 1 question, Awaiting".
- Counts are singular now ("1 question", plurals #270).
- Making the list: the list-from-card sheet's "Create" button is not tappable by `--label Create --element-type Button`
  (two matches); tap by coordinate (194, 367), then tap the "List name" field by coordinate (190, 166) before `axe type`. The
  "Create and Add" row did not add the question in this run (list stayed at 0 questions). Add it from the list detail:
  `question-list-detail-add-button` → search → plus → close search → check mark (coordinate taps).
- B's preview opens even while the onboarding intro still runs (the link sheet shows over it): finish the onboarding first.
- The popover's "Send Answers" has no id: tap (220, 727). The toast `shared-list-reply-sent-toast` was gone before the
  shot: prove the reply by the row badge "Replied" and `sendquestionlistsharereply` 200 in the server log.
- Owner view: the comparison button label reads `@A, @B, <A answers>, <B answers>`.
