# Deep links (shared question and shared list links)

A link `ttbp://q/<questionId>` or `https://ttbp-9d652.web.app/q/<questionId>` opens the shared question as a
full-screen cover over whatever screen is up. A list link (`ttbp://l/<code>` or
`https://ttbp-9d652.web.app/share/lists/<code>`) opens the "Shared List" sheet.
Status: proved 2026-12-02 (run `2026-12-02-104235-5ff5`) for warm, same-link, pending, not-found, cold, web form (opens the app, no Safari) and the bogus list link (ttbp and web). The real list preview is in list-share-receive.

**Live-data class: reads live.** A question id that Home already holds opens from the local cache; an unknown id reads
`questions/<id>` once. **A valid question cover is also an AI call**: it is the full question card, so it calls
`suggestQuickAnswers` on open when the question has fewer than 5 stored quick answers (standing yes for AI calls,
`../SKILL.md`). The list link calls the callable `previewQuestionListShare` (read-only, no App Check). A real list
code needs a second account: see [List share receive](./list-share-receive.md).

## Sub-features

- `link-question-warm` the app runs on Home; `xcrun simctl openurl <UDID> 'ttbp://q/<id>'` shows the cover:
  `question-card-fullscreen-root` (label = the question text, `QuestionCardExpandedView.swift:408`) and
  `question-card-fullscreen-close` (`:319`). Router `AppDeepLinkRouter.swift:52-60,109-121`, presentation
  `AppRootBehaviourModifier.swift:60-110` (from the topmost controller, so it also shows over a card or Profile).
- `link-question-notfound` an id that no question holds (`ttbp://q/nosuchquestion000`) shows a sheet: title
  "Question", `Loading...` first, then "Question not found" and "This question may have been removed or is no longer
  published." with a "Close" button (`SharedQuestionSheetView.swift:24-44`; no identifiers: read the labels).
  `getShareableQuestion` (`QuestionService.swift:48`) throws for a missing or not-approved question.
- `link-question-cold` after `xcrun simctl terminate <UDID> app.berke.can.kizildemir.ttb.staging` the same `openurl` starts
  the app and shows the cover over Home (`.onOpenURL`, `AppRootBehaviourModifier.swift:174`). The presenter retries 20
  × 250 ms and then drops the link if the app is active (`:119-135`): a slow start may show nothing (expected,
  unproved).
- `link-question-pending` a second, different link while one cover is up waits (`pendingLink`,
  `AppDeepLinkRouter.swift:47-96`): the first cover stays; the latest waiting link shows after "Close". The same link
  again is ignored.
- `link-question-web` `https://ttbp-9d652.web.app/q/<id>` is the form the share sheet makes (`Question.swift:96`). The
  entitlement lists `applinks:ttbp-9d652.web.app` (`TTB.entitlements:7`) and the live AASA names `/q/*`,
  `/share/lists/*` and `/l/*`. Whether a simulator opens the app from `simctl openurl` or opens Safari depends on
  `swcd` fetching the AASA (the `web` slim service is kept): expected, unproved. If Safari opens, take `vt shot` of
  it, then `vt launch` brings the app back; the recipe does not drive Safari.
- `link-list-bogus` `ttbp://l/nosuchcode000` (or `https://ttbp-9d652.web.app/share/lists/nosuchcode000`) shows the
  sheet "Shared List" with a warning icon and the text "This shared list link is no longer accepting recipients."
  (server `not-found` "Share link not found." mapped by `QuestionListShareService.userFacingMessage`,
  `QuestionListShareService.swift:35-94`; `SharedQuestionListViews.swift:87-96`) and a "Close" button. No
  identifiers.
- `link-list-guest-preview` a guest who opens a real list link sees the preview and cannot accept: "Accept List"
  (`shared-list-accept-button`, `SharedQuestionListViews.swift:65`, `[disabled]`), "Sign in with a permanent account
  to accept shared question lists." and a "Create Account" button (`:75-86`, guest only). Needs a real code: driven in
  [List share receive](./list-share-receive.md).

## How to get to it (user POV)

- A person taps a shared link in Messages or Safari. There is no in-app entry point except the system share sheet's
  own link (see [Share question](./share-question.md)).

## Driving it with axe

Preconditions: [Guest onboarding](./guest-onboarding.md) done; Home on screen with no cover open; `<UDID>` from
`/tmp/verify-triq.lock/udid`. Take the ids from Home:

```bash
.claude/skills/verify-triq/scripts/vt.sh ui | grep -oE 'question-card-home\.today-[A-Za-z0-9-]+' | sort -u
# <questionId> = the part after "home.today-"; the Home cards of other sections are
# question-card-home.category.<CategoryId>-<questionId>
```

- Warm: `xcrun simctl openurl <UDID> 'ttbp://q/<id1>'`. A SpringBoard alert "Open in “TTB”?" with an "Open" button may
  show for a custom scheme (expected, unproved): read `vt ui` for SpringBoard elements and tap "Open" by label (the
  Home tree also lists other buttons: take the frame of the SpringBoard line and use a coordinate tap if the label is
  not unique). Wait ~2 s. Expect `question-card-fullscreen-root` (label = the question), `vt shot link-q-warm`, `vt
  tree link-q-warm`. This is an AI call: `suggestQuickAnswers` (`live=` line).
- Same link again while the cover is up: `xcrun simctl openurl <UDID> 'ttbp://q/<id1>'`. Expect no change (one cover).
- Pending: with the cover for `<id1>` still up, `openurl` `ttbp://q/nosuchquestion000`, then `ttbp://q/<id2>`. Expect
  the cover still shows `<id1>` (`vt shot link-q-pending`). `vt tap --id question-card-fullscreen-close`. Expect the
  cover for `<id2>` (the latest wins), not the not-found sheet. Close it with `question-card-fullscreen-close`.
- Not found: `xcrun simctl openurl <UDID> 'ttbp://q/nosuchquestion000'`. Expect "Question not found" (read `vt ui |
  awk '/Question not found/{f=1} f'`). `vt shot link-q-notfound`. `vt tap --label Close --element-type Button`.
- Cold: `xcrun simctl terminate <UDID> app.berke.can.kizildemir.ttb.staging`, then `openurl` `ttbp://q/<id1>`. Wait up to 10
  s, then `vt ui`. Expect `question-card-fullscreen-root`; close it. Expect Home under it (the session survives).
- Web form: `xcrun simctl openurl <UDID> 'https://ttbp-9d652.web.app/q/<id1>'`. Expect either the cover (app opened)
  or Safari: say which in `run.txt`. If Safari: `vt shot link-q-web-safari`, `vt launch`.
- List, bogus: `xcrun simctl openurl <UDID> 'ttbp://l/nosuchcode000'`. Expect the "Shared List" sheet with "This
  shared list link is no longer accepting recipients." `vt shot link-l-bogus`; `vt tap --label Close --element-type
  Button`. Repeat with the web form `https://ttbp-9d652.web.app/share/lists/nosuchcode000` (same Safari caveat).
- Record: `feature=deep-links entry=question-warm+notfound+cold+pending+web+list-bogus result=pass` and a `live=` line
  for `suggestQuickAnswers` (each valid cover) and `previewQuestionListShare` (each list link).

## Gotchas

- Close every cover before the next link: a link shows over a card or Profile too, and Profile's own Close then hides
  behind it.
- `vt ui` prints the Home tree under the cover; read the lines after `question-card-fullscreen-close`.
- The question id of a Home card is the text after the last section prefix; ids are UUIDs, so never type one by hand.
- A link for a user-created question that is still `pending` shows "Question not found" (`isShareable`,
  `Question.swift:87-94`): Trio questions a run published cannot be opened this way.

## Gotchas (run 2026-12-02-104235-5ff5)

- The "Open in TriQ?" alert shows only for the first custom-scheme link; later links open at once.
- A fresh guest has one `today-` card: for the pending recipe use a `category.<Cat>-<id>` id as the second question.
  Observed: with a cover up, `ttbp://q/nosuchquestion000` waits and shows ("Question not found" sheet) right after the
  cover's Close.
- The https list link needs about 10 s before the sheet shows; read `vt ui` after `sleep 10`.
