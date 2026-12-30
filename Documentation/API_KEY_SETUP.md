# API Key Setup

## Scope
This guide is for developers. End users never enter AI keys manually.

## Files
- Template: `TTB/Secrets.xcconfig.template`
- Local secret file: `TTB/Secrets.xcconfig` (do not commit)
- Local Firebase plists: `TTB/GoogleService-Info-Staging.plist`, `TTB/GoogleService-Info-Production.plist` (do not commit; keyless examples in `Config/Firebase/`)
- Firebase Functions secrets for provider API keys

## Setup Steps
1. Put the local files in the checkout (from `~/.config/triq/`; CI and forks add `--placeholders`):
```bash
Scripts/local-config.sh
```
2. Configure non-secret client defaults only:
```xcconfig
AI_PROVIDER = groq
AI_MODEL =
```
3. Store provider keys in Firebase Functions secrets (staging here; `--project prod` needs the owner's explicit yes):
```bash
firebase functions:secrets:set GROQ_API_KEY --project staging
firebase functions:secrets:set OPENROUTER_API_KEY --project staging
firebase deploy --only functions:<name>,functions:<name> --project staging
```

## Provider Selection
- Runtime provider selection happens in Firebase Functions via `AI_PROVIDER`.
- `AI_PROVIDER=groq` uses the `GROQ_API_KEY` Functions secret and is the default.
- `AI_PROVIDER=openrouter` uses the `OPENROUTER_API_KEY` Functions secret.

## Security Rules
- Never put real Groq/OpenRouter keys in `Secrets.xcconfig`, `Info.plist`, Swift source, or CI build settings for the iOS app.
- Never paste keys into Swift source.
- Use Firebase Functions secrets for production provider credentials.
