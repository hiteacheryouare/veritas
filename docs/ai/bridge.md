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
~/Library/Group Containers/app.veritas/bridge/<budget id>/
  ai-view.sqlite     the read model, replaced whole by rename
  app.lock           held by the app while the budget is open
  access.log         one line per tool call: time, tool, rows
  inbox/<id>.json    proposals the helper leaves
  refused/<name>     files the app refused, with <name>.reason
```

A file is set aside in `refused/` only for its own fault: not a plain file, not text, too large, not a valid proposal, made for another budget, already in the inbox, or past the cap of 20 waiting. Its reason file holds one fixed sentence (`veritas_bridge::set_aside::SetAside`), and `proposal_status` passes on only those sentences, so a parser message or anything else written into a reason file never reaches the AI. A window that can't write leaves the inbox alone: the files wait for a writable window.

The helper finds the group folder from `HOME`, stripping a sandbox container suffix (`/Library/Containers/<id>/Data`) when there is one. `--root <folder>` points it elsewhere for tests; the sandbox still limits what it can open.

## The App Group id

The group is `app.veritas`. Veritas has no Team ID yet (D55), so builds are ad-hoc signed and no group form is authorized: macOS asks the person once before the app or the helper uses the group container (D87 Decision 2). It has no `group.` prefix because Xcode refuses to sign a `group.` id without a provisioning profile, which an ad-hoc build can't have.

When a Team ID exists, change the group to `<TEAMID>.app.veritas`, which macOS accepts without registration or a prompt for Developer ID builds. Change it in four places, which `crates/veritas-mcp/tests/entitlements.rs` keeps in step:

1. `apps/macos/Veritas.entitlements`
2. `apps/macos/veritas-mcp.entitlements`
3. `GROUP_ID` in `crates/veritas-mcp/src/location.rs`
4. `BridgeModel.appGroup` in `apps/macos/Packages/VeritasKit/Sources/VeritasKit/Bridge/BridgeModel.swift`

The old group folder is not migrated. Pre-alpha: people turn the bridge on again and paste the new snippet.

## Signing

The build phase signs the helper with its own entitlements, the hardened runtime and the identifier `app.veritas.Veritas.mcp`, before Xcode signs the app. Its sandbox container is therefore `~/Library/Containers/app.veritas.Veritas.mcp`, separate from the app's. It has no `inherit` entitlement: an AI app, not Veritas, starts it. Xcode's script sandbox is off for the app target only, because `codesign` writes a temporary file beside the binary it signs.
