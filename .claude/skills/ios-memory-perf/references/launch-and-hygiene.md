# Concurrency, launch, and hygiene

Lower ceiling than image memory or derivation cost, but these are where user-visible *hangs* live — and
a hang reads as a worse bug than a slow screen.

## Heavy work on the main actor

The tell is a button that visibly freezes the UI. Decode + re-encode + disk write of a 12 MP photo is
several hundred milliseconds, and it's synchronous from the Save handler.

```swift
private func saveNewCat() async {
    let path = await savePhotoOffMainActor(for: cat.id, data: pickedData)
    cat.photoPath = path        // model mutation stays on the main actor
    try? modelContext.save()
}

private func savePhotoOffMainActor(for id: UUID, data: Data) async -> String? {
    await Task.detached(priority: .userInitiated) {
        PhotoManager.shared.savePhoto(data, for: id)
    }.value
}
```

Two things to get right:

- **Downsample at ingestion**, not at save. If `loadSelectedPhoto` downsamples the picked `Data` off the
  main actor, the form never holds a full-res original — which fixes the preview's memory cost too.
- **Cut the work, not just its location.** Moving a 9× re-encode loop off-main hides it; deleting the
  loop (see `image-memory.md`) removes it. Do both, in that order of importance.

Surface it in the UI with whatever `isLoading` state already exists so the async version doesn't just
silently swallow the delay.

## Redundant `MainActor.run`

A `Task {}` spawned from a SwiftUI view body already inherits the main actor. Wrapping its contents in
`await MainActor.run { }` adds a hop and obscures which work is actually main-bound:

```swift
Task {
    let image = await Task.detached { UIImage(data: data) }.value   // decode off-main
    self.previewImage = image                                       // already on main
}
```

Conversely, look for real decode/parse work sitting *inside* those blocks — `UIImage(data:)` on the main
actor is the common one.

## Actor isolation on `@Observable` singletons

`@Observable` classes holding UI state should be `@MainActor` when no project-wide default isolation is
set. But be careful about scope: adding `@MainActor` to a widely-referenced singleton cascades warnings
and call-site changes across the codebase for **zero measured performance gain**. It belongs in a
dedicated strict-concurrency migration, not a perf pass. Flag it as deferred with that reasoning — this
is a good example of a finding that is correct and still shouldn't ship here.

## SDK bring-up on the launch critical path

Third-party SDK configuration in `App.init` runs before the first frame — a fixed cold-launch tax on
every launch, whether or not the feature is used.

**Measure before moving it.** Add an `os_signpost` around the configuration and get its actual launch
contribution from the App Launch template. If it's material, defer configuration until just before the
feature that needs it is first used (including any sign-in it gates). If it isn't, leave it and say so —
deferring SDK init has real correctness risk (anything assuming it's configured at launch breaks) and
isn't worth paying blind.

While you're in the launch path, note what *must* stay synchronous. Bootstrapping that prevents a
first-run race — ensuring a default record exists before anything can reference it — is load-bearing.
Don't defer it to shave milliseconds.

## Repeated per-item round trips (the N+1 storm)

Worth auditing wherever a "resync everything" routine exists. The classic shape:

```swift
func resyncAll(tasks: [Task]) async {
    await cancelAllNotifications()                  // everything is now cleared
    for task in tasks {
        await schedule(task)                        // ...which internally calls
                                                    // cancel(forTaskId:) again —
                                                    // a full pendingRequests() round trip
    }                                               // per task, all of it pure waste
}
```

Fixes that generalize beyond notifications:

- Provide a **schedule-without-recancel** path for the bulk case.
- **Fetch pending state once**, batch removals and additions.
- **Cap expansion.** A weekly-with-custom-days rule with no count guard can generate 12 × 7 = 84 items.
- **Respect platform budgets.** iOS keeps only 64 pending local notifications and silently drops the
  rest, so enforce a global soonest-first budget (~60) rather than discovering it as "missed reminders".
- Do the fetch/build on a **background `ModelContext`**.

Also check what *triggers* it: a resync firing on every settings toggle multiplies all of the above.

## Logging and dead code

- Gate `print()` behind `#if DEBUG`. Per-item logging in a scheduling loop is both noise and measurable
  time in release builds.
- Delete genuinely unused helpers (an old `generateThumbnail`, a legacy
  `RelativeDateTimeFormatter`-based formatter). They cost nothing at runtime but they're the code the
  next person copies.
- Drop per-render `FileManager.fileExists` stats when the loader already handles a missing file — a
  syscall per row per render.
- **Written-but-never-read stored data is a product decision, not a cleanup.** If proof photos are saved
  at full encode cost and apparently never displayed, verify the claim, then present both options
  (wire up display, or stop saving) rather than deleting on your own judgment.

## Minor API modernization

Cheap, low-risk, worth batching last so they don't muddy the measurable changes:

- `UIScreen.main.bounds` → size class / `containerRelativeFrame` (correct under multitasking and stage
  manager, not just tidier).
- `GeometryReader` for a simple relative width → `containerRelativeFrame` / `visualEffect`
  (`GeometryReader` imposes layout costs and greedy sizing).
- `.lowercased().contains` → `localizedStandardContains` for user-facing search (correct for diacritics
  and locale, and avoids allocating a lowercased copy per item).
