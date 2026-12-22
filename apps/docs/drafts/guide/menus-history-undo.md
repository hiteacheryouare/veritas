Sections for #250 (`ws/polish-f`). Each block names the article it goes into and where.

---

## the-window.mdx: new section after "The toolbar" (the sidebar's name menu is now "The budget switcher", so no heading clash)

## The Budget menu

The **Budget** menu in the menu bar holds what you do to the budget itself. With the Budget screen open, it has:

- **Move Budget…**, the same as the toolbar button.
- **Add Envelope…**, which adds an envelope to the group of the one you've selected. With nothing selected, it asks for the name and the group, starting at the first spending group.
- **Add Group…**, which asks for the group's name.
- **Collapse All Groups** and **Expand All Groups**.

On any screen it also has the **Goal** submenu, for the goal you're looking at, **Check Budget for Problems…** and **Upgrade to Veritas Features…**. Items that don't apply to the screen you're on are dimmed.

---

## the-window.mdx: new section after "Getting anywhere with the keyboard"

## Back and Forward

**Go › Back** (<kbd>⌘</kbd><kbd>[</kbd>) returns to the page you were on before, and **Go › Forward** (<kbd>⌘</kbd><kbd>]</kbd>) goes the other way, like a web browser. Each window keeps its own history of the last 50 pages, and opening a different budget in the window starts it over. An account you've deleted since is skipped.

Back steps back inside a page first, so with a Reports card opened full size, Back returns to the dashboard before it leaves Reports.

---

## the-window.mdx: replace "Undo names what it will undo"

## Undo names what it will undo

Every change you make is one step you can undo, and the Edit menu names it: Undo Move Budget, Undo Import from YNAB, Undo Add Transaction. There's no limit on how far back you can go while the budget is open. While you're typing in a field, <kbd>⌘Z</kbd> undoes your typing first, like any text field.

A few changes also show a toast at the bottom of the window that says what happened and has an **Undo** button, such as after deleting transactions or an envelope, archiving an envelope, approving a suggestion, closing an account ("Closed Visa"), ending a bill ("Ended Rent") or closing a goal ("Closed New Laptop"). The toast stays for six seconds, longer while the pointer is over it, and <kbd>⌘Z</kbd> does the same while it shows. Once you make another change, its Undo button no longer applies, and Edit › Undo takes back the newest change first.

---

## the-window.mdx: add to the end of "More than one window"

A window can't be made smaller than 927 by 560 points, which leaves room for the sidebar and one month of the Budget screen.

---

## keyboard-shortcuts.mdx: rows for the "Anywhere" table, after ⌘1 to ⌘7

| <kbd>⌘</kbd><kbd>[</kbd> | Go back to the previous page |
| <kbd>⌘</kbd><kbd>]</kbd> | Go forward again |

## keyboard-shortcuts.mdx: In Wrapped table (from #248), Home is "First moment" and End is "The whole year"

## keyboard-shortcuts.mdx: add to the tour paragraph, if the article mentions the tour

While the Budget screen tour shows a card, <kbd>⌘</kbd><kbd>[</kbd> goes back a card instead.

---

## accounts.mdx, bills.mdx and goals.mdx: one sentence each

- accounts.mdx, after the Close Account… paragraph: "A toast confirms it with an **Undo** button, and Edit › Undo works too."
- bills.mdx, where ending a bill is described: "A toast says the bill ended and has an **Undo** button."
- goals.mdx, after closing a goal: "A toast confirms it with an **Undo** button, so a goal closed by mistake comes straight back."
