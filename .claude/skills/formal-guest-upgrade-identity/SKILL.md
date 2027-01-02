---
name: formal-guest-upgrade-identity
description: Model-check who holds a username while a Guest becomes a permanent account (AuthModel.linkAnonymousAccount) or a new user signs up (AuthModel.signUp), with TLA+ and a replay against the real functions/usernameRegistry.js. Use when you change linkAnonymousAccount, signUp, deletePartiallyCreatedAccount, UsernameService claim/release, or claimUsername/releaseUsername in functions/usernameRegistry.js, or when a username looks taken by nobody, shown twice, or missing after an upgrade.
---

# formal-guest-upgrade-identity

**The promise.** A username belongs to exactly one account someone can use, and the profile
shows a username only while its account holds it; a Guest's upgrade attempt either finishes with the
account holding the chosen name, or leaves the Guest exactly as it was.

**The harm when it breaks.** A name gets stuck on an account nobody can sign in to, so nobody can
ever take it; or two people show the same name; or a person who just upgraded has no username.

Terms follow `GLOSSARY.md` (Guest, upgrade) and ADR 0012 (linking a Guest keeps the uid).

## Files

| File | What it is |
| --- | --- |
| `GuestUpgradeIdentity.tla` | The model. Each action names the code line it stands for. |
| `GuestUpgradeIdentity.cfg` | The rules TLC checks. |
| `view.mjs` | The words for the `/statechart` chart and report. |
| `replay-server.mjs` | Replays each bug path's server calls against the real `functions/usernameRegistry.js`, in memory. Needs only `node`. |
| `check.sh` | The one command: model check, compare with the known findings, server replay. |
| `charts/` | `chart.mmd`, `report.md`, `tlc.out` from the last `--save` run. |

## Run

Load the `/statechart` skill; it says where its script is and installs TLC and Java on first use.
Then, from the repo root:

```sh
STATECHART=<the /statechart script> .claude/skills/formal-guest-upgrade-identity/check.sh          # check
STATECHART=<the /statechart script> .claude/skills/formal-guest-upgrade-identity/check.sh --save   # also refresh charts/
```

A few seconds. Over 500 model states, so the chart draws only the bug paths. Exit 0: exactly the known findings break and every replay gives its expected result. Exit 1: something changed (read below).
Exit 2: the tools did not finish; TLC killed with exit 143 under machine load is a reason to run
again, not a result.

Read every result with `/statechart`: each broken rule is a numbered shortest path in plain words.
Show `charts/chart.mmd` as a mermaid block. The chart hides the "app is killed" arrows (each lands
where a "saving fails" or "answer lost" arrow already lands); the model still checks them.

## Rules

| Rule | Plain words | Now |
| --- | --- | --- |
| `NameStaysWithItsHolder` | A claim never takes a name from a permanent account that holds it. | holds |
| `NoOrphanAfterUpgrade` | A name on a Guest nobody can reach again (signed out) can be taken over by the next claim. | holds |
| `FailedUpgradeLeavesNoName` | An upgrade that did not finish leaves the Guest holding no name; after a kill between claim and link the name stays reclaimable. | holds |
| `ShownNameIsHeld` | A profile shows a name only while its account holds it. | holds |
| `FinishedUpgradeHasItsName` | An upgrade the app treats as finished leaves the account holding its name. | **breaks** (open finding A) |
| `LostNameIsRemembered` | A permanent account without a name is remembered, so the form can ask again. | **breaks** (open finding B) |
| `HeldNameIsShown` | A permanent account holds no name its profile does not show (reserved for nobody). | **breaks** (open finding C) |
| `LinkOnlyAGuest` | A retry never links again. | holds |
| `OneAccountPerForm` | The upgrade form never makes a second account. | holds |
| `FormCanBeLeft` | The form can be closed in every state. | holds |
| `NoOrphanAfterSignUp` | A failed sign-up never leaves its name on a deleted account for good. | holds |

## Open findings (2026-12-26, not repaired; the owner decides)

A. **Silent success without a name.** The app sleeps over 10 minutes between claim 1 and the link, someone
   takes the name, and both final claims then fail for a network reason. `finishLinkedAccount` returns true,
   so the form closes as a success. The account shows the placeholder; a name can be set in Edit Profile.
B. **The app forgets a missing name.** The "unfinished" marker is in memory only. After the app is killed
   past the link (with the name already lost), or when the link's answer is lost and the client releases the
   name, the account is permanent without a name and nothing asks again. Edit Profile still works. The lost
   link answer assumes Firebase keeps the local user anonymous; not proven.
C. **A late release reserves a name for nobody.** `releaseUsername` of an earlier attempt arrives after a
   later name was saved: it writes "Guest User" over the profile while the later name stays registered to the
   account, and no later claim frees it (replay). Server code. That a call really arrives this late is not proven.

`GuestUpgradeIdentity.cfg` holds only the passing rules, so `Scripts/formal.sh` stays green; `check.sh` adds A, B
and C from `KNOWN_FINDINGS`: it passes while they break. A green run does not mean they are fixed.

## Mutants

`mutants.sh` (needs only `TLA2TOOLS` and Java) shows each rule added on 2026-12-26 can fail, and that A, B
and C go away when their cause is taken out of a copy of the model.

## Findings (issue #151, fixed; the replay checks each fix on the real server code)

1. Answer lost on the first claim: the first claim is inside the client's do/catch, so `releaseUsername`
   runs; if the app is killed instead, `claimUsername` takes the name over from an anonymous holder whose
   claim is older than 10 minutes (Firebase Auth says the holder is anonymous) and resets its profile.
2. Profile read fails: the read is no longer `try?`; a failure stops before any claim. `releaseUsername`
   also puts the placeholder on a profile that still shows the released name.
3. Link succeeds, the rest fails: nothing is released after the link. The token refresh is logged, claim 2
   is tried twice; the account keeps the name it holds.
4. Sign-up claim answer lost: `signUp` releases the name before deleting the account; if that fails,
   `claimUsername` takes the name over from a holder whose Auth user is gone (a missing users document alone is not enough).

Residual (not modelled as a break): a Guest killed between claim and link keeps showing the chosen name
until someone reclaims it or the Guest tries again.

`replay-server.mjs` runs each path through the real `claimUsername` / `releaseUsername` and prints HOLDS.

## Coverage record

Sync commit: `9fc88b2` (2026-12-29: completed account deletion now drops only that account’s email-change request and notice; guest upgrade, account creation, and username claim/release are unchanged. Local model and server replay again matched the documented three findings. Earlier: 2026-12-29: the updated session notice does not alter account creation, guest linking, username claim, or release. The local guest-identity check matched its three known findings. Earlier: 2026-12-28: 3663077 changes only the text sign-in, sign-up, the guest upgrade and the password reset show about a failure; no step, retry or release of a name changed. Earlier: 7d50509 changes only the message `deleteAccount` shows, which the model does not cover. Before that: the model gained the upgrade form, Cancel, the retry of a lost name for the same account, the app sleeping before the link, a lost link answer and late releases; `UpgradedAccountKeepsItsName` was replaced by `FinishedUpgradeHasItsName` and `LostNameIsRemembered`. Signup steps are unchanged; `functions/usernameRegistry.js` is unchanged. Not modelled: two devices on one account, Edit Profile, guest favorites.) The covered files are listed in `covered.txt`. Move the sync commit only after you re-read every change to them since it.
