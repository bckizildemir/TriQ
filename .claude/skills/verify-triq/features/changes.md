# Change map: affected verification journeys

Reviewed from main at `85d1727` on 2026-12-19; rechecked on 2026-12-20 at `8ebb9f8` (no app, rules or
function source changed in between; every `functions/index.js` export and every path named here exists). Find changed code below, then verify the union of the
affected journeys on an isolated target. [The feature index](./README.md) separates historical
evidence from current gaps. A source match is not evidence that a journey passed.

`functions/index.js` exports 34 functions: 33 HTTPS callables and one HTTP endpoint
(`questionSharePage`). It exports no scheduled or Firestore-triggered functions.

## Server functions

| Changed function | Journey | Account kinds |
| --- | --- | --- |
| `claimUsername` | [Profile upgrade](./profile.md) and [sign-up/name validation](./account-sign-in.md) | guest → account; new account |
| `releaseUsername` | [Username rollback](#username-rollback): failed sign-up and failed guest link, not the happy path | new account; guest → account |
| `resolveUsername` | [Sign in by username](./account-sign-in.md), including an unknown name; email sign-in bypasses the lookup | account |
| `deleteOwnAccountData`, `purgeOwnAnswersForAccountDeletion` | [Delete Account](./profile.md); close last using disposable accounts | guest and account |
| `saveQuestionAnswers` | [First save](./question-card.md), [edit/reopen](./answer-edit.md), and [recipient answers](./list-share-receive.md) where applicable | guest and account |
| `suggestQuickAnswers`, `suggestAIAnswers` | [Open card/wand](./question-card.md); [shared question deep link](./deep-links.md) also opens the quick-answer path when applicable | guest and account |
| `suggestAnswerImages`, `saveSuggestedAnswerImage` | [Find Image and first save](./question-card.md), [replace/remove and reopen](./answer-edit.md); the local library pick is a separate entry | guest and account |
| `generateQuestionPrompt`, `generateQuestionVariations`, `generateTrioQuestionSuggestions` | [Trio suggestions and submission](./trio-composer.md) | account |
| `toggleQuestionFavorite`, `addQuestionFavorites` | [Account favorite and guest migration](./guest-favorites.md) | account; guest → account |
| `createQuestionList`, `updateQuestionList`, `deleteQuestionList`, `setQuestionInList` | [Own question list](./question-lists.md); after deleting a shared source list, recheck the [recipient link](./list-share-receive.md) | account; two accounts for shared deletion |
| `createQuestionListShare`, `previewQuestionListShare`, `acceptQuestionListShare`, `sendQuestionListShareReply`, `markQuestionListShareReplySeen` | [A shares → B previews/accepts/replies → A sees/compares](./list-share-receive.md); verify preview without acceptance and App Check behavior separately | two accounts; guest preview |
| `disableQuestionListShare`, `regenerateQuestionListShareLink`, `revokeQuestionListShare`, `leaveQuestionListShare` | Sender link controls in `SharedQuestionListViews.swift` and recipient Leave; verify resulting [app preview](./list-share-receive.md) and [web fallback](./deep-links.md); source-only coverage | two accounts |
| `submitContentReport`, `blockUser` | No app journey yet: the app has no report or block button. Server tests only (`functions/contentReports.test.js`); document the gap instead of claiming an app pass. A block also closes preview and accept of the blocked person's [shared list](./list-share-receive.md) | guest and account |
| `questionSharePage` | [Question/list deep links](./deep-links.md) plus browser fallback: canonical question/list routes, legacy list route, available and unavailable lists, and no closed-list content in the fallback | signed-out browser; two accounts for a real list |
| `askAIQuestion` | No current user journey identified from the app source; document the gap instead of claiming an app pass | — |
| `publishPendingContentRelease`, `sendTestContentReleaseNotification` | Admin-only entry points, not a normal user journey; use isolated service tests, not a live notification | — |

For shared modules, follow the calls that actually use them: `aiProviderProxy.js` → card and Trio AI;
`aiUsageLimit.js` → AI, list-share and report quotas; `appCheckReplay.js` → the callables that consume a token;
`questionListShares.js` → app sharing and browser fallback; `shareRoutes.js` / `listSharePage.js` →
in-app link and web results. `accountDeletion.js` → Delete Account; `questionMutations.js` → answer save;
`questionLists.js` → own lists; `pexelsImageSuggestions.js` → Find Image; `contentRelease*.js` → the
admin-only release entry points; `firestoreIds.js` → id checks in the callables that take a document id
(sample one save, one list and one share). For shared dependencies, sample Auth/upgrade, first save, a two-account
share, Trio ideas and account deletion last; name any untested caller rather than marking it passed.

## Username rollback

Use disposable accounts in an isolated test target, or the existing dependency fakes for targeted
rollback checks. In `AuthModel.swift`, sign-up and guest-link failures have different end states:

- **Failed sign-up:** simulate the first username claim committing but its response being lost. Check
  that the flow releases the claim while the new Auth user can still authenticate, then deletes that
  user and returns to sign-in with the error. Confirm the test username can be claimed on retry and
  cleanup does not create a stub profile.
- **Failed guest upgrade:** simulate a lost first claim response or a failed credential link after a
  claim. Check that the temporary claim is released, the same anonymous user remains signed in, and
  the previous profile (username, email and anonymous status) is restored without losing guest data.
- **Boundary:** after a successful link, a later token refresh or finalization failure must not release
  the permanent account's name. Repeat a simulated release to check that cleanup is idempotent.

Source anchors: `TTB/Models/AuthModel.swift`, `functions/usernameRegistry.js`. Existing focused checks:
`Tests/AuthModelTests.swift` for client ordering and `functions/usernameRegistry.test.js` for registry
state. A sandbox test is not a fresh end-to-end result; no production rollback is part of this recipe.

## Rules, hosting and app code

| Changed path or behavior | Journey |
| --- | --- |
| `firestore.rules`: `users`, `usernames`, notification devices | [Guest onboarding](./guest-onboarding.md), [sign-up/sign-in](./account-sign-in.md), [profile upgrade/edit/delete](./profile.md); separately verify notification registration on a safe test target |
| `firestore.rules`: `questions`, `userAnswers`, `categories` | [Home/categories](./home-feed.md), [view by deep link](./deep-links.md), [save](./question-card.md), [edit and reopen](./answer-edit.md) |
| `firestore.rules`: `questionLists`, `questionListShares`, recipients | [Own lists](./question-lists.md) and [two-account sharing](./list-share-receive.md), including Shared/Received and owner reply state |
| `firestore.rules`: `aiUsage*`, `aiConfig`, `users/*/aiQueries` | [Question card suggestions](./question-card.md), [Trio ideas](./trio-composer.md); quota boundary is a separate case |
| `firestore.rules`: `contentReleases`, `badges` | Content release detail and Profile badge display with seeded, non-production data; source-only here |
| `storage.rules`: `answers/`, `profiles/` | [Answer image save/edit/remove](./answer-edit.md), [profile photo and account deletion](./profile.md) |
| `firebase.json`, `Website/.well-known/apple-app-site-association`, `TTB/TTB.entitlements`, link router/presentation | [Deep links](./deep-links.md): the in-app `ttbp://` routes on the staging app. The web fallback and the signed-device Universal Link path stay BLOCKED until staging hosting is set up; never open the production host |
| Auth, profile or `EmailChangeStore.swift` | [Account and guest sign-out/sign-in](./account-sign-in.md), [profile upgrade](./profile.md); check old email before verification and new email/username after verification (source-only) |
| `AgeGatedRootView.swift`, `AgeGateModel.swift`, `AgeGateView.swift`, `AdultsOnlyView.swift` | The 18+ question in first-run [onboarding](./guest-onboarding.md): yes, no, and a relaunch after each |
| `OnboardingFlowView.swift`, `OnboardingStep.swift`, `AppDeepLinkRouter.swift` | First-run [onboarding](./guest-onboarding.md), including holding a list invite until onboarding ends, then the [receive path](./list-share-receive.md) |
| `AIConsentStore.swift`, `AIConsentModel.swift`, `AnswerImageSuggestionService.swift`, `ImageSearchConsentSettingsSectionView.swift` | [Find Image](./question-card.md): asked before the first search, Not now sends nothing, and the [Profile](./profile.md) switch |
| `TTB/Analytics/`, `TTB/Views/Analytics/`, `AnalyticsSettingsSectionView.swift` | First-run consent and Profile toggle; no telemetry before opt-in or after opt-out, checked with a spy/no-network test setup (source-only) |
| Answer card, `AnswerDraftStore.swift`, image services | [First save](./question-card.md) and [edit/relaunch/delete image](./answer-edit.md); check loaded existing answers as well as a fresh card |
| `SharedQuestionListViews.swift`, `QuestionListShareService.swift`, list stores | [Own lists](./question-lists.md), [share/accept/reply](./list-share-receive.md), link lifecycle and the immediate reply action after accepting |

If a changed feature has no recipe, record it as not covered and name the affected user journey.
This map is a selector for tests, not authority to operate on a live target, or deploy.
