# The bridge to other AI apps

How D87 section 3 is built. The decision and the threat model are in [D87](../adr/D87-bring-your-own-ai.md).

## Pieces

| Piece | Where |
|---|---|
| Helper binary | `crates/veritas-mcp`, bundled at `Veritas.app/Contents/MacOS/veritas-mcp` |
| Read model, inbox file format, access log | `crates/veritas-bridge/src/view.rs`, `access.rs` |
| App side (writes the read model, takes in the inbox) | `crates/veritas-ffi/src/bridge.rs`, `proposals/inbox.rs` |
| Entitlements | `apps/macos/Veritas.entitlements`, `apps/macos/veritas-mcp.entitlements` |
| Embedding and signing | the "Embed veritas-mcp" build phase in `apps/macos/Veritas.xcodeproj`; `cargo xtask bindings` builds the binary |
| Real-machine check | `tools/bridge-check/check.sh` |

## Folder layout

```
~/Library/Application Support/Veritas Bridge/bridge/<budget id>/
  ai-view.sqlite     the read model, replaced whole by rename
  app.lock           held by the app while the budget is open
  access.log         one line per tool call: time, tool, rows
  inbox/<id>.json    proposals the helper leaves
  refused/<name>     files the app refused, with <name>.reason
```

A file is set aside in `refused/` only for its own fault: not a plain file, not text, too large, not a valid proposal, made for another budget, already in the inbox, or past the cap of 20 waiting. Its reason file holds one fixed sentence (`veritas_bridge::set_aside::SetAside`), and `proposal_status` passes on only those sentences, so a parser message or anything else written into a reason file never reaches the AI. A window that can't write leaves the inbox alone: the files wait for a writable window.

The helper finds the shared folder from `HOME`, stripping a sandbox container suffix (`/Library/Containers/<id>/Data`) when there is one. `--root <folder>` points it elsewhere for tests; the sandbox still limits what it can open.

## The shared folder

Both entitlements files grant `~/Library/Application Support/Veritas Bridge/` with `com.apple.security.temporary-exception.files.home-relative-path.read-write`, and nothing else outside each sandbox. The folder belongs to the bridge alone, so the grant can't reach working copies or anything else Veritas keeps. The inner `bridge/` folder stays because the core deletes only a path shaped `…/bridge/<budget id>`. A Release build writes `bridge/` there, and each budget's presence lock keeps one window writing. A Debug build writes `debug/bridge/` instead, so a UI test run killed before it cleans up never leaves `stub-budget-id` where AI apps look. The entitlement covers both. To use a Debug build with a real AI app, add `--root "$HOME/Library/Application Support/Veritas Bridge/debug"` to the command the Connect page gives. The app finds the real home with `getpwuid`, because inside the sandbox `HOME` and `homeDirectoryForCurrentUser` point at the app's own container.

It used to be the App Group `app.veritas`, and briefly all of `~/Library/Application Support/Veritas/`. Neither is read any more. macOS 15 and later let an app into a group container only when it ships through the App Store or TestFlight, its group id starts with its Team ID, or a provisioning profile authorizes the group ([Accessing app group containers](https://developer.apple.com/documentation/xcode/accessing-app-group-containers), [forum thread 721701](https://developer.apple.com/forums/thread/721701)). An ad-hoc build has none of those, and on macOS 27 containermanagerd refused it outright instead of asking ("Group containers identifiers should be prefixed by requestor's team ID to allow access on this platform"), so holding the presence lock failed with EPERM.

The temporary exception needs no Team ID or profile ([App Sandbox temporary exception entitlements](https://developer.apple.com/library/mac/documentation/Miscellaneous/Reference/EntitlementKeyReference/Chapters/AppSandboxTemporaryExceptionEntitlements.html)). App Review rejects it, which doesn't matter while Veritas ships outside the Mac App Store. When a Team ID exists, a `<TEAMID>.app.veritas` group is the cleaner home again. Change these together, which `crates/veritas-mcp/tests/entitlements.rs` keeps in step:

1. `apps/macos/Veritas.entitlements`
2. `apps/macos/veritas-mcp.entitlements`
3. `SHARED_FOLDER` in `crates/veritas-mcp/src/location.rs`
4. `BridgeModel.sharedFolder` in `apps/macos/Packages/VeritasKit/Sources/VeritasKit/Bridge/BridgeModel.swift`

The old group folder is not migrated. Pre-alpha: people turn the bridge on again and paste the new snippet.

## Signing

The build phase signs the helper with its own entitlements, the hardened runtime and the identifier `app.veritas.Veritas.mcp`, before Xcode signs the app. Its sandbox container is therefore `~/Library/Containers/app.veritas.Veritas.mcp`, separate from the app's. It has no `inherit` entitlement: an AI app, not Veritas, starts it. Xcode's script sandbox is off for the app target only, because `codesign` writes a temporary file beside the binary it signs.

The app has `com.apple.security.cs.disable-library-validation`. The hardened runtime's library validation loads only code signed with the app's own Team ID, and an ad-hoc build has none, so without it `PlugIns/VeritasAI.bundle` fails to load ("mapping process and mapped file (non-platform) have different Team IDs") and Apple Intelligence reads as unavailable. The entitlements test checks that an ad-hoc, hardened app target keeps it.
