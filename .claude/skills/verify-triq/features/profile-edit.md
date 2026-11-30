# Profile edit, photo, statistics and badges (account)

A permanent account edits its username, adds and removes a profile photo, and reads its statistics and badges from
Profile. A first full save of three answers unlocks the badge "First step". Status: unproved draft (written from
source 2026-11-30). Only Edit Profile's existence (`profile-edit-sheet`) and Delete Account inside it are proved
([Profile](./profile.md)).

**Live-data class: writes live.** Save in Edit Profile calls the callable `claimUsername` **every time** (also when
only the photo changed; `ProfileModel.swift:288-292`, idempotent for the same name), then one Firestore batch on
`users/<uid>` (`username`, `email`, `updatedAt`; plus `creatorUsername` on the account's own user-created questions
when the name changed, `:315-345`). A photo is a Storage upload of `profiles/<uid>/profile.jpg` and an update of
`users/<uid>` (`profileImageURL`, `hasProfilePicture`, `:361-394`); Remove deletes the file and writes
`profileImageURL: ""` (`ProfilePhotoRemoving.swift`). Statistics and badges are read (`users/<uid>`, the `badges`
collection or the bundled `BadgeDefinitions.json`); the full save that unlocks a badge is `saveQuestionAnswers`.
Standing yes for live writes (`../SKILL.md`). Record the uid, the username changes and the question id.

## Sub-features

- `edit-open` Profile → `profile-edit-button` ("Edit Profile", `ProfileView.swift:461`) opens `profile-edit-sheet`
  (`:844`): fields "Username field" and "Email field" (labels, no identifiers), a "Change profile photo" button,
  "Remove Profile Photo" (`profile-edit-remove-photo-button`, `EditProfileView.swift:65`, only when a photo exists),
  "Delete Account", "Cancel editing profile" (xmark) and "Save profile changes" (check mark).
- `edit-username` change the username, `vt tap --once --label 'Save profile changes'`: `claimUsername` then the batch;
  the sheet closes and Profile shows the new name. A taken name → alert "This username is already taken."; a reserved
  or invalid name (`User`, `bad/name`, empty) → alert "Profile could not be updated: Enter a valid username." (a
  failed save restores the old name on screen, `ProfileModel.swift:268-276`). The old name is freed on the server.
- `edit-email` **do not edit the email in a run.** The field is editable but only `users.email` (and the username
  registry entry) changes; Firebase Auth keeps the old email, so a later sign-in by username resolves to an address
  Auth does not know (`ProfileModel.swift:282-294`, no `updateEmail` anywhere): a probable bug, listed in the PR
  notes.
- `photo-view` `profile-photo-button` ("Profile photo", `ProfileView.swift:93`) opens the photo viewer
  `profile-photo-sheet` (title "Profile photo", close `profile-photo-close-button`, `:152`) with the photo or a
  default avatar. It is a viewer, **not** the picker.
- `photo-pick` Edit Profile → "Change profile photo" opens the system PhotosPicker (`EditProfileView.swift:143`, out
  of process): drive it by coordinate (`../SKILL.md`, photo pickers). The form shows no preview; the photo is uploaded
  at Save.
- `photo-saved` after Save: Profile's header shows the photo (a round image labelled "Profile photo", same label as
  the default avatar: tell them apart by `vt shot`), and the Home toolbar button "Profile" shows a 28 pt round photo
  instead of the `person.circle.fill` icon (`HomeView.swift:196-211`). A relaunch keeps it.
- `photo-remove` `profile-edit-remove-photo-button` → a confirmation dialog "Remove your profile photo?" ("Your
  profile shows the default avatar again.", buttons "Remove Photo" and "Cancel", `EditProfileView.swift:66-82`) → the
  avatar is the default one again on Profile and on Home, also after a relaunch.
- `stats-open` `profile-statistics-section` ("Statistics", Today / This Week / Total, `ProfileView.swift:756`) opens
  `profile-statistics-sheet` (`:848`, `StatisticsDetailView.swift`): the same three cards, and for all zero the empty
  state "No Activity Yet" / "Start answering questions to build your stats." Close: `profile-statistics-close-button`.
  The numbers load once when Profile opens (`ProfileModel.swift:224-261`): close and reopen Profile after a save.
- `badges-grid` "Badges" header with "0/30" (label "0 of 30 badges unlocked"), six `profile-badge-<id>-button` (label
  "<title> badge, locked|unlocked", `ProfileView.swift:289-296`), "+24 more" and "View All" (a `NavigationLink` to
  `AllBadgesView`: title "Badges", "N / 30 badges unlocked", every badge a button labelled "<title> badge, …" with no
  identifier, `:340-387`). Which six show depends on the order of the live `badges` collection (documents by id:
  `career_focused` first in the 2026-11-12 run), not on the bundled file.
- `badge-detail` a tap on a badge opens `profile-badge-detail-sheet` (`:863`, "Badge Details", "Done"): a locked badge
  shows its requirement and "0% Complete"; an unlocked one shows "Unlocked!" (`BadgeDetailView.swift`). (2026-11-12: a
  tap on a locked badge opened nothing: re-prove.)
- `badge-unlock` the first full save of three answers as an account: `saveQuestionAnswers` sees `previousFilledCount <
  3 && filledCount === 3` for a question not in `completedQuestionIds` (`functions/questionMutations.js:210-245`),
  raises `totalAnswered` to 1, `dailyAnswers` and `weeklyAnswers` to 1, `currentStreak` to 1, and unlocks every badge
  whose progress reaches 1: only `first_answer` ("First step", total 1) in `TTB/Configuration/BadgeDefinitions.json`;
  the live `badges` collection wins and may differ (expected, unproved). Category badges get 1/10 progress. Never for
  a guest (`isAnonymous` skips badges and counters). The Profile listener shows "1/30" and the badge label "First step
  badge, unlocked". **The unlock sheet `profile-badge-unlock-sheet` (`ProfileView.swift:866`) cannot show:**
  `BadgeModel.newlyUnlockedBadge` is only ever set to `nil` (`BadgeModel.swift:15`, `ProfileView.swift:868,889`); no
  code assigns a badge. The recipe asserts the unlocked state, not the sheet.

## How to get to it (user POV)

- Home → "Profile" toolbar button → "Edit Profile" (Settings), the photo, "Statistics", "Badges".

## Driving it with axe

Preconditions: the run's own account exists ([Profile](./profile.md), upgrade) with its credentials file; Home on
screen. No password is typed in this file except in the sign-in proof (eye first).

- Baseline: `vt tap --label Profile --element-type Button`. `vt ui | grep -E 'badges unlocked|Statistics|profile-'`.
  `vt shot pe-baseline`, `vt tree pe-baseline`. Expect "0 of 30 badges unlocked" (if the account saved nothing yet)
  and Statistics 0 / 0 / 0.
- Statistics sheet: `vt tap --id profile-statistics-section` → expect `profile-statistics-sheet` ("No Activity Yet"
  while all zero). `vt shot pe-stats-empty`; `vt tap --id profile-statistics-close-button`.
- Badges: `vt tap --label 'View All'` (scroll first; it sits under "+24 more"). Expect `Badges` and "0 / 30 badges
  unlocked". Tap a badge by label, for example `vt tap --label 'First step badge, locked' --element-type Button` →
  expect `profile-badge-detail-sheet` with "answer 1 question" and "0% Complete". `vt shot pe-badge-locked`; close
  with "Done" (`vt tap --label Done --element-type Button`), `vt tap --id BackButton`.
- First full save (this is also the badge unlock): close Profile, open a Home card that has no saved answers as this
  account, fill `question-card-input-0..2`, `vt tap --once --id question-card-fullscreen-save`, wait ~7 s ([Question
  card](./question-card.md)). Note the question id. Reopen Profile (a fresh open reloads the counters). Expect "1 of
  30 badges unlocked" (the badge listener may need a second reopen), Statistics 1 / 1 / 1, and the label "First step
  badge, unlocked" in "View All" (`vt shot pe-badge-unlocked`). Open that badge: "Unlocked!" in the sheet. No sheet
  `profile-badge-unlock-sheet` appears after the save (it cannot: see `badge-unlock`).
- Username change: write the new name to the credentials file first (`username=verifytriq-<run-id>-2`), then Profile →
  swipe up until `profile-edit-button` is on screen → `vt tap --id profile-edit-button` → `vt tap --label 'Username
  field'`, clear it (Backspace ×40 with `axe key-sequence --keycodes 42,…`), `axe type 'verifytriq-<run-id>-2' --udid
  <UDID>`, read the field's value, `vt tap --once --label 'Save profile changes' --element-type Button`. Wait ~3 s.
  Expect the sheet closed and the new name under the photo. `vt shot pe-username`.
- Prove the rename from a second view: `vt revive`, Profile shows the new name. Then sign out and sign in by the
  **new** username ([Account sign-in](./account-sign-in.md)): Home. Sign out and try the **old** name: alert "User not
  found." (the old registry entry is gone). Sign in again with the new name.
- Rename errors: Edit Profile with username `User` → alert "Profile could not be updated: Enter a valid username."
  (OK; the field returns to the saved name). Empty username → the same. Cancel with `vt tap --label 'Cancel editing
  profile'`.
- Photo: make a PNG and add it to the library (one script, any folder; `<evidence>` is the evidence path):

  ```bash
  python3 - <<'EOF'
  import zlib, struct
  w = h = 600
  raw = b''.join(b'\x00' + bytes([40, 120, 200]) * w for _ in range(h))
  def chunk(t, d):
      return struct.pack('>I', len(d)) + t + d + struct.pack('>I', zlib.crc32(t + d))
  png = (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
         + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
  open('<evidence>/avatar.png', 'wb').write(png)
  EOF
  xcrun simctl addmedia <UDID> <evidence>/avatar.png
  ```

  Then Edit Profile → `vt tap --label 'Change profile photo'` → the picker → `vt shot pe-picker` → tap the first cell
  (about x 63, y 351) with `axe tap -x 63 -y 351 --tap-style physical --udid <UDID>` → the picker closes. `vt tap
  --once --label 'Save profile changes'`. Wait ~5 s. Expect the sheet closed and a round blue photo in Profile's
  header (`vt shot pe-photo-profile`); tap `profile-photo-button` → `profile-photo-sheet` shows the photo; `vt tap
  --id profile-photo-close-button`. Close Profile: the Home toolbar button shows the photo (`vt shot pe-photo-home`).
  `vt revive`: still there (`vt shot pe-photo-revive`). Optional read-only proof of the file: `gcloud storage ls -l
  "gs://ttbp-9d652.firebasestorage.app/profiles/*/profile.jpg"` (newest time = this run's).
- Remove: Edit Profile → `vt tap --id profile-edit-remove-photo-button` → expect the dialog "Remove your profile
  photo?"; `vt tap --once --label 'Remove Photo' --element-type Button`. Expect the default avatar on Profile and the
  `person.circle.fill` icon on Home; the Remove button is gone from Edit Profile. `vt revive`: still the default
  avatar. `vt shot pe-photo-removed`.
- Record: `feature=profile-edit entry=profile-edit-button username+photo+remove+stats+badges result=pass` and `live=`
  lines: uid, old and new username (`claimUsername`), `profiles/<uid>/profile.jpg` written then deleted, the question
  id of the first full save.

## Gotchas

- Edit Profile's "Save" always calls `claimUsername`, also for a photo-only change: a log line for it is expected.
- The saved username is trimmed but the email is written as typed: leave the email field alone.
- `profile-photo-button` shows the viewer; the picker is only in Edit Profile.
- "Today" and "This Week" never reset: `saveQuestionAnswers` only increments `dailyAnswers` and `weeklyAnswers`
  (`functions/questionMutations.js:217-218`) and no function resets them, so on a day-two save they read 2 / 2 / 2 (a
  probable bug, not asserted here).
- The unlock sheet is unreachable by source; if it ever shows, record it as new behaviour.
- A guest has no Badges, Statistics or Edit Profile (`GuestCapabilityPolicy`, `ProfileView.swift:628-630,737-760`):
  the recipe is account-only.
