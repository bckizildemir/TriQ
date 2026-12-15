# Derivation cost — recompute-in-`body`

The CPU counterpart to image memory. It doesn't show up in footprint at all, which is exactly why it
survives so long: the app "isn't leaking", it just hitches.

## The shape

A computed property that does real work — faults SwiftData relationships, does `Calendar` component
math, filters/sorts/groups a collection — read directly from `body`. SwiftUI evaluates `body` freely and
often, so the work runs on every evaluation, including ones triggered by state that has nothing to do
with it (a sheet toggle, a keystroke, an unrelated tab's edit).

Three amplifiers turn "a bit wasteful" into visible hitching:

1. **Read more than once per `body`.** `if sections.isEmpty { ... } else { List(sections) }` is two full
   derivations for one render.
2. **Read once per child.** A calendar grid calling `tasksForDate(date)` per cell, where each call
   rebuilds the whole month map, is ~42 full rebuilds — plus a few more for the header and detail panel.
3. **Several mounted tabs observing the same `@Query`.** One task edit re-derives Home, Tasks, and the
   assistant simultaneously.

## Fix 1 — Decorate once, then filter/sort/group over plain values

The worst version of this hides inside sort comparators: a comparator reading an expensive computed
property recomputes it **for both operands on every comparison**, so an O(n log n) sort does O(n log n)
`Calendar` passes.

Build a lightweight snapshot per item once per data change, then work over the structs (a Schwartzian
transform — compute each sort key exactly once):

```swift
private struct DecoratedTask {
    let task: CareTask
    let activeDueDate: Date?        // the hot value: scans schedules + does Calendar math
    let lastCompletionDate: Date?
    let isOverdue: Bool
    let prioritySortOrder: Int
    let title: String

    /// Reads every expensive property exactly once, here.
    init(task: CareTask, boundaries: DayBoundaries) {
        self.task = task
        self.activeDueDate = task.activeDueDate
        self.lastCompletionDate = task.lastCompletion?.completedAt
        self.isOverdue = activeDueDate.map { $0 < boundaries.startOfToday } ?? false
        self.prioritySortOrder = task.priority.sortOrder
        self.title = task.title
    }
}

let decorated = tasks.map { DecoratedTask(task: $0, boundaries: boundaries) }
let sorted = decorated.sorted { ($0.activeDueDate ?? .distantFuture) < ($1.activeDueDate ?? .distantFuture) }
```

Hoist shared constants out of the per-item work too. Day thresholds (`startOfToday`, `endOfToday`,
`startOfWeek`) computed inside a per-task predicate — and again inside each sort comparison — belong in
a value computed once per call:

```swift
struct DayBoundaries {
    let startOfToday: Date
    let endOfToday: Date
    let startOfTomorrow: Date

    init(now: Date = .now, calendar: Calendar = .current) { /* ... */ }
}
```

Same idea for `Calendar.current` inside a cell view: pass a shared `Calendar` down instead of
constructing one per cell.

Keep the public API and behavior identical so the existing tests prove the refactor. If there are no
tests on the derivation, write them *first* — this is the one place in a perf pass where you're
restructuring logic rather than just moving where it runs.

## Fix 2 — N counts in one pass, not N passes

Badge counts computed as `filters.map { filteredTasks(for: $0).count }` runs the full filter (and every
expensive derivation inside it) once per filter. Five filters, five passes. Classify once instead:

```swift
func taskCounts(for tasks: [CareTask]) -> [CareTaskFilter: Int] {
    let decorated = tasks.map { DecoratedTask(task: $0, boundaries: boundaries) }
    var counts: [CareTaskFilter: Int] = [:]
    for item in decorated {
        for filter in CareTaskFilter.allCases where filter.matches(item) {
            counts[filter, default: 0] += 1
        }
    }
    return counts
}
```

Then split recomputation by what each output actually depends on. Counts depend on the task set; the
grouped list depends on the task set *plus* search text and selected filter. Splitting `updateTasks()`
into `updateGroupedTasks()` and `updateTaskCounts()` means typing in the search field stops recomputing
five search-independent counts on every keystroke.

## Fix 3 — Compute once at the top of `body`, thread it down

For per-cell derivations, build the map once and pass it in:

```swift
var body: some View {
    let tasksByDate = TaskCalendarDerivation.tasksByDate(tasks: tasks, month: currentMonth)
    VStack {
        monthView(tasksByDate: tasksByDate)
        selectedDateTasks(tasksByDate: tasksByDate)   // header + panel share the same map
    }
}
```

Threading it explicitly is better than caching in `@State` when the input is already in scope: no
invalidation to get wrong. Reach for `@State` + a change-driven `onChange` only when the derivation is
too expensive for even one pass per render.

Partition in a single pass while you're there — two separate `contains`/`hasCompletion` scans per cell
to split pending from completed is one scan's worth of work done twice.

## Fix 4 — Collapse duplicate `onChange` handlers

A common pair that both fire for a single edit, running the whole derivation twice:

```swift
.onChange(of: allCareTasks) { _, _ in viewModel.update() }
.onChange(of: allCareTasks.map(\.updatedAt)) { _, _ in viewModel.update() }   // also allocates per render
```

The first catches membership changes, the second catches in-place edits — so people add both. One
lightweight signature covers both, and doesn't allocate an array on every render:

```swift
struct TaskChangeToken: Equatable {
    let entries: [Entry]
    struct Entry: Equatable { let id: UUID; let updatedAt: Date }

    init(tasks: [CareTask]) {
        entries = tasks.map { Entry(id: $0.id, updatedAt: $0.updatedAt) }
    }
}

.onChange(of: TaskChangeToken(tasks: allCareTasks)) { _, _ in viewModel.update() }
```

Share the token type across views that need the same signal rather than defining it privately three
times.

## Verifying a derivation fix

**Footprint will not move.** Say so explicitly in the changelog, or a reader measuring memory will
conclude the change did nothing. These are CPU and scroll-smoothness wins:

- Instruments **Time Profiler** + the **SwiftUI** template on the affected screens; watch for
  view-body hitches, and target zero dropped frames while scrolling.
- Wrap the big derivations in `os_signpost` to get hard before/after numbers instead of impressions.
- The existing unit suite is the real regression guard — behavior must be identical.
