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
5. **AI (owner decision, 2026-12-22).** Staging uses the same `AI_PROVIDER`, model and provider quota as production
   so verification sees real AI answers. Keep staging verification to one call per AI feature per run.
   Tests and the emulator can explicitly set `AI_PROVIDER=fake` (`functions/aiFakeProvider.js`): fixed text
   shaped like a model reply, parsed by the real parsers, no key, no provider quota; it refuses the production project.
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

- **The real staging plist.** `.firebaserc` names the staging project `triq-staging-20261217` (from the Mac's
  read-only check, 2026-12-18). The staging plist is still the placeholder (`triq-staging-placeholder`); a real
  Debug launch stops until it is replaced with the plist of the iOS app registered in that project.
- **Web host and universal links.** The app side is done: `TTB/App/AppWebHost.swift` gives a Debug build
  `triq-staging-20261217.web.app` and a Release build `triq.web.app`, for share links, the terms and privacy links and
  the hosts the link router opens (a staging build opens no production host, and the reverse). `Scripts/guard.sh`
  check 4 refuses a web host written anywhere else under `TTB/`. Server-generated share URLs and page metadata now
  follow the running project. `Scripts/build_staging_site.sh` builds the staging Hosting files locally with the
  staging App ID in its AASA. Debug now has only the staging Associated Domain. A Hosting deploy to staging and
  a signed two-account device test are still pending. While this is pending, use only
  the guarded in-app route on an isolated device; do not open production URLs or count the scheme as AASA proof.
- **An icon mark** for TriQ Staging (Icon Composer, on the Mac).
- **A scheduled reset** (a GitHub Actions cron with a staging service account secret).

## What the Mac showed (read-only, 2026-12-18, reported by the main channel; not checked from here)

- The staging project `triq-staging-20261217` exists, but its Cloud Firestore API is not enabled. That fits the
  first refused profile write: Auth worked, Firestore could not answer at all. Likely cause, not yet confirmed.
- The staging work lives only on the Mac branch `dost/triq-staging-local` (last commit adae134, 2026-12-17):
  15 commits ahead of `main`, 49 files, server code among them. Its `.firebaserc` names only production. It is
  not on GitHub, so this draft and that branch must be reconciled before either merges (which bundle id the
  staging iOS app was registered with, and which server changes still matter).
- `TTB/GoogleService-Info-Production.plist` (formerly `GoogleService-Info.plist`) has been in the repo since the
  first commit. Its API key is a client identifier, not a secret, but anyone can read it.

## Open decisions for the owner

- **Reuse `triq-staging-20261217`** (recommended: the project and its iOS registration exist) or start fresh.
- **Production API key:** restrict it in Google Cloud to the iOS bundle id and the APIs the app uses, and keep
  App Check enforced on the AI callables. Recommended; it changes production settings, so it is the owner's call.

## Staging project setup (Mac or console, each with the owner's yes)

1. Reuse `triq-staging-20261217` if the owner owns it and nothing in it needs keeping; otherwise create one.
2. Enable the Cloud Firestore API, then create the `(default)` database, Standard edition, `eur3` (the same as
   production). A database location cannot be changed later. **Done and verified (2026-12-19):** the owner enabled the API and created
   `(default)` on `triq-staging-20261217`; a read-only check on the Mac confirmed Native, Standard, `eur3`, created
   2026-12-19 00:12 UTC. Production was read back as `eur3` first. Next: Storage and the Auth providers.
3. Verify or register the iOS app `app.berke.can.kizildemir.ttb.staging` and the Auth providers used for testing.
   Put its plist in the checkout and keep a separately downloaded copy for the verifier. From that independent
   registration, set `TRIQ_EXPECTED_STAGING_FIREBASE_APP_ID` and `TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY` in the
   ignored local `TTB/Secrets.xcconfig`. A normal Debug launch will stop unless both values match; offline tests
   keep the placeholder without enabling the live environment.
4. App Check: verify the provider and that only staging test-device registrations are used. APNs: verify the
   staging App ID, provisioning profile and staging Firebase Messaging APNs setup before push testing.
5. `firebase deploy --only firestore:rules,firestore:indexes,storage --project staging`. **Firestore rules and
   indexes done (2026-12-19, owner's yes):** deployed to `triq-staging-20261217` only, from #336 at d5b3489 (the same
   rules and indexes as `main`); production untouched. Storage rules wait for the staging bucket.
6. Functions deployment needs Blaze and a separate cost approval. The staging environment file matches production,
   and the callables still bind and read `GROQ_API_KEY` and `OPENROUTER_API_KEY`. Provision the corresponding
   Functions secrets on staging for real AI using the production provider quota, as decided on 2026-12-22.
   Treat Pexels/external features separately. Verify the deployed staging configuration before driving AI features.
7. Seed categories and badges once; `node reset_staging.js --project <id> --commit` seeds the questions.
8. Apple Developer: the staging App ID with Associated Domains, App Attest and Push; automatic signing on the Mac.
