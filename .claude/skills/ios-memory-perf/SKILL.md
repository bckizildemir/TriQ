---
name: ios-memory-perf
description: Diagnose and fix memory and performance problems in iOS/SwiftUI apps with a measure-first, find-the-root-cause-then-widen methodology — image decode memory, recompute-in-`body` derivations, SwiftData query cost, launch and main-actor hygiene. Use this whenever someone reports an iOS app spiking memory, climbing its footprint while scrolling, getting jetsam-killed, hitching or dropping frames, hanging on a button tap, launching slowly, or getting slower as its data grows; and whenever they ask for a performance audit, a perf pass, profiling help, or why a particular SwiftUI screen feels slow. Also use when reviewing image loading (`AsyncImage`, thumbnails, avatars, photo save paths), expensive computed properties read from `body`, or `@Query`/`FetchDescriptor` usage for cost — even when the request is framed as a code review rather than a performance question.
---

# iOS memory & performance pass

## The lens

Almost every real iOS performance bug reduces to one sentence:

> **Expensive work is being done repeatedly, when it should be done once — at the right size, at the right time.**

Hold that sentence up to every finding. It keeps you from mistaking a symptom for a cause. A memory
spike when opening a photo-heavy sheet *looks* like an image problem, but the actual defect is that a
full-resolution bitmap is decoded on every render to fill a 40×40 circle. Fix the *shape* — decode
once, downsampled, cached — and the same fix pays out everywhere the shape recurs.

That last part is what separates a perf pass from a patch. Once you've traced one symptom to its root
cause, the highest-value next move is not to ship the fix — it's to search the rest of the app for the
same shape. In practice one reported spike usually surfaces a dozen sibling sites.

## Phase 0 — Get a number before you touch anything

Do not start editing. An unmeasured optimization is a guess, and half of them make things worse.

```bash
PID=$(pgrep -f "MyApp.app/MyApp")
vmmap --summary $PID 2>/dev/null | grep -iE "physical footprint|footprint \(peak\)"
```

Reproduce the reported flow and capture footprint **before**, **during**, and **after**. Then choose
the right instrument for the class of problem — memory shows up in footprint, CPU does not.
`references/measuring.md` has the full measurement playbook, the traps that produce false greens, and
what each Instruments template is actually good for. Read it before you report any number.

One distinction to internalize now: **a single snapshot answers "how much", a series answers "what
shape"**. "Footprint stays flat at ~89 MB while scrolling the whole grid" is a much stronger claim
than "89 MB", because the bug being fixed was *growth per item*, not the absolute value.

## The two root causes that explain most findings

When you audit a SwiftUI + SwiftData app, expect the high-severity findings to collapse into two
systemic causes. Naming them explicitly is useful: it turns twenty scattered findings into two
decisions, and it tells you which fixes multiply.

**A — Produced or stored at the wrong size.** If photos are saved at their original pixel dimensions,
every downstream read is expensive *by construction*. Fixing the display side alone leaves the source
defect in place. Fixing the source makes every future read cheap for free.

**B — Recompute-in-`body`.** Expensive derived data (relationship faults, `Calendar` math, filter +
sort + group passes) living in computed properties that `body` reads directly, so it re-runs dozens of
times per render. This gets amplified when several tabs stay mounted and all observe the same
`@Query` — one edit re-derives all of them at once.

Fixing A shrinks the cost of everything image-related. Fixing B removes the bulk of redundant CPU work.

## Workflow

**1. Reproduce and measure.** Phase 0. Get the symptom under a number you can re-run later.

**2. Trace to root cause.** Follow the expensive work to where it's *produced*, not just where it's
consumed. Ask: how big is this, how many times does it happen, and on which thread? For images, do the
arithmetic before writing code — a decoded bitmap costs `width × height × 4` bytes regardless of its
file size, so a 1 MB JPEG at 3024×4032 is ~48 MB resident. That number, compared against the ~57 KB a
120px thumbnail needs, sizes the win in thirty seconds.

**3. Widen the search.** Audit for the same shape across five dimensions — image pipeline, persistence
and queries, SwiftUI rendering and derivation, concurrency and launch, background services and
hotspots. Cite `file:line` for every finding, with its cost stated in concrete terms ("re-derives the
full month map ~45× per body render"), not adjectives.

**4. Write a prioritized plan, then batch it.** Rank by impact ÷ effort into P0/P1/P2/P3, then sequence
into coherent batches where later items build on earlier ones (fix the data snapshot before the three
things that consume it). Keep the plan as a file in the repo — it survives context loss, lets the user
veto items before you build them, and becomes the PR description. `references/measuring.md` has the
plan and changelog formats.

**5. Execute one batch at a time, verifying each.** Per batch: build with **zero new warnings**, full
unit suite green, and a fresh measurement of the thing the batch was supposed to move. Then write a
dated changelog entry with before/after numbers, and — just as important — what you deliberately left
alone and why. Do not stack five batches and verify at the end; you lose the attribution that makes
the numbers meaningful.

## Audit dimensions

Read the reference for whichever dimension you're working in. Each contains the diagnosis pattern, the
fix with working code, and the mistakes that look like fixes but aren't.

| Dimension | Read | Typical findings |
|---|---|---|
| Image pipeline | `references/image-memory.md` | Full-res decode for thumbnails; save paths that only lower JPEG quality without resizing; duplicated compress helpers; encode → decode → re-encode round trips |
| Derivation cost | `references/derivation-cost.md` | Computed properties read from `body`; sort comparators recomputing keys per comparison; N filter passes for N counts; duplicate `onChange` handlers double-firing |
| Persistence & queries | `references/swiftdata-queries.md` | `flatMap`-ing a whole relationship to count a subset; filtering in Swift what a `#Predicate` should filter in the store; missing `#Index`; costs that grow monotonically with history |
| Concurrency & launch | `references/launch-and-hygiene.md` | Decode/encode/write on the main actor; redundant `MainActor.run`; SDK bring-up on the launch critical path; unbounded notification/resync storms |
| Measurement & reporting | `references/measuring.md` | How to measure each class, what footprint won't show, false greens, plan/changelog format |

## Report honestly — it's the part that makes this trustworthy

Performance work is unusually easy to overstate, because the code change *looks* right and the build is
green. Three habits keep you honest:

**Separate measured from reasoned.** "Peak per thumbnail drops from ~48 MB to ~57 KB" is arithmetic —
say so. "Footprint stayed flat at 89 MB across the full grid scroll" is a measurement — say that too.
If you couldn't drive the UI to confirm a flow (simulator input not landing, no tap automation in the
current tool profile), state plainly which claims are verified and which still need a pass. A reader
who later discovers an unlabeled guess stops trusting the whole document.

**Distrust green.** Test runners can report success for work they silently skipped — mixing a
whole-target `-only-testing:` filter with specific UI tests will drop the UI tests and still print
`** TEST SUCCEEDED **`. Grep the log for the actual test names before you claim they ran. Likewise, if
tests fail, confirm against a clean checkout of the base branch before calling them pre-existing.

**Keep an explicit left-alone list.** A full-screen photo viewer legitimately wants full resolution;
user-added proof photos capped at five aren't the spike. Writing down what you chose *not* to change,
with the reason, is how a reviewer tells a considered scope from an incomplete one — and it stops the
next person from "finishing" your migration by breaking something on purpose.

## Deferring is a valid outcome

Some findings are real but don't belong in a perf pass — a strict-concurrency migration that cascades
across the codebase for zero measured gain, or dead-looking stored data whose removal is a product
decision. Document these as deferred with the reason and what decision would unblock them. A perf PR
that stays scoped to performance is reviewable; one that also migrates your concurrency model is not.
