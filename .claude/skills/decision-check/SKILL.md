---
name: decision-check
description: Skill-check a round of iOS design decisions, then launch the app and walk the user through each affected screen in plain words. Use at the end of a grilling, grill-with-docs, or architecture decision round, before the decisions are recorded, committed, or posted; or when the user asks what a decision changes in the app.
---

# Decision check

The user decides architecture and code questions but is not an iOS expert, and thinks visually.
After a decision round they must (a) get decisions that the Swift skills agree with, and (b) see,
screen by screen, what those decisions will change. Run this once per issue, at the end of its
question round — not per question.

## 1. List the decisions

Write every decision from the round as one line: issue, question, the chosen answer, and the
`path:line` it touches. Done when every answered question in the round has a line.

## 2. Skill-check them

Dispatch one `swift-reviewer` subagent (it must judge correctness, so do not pass a cheaper model).
Give it the decision list, the brief or plan file if one exists, and the repo's Swift skill routing
table (the "Swift skills are mandatory" table in the repo's `AGENTS.md`; a skill that exists only in
one repo is loaded only there). Ask for "OK" or "EDIT: exact replacement + skill rule" per decision
and per acceptance criterion, plus what the skills require that is missing. It must also list the
skills it loaded, with one line for each table row it skipped and why — show that list to the user
in step 4.

When a decision changes what a user sees (an alert, a button, a progress indicator, a sheet, copy),
also ask it to check that decision against the matching Apple Human Interface Guidelines page,
fetched with the `sosumi` MCP (`fetchAppleDocumentation`, path
`/design/human-interface-guidelines/<page>`, e.g. `alerts`, `progress-indicators`, `buttons`). It
quotes the HIG sentence behind each EDIT. If `sosumi` is not connected, say so; do not cite the HIG
from memory.

Spot-check any claim that changes behaviour before you use it (read the cited lines). Then sort each
EDIT:

- **Visible** — it changes what a user sees, the order of things, a default, a product call, or the
  scope. Put it to the user as a question with a recommendation and a small before/after preview.
- **Internal** — naming, isolation, `Sendable`, test shape, file layout. Apply it to the brief
  without a question, and list it in one line in step 4.

If a brief is already posted, write the edits as an addendum file rather than rewriting history.
Done when every EDIT is applied or answered.

## 3. Launch the app

If the repo has a verification skill (`.claude/skills/verify-*/`), launch, check and fill the app
through its Launch and Doctor sections instead of the steps below, then continue at "Take a
screenshot". Otherwise:

Build the latest default branch and open it on the repo's current-OS baseline simulator (read the
repo's `AGENTS.md`).
Use `xcodebuildmcp` (`session_show_defaults`, `session_set_defaults`,
`build_run_sim`), then bring the window forward: `open -a "Device Hub"` (Xcode 27 renamed Simulator to
Device Hub), and check `xcrun simctl list devices booted` for the right UDID.

Device Hub traps:

- `build_run_sim` can leave the app running with no visible window. The user must *see* it, so a
  screenshot alone is not proof.
- A black window titled "<device> – External Display" means the device's external display is on
  (`SimulatorExternalDisplay` under `DevicePreferences.<udid>` in `com.apple.iphonesimulator`).
  Export the prefs to the scratchpad as a backup, set it to 0, re-import, reopen.
- Quitting Device Hub shuts the device down, and reopening boots the *last used* device. Check
  `xcrun simctl list devices booted` after every reopen. If a wrong device came up, shut it down
  only if you booted it; boot the right device by UDID and pass that UDID to every call.
- Drive the simulator only through `xcodebuildmcp` or `simctl` — the user works on the same machine,
  so never script mouse clicks.

Take a screenshot to confirm the app is on the right device. If the screens the decisions touch are
empty, tell the user how to fill them (in Purrtine: More → Debug → Create sample data, then
Create overdue tasks). Done when the user can see the app.

## 4. Walk the screens

Write for someone who has never read the code. Short sentences, plain words, no type names unless
the user needs them to find something. Group by tab, in the order the user would tap:

```
### <Tab> → <screen or card>
- <thing on screen>: today it <does X>. After, it <does Y>. Why: <reason in one line>.
```

- Open every screenshot you describe (Read the image) and show the owner the screens the decisions change
  (`show-in-yazi`, `SendUserFile`), so they can decide UI and UX from the real screen. A sim-verifier report often
  covers only the accessibility tree, so its words about a screen can miss what the image shows.
- For a decision that changes how a screen looks, also render it with the `preview` skill: today's screen as
  "before" and, when the owner must choose between looks, a drafted "after" (its "Showing a proposed change").
- Say "it looks the same" when nothing visible changes, and give the reason the change still matters.
- Put changes nobody can see (reminder timing, speed, tests) under one heading, "You cannot see this".
- End with one line on what the skill check changed, one line naming the skills it loaded and
  skipped, then the next step.

Done when every decision from step 1 appears under a screen or under "You cannot see this".

## 5. Record only after the user's OK

Commit, post, or write the decisions only after the user confirms the walkthrough.
