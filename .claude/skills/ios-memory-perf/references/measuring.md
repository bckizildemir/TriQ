# Measuring, verifying, and reporting

## Memory: `vmmap` on the running process

```bash
PID=$(pgrep -f "MyApp.app/MyApp")     # the binary inside the bundle, not the bundle path
vmmap --summary $PID 2>/dev/null | grep -iE "physical footprint|footprint \(peak\)"
```

Two numbers come back and they answer different questions:

- **Physical footprint** — what the app is holding *right now*. This is the one to compare across a flow.
- **footprint (peak)** — the high-water mark since launch. Useful for spikes, but it never comes back
  down, so it silently carries whatever the earlier navigation did. A peak of 196 MB alongside a current
  footprint of 150 MB usually means an earlier screen was the expensive one.

**The Xcode memory gauge reads high** — the debugger and instrumentation are included. It's fine for
noticing a problem (a gauge jumping 196 → 262 MB opening a sheet is a real signal), but quote `vmmap` on
a normally-launched build for the numbers you report. Expect the gauge to sit somewhat above `vmmap`;
if they broadly agree, both are probably trustworthy.

### Measure the shape, not one snapshot

Most memory bugs are *growth per item*, so a single reading can't demonstrate the fix. Take a baseline
at a neutral screen, then read again after exercising the flow that grows:

| Claim | Strength |
|---|---|
| "89 MB on the grid" | weak — no comparison, no shape |
| "Footprint stays flat at ~89 MB while scrolling all cat cards; it previously climbed with each photo" | strong — states the shape and the old behavior |
| "Completion sheet with 4 cats: ~262 MB → ~150 MB" | strong — same flow, same input, both measured |

Always record the input size (4 cats, 30 rows). "262 MB with only *two* cats vs 150 MB with four" is a
much better result than the raw delta suggests, and you can only say it if you noted the inputs.

## CPU, hitches, and launch: Instruments

Footprint is blind to CPU work. If a batch removed redundant derivation passes, **memory will not
move** — say so, or the number reads as "no effect".

| Question | Template |
|---|---|
| Where is the time going? | **Time Profiler** |
| Are view bodies causing hitches? | **SwiftUI** (target: zero dropped frames scrolling) |
| Did cold start improve? | **App Launch** |
| Did the Save-button freeze go away? | **Hangs** |

For before/after numbers on a specific block rather than an impression, wrap it in `os_signpost` — the
big derivations and the launch path are the usual candidates.

## Traps that produce false confidence

**A green test run that skipped the tests.** Mixing a whole-target filter with specific test names can
silently drop the specific ones and still print `** TEST SUCCEEDED **`:

```bash
# The UI tests never ran. Exit code 0. No warning.
xcodebuild ... -only-testing:MyAppTests \
               -only-testing:MyAppUITests/CriticalFlowsUITests/testFoo test
```

Grep the log for the actual test names before claiming they ran. Run UI tests as their own invocation.

**Failures you assume are yours (or assume aren't).** Before calling a failure pre-existing, reproduce it
on a clean checkout of the base branch. And when you do that in a fresh worktree, remember that
**gitignored config is absent there** — a missing `GoogleService-Info.plist` makes an SDK abort at launch
and *every* UI test fail for a reason unrelated to the code. That red herring costs an hour if you don't
expect it.

**Time-dependent tests.** Fixtures scheduling "now + 2h" with no explicit time roll into tomorrow when
run late in the day. If you're validating a fix for a time-sensitive failure, run it *inside* the window
that broke it — "passes at 23:52, the exact window that failed before" is proof; "passes at 10:00" isn't.

**Two simulators at once.** On a 16 GB machine, booting two runtimes concurrently thrashes. Use
`-disable-concurrent-destination-testing` for multi-destination runs. Before you boot another simulator,
shut down one you booted yourself, by UDID; never shut down a simulator you did not boot (another session
may be using it), and never `shutdown all`.

## Per-batch verification gate

Before writing anything down, for each batch:

1. Build clean with **zero new warnings** (a perf refactor that adds warnings isn't done).
2. Full unit target green — this is the real regression guard for a behavior-preserving refactor.
3. Launch the app and confirm it comes up clean.
4. Re-measure the specific thing this batch was supposed to move.
5. Visually confirm the affected screens (screenshot or accessibility snapshot) — image and layout
   changes are easy to break invisibly.

Verify per batch, not once at the end. Batched verification is what lets you attribute a number to a
change.

## The plan document

For anything beyond a single fix, write the plan into the repo before building. It survives context
loss, gives the user a veto before work happens, and becomes the PR description.

```markdown
# App-Wide Performance Improvement Plan

## The lens
[the one-sentence framing, and the systemic root causes it revealed]

## Priority roadmap
### P0 — Do first (highest impact ÷ effort)
| # | Item | Impact | Effort |
|---|------|--------|--------|
| 1 | Downscale photos on save (image root cause) | ⭐⭐⭐ | M |

## Details
### P0.1 — <item>
**Where:** `File.swift:106`, duplicated in `Other.swift:344`
**Cost:** [concrete: what runs, how many times, how big]
**Fix:** [specific change]

## How we'll measure (per phase)
## Suggested sequencing
[batches, ordered so later items build on earlier ones]
```

Every finding gets `file:line` and a cost stated in numbers, not adjectives. "Recomputed ~45× per body
render" is actionable; "inefficient" is not.

## The changelog entry

One dated entry per batch, in the repo:

```markdown
# <Batch name> — YYYY-MM-DD

## Overview
[symptom, mechanism, why it cost what it cost]

## Changes
[per file, what changed and why]

### Left intentionally unchanged
[each with its reason]

## Impact
[measured numbers, and arithmetic labeled as arithmetic]

## Verification
[build, tests + count, measurements, and what you could NOT verify]

## Notes / follow-ups
```

The two sections people skip are the two that make it trustworthy: **left intentionally unchanged** (so a
reviewer can tell considered scope from an incomplete pass) and **what you could not verify** (so nobody
inherits a guess dressed as a measurement). If simulator input wasn't landing and you never drove the
sheet by hand, write that sentence.
