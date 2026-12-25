/// Whether people can share question lists. Off in 1.0; the owner wants it rebuilt (2026-12-25).
///
/// Off means that nothing on screen leads to it: no Shared tab, no Share List button, no sharing
/// page in the intro, and list links are ignored. `AppEnvironment` hands the answer to the screens,
/// so a UI test harness can still show the sharing screens.
enum ListSharing {
    static let isEnabled = false
}
