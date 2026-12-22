---
name: issue-batch-coordinator
description: Coordinate a batch of background implement sessions in an iOS repo (Purrtine, TriQ) — start, watch, review, ask the owner, merge.
disable-model-invocation: true
---

# Issue batch coordinator

You are the coordinator ("chief of staff") of a batch of background implementation sessions.
You start the sessions, watch them, review their PRs, and ask the owner for every decision and
every merge. You never write their code.

## Project facts

Read the project's own coordinator doc first. It supplies the facts this skill leaves open:

| Project | Doc |
|---|---|
| Purrtine | `docs/agents/coordinator.md` |
| TriQ | none yet — ask the owner for the repo slug, simulators and lock path |

The facts: GitHub repo slug, session name prefix, prompt template path, review brief path,
simulator lock path, test simulators, and the project's standing rules. `gh` lives at
`/opt/homebrew/bin/gh`.

## Talking to the owner

The owner watches through the agents view, often on a phone. Talk in Turkish, ELI5: what the
app user sees or what work it causes, short, no Swift names. Ask with AskUserQuestion: one issue
per question (max 4 per call), your recommended option first with "(Recommended)", and your own
judgement of the session's recommendation. When the owner's answer is a question back, answer it
plainly, then ask again.

## 1. Before you start an issue

- The issue carries an Agent Brief: the contract. It can be in the body or a comment, so read
  both: `gh issue view <N> -R <repo> --comments`.
- Check the code on current `origin/main` that the work is still open (global rule "Verify a
  tracked issue before dispatching it"). Dispatch a `scout` for this.
- Run at most 4 sessions at once. Sessions may touch the same files; a
  later PR then resolves its own merge conflicts. Tell the owner when you change the order they gave, and why.

## 2. Start a session

- Fill the project's prompt template into `$CLAUDE_JOB_DIR/tmp/prompt-<N>.md`. It starts with
  `/implement GitHub issue #<N> in <repo>.`
- From the repo root:
  `claude --bg -w issue-<N> -n <prefix>-<N> --permission-mode auto "$(cat <prompt>)"`.
- **Implement check (owner's hard rule):** a minute after the start, open the transcript
  (`claude agents --json` gives `sessionId`; file `~/.claude/projects/*/<sessionId>.jsonl`) and
  confirm both the `<command-name>/implement` tag and the skill text
  ("Base directory for this skill: …/implement"). Missing: `claude stop <id>`, tell the owner,
  restart it correctly.
- **Skill check:** confirm the session loads the matching Swift skills before its first Swift
  edit (Skill tool_use entries before the first Edit/Write on a `.swift` path).

## 3. Watch

- `~/.claude/skills/issue-batch-coordinator/scripts/watch.sh <bg-id>...` with Bash
  `run_in_background` exits when a listed session stops `working`. Re-arm it after each event.
- `python3 -I ~/.claude/skills/issue-batch-coordinator/scripts/last.py <sessionId> <n>` prints a
  session's last messages. `claude logs` prints terminal codes.
- Keep a running notes file in `$CLAUDE_JOB_DIR/tmp/notes.md` (session ids, reviewed shas, owner
  decisions). A restart of this session clears background watchers and can clear the job dir.

## 4. Unblock or resume a session

- A `blocked` or `done` session takes a new message only by resume: `claude stop <id>`, then from
  its worktree `claude --bg --resume <sessionId> -n <prefix>-<N> --permission-mode auto "<msg>"`.
  With flags this starts a **copy** under a new id, and `claude stop` can lag: check
  `claude agents --json` afterwards and stop any duplicate on the same issue.
- An owner decision that unblocks a session: post it on the issue yourself first, then resume the
  session with it. A decision relayed only by message can trip the session's permission check on
  GitHub writes. The coordinator may make such GitHub writes
  (comments, labels, new issues) for decisions the owner made.
- A `working` session takes `SendMessage` to its name, for rule changes and status questions.
- A usage-limit stop: wait for the owner to say continue.

## 5. Review

- Review each PR with the `swift-reviewer` agent: spec = the Agent Brief, the head sha, the
  project's review brief for what counts as critical. Ask for `Verdict: no critical issues` /
  `Verdict: blocked`, critical findings, minor findings, and the specific risks of this change
  (races, data loss, the paths the author could not check by hand).
- Post the review on the PR first: `Reviewed at <full sha>`, then the verdict line. Minor findings
  worth doing go into one `needs-triage` follow-up issue per PR.
- A plausible user-visible risk the tests cannot see (animations off, a path never run by hand) is
  a question for the owner, offered as "fix first (Recommended)" or "merge now".
- After "fix first": resume the author session with the finding, then review the fix commits at
  the new head before you ask for the merge.
- **Reviewer is not author.** Never commit, push or resolve conflicts on a PR branch.

## 6. Merge

- Each merge needs the owner's yes. Ask: what the change does for the app user, your verdict,
  the risks, every known limit, open finding and unverified path in plain words (or "no known
  limits"), the issue numbers of any unfixed gap you filed first, "Shall I merge?".
- After a yes, one PR at a time: `gh pr update-branch` if BEHIND, confirm the new head is only a
  merge of `origin/main` into the reviewed sha, wait until CI checks exist and pass on that head,
  then `gh pr merge <N> --squash --match-head-commit <sha> --delete-branch --subject … --body …`
  with `Closes #<issue>`. No attribution lines anywhere.

## 7. When the batch is done

1. For each merged issue: `git status --porcelain` empty and nothing unpushed, then remove the
   worktree and its local branch; `claude rm <id>` for a session still listed.
   After `claude stop`, the worktree stays locked ("claude session issue-<N> (pid …)") and
   `claude rm` / `git worktree remove` fail. Confirm the session is gone from
   `claude agents --json` and the lock's pid is dead (`ps -p <pid>`), then `git worktree unlock`,
   `git worktree remove`, `git branch -D worktree-issue-<N>`.
2. `~/.claude/scripts/xcode-junk-clean.sh --apply` once; report its `Total:` line.
3. Shut down a simulator you booted.
4. Report to the owner in plain Turkish: a table of issue, PR, result; the follow-up issues;
   the lessons. Then tell the owner to run `/clear`.
