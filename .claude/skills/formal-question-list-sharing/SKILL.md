---
name: formal-question-list-sharing
description: TLA+ model check of question list sharing (share links, accept, disable, regenerate, revoke, leave, reply) in functions/questionListShares.js and the questionListShares rules in firestore.rules. Use when a change touches those callables, the share or recipient rules, or the order of share calls in QuestionListShareService.swift / SharedQuestionListViews.swift, or to see the owner's "share a list" flow as a chart.
---

# Formal check: question list sharing

A Shared Question List (GLOSSARY.md) is a snapshot an owner shares through a Share Link; Recipients
accept it, reply to it, and leave it; the owner disables, regenerates or revokes it. Each callable
runs on the server, and the server is the source of truth. Several callables are not one
transaction, so their steps can interleave with another person's. Tests run one call at a time and
do not reach those interleavings. This model does: TLC tries every order of the steps.

## What it checks

`QuestionListSharing.tla` models one owner, one share and the recipients in the config. Each action
is one indivisible step of the real code (a Firestore transaction, or one awaited read or write of a
callable that has no transaction); the comment on each action names its lines.

| Rule (INVARIANT) | The promise | Where it comes from |
|---|---|---|
| `DisabledLinkAdmitsNoOne` | No one gets in while the link is turned off. | GLOSSARY.md "Share Link" |
| `ReplacedLinkAdmitsNoOne` | No one gets in through a link the owner has regenerated away. | Regenerate Link exists to kill a link that reached the wrong person |
| `RevokedShareStaysClosed` | After a revoke, no recipient can read the shared list (snapshot and owner answers). | GLOSSARY.md "Revocation", ADR 0001, firestore.rules `isAcceptedShareRecipient` |
| `RecipientCapHolds` | Accepted recipients never exceed `recipientCap`. | GLOSSARY.md "Share Link" |
| `NoReplyAfterLeavingOrRevocation` | No reply lands for the owner from someone who removed the list or was revoked. | App copy on Remove Shared List: "The owner will no longer see future replies from you." |

QLS:n below means line n of `functions/questionListShares.js` at the sync commit.

Bounds: `QuestionListSharing.cfg` = owner + 2 recipients, one regenerate (`MaxCode = 2`),
`Cap = 1` so the cap can bind; about 25,000 states, about 15 s. `Chart.cfg` = one recipient, and
no exploring past a saved reply (`SmallChartBound`), for the chart.

## Known findings

None open. Two were found and fixed in #152 (both in `functions/questionListShares.js`):

1. `ReplacedLinkAdmitsNoOne`: `acceptQuestionListShare` found the share by `shareCode` outside its
   transaction and never re-compared the code, so a recipient could join through a link the owner
   had just regenerated. The transaction now re-checks `shareCode`.
2. `NoReplyAfterLeavingOrRevocation` (finding 4 of the question-list-sharing audit; the audit moved to the owner's private notes):
   `sendQuestionListShareReply` checked share and recipient status with plain reads, then wrote
   later. The write now runs in a transaction that re-reads both and throws if the recipient left
   or the share was revoked.

`replay/findings.replay.js` replays both former paths on the real callables, and asserts the fix holds (fake Firestore from
`functions/questionListShares.test.js`); `check.sh --replay` runs it.

## Run it

Load the `/statechart` skill first: it says where its script is on this machine, and how to read
its report. Then, from the repo root:

```sh
STATECHART=<statechart script> .claude/skills/formal-question-list-sharing/check.sh            # the check
STATECHART=<statechart script> .claude/skills/formal-question-list-sharing/check.sh --charts   # + redraw charts/
STATECHART=<statechart script> .claude/skills/formal-question-list-sharing/check.sh --replay   # + replay findings (needs functions/node_modules)
```

The first `/statechart` run installs TLC and Java with mise and needs the network.

Exit codes: 0 only the known findings break; 1 a new rule breaks; 3 a line the model relies on is
gone from the code; 4 a known finding no longer breaks; 2 the tool could not run. Read every result
with `/statechart`: the report gives each break as its shortest path of steps.

`charts/chart.mmd` is the owner's "share a list" flow (one recipient), with the bug paths marked;
`charts/report.md` is its report. The chart hides some arrows; `view.ts` lists them.

## Tell a real bug from a modelling error

On a new break, replay the path against the code, one action per step, in the order the report
gives: as a test in the style of `replay/findings.replay.js` (hook the fake db between two awaits).
If the code does not do what the step says, the model is wrong: fix the action, not the rule. Never
weaken a rule to make it pass.

## Keep it in step with the code

Coverage (each action's comment gives the lines):

- `functions/questionListShares.js`: `createQuestionListShare`, `previewQuestionListShare`,
  `acceptQuestionListShare`, `disableQuestionListShare`, `regenerateQuestionListShareLink`,
  `revokeQuestionListShare` / `revokeShareRef`, `leaveQuestionListShare`,
  `sendQuestionListShareReply`, `markQuestionListShareReplySeen`, `shareIsClaimable`.
- `firestore.rules`: `match /questionListShares/{shareId}` read rule (`isAcceptedShareRecipient`).
- `TTB/Views/Main/SharedQuestionListViews.swift`: the order preview -> Accept, and that Remove
  Shared List stays enabled while Send Answers is in flight.

Sync commit: `f230ed3` (2026-12-26, report-screens: the share callables in `QuestionListShareService.swift` now put the app's own text on the server's deletion block; the calls, their order and their outcomes are unchanged, and `functions/questionListShares.js` is unchanged. Earlier, release/1.0: `SharedQuestionListViews` now hides questions of a blocked person in the comparison list, display only. Preview → Accept, Send Answers and Remove Shared List are unchanged. Previous review, `132513c`, 2026-12-25; re-read the joined pre-release changes: share writes first check that the account is live, the revoke and create writes are transactions now, preview and accept also refuse a blocked reader, a list-delete retry also sweeps the recipients of a revoked share. Refusals only remove transitions; share write, recipient read and batch still run in that order. Previous review, 2026-12-23; #359 adds only row presentation for the existing answers-included flag. Preview → Accept and Remove Shared List during Send Answers are unchanged. Previous review, 2026-12-20: re-read #260, #268, #270, #303, #310 and #332 against the model: `previewQuestionListShare` became read only and returns preview questions, the default name became "TriQ user", the Swift views gained analytics and lost a dead view; no modelled step changed. Line numbers QLS:n in the model comments are from the first sync `37303d7`, 2026-11-12, and may be a few lines off; the anchors in `check.sh` are the exact check). The covered files are listed in `covered.txt`.

`check.sh` fails with exit 3 when a line the model stands on is gone (`anchor` lines in the script),
and prints a NOTE when a covered file changed since the sync commit. Then: re-read the changed
code, change the actions to match (one action per transaction or per awaited write), update the
anchors, run, and move the sync commit forward only after you confirm the model describes the code
at the new commit. When a fix lands for a known finding, the run exits 4: confirm, remove the rule
from `KNOWN` in `check.sh` and its test from `replay/`, and move it out of "Known findings".

## Left out

- The answer snapshot itself: no callable after `createQuestionListShare` writes `questionIds` or
  `ownerAnswerSnapshots` (read the code); the model has no list edits.
- "Recipients do not see other recipients": a static property of the rules and of what the share
  document holds, covered by `functions/firestoreRulesStatic.test.js` and the rules emulator tests,
  not an interleaving.
- The client: `SharedQuestionListStore` listeners, caches and stale screens; App Check and quotas;
  `revokeSharesForSourceList` (list deletion and retries of unfinished recipient batches); the owner name
  refresh write in preview; more than one share; more than one regenerate.
- A Firestore transaction is treated as atomic and serializable, as Firestore promises.
