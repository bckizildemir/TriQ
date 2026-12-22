---
name: session-lessons
description: End-of-session lessons list for Purrtine and TriQ — list what this session taught, propose where each lesson lives (global CLAUDE.md or project AGENTS.md, a rules file, a skill, memory), and write it after the owner says yes. Use when a task ends, before the final report, or when the owner asks for "dersler" / lessons learned.
---

# Session lessons

A **lesson** is something this session taught that the next session would not know by
looking: a measured gotcha, a mistake and its fix, a decision the owner made, a step that
wasted time. Code facts that `git log`, the code or `--help` already show are not lessons.

## 1. List the lessons

Go back over the whole session: corrections from the owner, failed commands, retries,
review findings, surprises in tools or the simulator. Write each lesson as one line: the current rule
and its reason, without dates or PR numbers (show that evidence to the owner in the list instead,
and write it to `~/.claude/LESSONS.md` with the lesson, as the rules there say).
Keep a lesson only if it would help most future sessions, not just this one. Merge two lines that say one thing.

Done when every correction and every failure in the session is either a lesson or named as
"one-off, no lesson". Zero lessons is a valid result — say so and stop.

## 2. Find each lesson's home

Read the target file before you propose. If a line there already says it, propose an edit of
that line, not a new one. If the lesson contradicts a line, propose the fix of that line.

| The lesson applies to | Home |
|---|---|
| Every project on this Mac | `~/.claude/CLAUDE.md` (keep it under 200 lines) |
| Purrtine and TriQ both | the home repo `~/iCloud Drive (Archive)/Documents/iOS Dev/AGENTS.md` (`CLAUDE.md` imports it, no copy), commit there |
| One repo, every task | that repo's `AGENTS.md` (no copy step; Claude Code only lines go in `CLAUDE.md` below the `@AGENTS.md` import) |
| One repo, one folder or file type | that repo's `.claude/rules/<topic>.md` with `paths:` |
| A repeatable workflow | the skill that runs it (`~/.claude/skills/<name>/SKILL.md`), or a new skill |
| Purrtine batch coordination | `docs/agents/coordinator.md` |
| The story behind a lesson (date, PR, what went wrong) | `~/.claude/LESSONS.md`, never a rule file |
| An owner preference for one project only | that repo's `AGENTS.md` (git-tracked, loads in every session; memory is per launch folder, so a session started elsewhere misses it) |

Repos: Purrtine = `~/iCloud Drive (Archive)/Documents/iOS Dev/Purrtine`, TriQ =
`~/iCloud Drive (Archive)/Documents/iOS Dev/TriQ` (Xcode project name `TTB`). A lesson can
apply to both repos: then the home repo file is its home, not two copies.

## 3. Ask the owner

The owner often reads on a phone. Write in Turkish, short, ELI5: what goes wrong without the
lesson, not Swift names. Use AskUserQuestion, one lesson per question (max 4 per call), with
options "Add (Recommended)" / "Change" / "Skip", and the proposed line plus its target file in
the preview. Write nothing before the answer.

## 4. Write and report

- Global files, memory and skills: edit in place.
- Repo files: work in a worktree, commit, push, open a PR; the owner merges. One PR per repo.
- Report: each lesson, where it went (path, PR link), and the lessons the owner skipped.

## 5. Update STATUS.md

Before the final report, update the project's `STATUS.md` at the repo root: last updated date,
`## Focus` (the goal the owner agreed on, its plan file, its items as issue numbers; `/where` counts them),
last session summary, next step, waits for the owner. Leave open PRs out: GitHub lists them (`/where` reads
them live), and a copy here goes stale the moment a PR opens or merges.
Commit it in the same PR as this session's work, or in a docs commit of its own. Done when
the date is today and no next step names a closed issue or a merged PR.
