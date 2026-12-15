---
name: where
description: Where were we? Read-only status report for Purrtine and TriQ — STATUS.md against GitHub (open PRs with CI, new issues, mismatches).
disable-model-invocation: true
---

# Where were we

A **read-only** status check. The owner runs `/where` to learn where each project stands
without asking. You read and report; every write (merge, edit, close, comment, push,
STATUS.md update) waits for a separate request from the owner.

## Scope

- Inside Purrtine, TriQ or one of their worktrees: check only that repo.
- Anywhere else, including the home repo `iOS Dev/` itself: check both projects, each with its own
  report.
  - Purrtine: `/Users/berkecankizildemir/iCloud Drive (Archive)/Documents/iOS Dev/Purrtine`
  - TriQ: `/Users/berkecankizildemir/iCloud Drive (Archive)/Documents/iOS Dev/TriQ`

Run each git or `gh` command alone, with the path quoted (`git -C "<path>" ...`,
`gh ... -R <owner/repo>`): the worktree guard refuses compound git commands.

## Steps per project

1. **Fetch**: `git -C "<path>" fetch --prune origin`. Note how many commits local `main` is
   behind `origin/main`.
2. **Read `STATUS.md` from `origin/main`** (`git -C "<path>" show origin/main:STATUS.md`), not the
   working tree, which may be behind. Note its "Last updated" date, its `## Focus`, its next steps
   and its owner waits. Open PRs come from GitHub only (step 3); the file has no list of them. No
   file on `origin/main`: say so in the report and use 7 days ago as the date.
3. **Open PRs**: `gh pr list -R <repo> --state open --json number,title,isDraft,mergeStateStatus,reviewDecision,headRefName`,
   then `gh pr checks <n> -R <repo>` for each. Give each PR its CI state (green, red, running,
   none) and what it waits for: CI, a review, a rebase, the owner, or nothing (ready to merge).
4. **Issues since the date**: `gh issue list -R <repo> --state all --search "updated:>=<date>" --json number,title,state,labels,updatedAt`.
   Mark each as new, closed or updated.
5. **Mismatches**: compare STATUS.md with steps 2-4. A mismatch is any of:
   - a PR that STATUS.md names as open or waiting and that is now merged or closed;
   - a "next step" whose issue is closed or whose PR merged;
   - a PR that STATUS.md calls green, ready or waiting that GitHub shows otherwise;
   - "Last updated" older than the newest commit on `origin/main`.

6. **Focus progress**: `## Focus` in STATUS.md names the goal the owner agreed on, its plan file, and
   its items (issue numbers). Check each item's state on GitHub (`gh issue view <n> --json state`,
   or its PR merged) and count done / total. No `## Focus` section: say "no focus set" and name the
   biggest open theme from the next steps, as a guess.

The check is done when every open PR, every issue from step 4 and every STATUS.md line has
a place in the report.

## Report

Start with one overview line per project: `Purrtine: animation polish, 2/7 — next #126 (Apple calendar view)`.
Then one short block per project, in plain words. Every PR or issue number goes with its title or
a one-line plain summary: `#125 (reload badges after a guest upgrade)`, never a bare number.

```
## TriQ — STATUS.md updated 2026-11-11, main 0 behind
Focus: animation polish, 2/7 done (plan: docs/stage2-polish-decisions.md)
- done: #124 (motion tokens), #125 (Home cards without glass)
- next: #126 (Apple calendar view)
Open PRs
- #128 (bump re2js in functions) — CI green, waits for the owner's merge
Issues since 2026-11-11
- #130 (new) crash on the share sheet
Mismatches
- STATUS.md names #125 (reload badges) as open; GitHub shows it merged
Next (from STATUS.md)
- ...
```

Write "none" under a heading that has nothing. End with one line per project that needs
an action from the owner, or "Nothing waits for you." A PR the project's "Safe merges" rule
(its `AGENTS.md`) covers is agent work: name it under "An agent merges", not as an owner action.
When owner actions remain, put them in one question the owner answers once, with every
server change a deploy would carry.
