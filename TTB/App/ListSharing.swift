/// Whether people can share question lists. Off in 1.0; the owner wants it rebuilt (2026-12-25).
///
/// Off means that nothing on screen leads to it: no Shared tab, no Share List button, no sharing
/// page in the intro, and list links are ignored. Its UI test harnesses still turn it on.
enum ListSharing {
    static var isEnabled: Bool {
        #if DEBUG
        return UITestLaunchOptions.isListSharingHarnessEnabled
        #else
        return false
        #endif
    }
}
