---------------------------- MODULE GuestUpgradeIdentity ----------------------------
(***************************************************************************)
(* A Guest becomes a permanent account, and who holds the username.        *)
(*                                                                         *)
(* One device user, one username N, and one other person.                  *)
(*   g  the Guest's uid. AuthModel.linkAnonymousAccount keeps it (ADR 0012) *)
(*   s  the uid AuthModel.signUp makes with createUser                     *)
(*   o  someone else, on another device, who also wants N                  *)
(*                                                                         *)
(* Every action is one indivisible step in the code:                       *)
(*   - a claimUsername / releaseUsername call is one Firestore transaction *)
(*     (functions/usernameRegistry.js), so it writes usernames/N and      *)
(*     users/<uid> together or not at all;                                 *)
(*   - the client's view of that call (answer arrived, or an error) is    *)
(*     part of the same step, with the "answer lost" case modelled as the *)
(*     server committing while the client takes the catch branch;         *)
(*   - an await in AuthModel is a point where the app can be killed.       *)
(* Line numbers are TTB/Models/AuthModel.swift at the sync commit.         *)
(***************************************************************************)

VARIABLES
  form,    \* the upgrade form (GuestUpgradeView) is on screen
  unfinished, \* AuthModel.unfinishedUpgradeUserID names g (memory only: gone when the app is killed)
  done,    \* history: the app has treated the upgrade as finished (form closed as a success)
  late,    \* a releaseUsername call the client gave up on: "none", "pending" (may still arrive),
           \* "superseded" (a later attempt has saved its name since)
  device,  \* who is signed in on this device: "g", "s" or "none"
  gAcct,   \* the Guest's Firebase Auth user: "anonymous", "permanent", or
           \* "abandoned" (an anonymous user signed out: nobody can sign in to it again)
  sAcct,   \* the sign-up user: "none" (not made yet), "permanent", "deleted"
  owner,   \* usernames/N .uid: "nobody", "g", "s", "o"
  gName,   \* users/g .username: "placeholder" (Guest User / User) or "N"
  sName,   \* users/s .username: "absent" (no document), "N"
  up,      \* linkAnonymousAccount step: "idle", "claim1", "link", "refresh", "claim2", "release", "retry"
           \* (the fixed code releases only before the link succeeded)
  prev,    \* previousProfile?.username read at :348: "placeholder" or "N". A failed read stops the upgrade.
  su,      \* signUp step: "idle", "claim", "release", "cleanup"
  oHeld    \* history: the other person has held N at some point

vars == <<device, gAcct, sAcct, owner, gName, sName, up, prev, su, oHeld, form, unfinished, done, late>>

Live(acct) == acct \in {"anonymous", "permanent"}

Init ==
  /\ device = "g"
  /\ gAcct = "anonymous"
  /\ sAcct = "none"
  /\ owner = "nobody"
  /\ gName = "placeholder"
  /\ sName = "absent"
  /\ up = "idle"
  /\ prev = "placeholder"
  /\ su = "idle"
  /\ oHeld = FALSE
  /\ form = FALSE
  /\ unfinished = FALSE
  /\ done = FALSE
  /\ late = "none"

\* claimUsername transaction (usernameRegistry.js): N is free or already the caller's.
FreeFor(uid) == owner \in {"nobody", uid}

\* The same transaction takes N over from an account nobody can sign in to: a deleted sign-up user, or a
\* Guest (anonymous, or signed out and so abandoned) whose claim is older than the grace period. The
\* grace period is modelled by "up = idle": no upgrade is in flight, so the claim is old or its flow
\* was killed. A permanent account is never reclaimable.
Reclaimable ==
  \/ owner = "s" /\ sAcct = "deleted"
  \/ owner = "g" /\ gAcct \in {"anonymous", "abandoned"} /\ up = "idle"

---------------------------------------------------------------------------
\* linkAnonymousAccount (AuthModel.swift:331), from GuestUpgradeView "Create account".

\* :348 profileSnapshot (try: a failed read ends the call before any claim), then the first claimUsername(isAnonymous: true).
\* Its success and failure are separate steps below; the tap itself only reads the profile.
GuestTapsCreateAccount ==
  /\ device = "g" /\ gAcct = "anonymous" /\ up = "idle" /\ su = "idle"
  /\ prev' = gName
  /\ up' = "claim1"
  /\ form
  /\ unfinished' = TRUE
  /\ UNCHANGED <<form, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, su>>

\* :350 claim 1 refused: N belongs to someone else (already-exists). Nothing written.
Claim1Taken ==
  /\ up = "claim1" /\ ~FreeFor("g")
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ UNCHANGED <<form, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* :350 claim 1 never reached the server (offline, App Check). Nothing written.
Claim1Fails ==
  /\ up = "claim1"
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ UNCHANGED <<form, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* :350 claim 1 commits and the answer arrives: go on to link.
Claim1Commits ==
  /\ up = "claim1" /\ FreeFor("g")
  /\ owner' = "g" /\ gName' = "N"
  /\ up' = "link"
  /\ late' = IF late = "pending" THEN "superseded" ELSE late
  /\ UNCHANGED <<form, unfinished, done, oHeld, device, gAcct, sAcct, sName, prev, su>>

\* :350 claim 1 commits but the client gets an error (timeout, lost answer).
\* The first claim is inside the do/catch now, so releaseUsername runs.
Claim1CommitsAnswerLost ==
  /\ up = "claim1" /\ FreeFor("g")
  /\ owner' = "g" /\ gName' = "N"
  /\ up' = "release"
  /\ late' = IF late = "pending" THEN "superseded" ELSE late
  /\ UNCHANGED <<form, unfinished, done, oHeld, device, gAcct, sAcct, sName, prev, su>>

\* :357 linkAccount succeeds: same uid, now permanent.
LinkSucceeds ==
  /\ up = "link"
  /\ gAcct' = "permanent"
  /\ up' = "refresh"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, sAcct, owner, gName, sName, prev, su>>

\* :357 linkAccount throws (email already in use, weak password, offline).
LinkFails ==
  /\ up = "link"
  /\ up' = "release"
  /\ unfinished' = FALSE
  /\ UNCHANGED <<form, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* :358 forceRefreshIDToken.
RefreshSucceeds ==
  /\ up = "refresh"
  /\ up' = "claim2"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* Logged only; claim 2 still runs. The account is permanent: nothing is released.
RefreshFails ==
  /\ up = "refresh"
  /\ up' = "claim2"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* :359 claim 2 (isAnonymous: false). Same uid, so N is still the caller's.
Claim2Succeeds ==
  /\ up = "claim2"  /\ FreeFor("g")
  /\ owner' = "g" /\ gName' = "N"
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ done' = TRUE
  /\ form' = FALSE
  /\ UNCHANGED <<late, oHeld, device, gAcct, sAcct, sName, prev, su>>

\* claim 2 throws (it may or may not have committed; both leave N with g). Logged, retried once
\* (a second failure looks the same); nothing is released on a permanent account.
Claim2Fails ==
  /\ up = "claim2"
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ done' = TRUE
  /\ form' = FALSE
  /\ UNCHANGED <<late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

\* releaseUsername lands (usernameRegistry.js). It deletes usernames/N when g holds it, and when the
\* profile still shows N and no restore name applies it puts the placeholder on it.
ReleaseLands ==
  /\ up = "release"
  /\ owner' = IF owner = "g" THEN "nobody" ELSE owner
  /\ gName' = "placeholder"
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ UNCHANGED <<form, done, late, oHeld, device, gAcct, sAcct, sName, prev, su>>

\* UsernameService.releaseUsername swallows every error (best effort, :103-107).
ReleaseFails ==
  /\ up = "release"
  /\ up' = "idle"
  /\ unfinished' = FALSE
  /\ late' = "pending"
  /\ UNCHANGED <<form, done, oHeld, device, gAcct, sAcct, owner, gName, sName, prev, su>>

---------------------------------------------------------------------------
\* The form, the retry of a lost name, and answers that come late.

OpenForm ==
  /\ device = "g" /\ gAcct = "anonymous" /\ ~form
  /\ form' = TRUE
  /\ UNCHANGED <<device, gAcct, sAcct, owner, gName, sName, up, prev, su, oHeld, unfinished, done, late>>

\* Cancel or swipe down: allowed at any moment, also while a call runs.
CancelForm ==
  /\ form
  /\ form' = FALSE
  /\ UNCHANGED <<device, gAcct, sAcct, owner, gName, sName, up, prev, su, oHeld, unfinished, done, late>>

\* The app sleeps between claim 1 and the link for longer than the grace period: the other person
\* may take the name from what is still a Guest.
TakenWhileSuspended ==
  /\ up = "link" /\ owner = "g" /\ gAcct = "anonymous"
  /\ owner' = "o" /\ oHeld' = TRUE /\ gName' = "placeholder"
  /\ UNCHANGED <<device, gAcct, sAcct, sName, up, prev, su, form, unfinished, done, late>>

\* The link commits on Firebase but the answer is lost: the client takes the catch branch and releases.
LinkCommitsAnswerLost ==
  /\ up = "link"
  /\ gAcct' = "permanent" /\ up' = "release"
  /\ UNCHANGED <<device, sAcct, owner, gName, sName, prev, su, oHeld, form, unfinished, done, late>>

\* claim 2 refused as taken: the form stays with the message, the app remembers the name is missing.
Claim2Taken ==
  /\ up = "claim2" /\ ~FreeFor("g")
  /\ up' = "idle"
  /\ UNCHANGED <<device, gAcct, sAcct, owner, gName, sName, prev, su, oHeld, form, unfinished, done, late>>

\* The second submit, with another name. From here N stands for that new name: free, or somebody's.
RetryTaps ==
  /\ form /\ unfinished /\ device = "g" /\ gAcct = "permanent" /\ up = "idle"
  /\ owner' \in {"nobody", "o"}
  /\ oHeld' = (owner' = "o")
  /\ gName' = "placeholder"
  /\ up' = "retry"
  /\ UNCHANGED <<device, gAcct, sAcct, sName, prev, su, form, unfinished, done, late>>

RetryCommits ==
  /\ up = "retry" /\ FreeFor("g")
  /\ owner' = "g" /\ gName' = "N" /\ up' = "idle"
  /\ unfinished' = FALSE /\ done' = TRUE /\ form' = FALSE
  /\ late' = IF late = "pending" THEN "superseded" ELSE late
  /\ UNCHANGED <<device, gAcct, sAcct, sName, prev, su, oHeld>>

\* Refused as taken, or never reached the server. The form stays.
RetryFails ==
  /\ up = "retry"
  /\ up' = "idle"
  /\ UNCHANGED <<device, gAcct, sAcct, owner, gName, sName, prev, su, oHeld, form, unfinished, done, late>>

RetryCommitsAnswerLost ==
  /\ up = "retry" /\ FreeFor("g")
  /\ owner' = "g" /\ gName' = "N" /\ up' = "idle"
  /\ late' = IF late = "pending" THEN "superseded" ELSE late
  /\ UNCHANGED <<device, gAcct, sAcct, sName, prev, su, oHeld, form, unfinished, done>>

\* The abandoned release reaches the server after a later attempt saved its name. When it released
\* that same name, the registry entry goes and the profile shows the placeholder.
LateReleaseSameName ==
  /\ late = "superseded" /\ up = "idle" /\ owner = "g"
  /\ owner' = "nobody" /\ gName' = "placeholder" /\ late' = "none"
  /\ UNCHANGED <<device, gAcct, sAcct, sName, up, prev, su, oHeld, form, unfinished, done>>

\* When it released an EARLIER name, the later name stays in the registry but releaseUsername still
\* writes the placeholder over the profile (restoreUsername "Guest User", usernameRegistry.js).
LateReleaseOtherName ==
  /\ late = "superseded" /\ up = "idle" /\ owner = "g"
  /\ gName' = "placeholder" /\ late' = "none"
  /\ UNCHANGED <<device, gAcct, sAcct, owner, sName, up, prev, su, oHeld, form, unfinished, done>>

---------------------------------------------------------------------------
\* signUp (AuthModel.swift:242), from the sign-in screen when nobody is signed in.

\* :275 createUser: a new permanent uid, signed in on the device.
SignUpCreatesUser ==
  /\ device = "none" /\ sAcct = "none" /\ su = "idle" /\ up = "idle"
  /\ sAcct' = "permanent" /\ device' = "s"
  /\ su' = "claim"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, gAcct, owner, gName, sName, up, prev>>

\* :277 claim succeeds: sign-up done.
SignUpClaimCommits ==
  /\ su = "claim" /\ FreeFor("s")
  /\ owner' = "s" /\ sName' = "N"
  /\ su' = "idle"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, gName, up, prev>>

\* :277 claim refused as taken, or never reached the server: release, then :283 cleans up.
SignUpClaimRefused ==
  /\ su = "claim"
  /\ su' = "release"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, up, prev>>

\* :277 claim commits but the client gets an error: release, then cleanup.
SignUpClaimCommitsAnswerLost ==
  /\ su = "claim" /\ FreeFor("s")
  /\ owner' = "s" /\ sName' = "N"
  /\ su' = "release"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, gName, up, prev>>

\* The release call lands while the sign-up user can still call the server.
SignUpReleases ==
  /\ su = "release"
  /\ owner' = IF owner = "s" THEN "nobody" ELSE owner
  /\ sName' = "absent"
  /\ su' = "cleanup"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, gName, up, prev>>

\* The release call fails (best effort): cleanup deletes the user and the name stays reclaimable.
SignUpReleaseFails ==
  /\ su = "release"
  /\ su' = "cleanup"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, up, prev>>

\* :283 deletePartiallyCreatedAccount -> LiveAuthUserDocumentManager.deleteUserAndAuth:
\* deletes users/s and the Auth user. It does not touch usernames/N.
SignUpCleanup ==
  /\ su = "cleanup"
  /\ sAcct' = "deleted" /\ sName' = "absent" /\ device' = "none"
  /\ su' = "idle"
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, gAcct, owner, gName, up, prev>>

---------------------------------------------------------------------------
\* Events outside the two flows.

\* The app is killed at an await. Server state stays as it is; the flow is gone.
AppKilled ==
  /\ (up # "idle" \/ su # "idle")
  /\ up' = "idle" /\ su' = "idle"
  /\ unfinished' = FALSE
  /\ form' = FALSE
  /\ UNCHANGED <<done, late, oHeld, device, gAcct, sAcct, owner, gName, sName, prev>>

\* ProfileModel.signOut (Auth.signOut). For a Guest the anonymous user is then out of reach.
SignOut ==
  /\ device \in {"g", "s"} /\ up = "idle" /\ su = "idle"
  /\ device' = "none"
  /\ gAcct' = IF device = "g" /\ gAcct = "anonymous" THEN "abandoned" ELSE gAcct
  /\ ~form
  /\ UNCHANGED <<form, unfinished, done, late, oHeld, sAcct, owner, gName, sName, up, prev, su>>

\* The other person claims N (their own claimUsername transaction).
\* A takeover also puts the placeholder on the old holder's profile when it still shows N.
SomeoneElseClaims ==
  /\ owner = "nobody" \/ Reclaimable
  /\ owner' = "o" /\ oHeld' = TRUE
  /\ gName' = IF owner = "g" THEN "placeholder" ELSE gName
  /\ sName' = IF owner = "s" THEN "absent" ELSE sName
  /\ UNCHANGED <<form, unfinished, done, late, device, gAcct, sAcct, up, prev, su>>

Work ==
  \/ GuestTapsCreateAccount \/ Claim1Taken \/ Claim1Fails \/ Claim1Commits
  \/ Claim1CommitsAnswerLost \/ LinkSucceeds \/ LinkFails \/ RefreshSucceeds
  \/ RefreshFails \/ Claim2Succeeds \/ Claim2Fails \/ ReleaseLands \/ ReleaseFails
  \/ SignUpCreatesUser \/ SignUpClaimCommits \/ SignUpClaimRefused
  \/ SignUpClaimCommitsAnswerLost \/ SignUpReleases \/ SignUpReleaseFails \/ SignUpCleanup
  \/ AppKilled \/ SignOut \/ SomeoneElseClaims
  \/ OpenForm \/ CancelForm \/ TakenWhileSuspended \/ LinkCommitsAnswerLost \/ Claim2Taken
  \/ RetryTaps \/ RetryCommits \/ RetryFails \/ RetryCommitsAnswerLost
  \/ LateReleaseSameName \/ LateReleaseOtherName

Done == ~ENABLED Work /\ UNCHANGED vars

Next == Work \/ Done

Spec == Init /\ [][Next]_vars

---------------------------------------------------------------------------
\* Rules.

TypeOK ==
  /\ device \in {"g", "s", "none"}
  /\ gAcct \in {"anonymous", "permanent", "abandoned"}
  /\ sAcct \in {"none", "permanent", "deleted"}
  /\ owner \in {"nobody", "g", "s", "o"}
  /\ gName \in {"placeholder", "N"}
  /\ sName \in {"absent", "N"}
  /\ up \in {"idle", "claim1", "link", "refresh", "claim2", "release", "retry"}
  /\ prev \in {"placeholder", "N"}
  /\ su \in {"idle", "claim", "release", "cleanup"}
  /\ oHeld \in BOOLEAN
  /\ form \in BOOLEAN /\ unfinished \in BOOLEAN /\ done \in BOOLEAN /\ late \in {"none", "pending", "superseded"}

\* 1. A claimed username never sits for good on an account nobody can sign in to: while its account is
\*    anonymous, abandoned or deleted, another person's claim can take it over (Reclaimable).
NoOrphanAfterUpgrade == (owner = "g" /\ gAcct = "abandoned") => (up # "idle" \/ Reclaimable)
NoOrphanAfterSignUp == (owner = "s" /\ sAcct # "permanent") => Reclaimable

\* 0. A username is held by one account at a time, and a claim never takes it from its holder
\*    (usernameRegistry.js:96). Nothing in the model releases the other person's name, so once
\*    they hold N they keep it. Holds at the sync commit; it is the rule the proof broke.
NameStaysWithItsHolder == oHeld => owner = "o"

\* 2. A profile shows a username only while its account holds that username.
\*    Broken, someone else can claim N and two people show the same name.
ShownNameIsHeld ==
  /\ (gName = "N" /\ Live(gAcct)) => owner = "g"
  /\ (sName = "N" /\ sAcct = "permanent") => owner = "s"

\* 3. When an upgrade has ended and the Guest is still a Guest, the Guest holds no username that
\*    someone could not take over: either it holds none and shows the placeholder, or (the app was
\*    killed between the claim and the link) the name is reclaimable.
FailedUpgradeLeavesNoName ==
  (up = "idle" /\ gAcct = "anonymous") => ((owner = "g") => Reclaimable)

\* 4. An upgrade the app treated as finished left the account holding its name.
FinishedUpgradeHasItsName == (done /\ up = "idle" /\ gAcct = "permanent") => owner = "g"

\* 5. An account that is permanent but has no name is remembered, so the form can ask again.
LostNameIsRemembered ==
  (device = "g" /\ up = "idle" /\ gAcct = "permanent" /\ owner # "g") => unfinished

\* 6. A permanent account holds no name its profile does not show: such a name is reserved for
\*    nobody, because the next claim frees only the name the profile shows.
HeldNameIsShown ==
  (up = "idle" /\ su = "idle" /\ owner = "g" /\ gAcct = "permanent") => gName = "N"

\* 7. Only a Guest is ever linked: a retry never links (or releases through that path) again.
LinkOnlyAGuest == up = "link" => gAcct = "anonymous"

\* 8. The form never makes a second account.
OneAccountPerForm == form => (device = "g" /\ sAcct = "none")

\* 9. The form can always be left.
FormCanBeLeft == form => ENABLED CancelForm

=============================================================================
