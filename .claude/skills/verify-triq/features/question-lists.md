# Question lists

Profile → "Question Lists" holds an account's own lists of questions. A guest sees an "Account
Required" note instead. An account creates a list, adds questions, renames it and deletes it.
**List sharing is off in the app** (`TTB/App/ListSharing.swift`): no "Shared" tab, no Share List button.
Proved on 2026-11-12 (run `2026-11-12-180550-18bb`, iOS 27.0, English, as the run's own account), when sharing was on.

**Data class: writes staging.** The callables `createQuestionList`, `setQuestionInList`,
`updateQuestionList`, `deleteQuestionList` (server log 2026-11-12: each 200 once). Staging data
only (`../SKILL.md`, "Staging Firebase"). Record each list in a `staging=` line.

## Sub-features

- `lists-guest` as a guest: `Heading` "Question Lists", "Account Required", "Create an account to save
  question lists." No Create button.
- `lists-empty` as an account: no "Lists" / "Shared" switch, the text "No
  Question Lists" ("Create a list to keep the questions you like together.") and a bottom bar Button
  "Create" (identifier `plus`).
- `list-create` "Create" opens the sheet "New List": a focused field "List name", "Cancel" (`xmark`)
  and "Create" (`checkmark`, grey until there is text). Save → the row
  `question-list-row` (no id in it) with the label "<name>, 0 questions".
- `list-detail` a tap on the row opens the list: `Heading` = name, `question-list-detail-add-button` ("Add
  Questions"), no `question-list-detail-share-button`, and for an empty list the text "Add questions to build your list." with
  an "Add Questions" button.
- `list-add` "Add Questions" opens `question-list-picker-sheet`: category chips (All, Books, …), rows
  "<question>, <category>" with a `+` at the right, a search field. A tap on a `+` turns it into
  `checkmark.circle.fill` ("Selected"); the check mark at the top right confirms. The list detail then
  shows `question-card-questionList.<listId>-<questionId>` (a card with share, a filled list
  button and favorite buttons).
- `list-rename` a swipe left on the row shows "Edit" (`pencil`) and "Delete" (`trash`). "Edit" opens
  "Edit List" with the name; Save is the same `checkmark` button.
- `list-delete` "Delete" opens a `Sheet` "Delete List?" with "Cancel" and "Delete". After "Delete" the row
  is gone and "No Question Lists" is back.
- `list-from-card` on a Home card, "Add to question list" (`question-card-list-…`) opens a "Question
  Lists" sheet with "Done" and "Create" (empty account) or the lists to tick; a guest gets
  `guest-upgrade-sheet`.

## How to get to it (user POV)

- Home → "Profile" toolbar button → "Question Lists" row (a Button, the third row of "My Content").
- Home or a category list → a card's bookmark button → the same lists in a sheet.

## Driving it with axe

Preconditions: the run's own account exists (upgrade done, [Profile](./profile.md)); Home on screen.
Guest first: Profile → `vt tap --label 'Question Lists' --element-type Button` → expect "Account
Required". `vt shot question-lists-guest`.

As the account:

- `vt tap --label Profile --element-type Button`, `vt tap --label 'Question Lists' --element-type
  Button`. Expect "No Question Lists". `vt shot lists-empty`.
- `vt tap --label Create --element-type Button`. The name field is already focused: `axe type 'Movies'
  --udid <UDID>`. `vt tap --once --id checkmark`. Expect `question-list-row` "Movies, 0
  questions" (`vt ui | grep question-list-row`). `vt shot list-created`.
- `vt tap --id question-list-row` (one list; with more, tap by label) → expect `Heading | Movies`. `vt tap --id
  question-list-detail-add-button` → expect `question-list-picker-sheet`. Tap the first `+`
  by coordinate (`axe tap -x 362 -y 216 --tap-style physical --udid <UDID>`), then the check mark by
  coordinate (x 351, y 85). Expect `question-card-questionList.<id>-<qid>` and the Share List
  button enabled. `vt shot list-with-question`.
- Sharing is off: `vt ui | grep -c question-list-detail-share-button` → expect 0 on a list with questions; `vt shot
  list-no-share`.
- Rename: `vt tap --id BackButton`, swipe the row left (`axe swipe --start-x 330 --start-y 232
  --end-x 100 --end-y 232 --udid <UDID>`), `vt tap --label Edit --element-type Button`. Clear the name
  with `axe key-sequence --keycodes 42,42,42,42,42,42,42,42 --udid <UDID>` (Backspace), type `Books`, then
  save with the coordinate tap (x 351, y 85). Expect the row "Books, 1 questions" with the same id.
- Delete: swipe the row left again, `vt tap --label Delete --element-type Button` → the `Sheet` "Delete
  List?" → `vt tap --once --label Delete --element-type Button`. Expect "No Question Lists".
  `vt shot list-deleted`.
- Server check (read-only): the count query in `../SKILL.md` ("After a deploy or a merge", step 3)
  shows `createquestionlist`, `setquestioninlist`, `updatequestionlist`, `deletequestionlist` with 200.
- Record: `feature=question-lists entry=profile-question-lists create+add+rename+delete result=pass` and a
  `staging=` line for the list (name, id).

## Gotchas

- `axe key 42` did nothing; `axe key-sequence --keycodes 42,…` deleted text.
- `vt tap --once --id checkmark` and `vt tap --label Create` can hit a different button: the "New List"
  and "Edit List" sheets share identifiers with the sheet behind them. After the tap, read `vt ui` for
  `question-list-row`; on the rename on 2026-11-12 the first tap with the keyboard up only closed the
  keyboard and a second tap at (351, 85) saved.
- `vt ui` also prints the Home tree behind the sheet; look at the lines for the sheet (`awk` from its
  identifier) or take a `vt shot`.
- The row's swipe actions are not in the tree until the swipe is done.
