# Account sign-in, sign-out and sign-up validation

A permanent account signs out from Profile and signs back in on the sign-in screen with its username or its email. The
Sign Up screen creates a new account and shows an error alert for each bad input.
Status: partly proved 2026-12-02 (run `2026-12-02-104235-5ff5`): sign-out (no confirmation), sign-in by username, wrong password, sign-up empty / bad email / mismatch / taken name, successful sign-up of a second account. Not driven: sign-in by email, reserved names, weak password, guest sign-out. The sign-in form's unknown-name alert is proved in [Guest
onboarding](./guest-onboarding.md); the rest here is not.

**Live-data class: writes live.** Sign-in by username calls `resolveUsername` (read-only, App Check) and then Firebase
Auth; sign-in by email is Auth only. Sign Up creates an Auth user and calls `claimUsername`; when the server refuses
the name, the app deletes the new Auth user again (`AuthModel.swift:242-298`), so each refused Sign Up leaves a
short-lived Auth user (`live=` line each). Standing yes for live writes (`../SKILL.md`). The successful Sign Up is
driven in [List share receive](./list-share-receive.md), step 4 (account B); this file covers the error cases only.

## Sub-features

- `signout-account` Profile → "Sign Out" (`ProfileView.swift:480-499`; `ProfileModel.signOut`,
  `ProfileModel.swift:446`) signs out at once: **no confirmation dialog**. The root shows the sign-in screen
  (`Welcome`, "Username or email field", "Password field", "Sign In", "Don't have an account?", "Continue as Guest").
  The old user's `notificationDevices` document delete runs after Auth has already switched, so the rules probably
  refuse it (`NotificationService.swift:128-130`).
- `signout-guest` a guest's "Sign Out" (`GuestSettingsSectionView`, `ProfileView.swift:1171-1183`) also has **no
  warning**, although the guest cannot be recovered (the anonymous Auth user is lost; its `users/<uid>` stays on the
  server). The recipe never signs out a guest except as the very last step of a run, and prefers "Delete Account"
  ([Profile](./profile.md)).
- `signin-username` "Username or email field" with a name without "@" → `resolveUsername` → Firebase
  `signIn(withEmail:)` with the email it returned (`AuthModel.swift:219-240`). Success shows Home straight away (this
  uid finished onboarding before). An unknown name shows the alert "Error" / "User not found."
  (`auth.error.userNotFound`).
- `signin-email` a value with "@" skips `resolveUsername` and signs in with Auth only.
- `signin-wrong-password` the alert "Error" with the Firebase text, "The supplied auth credential is malformed or has
  expired." (seen 2026-11-12, profile.md) for a wrong password or an unknown email. OK closes it.
- `signin-placeholder-name` a reserved name (`Guest User`, `User`) → `resolveUsername` `invalid-argument` → "Enter a
  valid username." (`UsernameService.swift:20-24,126-127`; `usernameRegistry.js:65-69`): expected, unproved on screen.
- `password-popup` after a successful sign-in iOS can show "Save Password?"; axe cannot see it
  ([Profile](./profile.md), Gotchas). Dismiss "Not Now" by coordinate after a `vt shot`.
- `signup-validation` Sign Up (`RegistrationView.swift`; heading "Create Account", nav title "Sign Up", button "Sign
  Up"): empty field → "Please fill in all fields."; email without a valid shape → "Please enter a valid email
  address."; the two passwords differ → "Passwords do not match." (all client-side, `AuthModel.swift:242-261`, no
  server call).
- `signup-weak-password` a password under 6 characters: the app has an unused string "Password must be at least 6
  characters." (`auth.error.invalidPassword`, never thrown, `AuthModel.swift:64-77`); Firebase's own message shows
  instead (expected, unproved text). It happens at `createUser`, so no username is claimed.
- `signup-username-errors` after Auth creates the user, `claimUsername` can refuse: a taken name → "This username is
  already taken."; a name with "/" or a reserved or over-long (65+) name → "Enter a valid username." (the server
  message is mapped away: `UsernameService.swift:110-134`); other characters than Latin letters, digits, single
  spaces, ".", "_", "-" → "Enter a valid username." (`usernameRegistry.js:75-92`). After any of them the new Auth user
  is deleted and the screen stays on Sign Up.

## How to get to it (user POV)

- Profile → "Sign Out" → the sign-in screen → "Sign In", or "Don't have an account?" → Sign Up.

## Driving it with axe

Preconditions: the run's own account exists ([Profile](./profile.md), upgrade) with its credentials file; Home on
screen. Password fields: tap the eye ("Show password") **first**, then the field; take no shot or tree while it shows
(`../SKILL.md`, "A run's own account").

- Sign out: close covers, `vt tap --label Profile --element-type Button`, swipe up until "Sign Out" is above y = 735,
  `vt tap --once --label 'Sign Out' --element-type Button`. Expect `Welcome` and `Continue as Guest`, no alert. `vt
  shot signout`, `vt tree signout`.
- Sign in with the username: `vt tap --label 'Username or email field'`, `axe type '<username from the file>' --udid
  <UDID>`; `vt tap --label 'Show password'`; `vt tap --label 'Password field'`, `axe type '<password from the file>'
  --udid <UDID>`; read `vt ui` and check the password field's value equals the file's (an `axe type` can drop a
  letter). `vt tap --once --label 'Sign In' --element-type Button`. Wait ~5 s. If a "Save Password?" popup covers the
  screen (`vt shot after-signin`), tap "Not Now" by coordinate. Expect Home (`Today's Questions`, three tabs), not the
  intro. `vt shot signin-username`.
- Prove the account: Profile shows the username and email of the file and no guest card (`vt shot signin-profile`).
- Sign in with the email: sign out again, then the same steps with the email from the file in the first field. Expect
  Home and the same Profile.
- Wrong password: sign out, type the username and a wrong password (`wrongpass123`), `vt tap --once --label 'Sign
  In'`. Expect the alert "Error" with "The supplied auth credential is malformed or has expired." `vt shot
  signin-wrong`; `vt tap --label OK --element-type Button`.
- Reserved name (optional): username `User`, any password → alert "Enter a valid username." (expected, unproved);
  unknown name `nobodyxyzq` → "User not found.".
- Sign Up validation: sign out, `vt tap --label "Don't have an account?"`. With every field empty: `vt tap --once
  --label 'Sign Up' --element-type Button` → alert "Please fill in all fields." (OK). Fill all four fields with eyes
  open (use a throw-away password `Validpass1x` and a unique email `verifytriq-<run-id>-v1@example.com`): email
  `notanemail` → "Please enter a valid email address."; confirm password different → "Passwords do not match.";
  password `abc` with the same confirm → Firebase's weak-password text (record it); username of the run's account
  (taken) → "This username is already taken."; username `User` → "Enter a valid username."; username `bad/name` →
  "Enter a valid username." Each server refusal uses a new email (`-v2`, `-v3`, …): the Auth user it creates is
  deleted again. `vt shot signup-<case>` after each alert; OK closes it. `vt tap --id BackButton` returns to the
  sign-in screen.
- Server check (read-only): `gcloud logging read` (the count query of `../SKILL.md`, step 3) shows `claimusername`
  once per refused case that reached it and `resolveusername` 200 per username sign-in.
- Guest sign-out (last step of a run only, and only when the guest is not deleted instead): Profile → `Sign Out` →
  expect the sign-in screen at once and no warning. Record the guest's uid or `uid not in log` in `live=` (the owner
  cleans it).
- Record: `feature=account-sign-in entry=profile-sign-out username+email+wrong+signup-validation result=pass` and
  `live=` lines for each Sign Up attempt that reached `claimUsername` (email, deleted) and each sign-in.

## Gotchas

- Hidden-eye password field = dead taps (`profile.md`, Gotchas). Keep the eye open; if taps die, shut down and boot
  this run's device only, then `vt launch`.
- Both eyes on Sign Up share the label "Show password": tap them by coordinate (the centre of each frame in `vt ui`).
- The "Sign Up" title and button share a label: use `--element-type Button`.
- The Sign Up "Sign Up" button can sit under the keyboard: scroll the form or tap by coordinate above the keys.
- `resetPassword` exists in `AuthModel` but no screen calls it: there is no "Forgot password" path to drive.
- A refused Sign Up that fails to delete its Auth user leaves an orphan; the log of `deleteUserAndAuth` is not read
  here.

## Gotchas (run 2026-12-02-104235-5ff5)

- Sign-in and Sign Up fields keep their text between screens (Back and "Don't have an account?" do not clear them), and
  Backspace with `axe key-sequence` did not clear a field reliably (text got doubled). Clear by `vt revive`, then type fresh.
- Open the eyes by coordinate first (Sign In: 333,246 then fields; Sign Up: 333,315 and 333,363). Sign-in fields: tap
  (250,194) username, (220,243) password; tap blank space (195,120) to hide the keyboard before "Sign In".
- A refused Sign Up with a taken name shows "This username is already taken." (server log: `claimusername` 409).
