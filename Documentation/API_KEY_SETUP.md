# Where keys live

This repository is public. No key is in it: not in a file, an example, a test, an issue or a PR. That includes client
identifiers that are not secret, such as the Firebase iOS API key.

| What | Secret? | Where it lives | If it leaks |
| --- | --- | --- | --- |
| Firebase iOS plists (API key, app id) | No. It ships inside the app. The security rules, App Check and the key's own limits (bundle id, API list) protect the data | `~/.config/triq/`, copied to `TTB/` by `Scripts/local-config.sh`. Git holds keyless examples in `Config/Firebase/` | Check the key's limits |
| PostHog project key (`phc_…`), Sentry DSN | No. It only sends events, and it ships inside the app | `Secrets.xcconfig` in `~/.config/triq/`; empty in the template | Nothing, or replace it if someone sends junk |
| PostHog personal key (`phx_…`), Sentry upload token (`sntrys_…`) | **Yes** | The Mac that archives: the tool's own login, or the keychain. Never in an xcconfig, a build setting or `Info.plist`: those end up in the app | Revoke it, then make a new one |
| AI provider and Pexels keys | **Yes** | Google Secret Manager, read with `defineSecret` in `functions/index.js` | Revoke it at the provider, set the new one, deploy |
| Service account key for the seed scripts | **Yes** | `Scripts/seed_questions/serviceAccountKey*.json`, ignored by git | Delete the key in Google Cloud, make a new one |
| Google access for `*_with_cli_token.js` | **Yes** | The Google Cloud CLI sign-in (`gcloud auth login`); the script asks for a short-lived token | `gcloud auth revoke` |
| Apple signing and App Store Connect keys | **Yes** | The keychain of the Mac that archives | Revoke it in the Apple developer account |
| `functions/.env.<project>` | No secrets allowed | In git: only `AI_PROVIDER` and `AI_MODEL` | |
| GitHub Actions | None today | CI builds and tests on the keyless examples, so a fork's PR runs the same way | |

A secret that reached GitHub is burned, even for one minute and even after a history rewrite: revoke it first.

Old commits still hold client identifiers from before 2027. They are in no file today, and the history was not rewritten.

## A new checkout or worktree

```bash
Scripts/local-config.sh                  # the maintainer: copies the real files, turns on the secret scan hook
Scripts/local-config.sh --placeholders   # a fork or CI: the app builds and the unit tests run
```

## A new machine

Fill `~/.config/triq/` once. Copy the folder from a machine that has it, or:

1. Download both plists. The app ids are on the Firebase console's project settings page.
   ```bash
   mkdir -p -m 700 ~/.config/triq
   firebase apps:sdkconfig IOS <staging-app-id> --project staging -o ~/.config/triq/GoogleService-Info-Staging.plist
   firebase apps:sdkconfig IOS <production-app-id> --project prod -o ~/.config/triq/GoogleService-Info-Production.plist
   ```
   An agent runs the second command only after the owner's explicit yes.
2. Copy `TTB/Secrets.xcconfig.template` to `~/.config/triq/Secrets.xcconfig`. Set
   `TRIQ_EXPECTED_STAGING_FIREBASE_API_KEY` to the staging app's key from the console, and the `POSTHOG_*` values for a
   release.
3. Run `Scripts/local-config.sh` in the checkout.

After a key changes: update the files in `~/.config/triq/`, then run `Scripts/local-config.sh --refresh` in each checkout.

## AI provider keys

End users never enter AI keys. `AI_PROVIDER` in `functions/.env.<project>` picks the provider: `groq` (default) reads
`GROQ_API_KEY`, `openrouter` reads `OPENROUTER_API_KEY`. Staging is shown; `--project prod` needs the owner's explicit yes:

```bash
firebase functions:secrets:set GROQ_API_KEY --project staging
firebase functions:secrets:set OPENROUTER_API_KEY --project staging
firebase deploy --only functions:<name>,functions:<name> --project staging
```

## What stops a key from coming back

- `Scripts/secret-scan.sh` (gitleaks) runs before each commit and in the CI job `Secret scan (gitleaks)`. CI also reads
  commit messages and file names.
- GitHub push protection refuses known secret types. It does not refuse Google API keys, so the scan above has its own rule.
- `Scripts/guard.sh` check 4 fails when git tracks a Firebase plist or `Secrets.xcconfig`.
