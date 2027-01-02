# Guest onboarding

**List sharing is off** (`TTB/App/ListSharing.swift`), so the intro has no sharing page: welcome, example, value,
usage data, permissions, 20 percent each.

A first launch on a fresh device asks the 18+ question before anything else; "I am 18 or older" opens the
sign-in screen. "Continue as Guest" signs in
anonymously, then a five-step intro runs: welcome, example, value, usage data, permissions. The last
step needs the legal toggle, and "See Today's Questions" lands on Home. Every other feature starts
here. Proved end to end on 2026-10-15 (run `2026-10-15-005622-39fa`, iPhone 12, iOS 26.5, English)
and on 2026-10-21 (run `2026-10-21-140704-1396`, iOS 27.0, English, Back included). Re-driven
2026-11-12 (run `2026-11-12-180550-18bb`, iOS 27.0, English), sign-in form and legal links included.
Re-driven 2026-12-23 with the usage-data step (runs `2026-12-23-171255-5052` and `2026-12-23-173111-3308`,
iOS 27.0, English).

**Data class: writes staging (free).** The guest tap creates one anonymous Firebase Auth user and
the finish writes onboarding fields to `users/<uid>`. One disposable guest per run, on staging only
(see `../SKILL.md`, "Staging Firebase"). Record the uid in a `staging=` line in `run.txt`.

## Sub-features

- `age-gate` "TriQ is for people aged 18 and over" with `age-gate-adult-button` and
  `age-gate-under-age-button`. The second one asks "Are you under 18?" once more in an alert with Cancel; after that only "TriQ is for
  adults" and `age-gate-support-link` show, also after a relaunch. The answer is per device and per
  `AppConfig.legalVersion` (`ageGate.answer`, `ageGate.legalVersion` in the app's defaults). To answer again on the
  same device, uninstall the app.
- `login` the sign-in screen: "Welcome", "Username or email field", "Password field", an eye button
  ("Show password" `eye` / "Hide password" `eye.slash`), "Sign In", "Don't have an account?",
  "Continue as Guest". Only the eye has an identifier.
- `login-username` the first field takes an email or a username: a username goes through the callable
  `resolveUsername` first. An unknown name shows an alert (a `Sheet` named "Error") with "User not
  found." and an OK button; the server log shows `resolveusername` 404. An unknown email with a
  password shows "Wrong username, email or password." instead.
- `login-register` "Don't have an account?" pushes a Sign Up screen: `Heading` "Sign Up", `BackButton`,
  Username / Email / Password / Confirm password fields, two eye buttons, "Sign Up". The recipe does
  not use it (a run's account comes from the guest upgrade, see [Profile](./profile.md)); `BackButton`
  returns to the sign-in screen.
- `guest` "Continue as Guest" opens the intro at `Onboarding progress` = `20 percent`.
- `intro` the steps read `20`, `40`, `60`, `80` and `100 percent`. Three taps on
  `onboarding-continue-button` (label "Continue") reach `80 percent`, the usage-data step. A "Skip" button shows on all steps but the last (Skip jumps to the last step). From step 2
  a Button with label "Back" and identifier `chevron.left` goes one step back.
- `usage-data` step four, "Help improve TriQ". `onboarding-analytics-allow-button` ("Allow") gives consent, but
  only once the page stands still: every intro button is `[disabled]` while a page moves. `onboarding-analytics-not-now-button` ("Not now") is the other answer. Both go to
  the last step. Not now takes back an earlier Allow (#372) and leaves an earlier firm no alone.
- `usage-data-home` after Not now, Home shows the sheet "Share usage data?" once
  (`analytics-prompt-allow-button`, `analytics-prompt-decline-button` "No thanks"). Both lie above the place
  of the last intro button: a tap that lands there answers nothing. The sheet cannot be swiped
  away, it comes back after a relaunch until it is answered, and that answer is final.
- `permissions` the last step has one "Allow" button (Notifications). It is optional; a tap opens the system
  prompt. The recipe does not tap it. The app never asks for photo library access: both photo pickers work
  without it.
- `legal` `onboarding-continue-button` reads "See Today's Questions" and is `[disabled]` until the
  "Agree to the legal terms" button (`circle` → `checkmark.circle.fill`) is on. Next to it the text
  "By continuing, you agree to" with two `Link`s, "Terms of Service" and "Privacy Policy" (they open
  Safari; the recipe only reads them from the tree).
- `finish` "See Today's Questions" lands on Home: a greeting heading, "Today's Questions", the
  chip row `home-category-chip-*` and the tab bar.

## How to get to it (user POV)

- The first launch on a device with no session. There is no other entry point: a signed-in device
  never shows it again, so a new run needs a new device (`vt start`).

## Driving it with axe

Preconditions: a fresh run through `vt doctor` (exit 0, `appcheck:` line present). `vt ui` shows
`age-gate-adult-button`.

- `vt shot age-gate`, then `vt tap --id age-gate-adult-button`. Expect the sign-in screen.
- `vt shot login`. Sign-in form (optional, reads staging): `vt tap --label 'Username or email field'`,
  `axe type 'nobodyxyzq'`, `vt tap --label 'Show password'`, `vt tap --label 'Password field'`,
  `axe type 'milk1234'`, `vt tap --once --label 'Sign In' --element-type Button`. Expect the "Error" /
  "User not found." sheet in `vt ui`; `vt tap --label OK --element-type Button`. Then `vt tap
  --label "Don't have an account?"` shows Sign Up, `vt tap --id BackButton` returns.
- `vt tap --once --label 'Continue as Guest' --element-type Button`
  (`--once`: a second tap could create a second guest user).
- Expect `GenericElement | Onboarding progress | | 20 percent` and `onboarding-continue-button`.
  `vt shot onboarding-welcome`, `vt tree onboarding-welcome`.
- `vt tap --id onboarding-continue-button`: expect `40 percent` and the Back button. `vt tap --id
  chevron.left`: expect `20 percent`. This checks Back.
- Three times: `vt tap --id onboarding-continue-button`. Expect `80 percent`, "Help improve TriQ" and
  `onboarding-analytics-allow-button`.
- `vt tap --id onboarding-analytics-not-now-button` (the default answer; see "The usage-data answer" to
  test consent). Expect `100 percent`, one "Allow" button
  (do not tap), no "Skip", and `See Today's Questions … [disabled]`.
- `vt tap --label 'Agree to the legal terms' --element-type Button`. The button is now enabled.
  `vt shot onboarding-final-legal-on`.
- `vt tap --id onboarding-continue-button`. Wait about 8 s. After Not now the usage-data
  sheet covers Home: `vt tap --id analytics-prompt-decline-button`. Expect `Today's Questions`, at least
  one `question-card-home.today-<id>`, the `home-category-chip-*` buttons, and three `RadioButton`
  tabs. `vt shot home`, `vt tree home`.
- The guest uid: `xcrun simctl spawn <UDID> log show --last 15m --predicate 'process == "TTB"' | grep -oE 'users/[A-Za-z0-9]{20,}' | sort -u`.
  On 2026-11-12 this printed nothing (no `users/<uid>` line in the log): write `uid not in log` in the
  `staging=` line and name the account by its username once it has one. On 2026-12-23 it printed 3 uids for
  4 guests.
- Record: `feature=guest-onboarding entry=first-launch result=pass` and the `staging=` line with the uid.
- On the last step, read the legal links from `vt ui` (`Link | Terms of Service`, `Link | Privacy Policy`):
  do not tap them.

### The usage-data answer (consent changes only)

Proved on 2026-12-23 (run `2026-12-23-173111-3308`). The answer is per device, not per account. Read it,
never write it, after each step:
`xcrun simctl spawn <UDID> defaults read "$(xcrun simctl get_app_container <UDID> app.berke.can.kizildemir.ttb.staging data)/Library/Preferences/app.berke.can.kizildemir.ttb.staging" analytics.consent.v1`.
The Profile switch is `profile-analytics-toggle` (see [Profile](./profile.md)). Relaunch with
`xcrun simctl terminate <UDID> app.berke.can.kizildemir.ttb.staging`, then `vt launch`.

| Path on the usage-data step | Saved answer | Home sheet | Switch, also after a relaunch |
|---|---|---|---|
| Allow, Back (`chevron.left`), Not now | `granted`, `granted`, `undetermined` | yes; No thanks saves `denied` | 0 |
| Not now, never allowed | no key | yes; No thanks saves `denied` | 0 |
| Not now, `denied` from an earlier guest on this device | `denied` | no | 0 |
| Allow | `granted` | no | 1 |

- Profile cannot open while the sheet is up, so after Not now the saved answer and the sheet prove the
  withdrawal; the switch is read after No thanks.
- A fresh answer needs a fresh app: sign out in Profile ("Sign out anyway"), `xcrun simctl uninstall <UDID>
  app.berke.can.kizildemir.ttb.staging`, `vt install`, `vt launch`. Sign-out alone keeps the answer.
- Debug builds send no analytics, so this proves the answer, not what reaches PostHog.

## Gotchas

- Without the registered App Check token, the intro shows "Onboarding state could not be loaded. The
  intro flow will be shown again." (an alert with OK; the intro still runs) and the finish shows "Onboarding could not be completed. Please try again." (run
  `2026-10-15-004022-181b`). Check `vt doctor`'s `appcheck` line first.
- On 2026-10-15, with the token, the device log still showed one refused
  `Write at users/<uid> failed: Missing or insufficient permissions` near the guest sign-in; the
  onboarding completed. Reproduced in a third run; cause and fix are in #94 (two `ensureExists`
  calls race at sign-in). Seen again on 2026-10-21 (iOS 27.0). Expected until #94 is fixed; after
  the fix, its absence is the proof.
- `vt ui` also lists the elements of the screens a sheet or cover hides (2026-11-12: under the Trio
  disclosure cover, the New List sheet and the card cover it still printed the Home tree). Trust `vt shot` for what is on top.
- The greeting heading changes with the time of day ("Good night 🌙"); do not assert on it.
