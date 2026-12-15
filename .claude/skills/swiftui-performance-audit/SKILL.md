---
name: swiftui-performance-audit
description: Code-review-only SwiftUI performance audit for when no measurement is possible — reads view bodies, update scope, identity, and layout from source. Use when asked to review SwiftUI code for performance without a trace or a reported symptom. For a reported symptom (slow screen, hitch, memory spike, slow launch), use ios-memory-perf instead.
---

# SwiftUI Performance Audit

Code-only review: read the SwiftUI source and find performance problems from view bodies, update scope, identity, and layout. If the code review is inconclusive or the user reports a measured symptom, switch to the `ios-memory-perf` skill.

## 1. Scope

Get the target view or feature code. If it is not available, ask for the smallest useful slice: target view, data flow (`@State`, `@Binding`, environment dependencies, observable models), and deployment target.

## 2. What to look for

- Invalidation storms from broad observation or environment reads.
- Unstable identity in lists and `ForEach`.
- Heavy derived work in `body` or view builders.
- Layout thrash from complex hierarchies, `GeometryReader`, or preference chains.
- Large image decode or resize work on the main thread.
- Animation or transition work applied too broadly.

Use `references/code-smells.md` for the detailed smell catalog, Observation-specific fan-out guidance, and fix examples.

## 3. Findings and remediation

Prioritize by impact, not by how easy a problem is to explain. Mark each finding as a code-level suspicion, since no trace backs it. For each, give the likely root cause with a code reference and a targeted fix:

- Narrow state scope and reduce broad observation fan-out.
- Stabilize identities for `ForEach` and lists.
- Move heavy work out of `body` into derived state updated from inputs, model-layer precomputation, memoized helpers, or background preprocessing. Use `@State` only for view-owned state, not as an ad hoc cache for arbitrary computation.
- Use `equatable()` only when equality is cheaper than recomputing the subtree and the inputs are truly value-semantic.
- Downsample images before rendering.
- Reduce layout complexity or use fixed sizing where possible.

## 4. Output

Provide the top issues (ordered by impact) and proposed fixes with estimated effort. Format the audit with `references/report-template.md`.

## References

- Common code smells and remediation patterns: `references/code-smells.md`
- Audit output template: `references/report-template.md`
- Understanding and improving SwiftUI performance: `references/understanding-improving-swiftui-performance.md`
- Demystify SwiftUI performance (WWDC23): `references/demystify-swiftui-performance-wwdc23.md`
