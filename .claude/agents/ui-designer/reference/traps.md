# Traps you can't see from the code

Verified 2026-12-20.

- **The window tint is not a text color.** `.tint(Color.accentFill)` made every system link, markdown link and tinted control draw #3b2fc0 on the dark window (about 1.9:1). Tint with the ink token; fills bring their own on-fill text.
- **Toolbars overflow at 1280 wide.** When the Ask/Magic Money button shows, toolbar items slide into the » overflow menu on Reports, Statements, Insights and Forecast. `ToolbarFitTests` fails when a toolbar overflows; keep it passing when you add a toolbar item.
- **`ComponentEnforcementTests` and `ContrastTests`** fail the build on stock bordered buttons, grouped `Form`s and ink below 4.5:1. Every new accent, preset or custom, has to pass `ContrastTests` too.
- **Ryan's Mac has Natural scrolling off.** XCUITest's scroll-to-visible goes the wrong way. Primary actions stay pinned where they never scroll away, and UI tests use the shared scroll helper.
- **Builds are ad-hoc signed with no Team ID.** Hardened runtime library validation and macOS's protected group containers both treat that specially; check the Release build in /Applications, not only a Debug run, before calling a signing-related change done.
- **Never point `agent-desktop` at Ryan's real budget.** The installed app opens his real books. Use a stub or synthetic budget with a separate container or launch arguments.
