# Change map: what to drive after a deploy or a merge

The check loop (`../SKILL.md`, "After a deploy or a merge") reads this file to pick the journeys a
change touches. Find each changed path or function below; drive the union of the journeys, as each
account kind listed. Built from source on 2026-11-12 (#138); `functions/index.js` exports 32
functions (checked 2026-11-30): 31 callables and `questionSharePage` (HTTP). No Firestore triggers, no scheduled
functions.

## Server functions (`functions/`)

| Changed function | Journey (feature file) | Account kinds |
| --- | --- | --- |
| `claimUsername`, `releaseUsername` | guest upgrade ([profile](./profile.md)); Edit Profile username change ([profile edit](./profile-edit.md)); Sign Up and its refusals ([account sign-in](./account-sign-in.md)) | guest → account |
| `resolveUsername` | sign in with a username or an unknown name ([guest onboarding](./guest-onboarding.md), sign-in form; [account sign-in](./account-sign-in.md)) | account |
| `deleteOwnAccountData`, `purgeOwnAnswersForAccountDeletion` | Delete Account ([profile](./profile.md)) | guest and account |
| `saveQuestionAnswers` | save answers ([question card](./question-card.md)); change or remove an answer image ([answer edit](./answer-edit.md)); the list in [My Answers](./my-answers.md); badges and statistics of the first full save ([profile edit](./profile-edit.md)) | guest and account |
| `suggestQuickAnswers`, `suggestAIAnswers` (AI) | open a card, wand ([question card](./question-card.md)) | guest |
| `suggestAnswerImages`, `saveSuggestedAnswerImage` | "Add image" → "Find Image" on a card ([question card](./question-card.md), [answer edit](./answer-edit.md)); the library pick (system picker) is driven by coordinate (`../SKILL.md`) | guest and account |
| `generateQuestionPrompt`, `generateQuestionVariations`, `generateTrioQuestionSuggestions` (AI) | ideas ([Trio composer](./trio-composer.md)) | account |
| `toggleQuestionFavorite` | favorite as an account ([guest favorites](./guest-favorites.md), `fav-account`) | account |
| `addQuestionFavorites` | guest favorites carried over by the upgrade ([guest favorites](./guest-favorites.md), [profile](./profile.md)) | guest → account |
| `createQuestionList`, `updateQuestionList`, `deleteQuestionList`, `setQuestionInList` | Profile → Question Lists ([question lists](./question-lists.md)) | account |
| `*QuestionListShare*`, `sendQuestionListShareReply`, `markQuestionListShareReplySeen` | share, preview, accept, reply and compare with two accounts on one device ([list share receive](./list-share-receive.md)); the share sheet alone is in [question lists](./question-lists.md) | account × 2 (+ a guest for the preview) |
| `questionSharePage` (HTTP), `ttbp://` and `applinks` routes | the web link and the app link of a question or a list ([deep links](./deep-links.md), [share question](./share-question.md)); the Safari page itself is not driven | guest |
| `deleteOwnAccountData` shares and `notificationDevices` clean-up | end of [list share receive](./list-share-receive.md) (both accounts deleted); [notifications](./notifications.md) | account |
| `askAIQuestion` (AI) | no entry point outside previews (2026-11-12): nothing to drive; say so | — |
| `publishPendingContentRelease`, `sendTestContentReleaseNotification` | admin only: not drivable; say so. The release screen the push opens is driven with `simctl push` ([notifications](./notifications.md), (c)) | — |

A shared module (`functions/aiProviderProxy.js`, `aiUsageLimit.js`, `package.json`,
`package-lock.json`) touches every function that uses it. For a dependency bump, drive one journey
per kind of call: guest onboarding + upgrade (`claimUsername`), a card open and a save
(`suggestQuickAnswers`, `saveQuestionAnswers`), Trio ideas (`generate*`), Delete Account as the
account (last; the guest delete only when `deleteOwnAccountData` itself changed). Proved this way on
2026-11-12 (run `2026-11-12-004718-1aa9`).

## Rules and app code

| Changed path | Journey |
| --- | --- |
| `firestore.rules` `users`, `usernames` | guest onboarding, profile (upgrade, edit, delete) |
| `firestore.rules` `questions`, `userAnswers` | home feed, question card (save) |
| `firestore.rules` `aiUsage*`, `aiConfig`, `users/*/aiQueries` | question card (open), Trio ideas |
| `firestore.rules` `questionLists`, `questionListShares` | [question lists](./question-lists.md), [list share receive](./list-share-receive.md) |
| `firestore.rules` `users/*/notificationDevices`, `contentReleases` | [notifications](./notifications.md) |
| `storage.rules` `answers/` | question card "Add image"; removing a saved image ([answer edit](./answer-edit.md)); Delete Account |
| `storage.rules` `profiles/` | profile photo and its removal ([profile edit](./profile-edit.md); the picker runs out of process: drive it by coordinate, `../SKILL.md`) |
| `TTB/Services/NotificationService.swift`, `NotificationDevice.swift`, `TTBApp.swift` (push) | [notifications](./notifications.md) (the Profile toggle, onboarding Allow, `simctl push`) |
| `TTB/App/AppDeepLinkRouter.swift`, `AppRootBehaviourModifier.swift`, `SharedQuestionSheetView.swift`, `TTB.entitlements` | [deep links](./deep-links.md), [share question](./share-question.md), [list share receive](./list-share-receive.md) |
| `TTB/Views/Main/AnswersView.swift` | [my answers](./my-answers.md) |
| `TTB/Views/Main/EditProfileView.swift`, `ProfileModel.swift`, `BadgeModel.swift`, `StatisticsDetailView.swift` | [profile edit](./profile-edit.md) |
| `TTB/Models/AuthModel.swift`, `RegistrationView.swift`, `LoginView.swift`, `UsernameService.swift` | [account sign-in](./account-sign-in.md), [guest onboarding](./guest-onboarding.md) |
| `TTB/Views/...` or `TTB/Models/...` | the feature file whose sub-features name that screen; when unsure, grep the view name in `features/` |

A journey with **no feature file**: drive it anyway from the screens, then add the feature file in
the same PR as the run's notes, or record the gap in `STATUS.md` (global rule, "Verify it yourself").
