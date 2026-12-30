# TriQ

TriQ (code name TTB) is an iOS app for short three-part entries. Each prompt asks for exactly three answers, so the app works as a favorites list, a light diary, and a conversation starter at the same time. Users collect prompts into question lists, answer them, add photos, earn badges, and share focused question lists with friends to compare answers side by side. An optional AI helper suggests answers when a user feels stuck.

Built with SwiftUI and Firebase (Auth, Firestore, Storage, Cloud Functions, Hosting).

## Requirements

- Xcode 26 or later
- iOS 18.2+ deployment target
- Node.js 22 and the Firebase CLI, only for the backend (`functions/`, rules, seeding)

## Getting started

```bash
git clone https://github.com/bckizildemir/TriQ.git
cd TriQ
Scripts/local-config.sh --placeholders   # keyless examples; see below for a real Firebase project
open TTB.xcodeproj
```

Pick the `TTB` scheme and an iOS simulator. With the placeholders the app builds and the unit tests run, but the app stops at launch: it needs a Firebase project (below). The maintainer runs `Scripts/local-config.sh`, which copies the real files from `~/.config/triq/`.

`Secrets.xcconfig` holds non-secret client defaults only. AI provider keys never ship in the app: they live in Firebase Functions secrets. See [`Documentation/API_KEY_SETUP.md`](Documentation/API_KEY_SETUP.md).

### Use your own Firebase project

Release builds read `TTB/GoogleService-Info-Production.plist` and Debug builds `TTB/GoogleService-Info-Staging.plist`. Neither is in git. For a fork, create your own Firebase project and put your plists under those names. The project ids are pinned in `TTB/App/FirebaseEnvironment.swift`, `.firebaserc`, `Scripts/check_firebase_environment.py` and `Scripts/check_release_config.sh`, and the staging app id and API key in `TTB/Secrets.xcconfig`: change them to yours. Then deploy the rules and functions:

```bash
firebase deploy --only firestore:rules,firestore:indexes,storage --project <your-project-id>
firebase functions:secrets:set GROQ_API_KEY --project <your-project-id>
firebase deploy --only functions --project <your-project-id>
```

Seed prompts with `cd Scripts/seed_questions && npm install && npm run seed` (needs a service account key for your own project, saved as `serviceAccountKey.json`; never commit it. In this repository seed staging instead: see `AGENTS.md`).

## Tests

```bash
Scripts/xcb.sh test                                   # whole suite
Scripts/xcb.sh test --only TTBTests/FavoriteStoreTests
cd functions && npm test                              # Cloud Functions
```

Unit tests use Swift Testing; UI tests use XCTest. CI builds the app and all test targets on every push and pull request.

## Project layout

| Path | Contents |
| --- | --- |
| `TTB/` | The iOS app: `Views/`, `Models/`, `Services/`, `Utilities/` |
| `Tests/`, `TTBUITests/` | Unit and UI tests |
| `functions/` | Firebase Cloud Functions (AI proxy, sharing, moderation) |
| `Website/` | Firebase Hosting: landing, privacy, terms, share-link pages |
| `Scripts/` | Build lock wrapper, seeding, model-impact checks |
| `Documentation/` | Setup and deployment runbooks, flow statechart reports |
| `GLOSSARY.md` | Domain language |

## Contributing

Issues and pull requests are welcome. Read [`AGENTS.md`](AGENTS.md) for code style, commit conventions, and PR expectations. Use Conventional Commit prefixes (`feat:`, `fix:`, `chore:`, `refactor:`), and call out any change to Firestore rules, indexes, or seeding in the PR description.

## License

[MIT](LICENSE)
