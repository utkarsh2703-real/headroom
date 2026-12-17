# Headroom · macOS 26+

A quiet alpine panorama gives the answer room to breathe. Start with the Mac’s current state, support it with pressure and swap history, then offer one specific thing worth reviewing. A normal Mac can have most of its RAM in use. Never equate a high used-memory number with trouble. Keep the landscape purely decorative, changing only with appearance. The same mountain silhouette identifies Headroom in the sidebar and the menu bar popover.

## Appearance

Use dynamic sRGB colors. Values below are six-digit hex. Use solid surfaces for all readings, charts and lists. The colors below also provide the solid fallback for controls.

| Role | Light | Dark |
| --- | --- | --- |
| Window and sheets | FFFFFF | 192229 |
| Sidebar | E9EFF3 | 202C36 |
| Group fill | F5F7F9 | 222E37 |
| Text | 182631 | F1F6FA |
| Secondary text | 506170 | B1C3CF |
| Separators | DCE3E8 | 384652 |
| Icon, link and series | 0663C1 | 7BBBFF |
| Selected row | D1E3F5 | 264868 |
| Normal pressure and CPU | 146548 | 79DCB4 |
| Warning | 895000 | F4BF69 |
| Error text | B3312C | FF928D |
| Button and outline | FFFFFF / C6CDD2 | 35434F / 53616C |
| Key focus | 0072DB | 8AC9FF |
| Primary / destructive fill | 0966C5 / B32E29 | 0966C5 / B32E29 |
| Sky / horizon | E9F5F8 / FBF4DF | 1C3040 / 525D6F |
| Sun or moon / snow | FFE09D / F9FCFD | EDF5FB / A7BDCE |
| Distant ridges | AECFD5 / 79AAB6 / 458896 | 526A81 / 405971 / 2B465A |
| Forest / pines | 255F6A / 164651 | 1A3344 / 102534 |

Use white on primary and destructive fills. Selected navigation keeps the text color. In Increase Contrast, use text for secondary labels and secondary color for outlines. Respect Reduce Transparency with solid surfaces.

## Liquid Glass in SwiftUI

Require macOS 26. The HTML uses an invented abstract desktop, background blur and edge highlights to approximate Liquid Glass. The wallpaper belongs only in the preview. In the app let the system sample the actual desktop. Leave the window background clear behind navigation. Paint the detail content with an opaque Window color from below the toolbar to the bottom safe area.

Use a single glass layer for each control region. Keep native system glass when available. The custom treatments below replace equivalent native chrome, never overlay it. A `GlassEffectContainer(spacing: 8)` groups adjacent effects without adding material. Apply padding before the effect. Use regular glass for legibility.

| Region | macOS 26 treatment | Reduce Transparency |
| --- | --- | --- |
| Sidebar | Use the native NavigationSplitView sidebar material. For a custom rail use `.glassEffect(.regular, in: .rect(cornerRadius: 24))` once behind the navigation. Use a flat selection tint. | Sidebar fill, Selected row fill, separator on trailing edge |
| Toolbar | Native unified toolbar with its system glass. In a custom toolbar lay out the title group and Update as siblings in one `GlassEffectContainer`. Give only the title group `.glassEffect(.regular, in: .capsule)`. | Group fill and bottom separator |
| Update | Use the native toolbar button treatment or `.buttonStyle(.glass)` for a custom sibling, height 32. Keep the same footprint during download when possible. | `.buttonStyle(.bordered)` on Button fill |
| Menu bar popover | Use the system window surface of MenuBarExtra. For a custom shell apply `.glassEffect(.regular, in: .rect(cornerRadius: 23))` once with a solid readings panel and solid Open button. | Group fill with outline and solid Window readings panel |
| Storage actions | Reserve 78 pt below the solid list. Float a 52 pt capsule inset 26 horizontally and 12 from bottom. Use `GlassEffectContainer` with sibling summary and Review controls. Apply `.glassEffect(.regular, in: .capsule)` to the summary frame, keeping the value on solid Window fill. Give Review `.buttonStyle(.glassProminent)`. | Group capsule, solid count, `.buttonStyle(.borderedProminent)` for Review |
| Sheet chrome | Use the native sheet’s glass border and controls. For a custom transparent presentation use a single `.glassEffect(.regular, in: .rect(cornerRadius: 23))` behind title, opaque body and action strip. Buttons inside this frame use solid fills. | Group shell with outline, Window body and opaque buttons |

Read `@Environment(\.accessibilityReduceTransparency)` and branch before constructing any custom glass. Remove blur, tint transparency and highlights together. Keep the same geometry, focus and selection. The preview checkbox starts from the system preference and toggles independently of appearance.

For the HTML approximation, glass text / secondary / symbol tokens are 102438 / 102438 / 064887 in light and F6FAFF / F6FAFF / AAD6FF in dark. In SwiftUI use adaptive primary and secondary labels. For Increase Contrast or insufficient contrast use the solid fallback. Limit highlights to the rim. Keep scrolling data behind an opaque backing.

## Geometry and type

- Default window 1100 × 720 pt. Use NavigationSplitView with a 210 pt sidebar and a native unified toolbar, title leading and update trailing. The Preview strip belongs only to the prototype. Use standard macOS window controls in the app.
- Allow vertical scrolling and wrapping at smaller sizes. Below 760 pt of detail width, stack metrics and move the illustration below the copy. Pin Storage actions with safeAreaInset. Never let a footer cover the last row.
- SF Pro system font in points. Semibold 30 for the verdict, 26 for readings, 19 for the brand and main sections, 17 for the toolbar, 16 for list headings, 14 for suggestions. Regular 14 for sidebar and hero copy, 13 for controls and rows, 12 for metadata. Use monospacedDigit for changing values.
- Sidebar insets 12, brand mark 34, navigation rows 36 high with 3 between, capsule selection. Symbols at 19 regular weight in order are rectangle.grid.2x2, memorychip, power, internaldrive and square.grid.2x2. Anchor device details 20 above the bottom.
- Toolbar area 57 high. Content insets 34 horizontal and 29 vertical. Use 4 between related lines, 8–12 within controls, 16 inside groups, 24–30 between sections. Minimum button height 26, horizontal padding 12, capsule shape.
- Grouped lists have a 1 pt separator outline and radius 11. Rows grow from 61 high, compact rows from 54. Use 14 side insets, 12 gaps and 33 pt app icons. Right-align sizes and keep an 80 pt action column. Use NSWorkspace icons for real apps.
- Draw the 890 × 222 landscape in Canvas with the paths and colors in the mockup. Use a 68 pt sun at (691,70), layered mountain polygons, water and triangle trees. Overlay sky fading from opaque at 29% to clear at 68%. Keep copy within the left 373 pt, inset 34 and 51 from the top left.

## Screens and behavior

- **Overview** shows “Normal memory pressure”, “Your Mac is running well.” and “Swap has stayed near 384 MB for the past hour. There’s no need to quit apps.” Use this only when the readings support it. Show actual units and observed interval. With too little history use “Swap used {size}. Collecting history…” Never extrapolate.
- For elevated pressure use exclamationmark.triangle and “Memory pressure is elevated.” For critical pressure use exclamationmark.octagon and “Memory pressure is high.” Give the measured change, e.g. “Swap rose from {start} to {end} in {interval}.” Lead with “Review open apps” opening Memory. If unavailable, say “Memory pressure unavailable” and omit the verdict.
- Show uptime alongside System activity. Use three equal columns with 24 pt gutters and hairlines. CPU and RAM use 45 pt sparklines scaled from zero to 100% of capacity with 2 pt strokes and 10% fill. Disk uses an 8 pt used-capacity bar. Leave gaps for missing samples.
- Present one recommendation in a 90 pt tinted row, 44 pt icon, short reason and “Review…”. Prefer an active pressure issue over optional storage work. Show the last scan time for scan findings. Hide stale actions. With no suggestion say “Nothing else to review”.
- **Memory** shows used RAM, pressure and swap. A segmented Picker selects 15 min or 1 hour. The 72 pt RAM history has a fixed physical capacity scale. Say “macOS uses spare RAM to cache files. Normal pressure means it can meet current demand.” Omit the second sentence under pressure.
- Group app and helper physical footprints, descending, with helper counts. Label fallback values “Estimated footprint”. Show “Unknown” when unavailable. Never suggest that quitting will return the displayed amount. System processes and Headroom have no Quit action.
- **Startup** groups Open at Login and Allow in the Background. Flag a broken reference with “App missing” and “The app could have moved or been removed.” Do not label a permission denial as missing. No direct toggles or administrator prompts.
- Login help reads “Open System Settings → General → Login Items & Extensions. Under Open at Login, select the item and click the minus button. To add it again, click the plus button and choose the app.”
- Background help reads “Open System Settings → General → Login Items & Extensions. Under Allow in the Background, turn off the switch next to the app. Sync or other background features may stop.”
- **Storage** shows disk use, scan time, developer files, known app caches, large and old files, then unreadable locations. All checkboxes start clear. Enable “Review selected…” only for eligible choices. Show the selected count and total. Personal and unrecognized files are informational only.
- **Apps** sorts by bundle size. Use “Last opened · Unknown” when unavailable. Show “Running” until the app quits. “Review…” lists the exact bundle, path, size, reason and related files separately. Keep leftovers in place. Never preselect app data.
- **Menu bar** uses MenuBarExtra with window style, a monochrome pressure symbol and state name. Use checkmark.circle for normal, the warning symbols above for elevated and high, and questionmark.circle for unknown. Popover width 302, inset 16. Show pressure, RAM, swap trend, last-hour RAM chart and “Open Headroom”.
- **Updates** check at launch and daily. Hide the button until a newer version exists. “Update” starts the download on click. Disable it with an indeterminate indicator and “Downloading {version}…”. Verify signature, bundle ID and version before atomic replacement and reopen. Failure leaves the current app intact. Show “Update failed. Your version hasn’t changed.” and “Try again”.
- Only the updater contacts GitHub. Keep readings and scan results local. Start scans only on explicit request. Reuse previous results with a timestamp when navigating. Stop chart drawing when hidden.

## Sheets and exact copy

Use a 514 pt sheet with 20 pt padding and a 14 pt inset for body text, 18 pt semibold title, 13 pt body, scrollable item list and trailing buttons 10 pt apart. Focus Cancel or Wait first. No destructive default. Use plural-aware strings and locale-aware byte formatting. Replace placeholders with real values.

- **Before scan** — “Check your storage” / “A scan looks for rebuildable files and large or old items. Nothing moves until you review it.” / “Scan storage”.
- **Scanning** — “Scanning {section}…” / “Checking items on this Mac. Nothing will be moved.” / “Cancel scan”. Cancel returns to the previous view.
- **Empty** — “Nothing to review” / “No eligible files turned up in the folders Headroom could read.” / “Scan again”.
- **Partial** — “One folder couldn’t be read” / “Its size is unknown and excluded from these results.” / “Details”. Do not report inaccessible bytes as zero.
- **Permission** — “Headroom couldn’t read this folder” / “{folder} is restricted. Its size is unknown. To include it, allow access to Documents in System Settings → Privacy & Security → Files and Folders, then scan again.” / “Scan again” or “Back to results”. Name only the relevant permission.
- **Quit** — “Quit {app}?” / “The app can ask you to save changes before it closes.” Include the app name, footprint, helper count and “Closes the app and its helpers”. Actions “Cancel” and “Quit”. Request normal termination and honor a canceled save.
- **Unresponsive** — “{app} is still open” / “The app hasn’t responded to the quit request. You can wait or review Force Quit.” / “Wait” or “Review Force Quit…”.
- **Force Quit** — Separate sheet “Force quit {app}?” / “The app hasn’t responded. You may lose unsaved changes.” Repeat the exact target. Use “Cancel” and red “Force Quit”.
- **Trash** — “Move {count} items ({size}) to the Trash?” or “Move {app} to the Trash?” Show every name, full path, size and reason. For uninstall label untouched items “Related files that will stay”. Use “Cancel” and red “Move to Trash”.
- Repeat “Space becomes available only when you empty the Trash. Headroom never empties it.” in every Trash confirmation and result. Never offer permanent deletion or emptying.
- Immediately before each move, resolve symlinks, recheck the allowed location and verify that the app is closed. Exclude protected data and macOS-owned locations throughout. Never silently substitute a changed target.
- **Result** — “Moved {count} items ({size}) to the Trash” or “Moved {app} ({size}) to the Trash”. Count only successes. Separate skipped rows and reasons. For app removal add “Related files stayed in place.” For cleanup add “To restore an item, select it in the Trash and choose Put Back.” Action “Done”.
- **Failures** — “Nothing moved to the Trash” if all failed. Per item use “Skipped. The item moved outside the allowed folder.”, “Skipped. The item changed after the scan.”, “Skipped. {app} is running.” or “Couldn’t move this item. Check its permissions in Finder.” Drop invalid selections. For a live cache say “App is running. Quit it and scan again.”

## Motion and accessibility

- Use system sheet and popover presentation. For custom transitions fade and move at most 4 pt over 160 ms ease-out. No animated readings, scenery or gauges. Reduce Motion removes displacement and custom animations. Keep explicit progress text.
- Support Full Keyboard Access, sidebar arrow keys, Space to toggle, Escape to cancel or dismiss and focus restoration to the invoking control or selected section. Preserve a visible 3 pt focus ring with 3 pt clearance. Destructive actions require deliberate activation.
- Pair color with a symbol and text. Target WCAG AA 4.5∶1 for all text and 3∶1 for essential graphics. Let labels wrap and lists scroll with larger fonts. Never truncate a confirmation path.
- Hide decorative art from VoiceOver. Group each row’s name, size, reason and state, retaining its control. Name repeated actions by target, e.g. “Quit Lumenleaf”. Give charts a period, range and current value. Announce scan completion, update errors and results once. Avoid announcing every sample.
