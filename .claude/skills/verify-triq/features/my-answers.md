# My Answers

Profile → "My Answers" lists the questions the user answered completely (all three answers filled), newest first. A
tap on a card opens it with the saved answers.
Status: unproved draft (written from source 2026-11-30).

**Live-data class: reads live.** The list comes from the answers cache the Firestore listener on
`questions/<id>/userAnswers/<uid>` already fills (`AnswersView.swift:16-25`); the screen itself writes nothing.
Opening a card from it is an AI call (`suggestQuickAnswers` below 5 stored quick answers; standing yes,
`../SKILL.md`). The saves that fill it are in [Question card](./question-card.md) (`saveQuestionAnswers`).

## Sub-features

- `answers-open` Profile row "My Answers" (a `NavigationLink`, `ProfileView.swift:410-417`; no identifier, label "My
  Answers") pushes `AnswersContentView` with the inline title "My Answers" (`AnswersView.swift:33-34`). A guest and an
  account both have the row.
- `answers-loading` while the question list loads: "Loading answers..." (`AnswersView.swift:76-80`).
- `answers-empty` nothing fully answered yet: one combined element labelled "No answers yet. Once you answer a
  question, it will appear here." (a `text.badge.checkmark` icon, `:83-106`; no identifier). A fresh guest sees this.
- `answers-card` each fully answered question is a card `question-card-answers-<questionId>` (`QuestionCard`'s id with
  `sourceID` "answers", `AnswersView.swift:10`; `QuestionCard.swift:82`). It is the normal card (share, list and
  favorite buttons). A question with only one or two answers filled is **not** listed (`:16-25` counts exactly 3
  non-empty slots), although Home shows its answers.
- `answers-open-card` a tap on the card opens `question-card-fullscreen-root` with `question-card-input-0..2` holding
  the saved answers (the "answered" header style, `AnswersView.swift:121-124`); Close returns to the list.
- `answers-order` newest first (`answeredAt`, `:26`): save a second question and it moves to the top.

## How to get to it (user POV)

- Home → "Profile" toolbar button → "My Content" → "My Answers".

## Driving it with axe

Preconditions: [Guest onboarding](./guest-onboarding.md) done; Home on screen. For `answers-empty` the run must not
have saved any complete answer yet: drive this feature's first part **before** the question-card save (otherwise skip
the empty state and say so).

- Empty state: `vt tap --label Profile --element-type Button`, then `vt tap --label 'My Answers' --element-type
  Button` (swipe up first if the row is under y = 735). Expect the title "My Answers" and the "No answers yet"
  element: `vt ui | grep -i 'no answers yet'`. `vt shot answers-empty`, `vt tree answers-empty`. `vt tap --id
  BackButton`, `vt tap --id xmark.circle.fill`.
- Save one question with all three answers ([Question card](./question-card.md), save), and a second question with
  only two answers filled (`question-card-input-0` and `-1`, leave the third empty; save with the check mark). Wait ~7
  s (retry policy).
- Filled list: Profile → "My Answers". Expect `question-card-answers-<qid1>` and **no** card for the two-answer
  question. `vt shot answers-list`, `vt tree answers-list`.
- Open it: `vt tap --id question-card-answers-<qid1>`. Expect `question-card-fullscreen-root` and the three saved
  values in the fields (`vt ui | awk '/question-card-fullscreen-close/{f=1} f' | grep question-card-input`). `vt shot
  answers-card`. Close with `vt tap --id question-card-fullscreen-close`. Expect the list again.
- After a relaunch: `vt revive`, Profile → My Answers. Expect `question-card-answers-<qid1>` again (it comes from the
  server).
- Record: `feature=my-answers entry=profile-my-answers empty+list+open+relaunch result=pass` and a `live=` line for
  the AI call of the card open (`suggestQuickAnswers`).

## Gotchas

- Profile is a full-screen cover (`HomeView.swift:132`): its pushed screen is gone after Close, so a reopened Profile
  starts at its root. Inside one visit, tap `BackButton` before you use the Profile root again.
- The empty element's label is the whole text; match it with `grep -i`, not `--label` (no identifier).
- Counting is by non-empty slots: an image without text does not make a complete answer.
- `vt ui` prints the Home tree under Profile; read the lines after the screen's own elements.
