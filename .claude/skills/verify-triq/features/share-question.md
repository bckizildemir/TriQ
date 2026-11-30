# Share question

Every question card has a Share button (a `ShareLink`). It opens the system share sheet with the question's web link;
"Copy" puts `https://ttbp-9d652.web.app/q/<questionId>` on the pasteboard. Opening that link brings the shared
question cover back (see [Deep links](./deep-links.md)).
Status: unproved draft (written from source 2026-11-30).

**Live-data class: reads live / local.** The share sheet and the pasteboard are local; the link built from the id
makes no call (`Question.shareURL`, `Question.swift:96`). Opening the link afterwards is an AI call (card cover,
`suggestQuickAnswers`) and may read `questions/<id>`: see [Deep links](./deep-links.md).

## Sub-features

- `share-card` Home, category and Trio cards: `question-card-share-<sourceID>-<questionId>` (label "Share",
  `QuestionCard.swift:338-349`), for example `question-card-share-home.today-<id>`. A guest and an account both have
  it.
- `share-fullscreen` inside an open card: `question-card-fullscreen-share` ("Share", in the bottom bar,
  `QuestionCardExpandedView.swift:362-367`).
- `share-bestof` Best Of: `question-card-share-mostAnswered-<id>` (`MostAnsweredView.swift:315-323`). A Best Of card
  has only share and favorite.
- `share-sheet` the iOS share sheet opens for the URL. It runs out of process: whether axe lists "Copy" and its other
  rows is expected, unproved. Read `vt ui` right after the tap; if "Copy" is missing, take `vt shot` and tap its icon
  by coordinate (the row of actions below the app row; on iOS 27 "Copy" is one of the first actions: expected,
  unproved).
- `share-copy` "Copy" closes the sheet and leaves the link on the pasteboard. The card shows no toast (only the list
  share has one: `question-list-copy-link-toast`).
- `share-paste` `xcrun simctl pbpaste <UDID>` prints `https://ttbp-9d652.web.app/q/<questionId>` (a URL item copies as
  the URL string: expected, unproved; a trailing newline is fine).
- `share-open` `xcrun simctl openurl <UDID> "$(xcrun simctl pbpaste <UDID>)"` opens the shared question cover
  (`question-card-fullscreen-root`), or Safari when the simulator does not route the web link to the app ([Deep
  links](./deep-links.md), `link-question-web`).

## How to get to it (user POV)

- Home or a category list → the Share icon on a card; or open a card → Share in the bottom bar; or Best Of → Share.

## Driving it with axe

Preconditions: [Guest onboarding](./guest-onboarding.md) done; Home on screen with no cover open.

- `vt ui | grep -oE 'question-card-share-home\.today-[A-Za-z0-9-]+' | sort -u`; the question id is the text after
  `home.today-`. Put a marker on the pasteboard so a stale value cannot pass: `echo vt-marker | xcrun simctl pbcopy
  <UDID>`; `xcrun simctl pbpaste <UDID>` must print `vt-marker`.
- `vt tap --id question-card-share-home.today-<id>`. Expect a share sheet (new elements after the tap; the Home tree
  stays in `vt ui`). `vt shot share-sheet`; `vt ui | grep -iE 'copy|close|SpringBoard'`.
- `vt tap --label Copy --element-type Button` (or the coordinate read from `share-sheet`). Wait 1 s. `xcrun simctl
  pbpaste <UDID>` must print exactly `https://ttbp-9d652.web.app/q/<id>`. A different value or the marker is FAIL. If
  the sheet cannot be driven, report BLOCKED (share sheet out of process), not FAIL.
- Close a sheet that stays open: `vt tap --label Close --element-type Button`; else `axe swipe --start-x 195 --start-y
  450 --end-x 195 --end-y 820 --duration 0.3 --udid <UDID>`.
- Open it: `xcrun simctl openurl <UDID> "$(xcrun simctl pbpaste <UDID>)"`. Expect `question-card-fullscreen-root`
  whose label is the same question as the Home card (or Safari: say so). `vt shot share-opened`. Close with `vt tap
  --id question-card-fullscreen-close`.
- Full-screen card: `vt tap --id question-card-<sourceID>-<id>`, `vt tap --id question-card-fullscreen-share`, repeat
  the Copy and `pbpaste` check (a new marker first). Close the card (`question-card-fullscreen-close`; no typed text).
- Best Of (optional): `vt tap --label 'Best Of' --element-type RadioButton`, All Time, then `vt tap --id
  question-card-share-mostAnswered-<id>` and the same check. Back with `vt tap --label Home --element-type
  RadioButton`.
- Record: `feature=share-question entry=home-card+fullscreen result=pass` and a `live=` line for the AI call of the
  opened cover (`suggestQuickAnswers`). Say in `run.txt` that the share sheet was or was not drivable.

## Gotchas

- The simulator pasteboard is the device's, not the Mac's: read it only with `xcrun simctl pbpaste <UDID>` for this
  run's UDID. A paste inside the app may raise an "Allow Paste" prompt; the recipe pastes nowhere.
- A tap on a Share button near the bottom of Home can land on the tab bar (y ≥ 761): scroll the card above y = 735.
- The share sheet's rows depend on the apps and services of the slim device; do not assert on anything but "Copy".
