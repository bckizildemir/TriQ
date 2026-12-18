# Debug builds and every test talk to a separate staging Firebase project, never to production

Status: direction chosen by the owner, 2026-12-18 ("testlerin hepsi staging baksın"); the repo part below is a
draft until its PR merges. Supersedes the verify-triq rule "every build talks to the real backend".

Before this, the app had one Firebase project, `ttbp-9d652` (production), so every Debug build, simulator run and
verify-triq proof wrote to production. A staging attempt lived only on the owner's Mac (local branch
`dost/triq-staging-local`, never pushed), where the first Firestore write of a user profile was refused (cause
not confirmed on 2026-12-18).

## Decision

1. **Two Firebase projects.** `ttbp-9d652` is production. A second project is staging: its own Auth accounts,
   Firestore `(default)` in `eur3` Standard (as production, so rules and indexes behave the same), Storage,
   Functions in `europe-west1`. Nothing is copied from production into it; `reset_staging.js` seeds it.
2. **The build configuration picks the project.** Debug uses staging: the simulator, the owner's own phone and
   every agent. Release (TestFlight, App Store) uses production. There is no Debug build on production.
3. **A separate app on the phone:** bundle id `app.berke.can.kizildemir.ttb.staging`, name "TriQ Staging", so
   both apps sit side by side, App Attest keys stay apart and push tokens never cross projects.
4. **Where each test runs.** Unit, functions and security rules tests: test doubles and the local emulator, no
   project. Simulator, UI and two-account link tests: staging. No test reaches production.
5. **AI.** Tests, the emulator and staging run `AI_PROVIDER=fake` (`functions/aiFakeProvider.js`): fixed text
   shaped like a model reply, parsed by the real parsers, no key, no quota; it refuses the production project.
   A real end-to-end check uses the same free provider on staging with its own key, on the owner's yes.
6. **Fail closed.** A Debug bundle does not contain the production plist (`EXCLUDED_SOURCE_FILE_NAMES`), a
   Release bundle does not contain the staging one, and there is no plain `GoogleService-Info.plist` for a bare
   `FirebaseApp.configure()` to find. `FirebaseConfigurator` stops a staging launch that names production.
   `.firebaserc` has no `default` alias. `Scripts/guard.sh` check 4 enforces the file side.

## Repo changes (the draft)

| Change | Where |
| --- | --- |
| Plists, both tracked (client config, not secrets) | `TTB/GoogleService-Info-Production.plist` (renamed), `TTB/GoogleService-Info-Staging.plist` (placeholder) |
| Project choice and launch check | `TTB/App/FirebaseEnvironment.swift`; `TTBApp` calls `FirebaseConfigurator.configureDefaultApp` |
| Debug settings | `TTB.xcodeproj`: bundle id `.staging`, display name, plist exclusion per configuration |
| CLI | `.firebaserc` aliases `prod` and `staging`, no `default`; `functions/.env.staging` |
| Fake AI | `functions/aiFakeProvider.js`, `makeProviderCall` takes the reply shape each call parses |
| Reset | `Scripts/seed_questions/reset_staging.js` with `stagingGuard.js` (refuses production, dry run by default) |
| Checks | guard check 4; `FirebaseEnvironmentPolicyTests`; `aiFakeProvider.test.js`; `stagingGuard.test.js` in CI |
| Scripts and skills | `vt.sh`, `run-ios.sh`, install-on-phone and verify-triq use the staging bundle id |

## Not done in the draft

- **The real staging plist and project id.** The placeholder id `triq-staging-placeholder` is in the staging
  plist and `.firebaserc`; replace it everywhere it appears (`grep -rn triq-staging-placeholder`). A real Debug launch stops until then.
- **Web host and universal links.** `triq.web.app` is still written in `Question.swift`,
  `QuestionListShare.swift` and `AppDeepLinkRouter.swift`, and `TTB.entitlements` lists only production hosts.
  Staging needs its own host (`<staging-id>.web.app`), a staging entitlements file, its app id in the AASA,
  and a URL scheme other than `ttbp`. Until then, web links open the production app.
- **An icon mark** for TriQ Staging (Icon Composer, on the Mac).
- **A scheduled reset** (a GitHub Actions cron with a staging service account secret).

## Staging project setup (Mac or console, each with the owner's yes)

1. Reuse the Mac branch's project if it is not `ttbp-9d652`, the owner owns it, and its Firestore is in `eur3`;
   otherwise create one. A Firestore location cannot be changed later.
2. Firestore `(default)` Standard `eur3`; Storage; the Auth providers production uses.
3. Register the iOS app `app.berke.can.kizildemir.ttb.staging`; put its plist in place of the placeholder.
4. App Check: App Attest and the debug provider for that app; a debug token per simulator and for the phone.
5. `firebase deploy --only firestore:rules,firestore:indexes,storage --project staging`.
6. Functions need Blaze: billing account and budget alert (costs money, its own yes); staging secrets
   (`GROQ_API_KEY` from a separate staging key, `OPENROUTER_API_KEY`, `PEXELS_API_KEY`), then
   `firebase deploy --only functions --project staging`.
7. Seed categories and badges once; `node reset_staging.js --project <id> --commit` seeds the questions.
8. Apple Developer: the staging App ID with Associated Domains, App Attest and Push; automatic signing on the Mac.
