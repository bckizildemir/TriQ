---
name: ios-navigation-chrome
description: Build or review SwiftUI navigation bars that adopt iOS 26-style title and toolbar patterns while keeping safe fallback behavior for earlier iOS releases. Use when implementing custom navigation titles, optional subtitles, toolbar item grouping with ToolbarSpacer, or centralized compatibility shims for top-bar APIs.
---

# iOS Navigation Chrome

## Overview

Standardize SwiftUI top bars around one semantic title source and one reusable visual title component. Keep iOS 26-specific APIs behind centralized compatibility helpers instead of scattering availability checks across screens.

## Rules

- Set the semantic title with `.navigationTitle(...)`. This is the single source for VoiceOver and navigation state.
- Keep `.navigationBarTitleDisplayMode(.inline)` on adopted screens.
- Render the visible title with `ToolbarItem(placement: .title)` and a reusable custom title view.
- Hide the visual title stack from accessibility so the title is not announced twice.
- Use an optional subtitle only for visual secondary context.
- Apply `.toolbarRole(.editor)` to achieve leading title alignment.
- Use `ToolbarSpacer` only when toolbar items belong to distinct functional groups.
- Prefer centralized backports over inline `#available` checks at screen callsites.
- Do not backport APIs that are already available at the deployment target.

## Implementation Pattern

Use a shared modifier or helper so every adopted screen applies the same chrome contract:

```swift
content
    .navigationChromeTitle(
        semanticTitle: title,
        visualTitle: Text(title),
        visualSubtitle: subtitle.map(Text.init)
    )
    .toolbar {
        ToolbarItem(placement: .topBarTrailing) {
            PrimaryActionButton()
        }
    }
```

When a new top-bar API requires availability handling, expose it through `Backport`:

```swift
extension Backport where Content == Any {
    struct ToolbarSpacer: ToolbarContent {
        var body: some ToolbarContent {
            if #available(iOS 26.0, *) {
                SwiftUI.ToolbarSpacer(placement: .topBarTrailing)
            }
        }
    }
}
```

Call that shim from toolbar code instead of adding per-screen availability branches.

## Review Checklist

- Verify there is one visible title area.
- Verify VoiceOver announces the navigation title once.
- Verify the title remains inline on every supported iOS version.
- Verify subtitle text does not contain unique semantic information that accessibility users cannot reach.
- Verify `ToolbarSpacer` is used only to separate unrelated action groups.
- Verify fallback behavior compiles cleanly on the app's minimum deployment target.

## References

- [Apple HIG: Toolbars](https://developer.apple.com/design/human-interface-guidelines/toolbars)
- [Apple Docs: ToolbarSpacer](https://developer.apple.com/documentation/SwiftUI/ToolbarSpacer)
- [Apple Docs: ToolbarRole.editor](https://developer.apple.com/documentation/swiftui/toolbarrole/editor)
- [Dave DeLong: Simplifying Backwards Compatibility in Swift](https://davedelong.com/blog/2021/10/09/simplifying-backwards-compatibility-in-swift/)
