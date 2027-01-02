# TTB Question Seeding

Seeds `questions.json` into Firestore `questions` collection.

## Files
- `seed.js`: uses Firebase Admin SDK + a service account key (see the table below)
- `seed_with_cli_token.js`: uses your local Firebase CLI login token
- `sync_categories_with_cli_token.js`: updates existing seeded question category fields only
- `sync_with_cli_token.js`: updates existing Firestore question docs in place by matching old seeded text to new seeded text
- `backfill_release_announcement_state.js`: backfills legacy `isAnnounced` state for categories/questions and missing seeded-question `source`
- `backfill_question_moderation.js`: backfills moderation state and creator usernames for existing user-created questions
- `questions.json`: source dataset
- `remove_questions.js`: removes named seed questions from Firestore (see "Removing a seed question")
- `questions.previous.json`: previous dataset snapshot used for safe in-place text migration

## Install
```bash
cd Scripts/seed_questions
npm install
```

## Which project a script writes to (read first)
Staging (`triq-staging-20261217`) is the default. An agent runs anything that writes to production (`ttbp-9d652`) only
after the owner's explicit yes to that exact command.

| Script | Project |
| --- | --- |
| `seed.js` | the project of the key in `TRIQ_SERVICE_ACCOUNT_FILE`; without that variable, `serviceAccountKey.json` (**production**) |
| `backfill_question_moderation.js`, `backfill_usernames.js`, `remove_share_recipient_rosters.js` | always `serviceAccountKey.json` (**production**); they ignore `TRIQ_SERVICE_ACCOUNT_FILE` |
| `reset_staging.js` | staging only; refuses every other project |
| `remove_questions.js` | the project named with `--project`; refuses a key of another project |
| `seed_with_cli_token.js`, `sync_with_cli_token.js`, `sync_categories_with_cli_token.js`, `backfill_release_announcement_state.js`, `migrate_legacy_questions.js` | **always production**, fixed in the script |

The npm scripts `sync` and `migrate:*` run scripts from the two production rows.

## Option A: Seed with Service Account (`seed.js`)
1. Firebase Console -> Project Settings -> Service Accounts -> Generate key
2. For staging, save the key as `Scripts/seed_questions/serviceAccountKey.staging.json`
3. Run:
```bash
export TRIQ_SERVICE_ACCOUNT_FILE="$PWD/serviceAccountKey.staging.json"
node seed.js --dry-run
node seed.js
node seed.js --clean
```
Without `TRIQ_SERVICE_ACCOUNT_FILE` the script reads `serviceAccountKey.json`, the production key.

## Option B: Seed with Firebase CLI Session (`seed_with_cli_token.js`)
**Always writes to production.** Needs the owner's explicit yes.

```bash
firebase login
cd Scripts/seed_questions
node seed_with_cli_token.js
node seed_with_cli_token.js --clean
node seed_with_cli_token.js --dry-run
```

## Option C: Sync Existing Questions In Place (`sync_with_cli_token.js`)
**Always writes to production.** Needs the owner's explicit yes.

Use this when prompt texts changed and you want to preserve existing question document IDs and any nested user answers.

```bash
firebase login
cd Scripts/seed_questions
node sync_with_cli_token.js --dry-run
node sync_with_cli_token.js
```

## Option C2: Sync Existing Question Categories Only (`sync_categories_with_cli_token.js`)
**Always writes to production.** Needs the owner's explicit yes.

Use this when `questions.json` category assignments changed and existing answers/stats must stay untouched.

```bash
firebase login
cd Scripts/seed_questions
node sync_categories_with_cli_token.js --dry-run
node sync_categories_with_cli_token.js
```

## Option D: Backfill Legacy Release State (`backfill_release_announcement_state.js`)
Use this before the simplified release flow goes live so legacy categories/questions do not appear as newly pending content.

Safe run checklist:
1. This script always writes to production (`ttbp-9d652`, fixed in the script). An agent runs it only after the
   owner's explicit yes to this exact command.
2. Run a dry run first.
3. Only run the write command after reviewing the planned counts.

```bash
firebase login
cd Scripts/seed_questions
node backfill_release_announcement_state.js --dry-run
node backfill_release_announcement_state.js
```

This script:
- backfills `categories.isAnnounced = true` when the field is missing
- backfills `questions.isAnnounced = true` when the field is missing
- backfills `questions.source = "seeded"` when the field is missing

## Option E: Backfill User-Created Question Moderation (`backfill_question_moderation.js`)
**Always writes to production.** Needs the owner's explicit yes.

Use this before enforcing moderated Trio publishing in production.

```bash
cd Scripts/seed_questions
node backfill_question_moderation.js --dry-run
node backfill_question_moderation.js --commit
```

This script:
- sets missing user-created `moderationStatus` to `approved`
- sets missing `featuredPlacement` to `none`
- fills missing `creatorUsername` from `users/{createdBy}.username` when available

## Removing a seed question
Taking a question out of `questions.json` does not remove it from Firestore: no seed script deletes a document.
Merge the change first, so a later seed cannot bring the question back. Then run `remove_questions.js` with the ids.
Production needs the owner's explicit yes to the exact command.

```bash
cd Scripts/seed_questions
node remove_questions.js --project triq-staging-20261217 <id> <id>            # dry run: counts only
node remove_questions.js --project triq-staging-20261217 <id> <id> --commit   # delete
```

The dry run prints the text of each question: check it before `--commit`. An unknown id is reported as not found.

An id is a question's `contentId` or its document id. It removes the question with its answers, answer counts and
answer images, and takes it out of favorites, question lists, shares, content releases and reports. It cannot be
undone. It refuses a question a user wrote. A staging key is `serviceAccountKey.staging.json`, a production key
`serviceAccountKey.json`.

Its emulator test is run by hand; the command is at the top of `remove_questions.emulator.spec.js`.

## `--clean` Warning
`--clean` deletes all existing docs in `questions`. Use only in development or controlled migration windows.

If your production project already has user answers under question documents, prefer `sync_with_cli_token.js` over `--clean`.

## Question Format
```json
{
  "text": "Bugün seni en çok mutlu eden şey neydi?",
  "category": "Daily",
  "contentId": "daily-bugun-seni-en-cok-mutlu-eden-sey-neydi",
  "localizedTexts": {
    "tr": "Bugün seni en çok mutlu eden şey neydi?",
    "en": "What made you happiest today?"
  },
  "answers": []
}
```

The scripts never write `favoriteUserIds`: it holds the users' own favorites.

## Valid Categories
`Daily`, `Personal`, `SelfDiscovery`, `Relationships`, `SocialLife`, `Career`, `Health`, `Goals`, `Creativity`, `Food`, `MoviesTV`, `Books`, `Music`, `Games`, `Travel`, `Style`, `DigitalLife`, `Hobbies`, `Childhood`, `Home`, `Humor`, `Boundaries`, `Recommendations`, `Photography`
