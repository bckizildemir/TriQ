# Notifications (permission, Content updates toggle, content-release push)

Three parts: the permission cards on the last onboarding step, the Profile "Content updates" toggle, and a pushed
content-release notification that opens the "What's New" sheet.
Status: unproved draft (written from source 2026-11-30). Nothing here has been driven; the system parts (SpringBoard
alert, banner) are expected, unproved.

**Live-data class:** (a) the onboarding Allow = local (the system prompt) plus a device registration (below). (b) the
toggle = **writes live**: a client write of `users/<uid>/notificationDevices/<installationId>` (fields `fcmToken,
localeCode, contentUpdatesEnabled, authorizationStatus, isPushEligible, platform, appVersion, lastRegisteredAt`;
`NotificationDevice.swift:59-70`, rules `firestore.rules:251-278`), not a callable. It is written only when the device
holds an APNs token and an FCM token (`NotificationService.swift:201-233`); the slim profile keeps `store` (apsd), but
a simulator may get no real APNs token, so the write is **expected to skip, unproved** (no log line marks a skip).
Standing yes for live writes (`../SKILL.md`); Delete Account removes the document (`functions/accountDeletion.js:62`).
(c) the push = reads live (`contentReleases/<id>`, `categories`, `questions`); opening a question of the release is an
AI call (card open). No callable: `publishPendingContentRelease` and `sendTestContentReleaseNotification` are admin
only.

## Sub-features

- `notif-onboarding-cards` the last onboarding step shows two cards, "Notifications" and "Photos", each with an
  "Allow" button (`OnboardingFlowView.swift:246-262`, `OnboardingPermissionCard.swift:33`). Both buttons have the same
  label and no identifier: tap the upper one (Notifications) by coordinate from its frame in `vt ui`.
- `notif-allow` the Notifications "Allow" calls `requestNotificationPermission` (`OnboardingViewModel.swift:134`) and
  the system prompt "“TTB” Would Like to Send You Notifications" with "Don't Allow" and "Allow" appears (seen in `vt
  ui` as SpringBoard elements: expected, unproved). "Allow" → the card shows a green check mark labelled "Enabled" and
  no button (`OnboardingPermissionCard.swift:56-60`); `contentUpdatesEnabled` becomes true and a device registration
  runs (`NotificationService.swift:66-77`). "Don't Allow" → the badge "Off" and a button "Open Settings" (`:61-70`);
  do not tap it (it leaves the app for iOS Settings).
- `notif-toggle` Profile → "Content updates" (a `Toggle`, label from `profile.notifications.contentUpdates`; no
  identifier; `NotificationSettingsSectionView.swift:15`; profile.md saw it as a `CheckBox`, value 0 or 1). Off → on
  while permission is not yet asked: the system prompt, then on. Already allowed: on at once. On → off: no prompt.
- `notif-status` the text under the toggle follows the permission: "Enable this to get notified when new categories or
  curated questions are released." (not asked), "Push permission is granted. This toggle controls content-release
  notifications for this device." (allowed), "Push permission is disabled in iOS Settings." with a button "Open iOS
  notification settings" (denied; `:33`). On a denied device the toggle stays off
  (`NotificationSettingsSectionView.swift:43-62`). The button is not the "Open Settings" of the onboarding card.
- `notif-banner` a push while the app is in the foreground shows a banner (`willPresent` returns `.banner, .sound,
  .badge`, `NotificationService.swift:278-284`). It needs the permission.
- `notif-release` a tap on the banner reads `releaseId` from the payload (`NotificationService.swift:121,286-299`) and
  opens a sheet on the tab view (`MainTabView.swift:40-54`): `ContentReleaseDetailView` with the nav title "What’s
  New" (curly apostrophe), a `ProgressView`, then the release title and body, a "Categories" and a "Questions"
  section; a tap on a question row opens the full-screen card. An error shows `ContentUnavailableView` "Release
  Unavailable" with the message (`ContentReleaseDetailView.swift:71-110`). No identifiers anywhere in that sheet.

## How to get to it (user POV)

- Onboarding last step → "Allow" (once per device: the system asks one time). Home → Profile → "Content updates".
- A push arrives: tap the banner (or the entry in Notification Center).

## Driving it with axe

Preconditions: a run is open. The system asks **once per device**, and `simctl privacy` cannot reset notifications:
choose per run which part gets the first prompt. A full maintenance pass keeps (b) as the first prompt (the onboarding
file says "do not tap Allow"); (a) needs its own fresh run; the "Don't Allow" and denied states need a third run.

**(a) Onboarding Allow** (a fresh run, on the last onboarding step, `100 percent`):

- `vt ui | grep -E 'Allow|Notifications|Photos'`. Take the frame of the first "Allow" line and tap its centre: `axe
  tap -x <x> -y <y> --tap-style physical --udid <UDID>`. Wait 2 s. `vt shot notif-prompt`.
- `vt ui` and look for SpringBoard elements and a button "Allow" that is not one of the two onboarding ones (the
  alert's lines come with an alert title). Tap it by coordinate from its frame (a label tap is ambiguous: the screen
  below also has two "Allow" buttons). Expect the Notifications card: no "Allow" button left, a check mark labelled
  "Enabled"; Photos still has "Allow". `vt shot notif-allowed`, `vt tree notif-allowed`.
- Do not tap the Photos "Allow" here. Continue to Home (`guest-onboarding.md`).

**(b) Profile toggle** (any run; account or guest):

- `vt tap --label Profile --element-type Button`. `vt ui | grep -E 'Content updates|Push permission|Enable this'`.
  Expect the toggle and one status text. `vt shot notif-toggle-before`.
- Switch on: `vt tap --once --label 'Content updates'`. If the system prompt shows (first prompt), allow it as in (a).
  Expect the toggle value 1 and "Push permission is granted. …". `vt shot notif-toggle-on`.
- Switch off: `vt tap --once --label 'Content updates'`. Expect value 0. Close and reopen Profile: the value stays (it
  is read back from the device document when one exists; with no APNs token it only lives in memory: expected,
  unproved).
- Server check (read-only, permanent account only; the guest uid is not in the log). The uid comes from Auth by the
  account's email, then the device documents are listed (the lookup call is accepted: tried 2026-11-30 with an unknown
  email, it returns an empty answer; the `localId` of a real account is expected, unproved):

  ```bash
  TOKEN=$(gcloud auth print-access-token)
  curl -s -X POST -H "Authorization: Bearer $TOKEN" -H "x-goog-user-project: ttbp-9d652" \
    -H "Content-Type: application/json" -d '{"email":["<email from the credentials file>"]}' \
    "https://identitytoolkit.googleapis.com/v1/projects/ttbp-9d652/accounts:lookup"      # localId = <uid>
  curl -s -H "Authorization: Bearer $TOKEN" -H "x-goog-user-project: ttbp-9d652" \
    "https://firestore.googleapis.com/v1/projects/ttbp-9d652/databases/(default)/documents/users/<uid>/notificationDevices"
  ```

  Expect one document with `contentUpdatesEnabled` matching the toggle if the device had an APNs token; an empty
  answer means the registration skipped: write "no APNs token on the simulator" in `run.txt`, not FAIL.
- Denied state (only in a run where the prompt was refused): the text "Push permission is disabled in iOS Settings."
  and the button "Open iOS notification settings"; read them from `vt ui`, do not tap.

**(c) Push → content release** (needs the permission; Home on screen, no cover open: the sheet cannot show over
Profile or a card):

- List ids (read-only, tried 2026-11-30: works with the owner's gcloud login):

  ```bash
  curl -s -H "Authorization: Bearer $(gcloud auth print-access-token)" -H "x-goog-user-project: ttbp-9d652" \
    "https://firestore.googleapis.com/v1/projects/ttbp-9d652/databases/(default)/documents/contentReleases?pageSize=3&mask.fieldPaths=status"
  ```

  On 2026-11-30 it returned `2PqrE4lGQnJjWJLn7A1f` (published), `JUzbw7HOu5ihchLg9Yaq` (published: title "1 new
  question is live", body "Open the app to see the latest curated questions.", one question id, no category) and
  `6EEBEA6D-B726-4ABF-81CC-99428F883B45` (draft: the rules refuse it to a client). Ids change: list again.
- Write `<evidence>/push-release.json`:
  `{"aps":{"alert":{"title":"t","body":"b"}},"releaseId":"JUzbw7HOu5ihchLg9Yaq"}`. Then `xcrun simctl push <UDID>
  app.berke.can.kizildemir.ttb <evidence>/push-release.json`. Within 5 s `vt shot notif-banner` and `vt ui | grep -iE
  'SpringBoard|notification'`. Tap the banner by its element, or by coordinate (`axe tap -x 195 -y 70 --tap-style
  physical --udid <UDID>`; expected, unproved). A banner that vanished: push again.
- Expect the sheet: `vt ui | grep -E 'What’s New|1 new question is live|Questions'`. `vt shot notif-release`. A tap on
  the question row (by label) opens `question-card-fullscreen-root` (AI call); close it with
  `question-card-fullscreen-close`. Close the sheet by a swipe down (`axe swipe --start-x 195 --start-y 200 --end-x
  195 --end-y 700 --duration 0.3 --udid <UDID>`).
- Error state: push the same payload with `"releaseId":"nosuchrelease000"` (and once with the draft id). Expect
  "Release Unavailable". The text is expected to read "Missing or insufficient permissions." because the rule
  (`firestore.rules:362-366`) reads `resource.data.status` on a missing or draft document; "This release could not be
  found." (`ContentReleaseDetailView.swift:32`) appears only when the document exists with no data. Record the text
  seen.
- Record: `feature=notifications entry=onboarding-allow|profile-toggle|push-release result=pass` and `live=` lines for
  the device document (uid, toggle value), `contentReleases/<id>` reads and the AI call of any opened question.

## Gotchas

- A push with the app in the background or terminated goes to Notification Center and the tap uses `didReceive`
  (`NotificationService.swift:286-299`); the sheet then shows once the tab view exists. Not driven here (expected,
  unproved).
- `xcrun simctl push` needs a valid JSON file and the bundle id; without the permission nothing shows and the command
  still exits 0.
- A banner is on screen about 5 s: run `vt ui` in the same command as the push, or take the shot first.
- `vt ui` prints the Home tree under a sheet: read the lines after the sheet's title.
- The status text and the toggle read different sources (`authorizationStatus` and `contentUpdatesEnabled`): after
  "Allow" in (a) the toggle already shows on.
