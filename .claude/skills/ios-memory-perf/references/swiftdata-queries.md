# Persistence & query cost (SwiftData)

The findings here have a distinctive property: they're usually invisible at launch and get worse every
week the app is installed. A screen that flatMaps every completion record is instant with 20 records and
unusable with 20,000 — and no measurement taken today will show that. **Reason about the growth shape,
not just the current number.**

## Symptom 1 — faulting a whole table to compute a subset

```swift
// Loads every task, faults every task's completions relationship,
// materializes all of them — on every body render — to produce one Int.
var weeklyCompletionCount: Int {
    allCareTasks
        .flatMap(\.completions)
        .filter { $0.completedAt >= startOfWeek }
        .count
}
```

**Fix:** count in the store. `fetchCount` materializes nothing:

```swift
@Environment(\.modelContext) private var modelContext

private var weeklyCompletionCount: Int {
    let calendar = Calendar.current
    guard let startOfWeek = calendar.dateInterval(of: .weekOfYear, for: .now)?.start else { return 0 }
    let descriptor = FetchDescriptor<CareTaskCompletion>(
        predicate: #Predicate { $0.completedAt >= startOfWeek }
    )
    return (try? modelContext.fetchCount(descriptor)) ?? 0
}
```

Drop the now-unused `@Query` when you do this — a leftover `@Query allCareTasks` keeps faulting the
table and re-invalidating the view for nothing.

## Symptom 2 — querying the parent to get at the children

If a screen is fundamentally a list of the *leaf* type, query the leaf type directly:

```swift
// Before: @Query allTasks, then allTasks.flatMap(\.completions), then hand-sort
//         on a background Task with a loading state.
// After:  the store does the sorting, nothing faults.
@Query(sort: \CareTaskCompletion.completedAt, order: .reverse)
private var completions: [CareTaskCompletion]
```

This usually deletes a whole view model, a loading state, and an async hop.

**Prove the result set is equivalent before you claim it is.** Going parent-first → leaf-first changes
what's included if orphaned children can exist. A `.cascade` delete rule on the parent's relationship
guarantees they can't, which makes the two queries identical — state that reasoning in the changelog
rather than asserting equivalence.

Use `FetchDescriptor` for the rest:

```swift
var descriptor = FetchDescriptor<CareTaskCompletion>(
    predicate: #Predicate { $0.task?.id == taskID },
    sortBy: [SortDescriptor(\.completedAt, order: .reverse)]
)
descriptor.fetchLimit = 50
descriptor.relationshipKeyPathsForPrefetching = [\.task, \.cats]   // avoids per-element faults
```

`relationshipKeyPathsForPrefetching` is the fix for the N+1 you get when a row displays
`completion.task.title` — without it, each row faults its parent individually.

## Symptom 3 — no index behind the fields your predicates and sorts use

Add indexes **after** the predicates land, so you're indexing what's actually queried:

```swift
#Index<CareTaskCompletion>([\.completedAt], [\.completedForDate])
#Index<CareTaskSchedule>([\.scheduledDate], [\.isActive])
#Index<CareTask>([\.status])
```

`#Index` requires a local (non-CloudKit) store. It's a lightweight schema change with no data
migration, so it's cheap to add — but it does nothing for filtering you still do in Swift. Predicate
first, index second.

## Symptom 4 — derived query results recomputed per render

Query results feeding several computed properties that each re-filter (`scopedCompletions` →
`filteredCompletions` → `presentationState`, where the last one filters again internally) is the
`derivation-cost.md` pattern with a persistence-shaped cost. Derive once at the top of `body` and reuse
across header, state switch, and list.

## Conventions worth keeping

- `@Query` only inside SwiftUI views. Services and view models fetch via `ModelContext` +
  `FetchDescriptor` — that's what makes them testable and keeps fetch policy out of the view layer.
- Explicit delete rules (`.cascade` / `.nullify`) on every relationship. They're correctness, and as
  above they're also what licenses the leaf-first query rewrite.
- A denormalized stored field (e.g. `nextDueDate` maintained on write) is the escape hatch when you need
  store-side sorting or indexing on something currently computed in Swift. It buys DB-side sort and
  index at the cost of write-path discipline — worth flagging as a considered option rather than doing
  silently.

## Verifying

Footprint helps only where you stopped faulting a large table. The more honest claim for this dimension
is usually structural: *"History and the weekly count no longer degrade as the completion table grows"* —
which you support by naming the removed per-render full-table scan, not by a before/after snapshot on a
near-empty store. If you want a real number, seed a realistic volume (thousands of records) and measure
that.
