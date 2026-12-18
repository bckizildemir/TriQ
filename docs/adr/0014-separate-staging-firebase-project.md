# Debug builds and agents talk to a separate staging Firebase project, never to production

Status: proposed, 2026-12-18 (draft for the owner; not accepted). Supersedes, once accepted, the verify-triq
rule "every build talks to the real backend; there is no offline mode".

Today the app has one Firebase project, `ttbp-9d652` (production). `TTB/GoogleService-Info.plist` is tracked,
`.firebaserc` makes it the `default`, and the web host `triq.web.app` is written in three Swift files
(`Question.swift`, `QuestionListShare.swift`, `AppDeepLinkRouter.swift`). So every Debug build, every
simulator run and every verify-triq proof writes to production. A staging attempt exists only on the owner's
Mac (local branch `dost/triq-staging-local`, never pushed); there the first Firestore write of a user profile
was refused (cause unconfirmed on 2026-12-18).

## Decision

1. **Two Firebase projects.** `ttbp-9d652` stays production. A second project, `triq-staging` (the id
   Firebase gives it), holds all testing: Auth test accounts, Firestore `(default)` in `eur3` Standard
   (same as production, so rules and indexes behave the same), Storage, Functions in `europe-west1`. Nothing
   is ever copied from production into it; it is seeded with `Scripts/seed_questions`.
2. **The build configuration picks the project.** `Debug` builds use staging; `Release` builds (TestFlight,
   App Store) use production. A `Debug-Prod` configuration exists for the owner only, to reproduce a
   production bug; agents never build it.
3. **A separate bundle id for staging,** `app.berke.can.kizildemir.ttb.staging`, so both apps can sit on one
   phone, App Attest keys stay apart, and push tokens never cross projects.
4. **Fail closed.** A Debug build whose loaded Firebase options name `ttbp-9d652` stops at launch
   (`preconditionFailure`), and `Scripts/guard.sh` fails when the staging plist names the production project.
   `.firebaserc` has no `default` alias, so every deploy must say `--project staging` or `--project prod`.

## Repo changes (one PR, after the owner's yes)

| Change | Where |
| --- | --- |
| Two plists, both tracked (client config, not secrets) | `TTB/Firebase/Prod/GoogleService-Info.plist`, `TTB/Firebase/Staging/GoogleService-Info.plist`; the current file moves to `Prod/` |
| Per-environment settings | `Config/Prod.xcconfig`, `Config/Staging.xcconfig`: `PRODUCT_BUNDLE_IDENTIFIER`, `TRIQ_FIREBASE_ENV`, `TRIQ_WEB_HOST`, `CODE_SIGN_ENTITLEMENTS` |
| Build configurations | `Debug` (staging), `Debug-Prod`, `Release` (prod) in `TTB.xcodeproj`; schemes `TTB` (Debug) and `TTB Prod` |
| Load the right plist | `TTBApp`: read `TRIQ_FIREBASE_ENV` from Info.plist, `FirebaseOptions(contentsOfFile:)`, `FirebaseApp.configure(options:)`, then the fail-closed check |
| Web host from config | the three Swift files read `TRIQ_WEB_HOST`; staging uses `<staging-id>.web.app` |
| Entitlements | `TTB/TTB-Staging.entitlements` with `applinks:<staging-id>.web.app`; App Attest `development` |
| Firebase CLI | `.firebaserc` aliases `prod` and `staging`, no `default`; hosting targets per project; `functions/.env.<staging-id>` |
| AASA | the share routes serve the staging app id on the staging host (`functions/shareRoutes.js`) |
| Guard | `Scripts/guard.sh` check 4: staging plist project id differs from production; `.firebaserc` has no `default` |
| Docs | `AGENTS.md` "Firebase environments"; verify-triq "Live Firebase" section points at staging |

The Mac branch `dost/triq-staging-local` already did part of this (separate scheme, bundle and host, fail
closed, 201 Node tests passing). The PR starts from that branch, not from scratch, once the owner pushes it or
lets an agent push it.

## Staging project setup (owner or the Mac session, each with the owner's yes)

1. Reuse the project from the Mac branch if its id is not `ttbp-9d652`, the owner owns it, and its Firestore
   location is `eur3`; otherwise create `triq-staging` fresh. A wrong location cannot be changed later.
2. Create Firestore `(default)`, Standard edition, `eur3`, and the Storage bucket.
3. Turn on the Auth providers production uses (Email/Password, Anonymous, and Sign in with Apple if used).
4. Register the iOS app with the staging bundle id; download its plist into `TTB/Firebase/Staging/`.
5. App Check: register App Attest for the staging app and the debug provider; add one debug token per
   simulator or Mac. Leave Firestore and Storage enforcement off in staging until the debug tokens are proven;
   the AI callables enforce App Check in code (`AI_FUNCTION_OPTIONS`) either way.
6. Deploy: `firebase deploy --only firestore:rules,firestore:indexes,storage --project staging`.
7. Functions need the Blaze plan: link a billing account with a budget alert (costs money, separate yes),
   set the staging AI keys as staging secrets, then `firebase deploy --only functions --project staging`.
8. Seed questions with a staging service account (never production's).
9. Apple Developer portal: App ID for the staging bundle with Associated Domains, App Attest and Push; a
   development provisioning profile.

## How agents verify without production

- **Linux and cloud agents:** functions unit tests and the security rules tests on the emulator
  (`demo-ttb-rules`, already in CI), guard, formal, coverage script tests. No Firebase project at all.
- **iOS in CI:** unit tests as today; they reach no project.
- **Simulator proofs (verify-triq, Mac):** a `Debug` build, so staging. Writes to staging can get a standing
  yes from the owner; production writes stay forbidden for agents.
- **Later:** a CI job that deploys rules and indexes to staging on every merge to `main` (needs a staging
  service account secret in GitHub; owner's yes).

## Not decided here

- Whether staging runs the paid AI provider or a cheap stub.
- Whether `Debug` should be staging for the owner's own phone too, or only for simulators.
