---
name: install-on-phone
description: Install a Debug build of TriQ or Purrtine on the owner's iPhone 12 mini over Wi-Fi, then launch it. Use when the owner asks to put a build, branch or PR on their phone ("install it on my phone", "put it on my device"), or for a hand check on a real device.
---

# Install on the owner's phone

The phone is **Berk 12 Mini** (iPhone 12 mini, paired with this Mac, reached over Wi-Fi).
Both repos share `Scripts/xcb.sh`, so these steps are the same in TriQ and Purrtine.

| Repo | Project (`<Project>`) | Bundle ID |
|---|---|---|
| TriQ | `TTB` | `app.berke.can.kizildemir.ttb.staging` (Debug talks to staging, docs/adr/0014) |
| Purrtine | `Purrtine` | `com.berkecankizildemir.CatCareCalendar` |

## 1. Find the phone

`xcrun devicectl list devices` → take the UDID of the `Berk 12 Mini` row.
Done when that row says `available (paired)`. If it says `unavailable`, ask the owner to
unlock the phone and keep it on the same Wi-Fi as the Mac, then list again.

## 2. Get the owner's yes

Name the branch and the commit you will install, and wait for the owner's yes. A yes covers
this one install.

## 3. Build for the phone

From the worktree that holds the change:

```bash
Scripts/xcb.sh build -- -destination "id=<UDID>" -allowProvisioningUpdates
```

- TriQ only: a fresh worktree needs `TTB/Secrets.xcconfig`; copy it from
  `TTB/Secrets.xcconfig.template` first.
- The script takes the machine-wide build lock and also builds for its simulator; give it a
  10-minute timeout or run it in the background.

Done when the output has `BUILD SUCCEEDED` and
`~/Library/Caches/xcb/<Project>/DerivedData/Build/Products/Debug-iphoneos/<Project>.app`
has a modification time from this build (`stat -f "%Sm"`).

## 4. Install and launch

```bash
xcrun devicectl device install app --device <UDID> ~/Library/Caches/xcb/<Project>/DerivedData/Build/Products/Debug-iphoneos/<Project>.app
xcrun devicectl device process launch --terminate-existing --device <UDID> <Bundle ID>
```

Done when the launch prints `Launched application with <Bundle ID>`.

## 5. Firebase errors on the phone: App Check debug token

A Debug build uses the App Check **debug provider**. Each new install on a real device (after a
delete, or on a new device) gets a new debug token, and Firebase rejects every request until the
token is registered. In TriQ this shows as "Onboarding state could not be loaded" at launch.
An install over an existing app keeps its token.

When the app shows a Firebase load or save error:

1. Relaunch with the console in the background and read the token:
   `xcrun devicectl device process launch --terminate-existing --console --device <UDID> <Bundle ID> > <tmp>/console.log 2>&1`,
   then grep the log for `App Check debug token`.
2. Give the owner the token and these steps: Firebase Console → App Check → Apps → the iOS app →
   ⋮ → Manage debug tokens → Add, name `Berk 12 Mini`, paste the token.
3. After the owner says it is added, relaunch (step 4).

## 6. Hand off the test list

Tell the owner, in Turkish and in plain words, what to check on the phone: the PR's
"Not checked by hand" items, one line each. Ask for a result per item.
