---
name: preview
description: "Render a SwiftUI #Preview from Purrtine or TriQ to a PNG through Xcode's RenderPreview tool and show it to the owner. Use when the owner asks to see a screen or a UI change, for a UI/UX decision, or to check layout in Turkish, dark mode or large text without a simulator run."
---

# Preview

Xcode's MCP server (`xcode`, `xcrun mcpbridge`) builds one `#Preview` and returns a PNG. It shows layout with the
preview's sample data only. Behavior (what a tap saves, what History shows) still needs the app's verify skill.

| App | Project to open | Render device (name in `xcrun simctl list devices`) |
|---|---|---|
| Purrtine | `~/iCloud Drive (Archive)/Documents/iOS Dev/Purrtine/Purrtine.xcodeproj` | `iPhone 12 slim test (Purrtine)` |
| TriQ | `~/iCloud Drive (Archive)/Documents/iOS Dev/TriQ/TTB.xcodeproj` | `iPhone 12 slim test (TriQ)` |

In a worktree, open that worktree's `.xcodeproj` instead.

## Steps

1. **Open the project.** Call `mcp__xcode__XcodeOpenWorkspace` with the absolute `.xcodeproj` path and keep the
   returned `workspaceIdentifier`. Every other `xcode` tool refuses to run until this call has been made in the
   session: it is the call that asks the owner to approve the agent. Done when you hold a `workspaceIdentifier`.
2. **Pick the device.** Look up the UDID of the app's render device from the table
   (`xcrun simctl list devices | grep "slim test (<App>)"`). Pass it on every render as
   `preferredRenderDestination: {"identifier": "<UDID>"}`. Left unset, Xcode picks any device,
   even another project's slim device. Templates (`slim tmpl`) and other projects' devices stay untouched.
3. **Render.** Call `mcp__xcode__RenderPreview` with:
   - `sourceFilePath`: the path inside the Xcode project, e.g. `Purrtine/Views/Tasks/CustomRepeatSheet.swift`.
   - `previewDefinitionIndexInFile`: which `#Preview` in the file, from 0 at the top.
   - `timeout: 300`. The first render of a session builds the app (2-3 min) and moves to the background; wait for its
     notification. Later renders take about 20 s.
   - Overrides, only with values the previous result listed under `supportedOverrides`:
     `previewLocalizationOverride` (`en`, `tr`; never run two renders in parallel with it),
     `previewVariantOverrides` such as `{"Color Scheme": "Dark Appearance"}` or `{"Dynamic Type": "AX 3"}`.
   `AppLaunchTimeoutError` ("did not launch in 15 seconds") means another open workspace of the same app (the main
   checkout and a worktree share the bundle id) holds the preview: close it with `mcp__xcode__XcodeCloseWorkspace`
   and render again. "Waiting for packages to load" right after opening: render again.
   Done when the result has `errors: []` and a `snapshot.path`, and `renderedDestination.identifier` is your UDID.
4. **Keep the PNG.** `snapshot.path` is in a temp folder that macOS clears. The `swiftui-preview` mod
   (`~/.claude/mods/swiftui-preview/`) copies it to `~/preview-renders/<app>/` by itself, draws it in its
   "SwiftUI Preview" pane, and names the kept path in the tool result's added context; use that path. Without the
   mod, copy it yourself to `~/preview-renders/<app>/<YYYY-MM-DD>-<File>-<index>-<lang>-<light|dark>.png`.
5. **Look, then show.** Read the PNG yourself and check it against what you are about to say about it. Then open the
   folder with the `show-in-yazi` skill and send the key PNGs with `SendUserFile`. Tell the owner, in plain words,
   what the screen shows and what the sample data is.

## Showing a proposed change

A preview renders code that exists. To show a screen a decision will change, render today's screen from
`origin/main` as "before". For "after", draft the change in a throwaway worktree (`../wt-p<name>` or `../wt-t<name>`,
Swift edits through `swift-writer`), open that worktree's project, render the same preview, and show the two side by
side. Remove the worktree when the owner has decided.
