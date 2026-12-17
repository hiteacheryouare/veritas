# Components

Veritas draws its controls with Apple's components and its own styling: tinted, soft depth. Clearly macOS, clearly Veritas. The pieces live in `VeritasDesign` (`ButtonStyles.swift`, `Components.swift`) and, for the ones that read app preferences, `VeritasMacUI/Components`. Every piece reads the accent setting (`AccentChoice`), so changing the accent recolors all of them. `ComponentEnforcementTests` fails the build if a screen uses a stock bordered button, a grouped `Form` or a bordered text field.

## Buttons

`.buttonStyle(...)` with one of five kinds. All of them spring down to 97% on press (`Motion.press`, no bounce) and tint on hover (`instant`).

| Kind | Look | Use |
|---|---|---|
| `.primary` | Solid `color-accent-fill`, `color-text-on-accent` text, a soft highlight across the top half, a 1 pt soft shadow | The one action a screen or sheet is for: Save, Add transaction, Import. One per view |
| `.secondary` | `color-accent` at 12%, accent text, no border | Every other real button: Cancel, Choose…, Back up now |
| `.ghost` | Accent text, no fill until hover (8%) | Actions among content: Show all, Clear, More options |
| `.destructive` | `color-danger` at 12%, danger text | Delete, Discard, Remove. The confirming alert keeps the system's role |
| `.icon` | A square symbol button; secondary ink, hover fill `surface-hover` | Row and header buttons: ⓘ, ×, + |
| `.accentLink` | Accent text, no padding | Inline links inside a sentence |

Sizes follow `.controlSize`: small 22 pt, regular 28 pt, large 36 pt (heading-size text).

Accessibility:
- **Reduce Motion:** no press scale. The fill change still shows the press.
- **Increase Contrast:** primary gets a 1 pt border in primary text at 60%; secondary, ghost and destructive get a border in their ink; the highlight gradient goes.
- **Reduce Transparency:** no highlight gradient and no shadow.
- `ContrastTests` holds accent ink on its 12% tint and danger ink on its 12% tint to 4.5:1 on every surface, for every accent choice.

Toolbars keep the system's toolbar buttons, except the screen's primary action, which takes `.primary`. Menus, context menus and alerts are the system's.

## Cards and grouped rows

- `.cardSurface()` is the surface every grouped block sits on: `surface-grouped`, radius `radius-section`, a hairline `edge-grouped` and a soft shadow (`color-shadow-soft`, 6 pt blur, 2 pt down). Increase Contrast swaps the edge for `text-tertiary`; Reduce Transparency drops the shadow.
- `.card()` adds `space-4` padding. `Card("Title", subtitle:) { … } accessory: { … }` adds a section header.
- `GroupedRows { LabeledRow("Name") { control } … }` (VeritasMacUI) is a card of label–control rows. It replaces `Form` with `.formStyle(.grouped)`.

## Section headers

`SectionHeader("Title", subtitle: "One line") { trailing control }`: heading size, semibold, with the header trait. The subtitle is caption size in secondary text.

## Fields

- `.veritasField()` on a `TextField`: `surface-field`, a hairline `edge-control`, radius `radius-field`, and a 2 pt `color-focus-ring` ring while the field is focused. The ring follows the field's own focus, so a caller's `.focused` binding keeps working (`ComponentBehaviorTests`).
- `.segmentedChoice()` on a `Picker`: the system segmented control, tinted with the accent, labels hidden, sized to its content.
- Amount fields keep `AmountTextField`, which draws the same ring.

## Empty states

`EmptyState("No bills yet", emoji: "🧾", symbol: "calendar", message: "Bills you add show here with their next due date.") { Button(…).buttonStyle(.primary) }`: the symbol in a soft accent circle that settles from 85% as the words fade in (`sheet`), a heading-size title, one line that says what fills the screen, and at most two actions. One emoji may end the title: pass it as `emoji:`, never inside the title, so it's drawn and not spoken (`interaction.md`, Emoji).

## More menus

`MoreMenu(identifier: "budget.more") { Button(…) … }`: the `…` (ellipsis.circle) menu that holds a screen's or a row's less common actions. Advanced actions go below a `Divider()` at the end. Every action a menu holds stays reachable from the menu bar or ⌘K where it was before.

## More options

`MoreOptions(identifier: "whatIf.more", isExpanded: $showsMore) { … }`: a collapsed block for controls most people never change, in sheets and settings. It opens with `settle` and remembers nothing; it starts closed.

## Explainers

How much plain-English help shows depends on the experience answer from onboarding (`ExperienceLevel`; Settings, Celebrations & nudges, "Explanations and hints").

| Level | `Explainer` lines | `WhatsThis` ⓘ buttons |
|---|---|---|
| New to budgeting | Shown | Shown |
| Some experience (default, and for anyone who skipped onboarding) | Hidden | Shown |
| Experienced | Hidden | Hidden |

- `Explainer("…")`: a caption line with a lightbulb, under the part of a screen it explains. One sentence, plain words, no reassurance.
- `WhatsThis("To Budget", "…")`: a small ⓘ (`.icon`) that opens a popover with the term and a sentence or two.
- Tooltips (`.help`) stay on every control at every level.

## Depth

Screens show what the median person touches day to day. Everything else is one click deeper, never removed:
- screen-level occasional actions in the toolbar's `MoreMenu`;
- row-level occasional actions in the row's context menu and, where a row has a visible `…`, its `MoreMenu`;
- rarely changed fields in sheets in `MoreOptions`.
