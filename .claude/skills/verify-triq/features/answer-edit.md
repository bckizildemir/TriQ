# Answer edit (change, add an image, remove an image)

A question that already has saved answers reopens with them. The user changes one answer, adds or removes an answer
image and saves again. A removed image is deleted from Storage after the text save.
Status: proved 2026-12-02 (run `2026-12-02-104235-5ff5`, guest): change text, add image, add-and-remove in one session, save with image, relaunch shows the image, remove the saved image, save, relaunch shows none. First save and Find Image are proved in [Question
card](./question-card.md); this file covers the second and third save.

**Live-data class: writes live and AI call.** Opening the card is an AI call (`suggestQuickAnswers` below 5 stored
quick answers). Every save calls `saveQuestionAnswers` (`QuestionService.swift:184`); a Find Image pick calls
`saveSuggestedAnswerImage` at save (`AnswerImageSuggestionService.swift:79`) and then `saveQuestionAnswers` once more
with the image URL (`AnswerDraftStore.finish`, `AnswerDraftStore.swift:193-300`); Find Image itself is the live call
`suggestAnswerImages`. A removed image is a client Storage delete of `answers/<uid>/<questionId>/slot_<n>.jpg`
(`ImageService.swift:78,213`; no function log). Standing yes for live writes and AI calls (`../SKILL.md`). Record the
question id.

## Sub-features

- `edit-reopen` a saved question opens with its answers in `question-card-input-0..2`
  (`QuestionCardExpandedView.swift:506`); a saved image shows as `Open image` (160×160) with a delete button.
- `edit-change-text` change one field and save with `question-card-fullscreen-save` (`:350`): the card closes at once
  and Home shows the new text.
- `edit-image-add-remove` in one editing session: "Add image" → "Find Image" → pick a thumbnail → the field shows the
  image → the small round `xmark` button removes it (label "Delete image", `AnswerRemoveButton`,
  `AnswerRemoteImage.swift:90-104`; the older notes call it `xmark`: expected, unproved which the tree shows). The
  draft has no image again; the save sends no upload (`AnswerDraft.pendingUploads`).
- `edit-image-save` pick an image and save: the text goes first, then `saveSuggestedAnswerImage`, then the answer with
  the URL. The card shows the image at once from the held preview (`AnswerDraftStore.swift:157-185`).
- `edit-image-remove-saved` reopen, delete the saved image with the same button, save: `deleteRemovedImages`
  (`AnswerDraftStore.swift:392-403`) deletes the Storage file for each slot that had a URL and now has none, after the
  text save succeeded. A failed delete is silent (`try?`).
- `edit-retry` a save that fails once (cold function) retries after ~3 s (`AnswerSaveRetryPolicy`): wait about 7 s
  after Save before `vt revive`.

## How to get to it (user POV)

- Home → tap the card of a question you answered → change the fields → the check mark.
- Profile → "My Answers" → the answered card ([My answers](./my-answers.md)) opens the same editor.

## Driving it with axe

Preconditions: [Question card](./question-card.md) saved three answers for one question as the run's guest (the
question id `<qid>` is in `run.txt`); Home on screen. All steps as a guest; an account is the same (for an account the
first full save also changes badges and statistics: [Profile edit](./profile-edit.md)).

- Reopen: `vt tap --id question-card-home.today-<qid>` (or the id the card has). Expect
  `question-card-fullscreen-root` and the three saved values in `vt ui | awk '/question-card-fullscreen-close/{f=1} f'
  | grep question-card-input`. `vt shot edit-reopen`, `vt tree edit-reopen`.
- Change text: `vt tap --id question-card-input-0`, clear it with Backspace (`axe key-sequence --keycodes
  42,42,42,42,42,42,42,42,42,42 --udid <UDID>`, repeated until the field shows its placeholder; `axe key 42` does
  nothing), then `axe type 'water' --udid <UDID>` (`tea` is dropped often) and read the value (it capitalises:
  `Water`).
- Add then remove an image: tap the "Add image" button of field 1 by coordinate (x ≈ 335, as in [Question
  card](./question-card.md)), `vt tap --once --label 'Find Image' --element-type Button`, wait for four `Image
  suggestion by …` buttons, tap one by label, `vt shot edit-image-picked`. Remove it: `vt tap --label 'Delete image'
  --element-type Button` (fallback: coordinate of the xmark at the image's top right). Expect no `Open image` and the
  button back to "Add image". `vt shot edit-image-removed`.
- Save: `vt tap --once --id question-card-fullscreen-save`. Expect Home at once. Wait ~7 s.
- Prove on Home: the card shows the new text and no image. Prove after a relaunch: `vt revive`, reopen the card: field
  0 shows `Water`, the others the old values, no image. `vt shot edit-after-revive`.
- Save an image: reopen, "Add image" on field 1 → Find Image → pick → `vt tap --once --id
  question-card-fullscreen-save`. Wait ~10 s (text save, image copy, URL save). `vt revive`, reopen: field 1 shows
  `Open image`. `vt shot edit-image-saved`. Optional read-only proof of the Storage file: `gcloud storage ls -l
  "gs://ttbp-9d652.firebasestorage.app/answers/*/<qid>/"` lists `slot_1.jpg` with today's time (it lists every user's
  file for that question: pick the newest).
- Remove a saved image: reopen, `vt tap --label 'Delete image' --element-type Button`, save with
  `question-card-fullscreen-save`. Wait ~7 s, `vt revive`, reopen: no `Open image` on field 1. The same `gcloud
  storage ls` no longer lists `slot_1.jpg` for this uid (expected, unproved).
- Record: `feature=answer-edit entry=home-card change+image+remove+relaunch result=pass` and `live=` lines for
  `suggestQuickAnswers`, `suggestAnswerImages`, `saveSuggestedAnswerImage`, `saveQuestionAnswers` (question id, one
  per save) and the Storage delete.

## Gotchas

- Find Image runs on the server (Pexels): BLOCKED (server billing or key), not FAIL, when it shows `INTERNAL` or
  `UNAVAILABLE` (`../SKILL.md`, Find Image gotcha). The daily image-save quota is 15 for a guest, 60 for an account
  (`functions/aiUsageLimit.js:33`): each picked image saved counts one.
- An image added and removed in the same session leaves nothing on the server: the second delete step only means
  something for an image saved by an earlier save.
- A text-only second save deletes no file: `deleteRemovedImages` looks only at slots whose baseline URL turned empty.
- A failed save is not shown on the card (it has closed): the relaunch is the proof.

## Gotchas (run 2026-12-02-104235-5ff5)

- The add-image button of field 1 is at (335, 398) while the card shows the keyboard-free layout; the menu lists "Choose from
  Library" and "Find Image". With an image the field grows (field 2 moves down to y 630).
- `gcloud storage ls` of the question folder returned "matched no objects" after the delete, but it was not run while the
  image existed in this run: the Storage delete itself is unproved.
