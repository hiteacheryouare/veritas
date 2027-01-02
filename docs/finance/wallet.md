# The Wallet: gift, credit, debit and transit cards

Status: ruled by Fred, 2026-12-26, at Ryan's request. Ryan decided every open question the same day (WAL-9). Builds on classification.md (CLS-n), statements.md (ST-n), debt.md (DEBT-n), to-budget.md (TB-n), bills.md (BL-n), snapshot.md (SNAP-n) and forecasting.md (FC-n). Amounts are integer cents (CLS-12.15), all made up. Nothing here divides, so nothing rounds. All sums are checked integer additions.

Ryan has decided (2026-12-26):

- The Wallet is its own page, beside Budget and Bills. Accounts stay in their sidebar groups (Cash, Credit, Investments & Other assets, Loans). Gift and transit cards get one new sidebar group. Used-up cards leave the sidebar.
- A credit or debit card stores only its last four digits, expiry date and the name on the card. Never the full number or security code.
- A gift or transit card's number and PIN are encrypted in the budget file under one password per budget (argon2 and chacha20poly1305). A forgotten password can't be recovered. Balances and history never need it.
- A gift card at zero is offered to be put away under "Used Up", and can come back if a refund lands. Expiry dates are optional.

Layout and artwork are the design's (ws/wallet-design). How design, expiry, last four digits and name on card are encoded in an export is the export audit's (ws/export-audit, docs/export-audit.md).

## WAL-1 A card is not always an account

A **card** is something in your wallet: a name, a design and a few details. An **account** holds money or owes it. Only an account has a balance.

| Card kind | What it is in the books | Cards per account |
|---|---|---|
| **Gift** | Its own account | Exactly one. The account is the card |
| **Transit** (any reloadable stored-value card), balance tracked | Its own account | Exactly one |
| **Transit**, counted when loaded (TR-2) | **No account** | none |
| **Credit** | A face on a liability account that already exists | Any number |
| **Debit** | A face on an asset account that already exists | Any number |

- **WAL-1.1** A face holds no money. Adding, renaming or removing one writes no row and no budget amount.
- **WAL-1.2** Two physical cards that share one balance are two faces on one account (a card for each person). Two cards with separate balances are two accounts. Rows do not record which face was used, so there is no spending by cardholder.
- **WAL-1.3** A credit face needs an account with no loan details; a debit face needs an account that isn't a gift or transit card. A credit face's account is on budget. A debit face's account may be off budget. A debit face can't be added to an account with stated values, but one already there stays when a value is entered. Adding a face pins the account's side (`kind = liability` for credit, `asset` for debit, ST-9.1 rule 1), so an overdrawn checking account with a debit card stays Cash.
- **WAL-1.3a** The side is checked before it is pinned. A credit face is refused on an account whose label or pinned `kind` is an asset, or whose side is not set and whose balance is above 0. A debit face is refused on an account whose label or pinned `kind` is a liability, or that is off budget with no side set and a balance below 0. An on-budget account with no side set may take a debit face when overdrawn.
- **WAL-1.3b** The account wins. When a change to an account breaks WAL-1.3 or WAL-1.3a for a credit or debit card on it, such as moving a credit card's account off budget or giving it another type, the change succeeds and the card is removed in the same undo step. The result names each card removed. A card that didn't suit its account before the change, as a file can bring in, is left alone (WAL-8 says when it isn't applied). A default face (WAL-1.4) that nobody changed isn't stored, so it only stops showing, isn't named in the result, and returns when the account suits it again.
- **WAL-1.4** Every open account whose effective label is Credit card (ST-11.10.5) appears in the Wallet with a default face, without being added. Debit cards are added by the person.
- **WAL-1.5** Other prepaid cards:

  | Card | Kind | Why |
  |---|---|---|
  | General prepaid gift card (Visa, Mastercard), store credit | Gift | Bought or given once and spent down |
  | Campus, laundry, toll or arcade card | Transit | Reloaded, and spent with one provider |
  | Government food benefit card | Transit, always tracked | Reloaded, restricted money (set aside under GC-2) |
  | Payroll card, a benefit paid onto a spend-anywhere card, a reloadable prepaid card used as a bank account | A debit face on an ordinary Cash account | It is spending money like checking, with no envelope of its own |
  | HSA or other benefit debit card | A debit face on that account, if you keep one | The card is only a way into the account |

  A monthly or single-ride **pass** holds no money. Buying it is an expense, and it is not a Wallet card in this round.

## WAL-2 Figures on cards and on the page

All figures come from the core, as of today, from the same balances the sidebar shows (ST-9.6).

### WAL-2.1 On each card

| Card | Money figure | Words | Never shown |
|---|---|---|---|
| Gift | Its account's balance | What is left. Below 0: how much it is short | A percentage, meter or "of" amount |
| Transit, tracked | Its account's balance | What is left, with the date of the card's latest row | A percentage or meter |
| Transit, counted when loaded | **None**, not 0 | "Counted as spent when loaded" | Any balance |
| Credit | Its account's balance | Below 0: owed, as a positive amount. Above 0: credit. 0: nothing owed | Limit, available credit, statement balance, due date |
| Debit | Its account's balance, signed as the sidebar shows it | The account's name | A balance of its own |

- Cards on one account show the same figure, and each says so. A credit card says it has one balance with the other card, by that card's name. With two or more others, or one with the same name as this card, it gives the number of other cards instead. A debit card's figure word names the account ("shared in Checking"). No line implies that each card has a balance, limit or debt of its own.
- There is no meter because refunds, reloads and balance corrections leave no honest "started with" amount.
- Details, when set: expiry date; last four digits and name on the card (credit, debit). A gift or transit card's number and PIN show only after the password. While locked, none of its digits show, and its balance does.

### WAL-2.2 At the top of the page

Each is shown only when there is a card for it to count.

- **Left on gift cards:** the sum of `max(0, balance)` over open gift card accounts.
- **On transit cards:** the same over open tracked transit accounts.
- **Owed on credit cards:** the sum of `max(0, -balance)` over the **distinct** open accounts with a credit face. An overpaid card shows its credit on the card and does not reduce what you owe on another.

No other total: no sum of stored value against card debt, no "wallet worth", and no debit total (a bank balance is already in the accounts list, and adding only the accounts that happen to have a card is an arbitrary slice of your cash). No sum is ever taken over faces.

### WAL-2.3 In the sidebar

Credit and debit accounts stay where they are (ST-9.2) and are not listed again. The new group lists gift and tracked transit accounts that are open, and any closed one that still holds money (GC-7.5a), so no money is missing from the sidebar. A closed card at 0 is not listed. No account is in two groups and no subtotal counts it twice. Its subtotal is the plain sum of the listed balances, like every group (ST-9.6). Net worth and the statements count each account once, as always (ST-2).

## WAL-3 Credit cards are already treated like money

**Nothing changes.** A credit card is an on-budget account. A purchase is spending in its envelope when you swipe. Paying the bill is a transfer between budget accounts: no envelope, not spending (CLS-4 row 4, DEBT-7, `server/transactions/transfer.ts:25-45`). The balance reduces budget cash, because Actual's envelope sheet sums every budget account (`server/budget/base.ts:111-125`). There is no separate card-payment envelope, as Actual has none.

## WAL-4 Debit cards are your bank account

A debit card shows its account's balance and opens its account's register. A purchase made with it is a row on that account. It has no balance, envelope, register or close of its own. Removing a face touches nothing else. Closing the account takes its faces out of the Wallet.

## WAL-5 Storage and account type

- **WAL-5.1** `veritas_card` holds one row per card: kind, account (empty only for a transit card counted when loaded), name (faces and counted-when-loaded cards only, because a gift or tracked transit card's name **is** its account's name), design, picture, expiry, order, card envelope and whether budget follows purchases (gift and tracked transit; a counted-when-loaded card keeps its envelope only), last four and name on card (credit and debit), and the put-away date (set by putting away, cleared by bringing back or when the account returns open; a card closed in Actual has none). `veritas_card_move` holds set-asides and their card accounts (GC-2.6). Neither holds a secret.
- **WAL-5.1a** The encrypted number and PIN are in their own native table, `card_secrets (card_id, nonce, ciphertext)`, with the password salt and settings in `card_vault`. Neither has a `veritas_*` twin, and neither is part of the data that exports, reports, snapshots, the AI bridge or logs are built from. Only unlocking and editing a card reads them.
- **WAL-5.2** A gift or tracked transit account is **always on budget**, type **Cash** (ST-11), with `kind = asset` pinned. What makes it a card is its `veritas_card` row, not an account label. "Move Off Budget", loan details and valuations are refused for it.
  - Why on budget: Actual gives rows in off-budget accounts no category (`docs/actual-format.md` 4.2), so what you bought would vanish from envelopes, Expenses and tax categories, and would read as a change in asset value (CLS-4 row 11).
- **WAL-5.3** An existing account can be made a gift or transit card when it is on budget, has a balance of 0 or more, and has no loan details, valuations or face. That writes the card row and `kind = asset` only. This covers accounts imported from Actual.
- **WAL-5.4** `classify` never reads `veritas_card` (CLS-3.5, CLS-7). **Nothing in this file adds a kind or a row to CLS-4.**

## WAL-6 Numbers and PINs

- **WAL-6.1** A credit or debit card accepts exactly four digits, or nothing, for its number. There is no field for a full number, security code or PIN, and the core refuses more than four digits.
- **WAL-6.2** A gift or transit card's number and PIN are encrypted under the budget's one password. Plaintext is never written to disk, including local snapshots, backups and undo history. An erase can be undone while the budget stays open (the encrypted bytes are kept in memory only). Erased bytes are overwritten in the document (`secure_delete`); older backups and snapshots still hold them encrypted. Undo doesn't change that, so the guide says it, and nothing in the app says an erased number is gone everywhere. Erasing one card's number or PIN, or deleting or removing the card that holds them, asks nothing first (Ryan, 2027-01-01). Erasing them all for a forgotten password still asks, because Undo can't bring those back (WAL-6.5).
- **WAL-6.3** **A number or PIN never goes into an export, not even encrypted:** not the Actual zip, CSV, OFX, QIF or JSON, and not a PDF or share card. The export's loss list says so. Nor do they reach a snapshot, the bridge, any AI app or a suggestion, and the plain text reaches no log, error message, undo name, or any name, payee or note Veritas writes.
- **WAL-6.3a** **A picture on a gift or transit card stays out of every export too**, and out of the AI snapshot, because a photo of the card can show its number. It stays in the budget file, its backups (the `.veritas` copy, not the Actual zip beside it) and its snapshots. A credit or debit card's picture is in the Actual and JSON files. A card that comes back from an export keeps everything else and shows its built-in design. A card's kind can't change. If it ever can, a picture goes when a card becomes a gift or transit card, or stops being one.
- **WAL-6.4** Last four digits and the name on a card are not sent to a snapshot, the bridge, an AI app or a log.
- **WAL-6.5** No figure depends on the password. A forgotten one loses the numbers and PINs and nothing else.
- **WAL-6.5a** Changing the password encrypts every number and PIN again under a new random key and replaces the password, in one transaction, so a failure or a crash leaves the old password working. One that was already damaged stays as it was. The old password still opens copies of the budget made before the change (documents, backups and snapshots), so what they held can still be read there, including numbers that haven't changed since. It opens nothing saved after the change, even for someone who has one of those copies too. Changing the password isn't an undo step, and earlier edits to a number or PIN can still be undone.
- **WAL-6.5b** A new password needs at least 8 characters, when it is first set and when it changes. Unlocking never checks the length. An accented letter, a flag, or an emoji with its skin tone and joined parts is one character.
- **WAL-6.5c** When what the password is checked against is damaged, no password works. Erasing the numbers and PINs is the way out, and no figure changes.
- **WAL-6.6** A card or account name that contains 8 or more digits in a row, ignoring spaces and dashes, is refused on the card form, so a number isn't typed where it would be exported. Notes are the person's own text and are not scanned.

## WAL-7 The rest of Veritas

- **Reports, statements, Money flow, tax, report cards, Wrapped:** no card-specific rule. All follow CLS-4.
- **Forecast:** gift and transit accounts change only by rows scheduled on them. A spending baseline never posts to one (it takes the next account by FC-3's rule). Income rows on them are left out of income baselines. Spending from them stays in spending baselines, so the projection errs low once a card runs out.
- **Goals:** a goal may be a card envelope, and what is on the card counts as saved. Closing the goal or envelope releases it as usual (TB-13), after which the card has no envelope (GC-2.3).
- **To Budget actions** (TB-3, TB-4) only add to envelopes, so they never draw from a card envelope.
- **Age of money:** unchanged, because it is Actual's figure. Every money-in row in a budget account that isn't a budget-to-budget transfer is a bucket, card loads included (`desktop-client/src/components/reports/spreadsheets/age-of-money-spreadsheet.ts`, `makeIncomeQuery`).
- **Snapshot and bridge:** a gift or transit account is listed like any account, with `cardKind` (`gift` or `transit`). A closed one at 0 is omitted (SNAP-1.2). Faces and card details are not sent.
- **Suggestions:** none creates, loads, updates, closes or reads a card. A categorize on a gift or transit row applies GC-2, and states the budget move on its card.

## WAL-8 In Actual

Actual has no cards. Everything a card does to money is something Actual already has, so nothing needs translating.

| In Veritas | In Actual |
|---|---|
| Gift or tracked transit card | An **on-budget** account |
| Already had it, or switching a transit card to tracking | Actual's own starting balance: payee "Starting Balance", category "Starting Balances", `starting_balance_flag`, cleared (`server/accounts/app.ts:579-590`, `payees.ts:18-36`) |
| A gift or other income | A row in an income category |
| Bought or reloaded with your own money (transit reload, tracked) | A transfer between two on-budget accounts, with no category (`transfer.ts:25-45`) |
| Transit reload, counted when loaded | An ordinary categorized row on the paying account. The card itself is not an account |
| Purchase, fee, refund | An ordinary categorized row |
| Balance correction (Update balance) | An ordinary categorized row, no payee, note `Card balance updated`. It is not Actual's reconciliation adjustment, whose note and empty category differ (CLS-5) |
| Cash-out | A transfer from the card account |
| Set-aside | Ordinary budgeted amounts, with the month's movement note |
| Put away | A closed account with a 0 balance. No closing transaction |
| Brought back | The same account, open |
| Credit or debit face | Nothing. The account is unchanged |

**Proof, March 2027 table (WAL-10) computed Actual's way** (`server/budget/base.ts:111-149`):

- Balances are row sums: CHK 100000 - 10595 - 1500 + 340 = **88245**. A = 2500 - 2160 - 340 = **0**. B = 5000 - 5000 = **0**. C = 10000 - 4000 + 1200 = **7200**.
- Actual's budget income: 2500 (A's starting balance) + 5000 (the gift) = 7500. It counts a categorized starting balance, which Veritas's Income does not (CLS-9).
- Budgeted change: Gift cards +7200, Groceries +5000, Dining +2800, Books +2160, total 17160. To Budget = 20000 + 7500 - 17160 = **10340**.
- Available = budgeted + activity: Gift cards 7200 + 0 = **7200**; Groceries 59405 + 5000 - 6500 = **57905**; Dining 20000 + 2800 - 2800 = **20000**; Books 2160 - 2160 = **0**; Bank fees 595 - 595 = **0**.

Every figure matches GC and WAL-10, because Veritas wrote nothing Actual computes differently. A note line that makes card details readable in Actual (export-audit EXA-8, Ryan's to approve) changes no figure either.

**Coming back.** A card stays a card only if these survive: the account's id, the card's kind, card envelope and follow setting, the card-to-account link for each face, each transit card that has no account, and each set-aside's row, month, envelopes and amount (without the last, a later edit can't reverse it). The export audit decides how they are carried. Without them the accounts, rows and budget are intact and the person marks a card again (WAL-5.3); Veritas never guesses a card from its name. Numbers and PINs do not come back, so a returned card asks for them again. A gift, transit or credit card whose account returns off budget, and any card whose account returns deleted, is kept but not applied, and listed in the audit. A debit card's account may be off budget (WAL-1.3). Actual lets a card be edited, reconciled or closed with a balance; Veritas shows what the file says.

## GC-1 Gift cards

- **GC-1.1** A gift card is value held by a store or issuer that you spend down to zero. It is an account (WAL-5.2). It needs no number to work.
- **GC-1.2** The **card balance** is the sum of the account's live rows (CLS-1). Net worth includes it.
- **GC-1.3** The **card envelope** holds the budget for what is on the card: one per card, or none. Several cards may share one. A **set-aside** is a budget move, never a transaction.

## GC-2 Keeping the card's value out of To Budget

Money on one store's card can't pay the rent. Left in To Budget, it could be assigned to rent. So a card's value is set aside in its card envelope. These rules also serve tracked transit cards.

- **GC-2.1** Adding the first gift card preselects a shared envelope named "Gift cards" (kind `expense`), creating it if none exists (names match by CLS-13.1; several matches, ask). A group that already has a hidden or archived envelope with that name is passed over, since Actual allows one name once per group (`server/db/index.ts:467-476`). Its category group changes no figure and is an open product question (WAL-9). The person may pick any live, visible, non-income envelope, including a goal, or **none** ("leave it in To Budget"). For a store card, the envelope you'd spend it in is a good pick. Each card also has **Budget follows purchases**, on by default. Turned off, loads are still set aside (and a cash-out or a move between cards still carries the budget), but purchases, fees and refunds move nothing.
- **GC-2.2** A set-aside is the same write as Move budget: budgeted amounts change in the month of the row's date, with Actual's movement note (CLS-12.19). It is part of the same command and **one undo step** with the row that caused it. From To Budget, only `E`'s cell changes and the note reads `from To Budget`, as Actual writes it (`server/budget/actions.ts`, `coverOverspending`). An amount of 0 writes no cell and no note. The entry, or the import review, says what moved: the amount, from where and to where, and when that is less than the row, that too. Before saving, a money dialog says that To Budget will be below 0 when the save lowers it and leaves it there, in any month from the row's month through the current month (only the row's month when it is later). It gives the lowest such figure, and names the month when it isn't this one.
- **GC-2.3** When the card has no envelope, or its envelope is hidden, archived or deleted, there are no set-asides.
- **GC-2.4** Amounts, where `E` is the card envelope, `B` is the card balance from the rows already in the books before this one, and `A` is what `E` can give: the **lowest** of `max(0, available)` for `E` in each month from the row's month through the current month (only the row's month when it is later). The same measure applies to `X` on a refund. So a set-aside dated in the past never leaves a later month short.

  | Row on the card | Set-aside |
  |---|---|
  | Load of `R` by a gift, opening balance or other income (GC-3) | To Budget to `E`, `R - owed` |
  | Load of `R` with your own money | From the source the person picks to `E`, `R - owed`. Picking `E` moves nothing |
  | Purchase or fee of `P` in envelope `X`, `X` not `E` | `E` to `X`, `min(P, A, max(0, B))` |
  | Refund of `R` in envelope `X`, `X` not `E` | `X` to `E`, `min(R - owed, what X can give after the refund)` |
  | Cash-out transfer of `C` (GC-5.5) | `E` to To Budget, `min(C, A, max(0, B))` |
  | Negative row of `P` in an income category, or a negative starting balance (a gift taken back) | `E` to To Budget, `min(P, A, max(0, B))`. It undoes a load, so it runs with following off too |
  | Any row filed in `E` | none |

  **Money arriving.** A load or refund of `R` sets aside no more than it adds to what the card holds: `max(0, B + R) - max(0, B)`. The rest, `owed`, only brought the card back to 0 and is kept on the record. When a recorded row runs again on the same card, `owed` is not worked out from the balance: the row sets aside at most `max(0, amount - owed)` and keeps that `owed` (never more than the new amount). If the whole old amount was `owed`, what the edit adds is worked out from the balance like a new arrival, because the old amount can't say how much more was owed. Lines of a split use up the replaced lines' `owed` in line order, whichever sort of line each is. A row moved to another card is new there.

  The preselected source for your own money on a gift card is To Budget when it holds `R - owed`, and otherwise the person picks. TR-3.1 has the rule for a tracked transit card. In a split, the money put on the card runs first and then the other lines, in line order, each using what the earlier ones left. A transfer between two cards with different envelopes moves `min(C, A, max(0, B))` from the sender's `E` to the receiver's.
- **GC-2.4a** **Which row is which.**
  - **No picker** (Move Money, Make transfer, a scheduled transfer, an approved suggestion, a duplicate): the source is To Budget for a gift card, all of `R - owed`, even if To Budget ends below 0, and the line says so. For a tracked transit card, To Budget gives only what `E` lacks (TR-3.1).
  - **Card to card**, one envelope each way. Same envelope, or neither card has one: nothing. Only the receiver has one: as a load from an ordinary account. Only the sender has one: as a cash-out. "No envelope" includes GC-2.3's cases. The pair is one set-aside and one record, never two.
  - **A transfer with an off-budget account** is read by the category on the card row, like any other row. With no category, nothing moves.
  - **An opening balance paired as a transfer** is a transfer, not income (CLS-4 row 2).
  - **`B`** is the sum of the card's other live rows, of any date, leaving out this command's rows not yet run. **Available** is read with this row and the ones already run in the books, and the budget cells as they left them, so one command gives what its rows would give entered one at a time.
- **GC-2.5** The rule runs wherever Veritas first gives a card row an envelope: entry, quick entry, categorize, a rule (as the row arrives or applied to existing rows), import commit, bill posting, an approved suggestion. It lives in one place in the core.
  - **It runs last, on the rows as the command leaves them.** When a command splits a row after it is written, as a bill's rule link does for a loan (loans.md LN-5.10), the card sees the split lines and never the whole row: each line has its own envelope and its own record (GC-2.6), lines run in order (GC-2.4), and deleting the payment takes each back. Every preview runs on the same rows as the save (GC-X49).
  - A batch is applied one row at a time in date order (ties: file order, or the order the rows were entered), each row seeing what the earlier ones left.
  - A row with no envelope moves nothing until it gets one. An import matched to a row already entered moves nothing again, unless it changes the amount or date (an edit, GC-2.6).
  - **First** means the row is on a card and filed, or a transfer, and was not before. A new row, and a row moved onto a card from an ordinary account or from a card with another envelope or none (envelope already set or not), are first. A transfer or starting balance that stays on its card, or moves between cards that use one envelope, is already placed.
  - It never runs over history: importing a budget, or making an existing account a card (WAL-5.3), writes no set-aside.
- **GC-2.6** Every row the rule runs on gets a record: the row (each split line its own), the card account (both, for card to card), the card envelope used, the other side, the month, the amount, **0 included**, and `owed`. A card with no envelope, or a purchase, fee or refund with following off, gets no record.
  - **What counts as a change:** amount, date, envelope, account, a transfer's other account, or deletion. Notes, payee name, cleared, reconciled and order move nothing.
  - A changed recorded row is reversed and run again in the same undo step, with the **recorded** card envelope (even if now hidden or archived) and whether or not following is now on. A load from your own money that stays one keeps its recorded source, unless the person picks another.
  - A row moved to another card is reversed, then run as a new row on that card, with that card's envelope and follow setting. It runs there whether or not it had a record, so a row from a card with no envelope, or one that never moved budget, moves it on the new card. The exception is a row with no record moved between two cards that use one envelope: it moves nothing, because those cards hold the same in all. A load keeps its picked source, and one with no record is read as in GC-2.4a, No picker. A row moved to an ordinary account, or left with no envelope and no transfer, is only reversed and loses its record.
  - **One command, several recorded rows:** reverse them all first, then run all its rows in date order. Edit order never matters.
  - **Splits.** Splitting or unsplitting a recorded row reverses it and runs the new lines, in line order. A line that is new to the card is compared with the old lines it replaces that were filed or a transfer. An old line that was on a card with another envelope or none, and has no record, doesn't count. Lines are of two sorts: **money in or out of the card** (transfers and income), which is set aside whatever the follow setting, and **filed lines** (purchases, fees and refunds), which follow it. A new line is compared with the old lines of its own sort, or with all of them when there are none of its sort.
    - If any line it is compared with has no record, it moves nothing.
    - If all of them have records, it is that recorded row: it runs with the recorded card envelope, even if the card now has another one, whether or not following is now on, and after the card stopped tracking its balance (TR-3.5). A load from your own money takes the record of an old line that was one, so its recorded source is kept; otherwise the first line's record is used.
    - The exception is a filed line compared only with money in or out, all of it recorded. It is a new line, and runs with the card's envelope and follow setting as they are now. Where the account is no longer a tracked card (TR-3.5), it moves nothing.
    - A row never filed runs when its lines get envelopes.
  - **A rewritten load.** Splitting or unsplitting the paying row, such as to add a fee, replaces the row on the card. A new row on the same card account is the same load: it takes over the old row's record and recorded source, and if the old row was on the card with no record, the new one moves nothing. A new row on any other account is a new load.
  - A row that has an envelope, or is a transfer, but has no record (history, a row added in Actual, one entered while the follow setting was off) never moves budget when edited, unless the edit moves it to a card with another envelope.
  - A transfer between two cards has one record, on either side. Both sides go by it, also after one of the cards stopped tracking its balance (TR-3.5), so saving that side again without a change moves nothing.
  - Nothing is redone in the budget when a file comes back from Actual. A row changed there in amount, date or envelope keeps its record. A row deleted, split or moved off its card there loses it, and the import summary says what to move (import-export.md EXP-6.4).
  - Reversing follows the record even if the person has since moved that budget by hand, so an envelope can end up overspent. It is shown, not adjusted.
  - **Changed card envelope.** Reversals and re-runs use the recorded card envelope. When the card's envelope is now a different one, whatever the command nets into or out of the recorded envelope is then moved, in the current month and in the same undo step, on to or back from the card's envelope now (To Budget when it has none). A row on that card filed in the recorded envelope counts with its own amount, before and after; once it leaves the card it counts as 0. A transfer between two cards that shared the recorded envelope counts with its own amount on each side. Records keep the envelope they used. For card to card, this applies to each card's side. It does not apply when the recorded envelope is deleted, or the account is no longer a tracked card. A re-run is still limited by what the recorded envelope can give, so raising an old purchase may draw more on its own envelope.
  - **Deleted envelopes.** An envelope on a card or record that was deleted with its history moved is read through Actual's category mapping, as rows are (`server/budget/app.ts:378-422`). If both sides then name one envelope, reversing writes nothing. After a plain delete there is no envelope there: the reversal changes only the other side, and the difference lands in To Budget. A recorded source deleted this way is replaced as in GC-2.4a, No picker. Everything shown or preselected from a card or a record reads its envelope the same way: one deleted without its history moved reads as none (To Budget), and a recorded move whose two sides are now one envelope isn't shown.
- **GC-2.7** Envelope money is shared by all budget accounts, as in Actual. If the person has moved the card envelope's budget elsewhere by hand, later rows move only what is left, possibly nothing, and the purchase draws on its own envelope. No rule claims a card envelope's available equals the card balances, and no screen reconciles one to the other.
- **GC-2.7a** **Known limits.** The card envelope can hold more or less than its cards in these cases. Move budget puts any of them right.
  - Editing or deleting an earlier row does not re-run later rows. A purchase that was short stays short, and a load that paid off a debt since removed keeps its `owed`.
  - A transfer between two cards into a card below 0 moves the whole amount to the receiver's envelope (or moves nothing when they share one), so the envelopes can hold more than the cards by what the receiver owed. The same applies to a transfer that took the sender below 0 and is later changed after a card left the shared envelope.
  - Money the card envelope already held for a load, and that followed the card to a new envelope, stays there when the load is later cut or deleted.
  - A purchase raised after its card moved to another envelope is run again against the envelope it was recorded in (GC-2.6, Changed card envelope). That one may have given its money to the new envelope and have less left to give, so the purchase draws more on its own envelope, and the card's new envelope keeps the difference.
  - A row filed in the card's own envelope while the card is below 0, such as an Update balance up, moves nothing. The envelope then holds more than the card by the part of the row that only brought the card back to 0, and the envelope of the purchase that overspent is short by the same.
- **GC-2.8** **Changing a card's envelope** moves what is on the card with it, in the current month, one undo step: `min(C, what the old place can give)`, from the old envelope (or To Budget) to the new one (or To Budget), where `C` is the lower of the balance as of today and the balance across all rows, and never below 0. The old place is the old envelope while it has money available, hidden or archived included; an old envelope that is deleted, or is hidden or archived with nothing available, counts as To Budget. Past set-asides and records are unchanged. Turning the follow setting off or on writes nothing.
- **GC-2.9** **The rule never runs, and no record changes, on:** undo and redo (they restore cells and records as they were); deleting, merging, hiding, archiving or closing an envelope; an account-level change (moving the paying account off budget, closing, renaming); merging or renaming payees; restoring a backup. A new row such a command writes, such as a closing transfer into a card, is an ordinary new row.

## GC-3 Where the value comes from

| Source | Row | Kind (CLS-4) | Net profit | Net worth |
|---|---|---|---|---|
| **Already had it** when you added it | starting balance (WAL-8) | `starting_balance`, row 2 | none | up |
| **Received as a gift** | income category the person picks | `income`, row 12 | up at receipt | up |
| **From an employer** | income category | `income` | up | up |
| **Promotion, referral or sign-up bonus** with no purchase of yours behind it | income category | `income` | up | up |
| **Bought for yourself** (cash, debit or credit card) | transfer from the paying account | `internal_transfer`, row 4 | none | none |
| **Refund or store credit** for something you bought | the original purchase's envelope | negative `expense`, row 13 | up | up |
| **Rewards earned by your own spending**, or a discount or bonus value on a card you bought | positive row in the card envelope, or one the person picks | negative `expense` | up | up |
| **Bought to give away** | **no card** | an ordinary `expense` on the paying account | down | down |

- **GC-3.1** A card you bought is one expense, counted when you spend it. Buying it is a transfer, and so is paying the credit card bill afterwards (DEBT-7).
- **GC-3.2** A purchase fee is a separate expense: split the payment into the transfer and the fee.
- **GC-3.3** If an imported bank row for buying a card was filed as spending, turn it into the transfer (IMP-12). Keeping both counts it twice.
- **GC-3.4** A gift is income, as cash received as a gift is (CLS-2). Recording it as an opening balance would later show the spending with no income behind it. "Already had it" is for value held before you started tracking it, including a gift dated before the budget began.
- **GC-3.5** A reload is any of these sources on an existing card. Money added from another account, or as income, pays the bill or paycheck it matches, as the same row typed in a register does (loans.md LN-5.10).
- **GC-3.6** A card bought to give away is a gift expense the day you buy it, even if you hand it over later. If you keep it, change that row into a transfer to a new card.
- **GC-3.7** **Tax.** Veritas sets no tax bucket on a card row and claims nothing about tax. The person may tag a row. The IRS says "Cash or cash equivalent items provided by the employer are never excludable from income" and that gift certificates redeemable for general merchandise are taxable ([IRS, De minimis fringe benefits](https://www.irs.gov/government-entities/federal-state-local-governments/de-minimis-fringe-benefits), read 2026-12-26). The employer may already include the value in W-2 wages. If a gross paycheck split (CLS-10) already includes it, record it there, with one split line that transfers the value to the card, and add no income row on the card.

## GC-4 Spending, refunds and fees

- **GC-4.1** A purchase is filed in the envelope for what you bought and is an `expense` (row 13). "Gift cards" is where value waits, not a kind of purchase.
- **GC-4.2** A purchase paid partly by card and partly another way is **two rows**, one in each account, because a split belongs to one account. Each carries what that account paid. Nothing is pro-rated.
- **GC-4.3** A refund is recorded on whatever actually received it. Back onto the card: a positive row on the card in the original envelope. It reduces Expenses in the refund's month and is never income (CLS-8 C-1).
- **GC-4.4** Activation, inactivity, replacement and cash-out fees are `expense` rows on the account that paid them, in an envelope such as Bank fees.
- **GC-4.5** A purchase larger than the card balance is not refused. The screen says how much the card is short and offers to put the rest on another account. How much the card is short is the part it can't pay: the purchase less what the card holds today, where a card at 0 or below holds nothing. The rest goes on another account only when the card pays some of it. A negative balance is shown as it is, never silently corrected.
- **GC-4.6** **Update balance.** The person types what the card actually says, `T`, 0 or more. Veritas writes one row for `D = T - balance`, in the card envelope (or one the person picks, required when there is none), note `Card balance updated`. `D < 0` is an expense, `D > 0` reduces expenses, `D = 0` writes nothing. `balance` is the card's balance as of today, and the row is dated today. Rows dated later are left as they are. The update row is written cleared, because the person read the figure from the card. Other rows the Wallet's forms write are uncleared. A card register offers this instead of reconcile adjustments, which carry no envelope and would leave the budget holding money that isn't there. The screen says to use Add money for value that was loaded. The core refuses a reconciliation adjustment on a gift or tracked transit account.
- **GC-4.7** A bill may be paid from a card.

## GC-5 Leftovers, expiry, loss and cash-out

- **GC-5.1** Veritas never writes off, expires or puts away a card on its own.
- **GC-5.2** Value the person gives up (expired, lost, not worth using) is Update balance to 0: an `expense`, because the money is gone and the envelope must stop holding it.
- **GC-5.3** A lost card the issuer replaces keeps its account and history. Only the number and PIN change.
- **GC-5.4** If written-off value comes back, enter a positive row in the same envelope. It reduces expenses that month.
- **GC-5.5** **Cash-out** is a transfer from the card to the account that received the money (row 4), not income. A fee taken from it is a separate expense row on the card.

## GC-6 Foreign-currency cards

Veritas keeps one currency per budget (CLS-12) and stores no exchange rates.

- **GC-6.1** A card in another currency is recorded in the budget's currency: the load at what it cost or what the person says it is worth, each purchase at its value in the budget's currency. The balance is that book value, not the number on the card.
- **GC-6.2** When the card is empty, Update balance to 0 books the difference in the card envelope.
- **GC-6.3** Nothing labels a balance with a foreign currency symbol.

## GC-7 Reaching zero: put away

- **GC-7.1** At a balance of 0, both across all rows and as of today, Veritas offers to **put the card away**. Declining leaves it open at 0, which changes no figure.
- **GC-7.2** Putting away is Actual's close: `accounts.closed = 1` (`server/accounts/app.ts:596-694`). It requires the 0 of GC-7.1. Actual allows a transfer at closing instead (`app.ts:670-694`); spending, cashing out or updating the balance first writes the same rows.
- **GC-7.3** The card leaves the sidebar and the open cards and is listed under **Used Up**. Its number and PIN are **kept**. The put-away step offers to erase them, and starts off.
- **GC-7.4** **Kept:** the account, name, every row, set-asides, notes, design and expiry. No report, statement, budget month, net worth history or Wrapped figure changes. A balance sheet dated while the card held value still lists it, labeled closed; one dated when it held 0 omits it (ST-2).
- **GC-7.5** **A row the person enters or imports for a put-away card** (a late refund) brings it back (`closed = 0`) in the same step, with a line saying so. "Brings it back" covers anything a person does that adds a row to it (entry, import, moving a row, a transfer entered from the other account, an approved suggestion), or changes its balance to something other than 0 (editing or deleting one of its rows). Other edits don't. The person can also bring it back by hand. Undo only restores what was there. A bill or scheduled transaction does not: it is not posted to a put-away card, and says why.
- **GC-7.5a** A card closed in Actual while it still holds money is listed under Used Up with its balance, marked as closed with money on it. It is not in "Left on gift cards" or "On transit cards" (open cards only), and net worth still counts it (ST-2).
- **GC-7.6** Putting away is not deleting. Veritas never offers Actual's forced close (`app.ts:629-668`), which deletes the rows, for a card. An account with no rows is deleted instead of closed, as Actual does (`app.ts:627`).

## GC-8 Expiry and what we may say

US federal rules, as of 2026: 15 U.S.C. 1693l-1 and Regulation E, [12 CFR 1005.20](https://www.law.cornell.edu/cfr/text/12/1005.20) (read 2026-12-26, Cornell LII text).

- A card may carry an expiry date only if the **funds** last at least 5 years from issue, or from the last load (1005.20(e)(2)).
- A dormancy, inactivity or service fee is allowed only after 1 year with no activity, at most one a calendar month, with the fee stated on the card (1005.20(d)).
- **Not covered:** loyalty, award and promotional cards, reloadable cards not marketed as gift cards, paper-only cards, phone-only cards, event-admission cards and cards not sold to the public (1005.20(b)). A transit or campus card may well be outside these rules.
- States may protect you further ([15 U.S.C. 1693q](https://www.law.cornell.edu/uscode/text/15/1693q)). For example, California requires cash on request for a balance under $15.00 ([Civil Code 1749.5(b)(2)](https://california.public.law/codes/ca_civ_code_section_1749.5), as of 2026).

Rules, for every card kind:

- **GC-8.1** The expiry date is the person's note of what is printed. Month-and-year means the last day of that month. A card is past its date when today is after it. **It changes no number** and never puts a card away. Veritas never fills in an expiry date the person didn't choose.
- **GC-8.2** For a gift card, copy may say: "This card's date has passed. The money may not have expired. Check with the issuer."
- **GC-8.3** Copy never says that gift cards don't expire, that a fee is illegal, that money on a card is safe for any number of years, or that the person can get cash back. It states no dollar threshold.

## TR-1 Transit cards: the choice

A reload moves your money somewhere you can only ride with. Counting it as spending then is slightly early. Waiting for each ride is exact only if every ride gets recorded, and if rides are forgotten the card's balance grows forever, Expenses read low and net worth reads high.

- **TR-1.1** Each transit card has one setting, chosen when it is added: **Count it when I load it** (default) or **Track the balance**.
- **TR-1.2** The default's error is bounded by what is on the card. Tracking's error grows until someone corrects it. That is why loading is the default.

## TR-2 Count it when loaded

- **TR-2.1** The card has no account and shows no balance.
- **TR-2.2** A reload is an ordinary expense on the account that paid, in the card's envelope (such as Transit). Nothing is recorded per ride. There is no Update balance.
- **TR-2.3** Money refunded from the card is a positive row in the same envelope on the account that received it: it reduces Expenses. A refundable card deposit is an expense when paid and a reduction when returned.
- **TR-2.4** Closing is removing the card. No figure changes.

## TR-3 Track the balance

- **TR-3.1** The card is an account (WAL-5.2). A reload is a transfer (row 4, not spending). Its card envelope `E` is the one rides are spent from, so a reload paid from money already in `E` moves no budget (GC-2.4). A load of `R` needs `N = min(R - owed, max(0, S - V))` from To Budget. `S` is the sum of max(0, balance) over the cards sharing `E`, this load included. `V` is the lowest available of `E` from the row's month through the current month, **not** floored at 0.
  - When `N` is 0, `E` is preselected. Otherwise To Budget is preselected if it holds `R - owed`, else the person picks.
  - With no picker, `N` moves from To Budget to `E`, as one record.
  - On an edit without a pick, this runs again when the recorded source was `E`, or To Budget with `amount + owed` below the row. A load wholly from To Budget keeps that. When the card no longer uses the recorded envelope, the part that envelope already held stays as it was and only the rest changes.
- **TR-3.2** A ride entered is an expense. **Nobody has to enter rides:** Update balance (GC-4.6) books everything since the last figure as one expense dated today, in the card envelope. So rides from an earlier month land in the month you update.
- **TR-3.3** An upward correction reduces expenses (a fare adjustment or refund). An unrecorded reload is a transfer, not a correction, and the screen says so.
- **TR-3.4** A refund to a bank account is a transfer back. Closing is GC-7, except that zero is normal for a transit card, so it is never offered for being at zero. The person closes it.
- **TR-3.5** **Switching.** To tracking: open the account at 0 and Update balance to what the card says (GC-4.6), dated today, in the card's envelope. That money was counted as spent when it was loaded, so the row lowers expenses and the rides count it once. With no card envelope the person picks one, and a card with nothing on it needs none. Value loaded before the budget began was never an expense here, so it lowers expenses all the same (known limit). For a card whose money was all loaded before the budget began, there is a way without that: remove the counted card, which changes no figure, and add it again as a tracked one with "Already had it" (GC-3). Its number and PIN go with the old card. To counting when loaded: Update balance to 0, which counts what was left as spent, then close the account and keep the card. Switching to counting is refused while the account would not be at 0 both today and across all rows, which is the case when rows dated after today don't net to 0. Neither rewrites a past row. After the second, the account is an ordinary closed account and the card has none. Its records stay, and a later change to one of those rows still follows GC-2.6 while the row stays on that account.

## TR-4 Auto-reload and commuter benefits

- **TR-4.1** A reload on a fixed date is a repeating schedule. BL-7's default filing is already right: counted when loaded, it is a **bill** (money leaving, not a transfer); tracked, it is a **scheduled transaction** (a move to your own asset account). A reload triggered by a low balance has no date and gets no schedule: record it when it happens.
- **TR-4.2** **Pre-tax commuter benefit** (US). [26 U.S.C. 132(f)](https://www.law.cornell.edu/uscode/text/26/132) (read 2026-12-26) lets an employer provide transit passes as a qualified transportation fringe, including when the employee chooses it over pay. A monthly limit applies and changes yearly; Veritas states and enforces no limit. In a gross paycheck split (CLS-10):
  - counted when loaded: one deduction line in the transit envelope, an `expense`;
  - tracked: one line that transfers the amount to the card, and the rides are expenses later.
  Gross wages stay as the pay stub shows them. Veritas sets no tax bucket.
- **TR-4.3** A benefit the employer adds **on top of** pay and that isn't on the stub is nothing to record when counting at load (you never paid it). Tracked, it is `income` with a set-aside.
- **TR-4.4** A government benefit card is always tracked: its load is `income`, set aside in the envelope it can buy (GC-2.4).

## WAL-9 Decided (Ryan, 2026-12-26)

1. **Budget follows a card purchase** by itself, with a line saying what moved and one undo for both. Each card can use another envelope or turn following off (GC-2).
2. **A shared "Gift cards" envelope** is preselected (GC-2.1).
3. **Foreign-currency cards** are recorded at their value in the budget's currency (GC-6). Fred's ruling, at Ryan's request.
4. **Transit** counts when loaded by default (TR-1.1).
5. **Putting a card away** keeps its number and PIN, with a choice, off at first, to erase them (GC-7.3).

Open, for Ryan (no figure depends on it): **which category group a new "Gift cards" envelope goes in.**
- (a) The first visible expense group that isn't Goals. No new group, no new word. Recommended.
- (b) A new group of its own, as goals get "Goals". It needs a name, and holds one envelope.
- (c) Ask when the first gift card is added. One more step on the card form.

## WAL-10 Worked examples (tests)

### Gift cards, March 2027

CHK is on budget with 100000. Before: To Budget 20000, Groceries 59405, Dining 20000, Bank fees 595, Books 0. Net worth 100000. Cards A "Bookshop", B "Mega-Mart", C "Corner Cafe", all with card envelope "Gift cards".

| # | Event | Rows | Set-aside | Gift cards available after |
|---|---|---|---|---|
| 1 | Add A, already had 2500 | A +2500 starting balance | To Budget to Gift cards 2500 | 2500 |
| 2 | B received as a gift | B +5000 income | To Budget to Gift cards 5000 | 7500 |
| 3 | Buy C for 10000, fee 595 | CHK -10595 split: -10000 to C, -595 Bank fees | To Budget to Gift cards 10000 | 17500 |
| 4 | 6500 of groceries, B pays 5000 | B -5000 Groceries, CHK -1500 Groceries | Gift cards to Groceries 5000 | 12500 |
| 5 | Meal on C | C -4000 Dining | Gift cards to Dining 4000 | 8500 |
| 6 | Part refunded to C | C +1200 Dining | Dining to Gift cards 1200 | 9700 |
| 7 | Book on A | A -2160 Books | Gift cards to Books 2160 | 7540 |
| 8 | A cashed out | A -340 to CHK | Gift cards to To Budget 340 | 7200 |
| 9 | A and B put away | none | none | 7200 |

Expected at March 31:

- Balances: CHK 88245, A 0, B 0, C 7200. Net worth **95445**.
- `income_total` 5000. `expense_total` = 595 + 6500 + 4000 - 1200 + 2160 = **12055**. `net_profit` -7055. Starting balances 2500.
- Equity: 100000 - 7055 + 2500 = **95445**.
- Budget: To Budget 10340, Gift cards 7200, Groceries 57905, Dining 20000, Books 0, Bank fees 0. They sum to 95445.

| Case | Setup | Expected |
|---|---|---|
| GC-X1 Late refund, next period | April: 2000 returned to B (put away), Groceries | B comes back with 2000. April `expense_total` -2000, `income_total` 0. Groceries to Gift cards 2000. March figures unchanged |
| GC-X2 Bought on credit, one payment for two statements | February: VISA -5000 to card D. March: VISA -3000 Fuel; CHK pays VISA 8000; D -5000 Dining | March expenses 8000 (Fuel 3000, Dining 5000). The card purchase and the 8000 payment count in neither month |
| GC-X3 Discounted card | CHK -4500 to E, E +500 in Gift cards, E -5000 Groceries | `expense_total` 4500 over the three rows. E is 0 |
| GC-X4 Bought to give | CHK -5000 Gifts | Expense 5000. No card |
| GC-X5 Negative leftover | Card holds 1000, purchase of 1200 saved as entered | Balance -200, shown. Set-aside at most 1000. Splitting into card -1000 and CHK -200 leaves 0. Put away is not offered at -200 |
| GC-X6 Fee then write-off | Card 2500, inactivity fee -300, Update balance to 0 | Rows -300 and -2200, both expenses. Gift cards falls 2500 in all |
| GC-X7 Foreign card | Gift loaded at 5400, purchases 3200 and 2100 Dining, Update balance to 0 | Third row -100. `expense_total` 5400 |
| GC-X8 Card envelope is the spending envelope | Envelope Groceries, gift 5000, groceries -5000 | Load sets aside 5000, purchase moves nothing. Groceries budgeted +5000, activity -5000 |
| GC-X9 No card envelope | Gift 5000, then -5000 Dining | To Budget +5000, no set-aside, Dining activity -5000 |
| GC-X10 Clamp | Card 5000, Gift cards available 3000, purchase 4000 Dining | Set-aside 3000 |
| GC-X11 Delete | Delete row 5 of the March table right after entering it | C +4000, Gift cards +4000, Dining budgeted -4000, one undo step |
| GC-X12 Employer value on a paycheck split | Gross 102500 including 2500 card value, tax -20000, transfer -2500 to the card, deposit 80000 | Income 102500, expenses 20000, card 2500, counted once |
| GC-X13 History | Put A away, rerun the March reports | Identical to the cent |
| GC-X14 Split over two envelopes | Card 5000, Gift cards 5000, one purchase split Dining -3000, Books -1500 | Set-asides 3000 to Dining, 1500 to Books. Card 500, Gift cards 500 |
| GC-X15 Past month | February: card loaded 5000. March: 3000 moved by hand from Gift cards to Groceries. Then a purchase dated in February, 4000 Dining | February can give 5000, March 2000: set-aside **2000**, in February. Gift cards is 3000 in February and 0 in March |
| GC-X16 Dated before the set-aside | Card loaded in February, purchase dated January | January can give 0: nothing moves |
| GC-X17 Edit later | A recorded -4000 Dining row (moved 4000) becomes -2500 Groceries | Dining budgeted -4000, Groceries +2500, Gift cards +4000 - 2500 = +1500. One undo step |
| GC-X18 Larger than the balance | Card 1000, Gift cards 5000, purchase 1200 | Set-aside 1000. Card -200 |
| GC-X19 Import with a rule | Card 5000, Gift cards 5000. File has -3000 (March 3) and -3000 (March 2), a rule files both in Dining | March 2 moves 3000, March 3 moves 2000. Card -1000 |
| GC-X20 Moved by hand | Card 5000, Gift cards 0 (all moved), purchase 4000 Dining | Nothing moves, the record holds 0, Dining pays. Editing the row later runs the rule again |
| GC-X21 Following off | Card loaded 5000, then -2000 Dining | The load sets aside 5000. The purchase moves nothing |
| GC-X22 Change envelope | Card 3000, Gift cards available 3000, card envelope changed to Dining | 3000 moves from Gift cards to Dining this month |
| GC-X23 No picker | To Budget 2000, Move Money 5000 from CHK to a gift card | To Budget -3000, Gift cards +5000 |
| GC-X24 Gift taken back | Card 5000, Gift cards 5000, a -5000 income row | Gift cards to To Budget 5000. To Budget ends where it was before the row |
| GC-X25 Moved to another card | Cards J (envelope Gift cards) and K (envelope Fun), each 5000 and fully set aside. A -4000 Dining row on J moves to K | J 5000, K 1000. Gift cards 5000, Fun 1000, Dining budgeted +4000 |
| GC-X26 One envelope between two cards | 3000 from a card with none to a gift card using Gift cards; then 3000 back | To Budget to Gift cards 3000, then Gift cards to To Budget 3000 |
| GC-X27 Bulk recategorize | Card 5000, Gift cards 5000. -3000 Dining (March 2, moved 3000), -3000 Dining (March 3, moved 2000). Both become Books | Dining budgeted back to 0. Books +3000 then +2000, whichever row is listed first |
| GC-X28 Deleted envelope | Record: 4000 from Gift cards to Dining. Dining deleted, history moved to Food. Then the row is deleted | Food budgeted -4000, Gift cards +4000 |
| GC-X29 Splitting | A -5000 row becomes -3000 Dining and -2000 Books. Card 5000, Gift cards 5000 | Already filed with no record: nothing moves. Never filed: 3000 and 2000 move |
| GC-X30 Brought back by a delete | Card loaded 4000, one -4000 purchase, put away. The purchase is deleted | Card open, balance 4000, the set-aside reversed |
| GC-X31 Not a change | A recorded row's note is edited, then it is cleared | No budget cell, note or record changes |
| GC-X32 Refund after overspending | Card 1000, purchase 1200 Dining (moved 1000), refund 1200 Dining | Dining to Gift cards 1000, `owed` 200. Card 1000, Gift cards 1000, Dining as it began |
| GC-X33 Refund, shared envelope | Card 5000 in Groceries, which has 59405 of its own. Buy, then refund, 4000 Dining | Groceries 64405, Dining as it began |
| GC-X34 Load after overspending | Card 1000, purchase 1200, load 5000 (own money, income, or from a card with no envelope) | To Budget to Gift cards 4800. Card 4800. Its date changes: still 4800 |
| GC-X35 Load edited after spending | Load 5000, buy 4000, the load's date changes | Gift cards 1000 |
| GC-X36 Split of a load that paid off 200 | Income row 1000 (moved 800) becomes 150 and 850 | 0 with `owed` 150, and 800 with `owed` 50 |
| GC-X37 Deleted after the envelope changed | Card 5000, buy 2000 Dining, card moves to Fun with 3000, the purchase is deleted | Dining to Gift cards 2000, then Gift cards to Fun 2000. Fun 5000 |
| GC-X38 Earlier month, envelope changed | February load 5000, card moves to Fun in March, the load is deleted | Gift cards and Fun budgeted 0 in both months |
| GC-X39 Filed in the old envelope | Card 5000, buy 2000 filed in Gift cards, card moves to Fun with 3000, the purchase becomes 2500 | Fun to Gift cards 500 |
| GC-X40 Filed in the old envelope, then moved | As X39, but the purchase of 2000 moves to CHK, or to a card in Books that holds 3000 | Gift cards to Fun 2000. Fun 5000. Gift cards -2000 on CHK. On the other card, Books to Gift cards 2000 first, so Gift cards 0 and Books 1000 |
| GC-X41 Shared envelope, then changed | A 5000 and B 0, both in Gift cards. 2000 from A to B. A moves to Fun with 3000. The transfer is deleted | Gift cards to Fun 2000. Fun 5000, Gift cards 0 |
| GC-X42 A load corrected upward | Card -200. A load of 100 (`owed` 100) becomes 5000 | `owed` 200, set aside 4800 |
| GC-X43 Income split into a refund and income | Card -200, income 1000 (`owed` 200, moved 800) becomes a refund of 150 in Dining and 850 income | Refund `owed` 150, moves 0. Income `owed` 50, moves 800 |
| GC-X44 Opening balance made a transfer | A opens with 5000 in Gift cards. B holds 8000 and has no envelope. A's opening row becomes a transfer from B | A 5000, B 3000. Gift cards 5000, not 10000. Deleting the transfer: Gift cards 0 |
| GC-X45 The same, in one envelope | A opens with 5000 and B with 8000, both in Gift cards. B buys 5000 in Dining. Make transfer pairs that row with A's opening row | A 5000, B 3000. Gift cards 8000, not 13000. Dining is unchanged, because its row and the budget that followed it both leave |
| GC-X46 Moved onto a card with an envelope | A 5000 with no envelope. B 5000 in Gift cards. 2000 bought on A in Dining, moved to B, back to A, then to B again | On A nothing moves and there is no record. On B, Gift cards to Dining 2000 with a record of -2000. Back on A, Dining to Gift cards 2000 and no record. On B again, as before. The same from CHK in place of A |
| GC-X47 A load moved onto a card with an envelope | 3000 from CHK to A, which has no envelope. The card side moves to B, then back to A | To Budget to Gift cards 3000 with a record of +3000. Back on A, Gift cards to To Budget 3000 and no record |
| GC-X48 Moved within one envelope, no record | A 3000 and B 0, both in Gift cards, which holds 3000. A's load from CHK is history, with no record. The card side moves to B | Nothing moves and there is no record. Gift cards 3000, not 6000 |
| GC-X49 A loan payment split after it is written | A loan at 6% a year that owed 590846. Its monthly 4000 bill was paid from J in January as 2954 interest and 1046 principal, so it owes 589800, and a month's interest is 589800 x 6% / 12 = 2949. Card J 10000, Gift cards 10000. The February and March dates are waiting. A typed 4000 from J on the February date, filed in Loan principal, is linked by the bill's rule and split into 2949 interest and 1051 principal | J 6000, Gift cards 6000. Two set-asides, 2949 to Loan interest and 1051 to Loan principal, each on its own line, none on the parent. The preview shows the same two. Deleting the payment: J 10000, Gift cards 10000, both loan envelopes as before |

### Transit, April 2027

| Case | Setup | Expected |
|---|---|---|
| TR-X1 Counted when loaded | CHK -2000 Transit | Expense 2000. No balance, no account |
| TR-X2 Its refund | CHK +500 Transit in May | May expense -500, income 0 |
| TR-X3 Tracked | Transit available 2000 before. Add the card with 300 already on it, set aside to Transit (2300). CHK to card 2000, paid from Transit. Ride -275. Update balance to 650 | Update row = 650 - 2025 = **-1375**. April expenses 1650. Card 650, Transit available 650. CHK fell 2000. Net worth change -1650 + 300 |
| TR-X4 Commuter deduction, counted when loaded | Gross 100000, tax -20000, Transit -5000 | Deposit 75000, income 100000, expenses 25000 |
| TR-X5 Same, tracked | Gross 100000, tax -20000, -5000 to the card. Transit available 0 | Income 100000, expenses 20000, card +5000. With no picker, To Budget to Transit 5000 |
| TR-X6 Benefit card | Load 30000 income, set aside to Groceries, buy 12000 | Card 18000. Groceries budgeted +30000, activity -12000. Purchase moves nothing |
| TR-X7 Switch to tracking | Reload 2000 counted when loaded. Switch with 1200 left. Ride 1200 | Expenses 2000, then 800, then 2000. Net worth +1200 at the switch, back after the ride. No budget moves |
| TR-X8 Switch there and back | Reload 2000, switch with 1200 left, switch back with 1200 left | Expenses 2000 and the same net worth as before both |
| TR-X9 Load the envelope can't cover | Card 3000, Transit available 3000, load 2000 | To Budget to Transit 2000 |
| TR-X10 Load it covers in part | Card 0, Transit available 1500, load 4000 | To Budget to Transit 2500 |
| TR-X11 A covered load is edited | Transit available 4000, load 4000 from Transit, ride 3000, then the load's date changes | Nothing moves |
| TR-X12 Shared envelope | Another card 3000 and Transit available 3000, load 2000 on an empty card | To Budget to Transit 2000 |
| TR-X13 Edited after the envelope changed | Load 4000, of which To Budget gave 2500. The card moves to Fun. The load becomes 4600 | Net: To Budget down 600, Fun up 600, Transit unchanged |
| TR-X14 Load and fee in one split | Card 0, Transit available 2000. A split on the card: 2000 from CHK, -200 filed in Transit | Nothing moves. Transit 1800, as when the two rows are entered apart |
| TR-X15 Saved again after switching | Gift card A holds 5000. A split on the transit card: 1500 from A, 500 filed in Presents. The transit card stops tracking. The split is saved twice with only a new note | Nothing moves either time. Gift cards 3500, Transit 0 |

### Wallet figures

CHK 88245 with two debit faces. VISA -7500 with two credit faces. A second card account overpaid at +2000. Gift cards at 7200, 0 (put away) and -200. A tracked transit card at 650. A transit card counted when loaded.

| Figure | Expected |
|---|---|
| Left on gift cards | **7200** (not 7000) |
| On transit cards | **650** |
| Owed on credit cards | **7500** (not 15000 for two faces, not 5500 netted) |
| Each CHK debit face | 88245, marked shared. No debit total |
| Each VISA face | owed 7500, marked shared |
| New sidebar group subtotal | 7200 - 200 + 650 = **7650** |
| Net worth | 88245 - 7500 + 2000 + 7200 - 200 + 650 = **90395**, each account once |

## WAL-11 Tests the code must have

1. Every WAL-10 row in the core: balances, classification, `net_profit`, the equity identity, budgeted and available per envelope, To Budget, the three page totals and each card's figure.
2. GC-2.4 clamps at 0 for a negative envelope and a negative card, and a back-dated row reads every month up to the current one. Split lines consume in order.
3. Each GC-2.5 path applies the same set-aside, a budget import applies none, and edit, delete and undo restore budget cells exactly (GC-X14 to GC-X22).
4. A face writes no row and no budget cell, and never changes a total.
5. Refusals, each writing nothing: move off budget, loan details, valuation, put away at a non-zero balance, forced close, more than four digits on a credit or debit card, a number in a name.
6. A late entered or imported row brings a put-away card back, and a bill posting to one is not posted.
7. WAL-6: cards with a recognizable number and PIN, then a search of every export and output for the plain text and the encrypted bytes. A wrong password changes no figure.
8. Oracle: the March file exported to Actual gives the WAL-8 figures. Export, import, export is identical, and cards are still cards.
9. Forecast: a gift or transit account is never a baseline's posting account, and its income is not in an income baseline.
10. GC-X23 to GC-X31, and GC-2.9: each listed command leaves budget cells and records untouched.
11. Random histories in date order, with switching, refunds after overspending and loads the card envelope can't cover: after every step, what card rows and their moves left in a card envelope is at most what its cards hold, spending equals the money that really left, and a load with no picker never leaves a transit envelope shorter than it was.
12. WAL-6.3a: pictures on a gift and a transit card with recognizable bytes are in no export, and one on a credit card is.
