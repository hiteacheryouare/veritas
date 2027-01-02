use veritas_domain::{AccountGroupId, PayeeId, ScheduleId, TransactionId};
use veritas_domain::{
	AccountId, BudgetData, CategoryGroupId, CategoryId, CivilDate, CoreError, GoalId, Note, Row,
};
use veritas_domain::{ScenarioEventId, ScenarioId};
use veritas_rules::{PostRequest, RuleBook};
use veritas_session::make_transfer::make_transfer;
use veritas_session::{
	CancelToken, SnapshotReason, accounts, bills, categories, goals, identity, payees, scenarios,
	transactions, writes,
};

use crate::forecast::{ScenarioChange, core_change};

use crate::accounts::TransactionDraft;
use crate::bills::BillDraft;
use crate::records::{NewAccount, NumberStyle};

use veritas_engine::EnvelopeSheet;

use crate::budget::{civil_date, edit, envelope, money, year_month};
use crate::closing::{self, BudgetPlace, SplitRow};
use crate::custom_reports::{self, CustomReportSettings};
use crate::dashboards::{self, WidgetConfig};
use crate::interest::{InterestChanges, InterestCommand, InterestPreview};
use crate::rules::{self, RuleDraft, RuleSource};
use crate::wallet::WalletCommand;
use crate::{Month, StatementPacketText};
use veritas_reports as reports;

/// A user action. Each one is a single transaction and a single undo step.
/// Workstreams add commands through `contract` PRs.
#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum Command {
	RenameAccount {
		account_id: String,
		name: String,
	},
	/// Sets an envelope's budgeted amount for a month (R-BUD-1).
	SetBudget {
		month: Month,
		category_id: String,
		amount: i64,
	},
	/// Moves budget between envelopes, or to or from To Budget when an id is
	/// `None` (R-BUD-4). It's never a transaction.
	MoveBudget {
		month: Month,
		amount: i64,
		from_category_id: Option<String>,
		to_category_id: Option<String>,
	},
	/// Covers an overspent envelope from another, or from To Budget when
	/// `from_category_id` is `None`. `amount` `None` covers all of it (R-BUD-4).
	CoverOverspending {
		month: Month,
		category_id: String,
		from_category_id: Option<String>,
		amount: Option<i64>,
	},
	/// Moves each row's budget into an envelope overspent in `month`, which
	/// ends at zero (TB-14). The rows must add up to the shortfall.
	CoverFromSeveral {
		month: Month,
		category_id: String,
		rows: Vec<SplitRow>,
	},
	/// Holds part of To Budget for next month, clamped as Actual clamps it.
	HoldForNextMonth {
		month: Month,
		amount: i64,
	},
	ResetHold {
		month: Month,
	},
	/// v25, docs/finance/to-budget.md TB-3: covers each overspent envelope
	/// from To Budget, then tops envelopes up to Actual's stored monthly goal,
	/// never past the To Budget left. Refused, with `toBudgetActions`' reason,
	/// when that read disables the row.
	AssignToUnderfunded {
		month: Month,
	},
	/// v25, TB-4: budgets each active goal's monthly suggestion from To
	/// Budget, never past what is left. The current month only.
	FundGoalsMonthly {
		month: Month,
	},
	/// v57, TB-12: budgets the envelopes a gross-split paycheck spent from,
	/// each up to what the paycheck took from it, never past the To Budget
	/// left. Re-planned from the sheet; `NotFound` for a transaction that is
	/// gone, `Invalid` ("not a gross-split paycheck", "There's nothing to assign right now.")
	/// when there is nothing to write. One undo step, "Assign Withholding".
	AssignWithholding {
		transaction_id: String,
	},
	/// Rolls an overspent balance into next month instead of To Budget, from
	/// `month` on.
	SetCarryover {
		month: Month,
		category_id: String,
		carryover: bool,
	},
	/// A category's note (R-BUD-6). Blank text removes it.
	SetCategoryNote {
		category_id: String,
		text: String,
	},
	/// v40. A category group's note. Blank text removes it.
	SetCategoryGroupNote {
		group_id: String,
		text: String,
	},
	/// A new category at the top of its group (R-BUD-5). Its id comes back in
	/// the `Change`.
	CreateCategory {
		group_id: String,
		name: String,
	},
	RenameCategory {
		category_id: String,
		name: String,
	},
	/// Moves a category before `before_category_id` in `group_id`, or to the end
	/// of it. Income and expense categories stay among their own kind.
	MoveCategory {
		category_id: String,
		group_id: String,
		before_category_id: Option<String>,
	},
	/// Showing a category again also ends its archive.
	SetCategoryHidden {
		category_id: String,
		hidden: bool,
	},
	/// Hides a category and records when, keeping all its history (R-BUD-5).
	/// What the app offers instead of delete for a category with history.
	ArchiveCategory {
		category_id: String,
	},
	/// Shares out this month's available among `rows`, or covers a shortfall
	/// from them, then archives the envelope (TB-13). The rows must add up to
	/// it, and are empty at zero. `balance` is the available they were chosen
	/// for; one that has moved since is `Invalid`. `move_later_to` takes the
	/// budget in later months, which stays when it is `None`.
	CloseEnvelope {
		category_id: String,
		balance: i64,
		rows: Vec<SplitRow>,
		move_later_to: Option<BudgetPlace>,
	},
	/// Deletes a category with no history (`Session.categoryHistory` is empty).
	/// One with history answers `Invalid`.
	DeleteCategory {
		category_id: String,
	},
	/// Deletes a category and moves all its history and budget to another, as
	/// Actual does. Irreversible in Actual, so the app shows its explicit
	/// confirmation first; in Veritas it is still one undo step.
	DeleteCategoryMovingHistory {
		category_id: String,
		to_category_id: String,
	},
	CreateCategoryGroup {
		name: String,
	},
	RenameCategoryGroup {
		group_id: String,
		name: String,
	},
	/// Moves a group before `before_group_id`, or to the end.
	MoveCategoryGroup {
		group_id: String,
		before_group_id: Option<String>,
	},
	SetCategoryGroupHidden {
		group_id: String,
		hidden: bool,
	},
	/// A goal as a new envelope at the top of the Goals group, created if the
	/// budget has none. `target_date` is `YYYY-MM-DD`; `icon` is checked as
	/// `SetGoalIcon` checks it (v18). The goal's id comes back in the `Change`
	/// (R-GOAL-1, D36).
	CreateGoal {
		name: String,
		target: i64,
		target_date: Option<String>,
		icon: Option<String>,
		color: Option<String>,
	},
	/// `CloseEnvelope` for a goal's envelope, which also closes the goal
	/// (DEBT-8.3, GOAL-10).
	CloseGoal {
		goal_id: String,
		balance: i64,
		rows: Vec<SplitRow>,
		move_later_to: Option<BudgetPlace>,
	},
	/// Shown again, and `reached` if the envelope holds the target this
	/// month, else `active`. `reachedMonth` is kept (DEBT-8.2).
	ReopenGoal {
		goal_id: String,
	},
	/// Hides a closed goal's "new activity" notice until something new
	/// happens in its envelope (GOAL-6, D72). No money moves.
	DismissGoalActivity {
		goal_id: String,
	},
	/// A new target on the same goal: back to active, first reached month kept
	/// (D71). A closed goal is `Invalid`: reopen it first (DEBT-8.2).
	RetargetGoal {
		goal_id: String,
		target: i64,
		target_date: Option<String>,
	},
	/// v18: the goal's icon, an SF Symbol name or exactly one emoji, kept only
	/// in Veritas's goal table; `None` or empty clears it. Moves no money.
	SetGoalIcon {
		goal_id: String,
		icon: Option<String>,
	},
	/// v27. What the account shows beside its name (R-ACC). One pick replaces
	/// the others; `Monogram` removes the row. Actual's account row, name
	/// included, is untouched.
	SetAccountIdentity {
		account_id: String,
		pick: crate::AccountIdentityPick,
	},
	/// v27. The emoji beside a category's name: its own, none, or back to the
	/// name's suggestion.
	SetCategoryEmoji {
		category_id: String,
		pick: crate::CategoryEmojiPick,
	},
	/// A new account at the end of its list, with its transfer payee and, for
	/// a non-zero balance, a starting-balance row (R-ACC-1, §4.8). The id is
	/// the `account` entity in the `Change`.
	CreateAccount {
		account: NewAccount,
	},
	/// Before `before_account_id`, or to the end, among the accounts it is
	/// listed with.
	MoveAccount {
		account_id: String,
		before_account_id: Option<String>,
	},
	/// Writes only the flag, as Actual does: no category or transaction changes.
	SetAccountOffBudget {
		account_id: String,
		off_budget: bool,
		/// v87, INT-6.12: where savings' interest goes when the account moves
		/// on budget. `nil` is `OffBudgetFlipPreview.interest`'s own choice.
		#[uniffi(default = None)]
		interest_category_id: Option<String>,
	},
	SetAccountGroup {
		account_id: String,
		group_id: Option<String>,
	},
	CreateAccountGroup {
		name: String,
	},
	RenameAccountGroup {
		group_id: String,
		name: String,
	},
	MoveAccountGroup {
		group_id: String,
		before_group_id: Option<String>,
	},
	/// Its accounts leave the group.
	DeleteAccountGroup {
		group_id: String,
	},
	/// Blank text removes the note.
	SetAccountNote {
		account_id: String,
		text: String,
	},
	/// Actual's close (§4.9). With no rows the account is deleted instead. A
	/// non-zero balance needs `transfer_to_account_id`: a "Closing account"
	/// transfer moves it there, with `category_id` on this side when the money
	/// leaves the budget.
	CloseAccount {
		account_id: String,
		transfer_to_account_id: Option<String>,
		category_id: Option<String>,
		/// v87, INT-6.7: the bank's last interest, added before the balance
		/// moves. Refused while an earlier month's interest is waiting.
		#[uniffi(default = None)]
		final_interest: Option<i64>,
	},
	ReopenAccount {
		account_id: String,
	},
	/// A typed row (R-ACC-2, R-ACC-4): rules fill what was left empty, or it
	/// is saved as typed with a "may need Actual" note when a rule can't run
	/// (D64). Transfers get their counterpart; categories are learned (§4.5).
	/// The new id is the first `transaction` entity in the `Change`.
	AddTransaction {
		transaction: TransactionDraft,
	},
	/// Edits in place without rules; split lines keep their rows by id, and
	/// the transfer hooks run (§4.2, §4.3).
	EditTransaction {
		transaction_id: String,
		transaction: TransactionDraft,
	},
	/// With its split lines and transfer counterparts.
	DeleteTransaction {
		transaction_id: String,
	},
	/// v47. `DeleteTransaction` for several rows as one undo step, taking a
	/// snapshot first when there is more than one. A row that an earlier
	/// row's cascade already removed is skipped, so selecting both legs of a
	/// transfer is fine. An id that is missing for any other reason is `NotFound`
	/// and nothing is written.
	DeleteTransactions {
		transaction_ids: Vec<String>,
	},
	/// A copy dated the same, uncleared, with its own transfer counterpart.
	/// `new_id` picks the copy's id, as `TransactionDraft.id` does.
	DuplicateTransaction {
		transaction_id: String,
		new_id: Option<String>,
	},
	/// Reconciled rows are skipped; split lines follow their parent.
	SetCleared {
		transaction_ids: Vec<String>,
		cleared: bool,
	},
	/// v45. Links two existing rows into one transfer (Actual's Make transfer):
	/// each gets the other account's transfer payee and the other row as its
	/// transfer, and no amount changes. Refused unless `canMakeTransfer`.
	MakeTransfer {
		transaction_ids: Vec<String>,
		/// v86, LN-17. The envelope for money coming into the budget, from
		/// `linkingQuestion`, in the same undo step. `nil` takes what that
		/// opens on.
		envelope: Option<EnvelopeChange>,
	},
	/// Unlocks a reconciled row, leaving it cleared.
	UnlockReconciled {
		transaction_id: String,
	},
	/// The optional reconcile adjustment for `statement - cleared`, today,
	/// cleared, through the rules (R-ACC-3, §4.7).
	AddReconcileAdjustment {
		account_id: String,
		statement_balance: i64,
	},
	/// v9. CLS-3.3: reclassifies every row of the category, past and future,
	/// so the shell confirms with `kindChangePreview` first.
	SetCategoryKind {
		category_id: String,
		kind: crate::money::CategoryKind,
	},
	/// v9. CLS-4.1's "created if none exists": a debt principal or savings
	/// category in "Savings and Debt", else "Debt" or "Savings", reused or
	/// created. A hidden group is reused and unhidden only with
	/// `unhide_group` (the user confirmed `kindCategoryPlan`), else `Invalid`.
	/// The new id is the `category` entity.
	CreateKindCategory {
		kind: crate::money::CategoryKind,
		name: String,
		unhide_group: bool,
	},
	/// v13. "What is this?" saved in one step: `envelope` creates, kinds or
	/// revives the envelope, then the transaction is added (`transaction_id`
	/// `nil`) or edited in it, as `addTransaction`/`editTransaction` would,
	/// with its category set to that envelope. One SQLite transaction and
	/// one undo step, so a refused transaction leaves no envelope behind. A
	/// split draft is `Invalid`.
	SaveTransactionWithEnvelope {
		envelope: EnvelopeChange,
		transaction_id: Option<String>,
		transaction: crate::accounts::TransactionDraft,
	},
	/// v80, RC-4.2: the payment gets the envelope and nothing else changes: its
	/// other side, the other account and the rules stay as they are. One undo
	/// step with whatever `envelope` does first. `Invalid` for a split, an
	/// off-budget row and a transfer between two budget accounts.
	FileTransaction {
		transaction_id: String,
		envelope: EnvelopeChange,
	},
	/// v12. CLS-4.1: shows the hidden or archived category of `kind` that
	/// `kindTarget` offered and the user confirmed, clearing its archive
	/// date and showing its group too if hidden. `Invalid` while a visible
	/// category has the kind, or for a category `kindTarget` didn't offer.
	ReviveKindCategory {
		kind: crate::money::CategoryKind,
		category_id: String,
	},
	/// v41. ST-11.4, ST-11.10.4: pins the account's side with one of the labels
	/// on its budget side (`code` from `AccountLabelChoice`). `Invalid` for the
	/// other side's labels and for an unknown code. Choosing what the account
	/// already holds writes nothing and adds no undo step.
	SetAccountType {
		account_id: String,
		label: String,
	},
	/// v63, VAL-2 and VAL-12.4: states the asset's value at the end of
	/// `date`. A value already on that date is replaced, keeping its history
	/// entry. The first value on an account whose kind is unset sets it to
	/// Asset in the same step. `Invalid` with VAL-2's text for a budget
	/// account, a closed one, one that can't be valued, a future date, a
	/// value below 0 or a date before the account's first entry.
	SetAssetValue {
		account_id: String,
		date: String,
		value: i64,
		note: Option<String>,
		today: String,
	},
	/// v63, VAL-10.3: a statement's value (source `statement`), after its
	/// review. It replaces a value on the same date; the same value from a
	/// statement on that date again changes nothing. Refused as
	/// `setAssetValue` is.
	SetStatementValue {
		account_id: String,
		date: String,
		value: i64,
		today: String,
	},
	/// v63, VAL-2.7: changes a value's date, amount or note as one edit.
	/// Moving it onto another value's date replaces that one.
	EditAssetValue {
		value_id: String,
		date: String,
		value: i64,
		note: Option<String>,
		today: String,
	},
	/// v63, VAL-3.4: deleting the opening value keeps its amount as a real
	/// starting balance when anything else depends on it
	/// (`assetValueDeletePreview` says so first).
	DeleteAssetValue {
		value_id: String,
	},
	/// v63, VAL-12.1.
	SetAssetValueCadence {
		account_id: String,
		cadence: crate::valuations::ValueCadence,
	},
	/// v63, VAL-12.4: one value today per account, as one undo step. Leave
	/// skipped and blank rows out. v87: `rates` holds the answers about loan
	/// rates, in the same step.
	UpdateAssetValues {
		values: Vec<crate::valuations::AccountValue>,
		today: String,
		#[uniffi(default = [])]
		rates: Vec<crate::interest::AccountRateAnswer>,
	},
	/// v63, VAL-2.6: the closing value, then the close, as one undo step.
	/// `closeAccount` refuses a valued account whose balance isn't 0 with
	/// "Enter what it was worth on the closing date, or 0 if it's gone."; this is the way.
	CloseValuedAccount {
		account_id: String,
		date: String,
		value: i64,
		today: String,
	},
	/// v9. R-DEBT-1: replaces the terms; a `nil` field clears it.
	SetLoanTerms {
		account_id: String,
		terms: crate::money::LoanTerms,
	},
	/// v9. R-DEBT-2, DEBT-6: the payment as a split, its principal line a
	/// transfer to the loan. The payment's id is the first `transaction` entity.
	RecordLoanPayment {
		payment: crate::money::LoanPaymentDraft,
	},
	/// Locks every cleared row when the cleared balance equals the statement,
	/// and records the reconcile either way.
	FinishReconcile {
		account_id: String,
		statement_balance: i64,
	},
	RenamePayee {
		payee_id: String,
		name: String,
	},
	/// Actual's merge (§4.5): transfer payees are left out, mappings follow.
	MergePayees {
		target_payee_id: String,
		payee_ids: Vec<String>,
	},
	SetPayeeFavorite {
		payee_id: String,
		favorite: bool,
	},
	SetPayeeLearnCategories {
		payee_id: String,
		learn: bool,
	},
	/// Saves a custom report's edited settings in Actual's format. Only the
	/// columns that changed are written (R-REP-4).
	SaveCustomReport {
		settings: CustomReportSettings,
	},
	/// Moves or resizes a dashboard widget, clamped to Actual's 12-column
	/// grid and the type's minimum size. Nothing else about it changes. Since
	/// v80 a `y` below zero puts an Actual card above Veritas's own, which
	/// moves the rest of the page down.
	PlaceWidget {
		widget_id: String,
		x: i64,
		y: i64,
		width: i64,
		height: i64,
	},
	/// A new bill: an Actual schedule with the rule it owns, stored as
	/// Actual's schedule editor writes them (R-BILL-1, R-BILL-4). `bill_id`
	/// picks the new id, as `TransactionDraft.id` does; it comes back as the
	/// `schedule` entity in the `Change`. Inputs Actual would mis-evaluate
	/// are refused with `Invalid`.
	CreateBill {
		bill_id: Option<String>,
		bill: BillDraft,
	},
	/// Saves the editor over a bill. Only the schedule's own conditions and
	/// its plain amount and category actions change; the next date resets
	/// only when the date or account did (D65).
	EditBill {
		bill_id: String,
		bill: BillDraft,
	},
	/// v86, LN-2. `createBill` (`bill_id` `nil`) or `editBill` for a bill that
	/// pays a loan, with its principal's envelope made, given its kind or
	/// shown again in the same undo step. `bill.category_id` is ignored.
	SaveBillWithEnvelope {
		envelope: EnvelopeChange,
		bill_id: Option<String>,
		bill: BillDraft,
	},
	/// v78, BL-7 rules 4 and 5: files a schedule as a bill, a paycheck or a
	/// scheduled transaction. Only Veritas's own row changes, and no figure
	/// does. Refused with `Invalid` when its direction doesn't allow it.
	FileBill {
		bill_id: String,
		filing: crate::bills::BillFiling,
	},
	/// v78: a schedule's symbol, emoji or uploaded picture, kept only in
	/// Veritas. An ended one can change too.
	SetBillIcon {
		bill_id: String,
		pick: crate::bills::BillIconPick,
	},
	/// Pause and End are both Actual's Complete; only the label differs.
	PauseBill {
		bill_id: String,
	},
	EndBill {
		bill_id: String,
	},
	/// v78: Actual's Delete, the schedule and its rule. Transactions it
	/// already added stay, and Paid still counts them (BL-7 rule 16).
	DeleteBill {
		bill_id: String,
	},
	/// Actual's Restart: the next date is reset from today.
	ResumeBill {
		bill_id: String,
	},
	/// R-BILL-3 Paid: posts the bill with this amount and date, through its
	/// rules, and pays its unpaid dates by amount, oldest first (LN-5.4). A
	/// rule Veritas can't run refuses it with `Invalid` and writes nothing
	/// (D60). v86: `payment` replaces the fields.
	PayBill {
		payment: crate::bill_tools::BillPayment,
	},
	/// Skips the next occurrence, or v86, LN-5.2, lets go of what is left of
	/// one paid in part. A one-time bill has nothing to skip to. v86: nothing
	/// is written, and the answer is `Invalid`, when `occurrence`
	/// (`BillCard.date`) isn't what would be skipped any more.
	SkipBill {
		bill_id: String,
		occurrence: Option<String>,
	},
	/// v86, LN-5.9: gives one date still to come its own amount, a magnitude.
	/// `nil` goes back to the bill's. `Invalid` once anything is paid on it.
	SetBillDateAmount {
		bill_id: String,
		date: String,
		amount: Option<i64>,
	},
	/// Actual's "Post transaction", dated `occurrence`, or "Post transaction
	/// today". Posted before that date, the bill moves to the date after it,
	/// or ends when none follows; otherwise the next date moves once the
	/// daily service sees it paid. v78: `occurrence` is checked as
	/// `PayBill`'s is, and a bill with no live account is refused. v86:
	/// `showed` is too.
	PostBillNow {
		bill_id: String,
		occurrence: String,
		showed: Option<crate::BillFigure>,
		dated_today: bool,
	},
	/// A rule from the sentence editor, stored as Actual's API stores it
	/// (R-RULE-2). The id is the `rule` entity in the `Change`.
	CreateRule {
		draft: RuleDraft,
	},
	/// Parts the draft leaves unchanged keep their stored text. A bill's rule,
	/// or one shown as "Edit in Actual", answers `Invalid`.
	EditRule {
		rule_id: String,
		draft: RuleDraft,
	},
	/// `Invalid` while a bill (schedule) uses the rule, as in Actual.
	DeleteRule {
		rule_id: String,
	},
	/// "Apply to existing": runs only the rule's actions on the chosen rows,
	/// overwriting what's there, with the transfer hooks. The session snapshots
	/// first. A rule Veritas can't run here answers `Invalid` and writes nothing.
	ApplyRule {
		source: RuleSource,
		transaction_ids: Vec<String>,
	},
	/// A new widget of Actual's `kind` on a dashboard, framed like
	/// `PlaceWidget`. Its id comes back in the `Change`: a `widget`, or since
	/// v80 a `reportCard` for one of Veritas's own kinds.
	AddWidget {
		page_id: String,
		kind: String,
		x: i64,
		y: i64,
		width: i64,
		height: i64,
		config: WidgetConfig,
	},
	RemoveWidget {
		widget_id: String,
	},
	/// v80. A second card with the same settings, under everything on its
	/// page. Its id comes back in the `Change`.
	DuplicateWidget {
		widget_id: String,
	},
	/// v80. Puts the card under everything on another page.
	MoveWidgetToPage {
		widget_id: String,
		page_id: String,
	},
	/// Writes only the settings that changed; keys Veritas doesn't show keep
	/// their stored text.
	SetWidgetConfig {
		widget_id: String,
		config: WidgetConfig,
	},
	/// Its id comes back in the `Change`.
	CreateDashboard {
		name: String,
	},
	RenameDashboard {
		page_id: String,
		name: String,
	},
	/// v35. Puts the page before `before_page_id`, or last when it's `nil`,
	/// and renumbers every page as Actual's `dashboard-move` does.
	MoveDashboard {
		page_id: String,
		before_page_id: Option<String>,
	},
	/// Deletes the page and its widgets. The last page can't be deleted.
	DeleteDashboard {
		page_id: String,
	},
	/// A new custom report with Actual's defaults for what `settings` doesn't
	/// hold. `settings.id` is ignored; the id comes back in the `Change`.
	CreateCustomReport {
		settings: CustomReportSettings,
	},
	/// v81. Anything a person does in the Wallet. `today` is the local date.
	/// `Session.performWithDetails` is for a form that also has a number or a
	/// PIN, which are never part of a command.
	Wallet {
		command: WalletCommand,
		today: String,
	},
	/// v87. Anything a person does about interest. `today` is the local date.
	/// v89: `shown` is what `interestChanges` gave and the person agreed to. The
	/// command is `Invalid` when it would do anything else by now.
	Interest {
		command: InterestCommand,
		today: String,
		#[uniffi(default = None)]
		shown: Option<InterestChanges>,
		/// v89. What the screen said when the person pressed its button.
		/// `Invalid` when it reads another way by now.
		#[uniffi(default = None)]
		previewed: Option<InterestPreview>,
	},
	/// v16. The name on every statement's header and on the tax summary
	/// (ST-3): trimmed, one line, at most 100 characters. Blank clears it, so
	/// the budget's name shows again. A `veritas_meta` row; the `setting`
	/// entity.
	SetEntityName {
		name: String,
	},
	/// v83. The statement packet of a statement year, as the app's own JSON,
	/// which the core never reads. No `content` removes it. With
	/// `is_continuing`, a save that follows another of the same packet joins
	/// its undo step, so one visit to the sheet undoes as one. The
	/// `statementPacket` entity.
	SetStatementPacket {
		year: i32,
		content: Option<String>,
		is_continuing: bool,
	},
	/// v83. Everything pinned to the sidebar, in order. The `pin` entity.
	SetPins {
		pins: Vec<String>,
	},
	/// v83. Packets and pins an earlier Veritas kept on this Mac, as one undo
	/// step. `pins` is every pin the budget should have afterwards.
	MoveIntoFile {
		packets: Vec<StatementPacketText>,
		pins: Vec<String>,
	},
	/// v53. The budget's currency, `code` as `currencies()` lists it, set the
	/// way Actual's Settings > Currency sets it: `defaultCurrencyCode`, and
	/// for a non-empty code also the currency's number format, whether
	/// fractions are hidden and the symbol's side and spacing. The empty code
	/// is "None" and writes `defaultCurrencyCode` alone. A code that isn't
	/// listed is `Invalid`; the budget's own code changes nothing. Stored
	/// amounts never change (CLS-12.15). Actual's own preference rows; the
	/// `format` entity.
	SetCurrency {
		code: String,
	},
	/// v56. `numberFormat` alone (CLS-12.24); the budget's own style is no
	/// change. Actual's preference row; the `format` entity.
	SetNumberFormat {
		style: NumberStyle,
	},
	/// v56. `hideFraction` alone, written as `true` or `false` (CLS-12.24);
	/// the `format` entity.
	SetHideFraction {
		hidden: bool,
	},
	/// v56. `currencySymbolPosition` alone: `before` when `symbol_first`, else
	/// `after` (CLS-12.24); the `format` entity.
	SetSymbolPosition {
		symbol_first: bool,
	},
	/// v56. `currencySpaceBetweenAmountAndSymbol` alone, written as `true` or
	/// `false` (CLS-12.24); the `format` entity.
	SetSymbolSpace {
		space: bool,
	},
	/// v69. Onboarding's paycheck answer as one expected income bill
	/// (docs/finance/bills.md BL-5): "Paycheck", About `amount` in Wages,
	/// waiting for Paid. Writes nothing when the cadence varies, the account
	/// isn't a live open on-budget one, or a "Paycheck" bill exists. An amount
	/// of 0 or less is `Invalid`, "Enter one amount more than zero."
	/// v70: `next_payday`, `YYYY-MM-DD` or `nil` for the rule 5 guess, starts
	/// the bill on that date and sets its days of the month (rules 16 and 17).
	/// A date before today, one whose weekend move lands before today, one
	/// past the cadence's longest gap, or a day that can't repeat monthly is
	/// `Invalid` with the reason.
	CreatePaycheckBill {
		amount: i64,
		cadence: crate::paycheck_bill::DepositCadence,
		account_id: Option<String>,
		next_payday: Option<String>,
	},
	/// v16. A category's TAX-2 bucket, or `nil` to clear it. Every bucket is
	/// allowed on every kind of category (`TaxCategoryBucket.oppositeDirection`
	/// says when its rows count as negative). The `categoryMeta` entity.
	SetCategoryTaxBucket {
		category_id: String,
		bucket: Option<crate::reports::TaxBucket>,
	},
	/// v68. Categories' buckets and tags' meanings as one undo step, "Change
	/// Tax Buckets", each written as `SetCategoryTaxBucket` or `SetTaxTag`
	/// writes it. An unknown or deleted category is `NotFound` and a tag
	/// `SetTaxTag` refuses is `Invalid`; either way nothing is written.
	/// Entries that keep what is stored write nothing, and a batch of only
	/// those is no change and no undo step. A category or tag named twice
	/// takes its last entry.
	SetTaxBuckets {
		categories: Vec<crate::tax_setup::TaxBucketChange>,
		tags: Vec<crate::tax_setup::TaxTagChange>,
	},
	/// v16. What a tag means on the tax summary, or `nil` to unmap it. One
	/// leading `#` is dropped; a blank tag, or one with whitespace or another
	/// `#` in it, is `Invalid` (TAX-1). Case-sensitive. The `taxTag` entity.
	SetTaxTag {
		tag: String,
		meaning: Option<crate::tax_setup::TaxTagMeaning>,
	},
	/// v40. A tag's color as `#RRGGBB` in any case, or `nil` for the theme's.
	/// Found by exact name; a tag only written in notes gets a row, and a
	/// deleted one comes back. Any other color text is `Invalid`. The `tag`
	/// entity.
	SetTagColor {
		tag: String,
		color: Option<String>,
	},
	/// v40. Actual's `createTag`: a new row, or the row of that name brought
	/// back with no color or description. The name must be one word without
	/// `#`, else `Invalid`.
	CreateTag {
		tag: String,
	},
	/// v98. A tag made in the tag list, with its color and description. A
	/// name a live tag has is `Invalid`; a deleted one's row comes back.
	AddTag {
		tag: String,
		color: Option<String>,
		description: Option<String>,
	},
	/// v98. Actual's `tags-rename`: the tag's name, and the tag in every note
	/// that carries it. What it means on the tax summary follows it. A name
	/// another tag has or had is `Invalid`; a tag with no live row is
	/// `NotFound`.
	RenameTag {
		tag: String,
		name: String,
	},
	/// v98. A tag's description, as typed. A tag with no live row is
	/// `NotFound`.
	SetTagDescription {
		tag: String,
		description: String,
	},
	/// v98. Hides tags from the suggestions, or shows them again. A tag with
	/// no row gets one.
	SetTagsHidden {
		tags: Vec<String>,
		hidden: bool,
	},
	/// v98. Deletes the tags' rows and leaves every note as written. One with
	/// no live row is `NotFound`, and then none is deleted.
	DeleteTags {
		tags: Vec<String>,
	},
	/// v98. Actual's `tags-discover`: a row for every tag in the notes that
	/// has no live one. With none to add it's no change and no undo step.
	DiscoverTags,
	/// v16. A new what-if (R-FC-2). Its id comes back as the `scenario`
	/// entity. A blank name, or one another what-if has
	/// (case-insensitively), is `Invalid`. v17: `firstEvent` makes the
	/// what-if with that line, checked as `AddScenarioEvent` checks one, in
	/// the same undo step. A refused line refuses the whole command, and
	/// `today` is required with a first event (`Invalid` without it).
	CreateScenario {
		name: String,
		first_event: Option<ScenarioChange>,
		today: Option<String>,
	},
	RenameScenario {
		scenario_id: String,
		name: String,
	},
	/// Deletes the what-if and its events. Real data is never touched.
	DeleteScenario {
		scenario_id: String,
	},
	/// A new line in a what-if. A line dated before `today` is `Invalid`
	/// (D67), and so are unknown or deleted accounts, categories and goals
	/// (`NotFound`).
	AddScenarioEvent {
		scenario_id: String,
		change: ScenarioChange,
		today: String,
	},
	/// Replaces a line, checked as a new one, so a line "in the past" can be
	/// re-dated to today or later.
	EditScenarioEvent {
		scenario_id: String,
		event_id: String,
		change: ScenarioChange,
		today: String,
	},
	RemoveScenarioEvent {
		scenario_id: String,
		event_id: String,
	},
	/// v45. Writes the rows of a bank file that `Session.importPreview`
	/// showed, as the user chose them: `choices` names a row by its index,
	/// and a row without a choice takes the preview's default. The file is
	/// read again and checked against the budget as it is now, so a stale
	/// review is `Invalid`. A file in another currency than the budget needs
	/// `confirm_currency`. `mark_cleared` marks the added and matched rows
	/// cleared. Takes a snapshot first, and is one undo step.
	ImportTransactions {
		request: crate::ImportRequest,
		choices: Vec<crate::ImportChoice>,
		mark_cleared: bool,
		confirm_currency: bool,
		/// v63. The statement's value as the review left it (VAL-10.1),
		/// written in the same step as the rows.
		value: Option<crate::ImportValue>,
	},
	/// v48. Writes a CSV as the review showed it (`Session.csvImportPreview`):
	/// the rows as chosen, and the categories and accounts the choices create,
	/// as one command, one Import snapshot and one undo step. The file is read
	/// again and checked against the budget as it is now, so a stale review is
	/// `Invalid`. `batch` names this import for `Session.csvTransferPairs`.
	ImportCsv {
		request: crate::CsvImportRequest,
		choices: Vec<crate::ImportChoice>,
		mark_cleared: bool,
		batch: String,
		/// v63. The value column's value as the review left it (CSV-4.12).
		value: Option<crate::ImportValue>,
	},
	/// v48. Links every pair as `makeTransfer` does, or none: a pair that is no
	/// longer valid refuses the whole set. One undo step, "Make Transfers".
	MakeTransfers {
		pairs: Vec<crate::TransferPairIds>,
	},
}

impl veritas_session::Command for Command {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		if !self.reads_sheet() {
			return self.plan_plain(data);
		}
		let sheet = EnvelopeSheet::compute(data, today(data))?;
		self.plan_with_sheet(data, &sheet)
	}

	/// R-REL-3: a bulk edit is one command that rewrites or deletes many of
	/// the user's transactions, budget cells or dashboard widgets at once.
	/// Single-row edits and flags that a second toggle restores rely on undo.
	fn snapshot_first(&self) -> Option<SnapshotReason> {
		match self {
			Command::MergePayees { .. }
			| Command::DeleteCategoryMovingHistory { .. }
			| Command::FinishReconcile { .. }
			| Command::DeleteDashboard { .. } => Some(SnapshotReason::BulkEdit),
			Command::ImportTransactions { .. } | Command::ImportCsv { .. } => {
				Some(SnapshotReason::Import)
			}
			Command::CloseEnvelope {
				move_later_to: Some(_),
				..
			}
			| Command::CloseGoal {
				move_later_to: Some(_),
				..
			} => Some(SnapshotReason::BulkEdit),
			Command::SetCleared {
				transaction_ids, ..
			}
			| Command::DeleteTransactions { transaction_ids }
				if transaction_ids.len() > 1 =>
			{
				Some(SnapshotReason::BulkEdit)
			}
			Command::ApplyRule { .. } => Some(SnapshotReason::RuleApply),
			_ => None,
		}
	}

	fn undo_name(&self, data: &BudgetData) -> Option<veritas_session::UndoName> {
		if let Command::Wallet { command, .. } = self {
			return command.core().ok()?.undo_name(data);
		}
		if let Command::Interest { command, .. } = self {
			return Some(command.undo_name(data));
		}
		if let Command::UpdateAssetValues { values, rates, .. } = self
			&& values.is_empty()
			&& !rates.is_empty()
		{
			return Some(veritas_session::UndoName::CheckRates);
		}
		if let Command::SetAssetValue { account_id, .. }
		| Command::SetStatementValue { account_id, .. } = self
			&& data
				.account_meta
				.get(&AccountId::new(account_id.as_str()))
				.and_then(|meta| meta.kind)
				.is_none()
		{
			return Some(veritas_session::UndoName::SetAccountType);
		}
		if let Command::SetPins { pins } = self {
			return Some(veritas_session::packets::pins_undo_name(data, pins));
		}
		if let Command::PayBill { payment } = self
			&& veritas_rules::schedule_route(data, &payment.id())
				.is_some_and(|route| route.receives())
		{
			return Some(veritas_session::UndoName::MarkReceived);
		}
		if let Command::SkipBill { bill_id, .. } = self
			&& bills::skips_the_rest(data, &ScheduleId::new(bill_id.as_str()))
		{
			return Some(veritas_session::UndoName::SkipTheRest);
		}
		Some(self.undo_kind(|payee_id| {
			data.payees
				.get(&PayeeId::new(payee_id))
				.is_some_and(|payee| payee.transfer_account.is_some())
		}))
	}

	fn reads_sheet(&self) -> bool {
		matches!(
			self,
			Command::SetBudget { .. }
				| Command::MoveBudget { .. }
				| Command::CoverOverspending { .. }
				| Command::CoverFromSeveral { .. }
				| Command::HoldForNextMonth { .. }
				| Command::ResetHold { .. }
				| Command::AssignToUnderfunded { .. }
				| Command::FundGoalsMonthly { .. }
				| Command::AssignWithholding { .. }
				| Command::SetCarryover { .. }
				| Command::ArchiveCategory { .. }
				| Command::CloseEnvelope { .. }
				| Command::DeleteCategoryMovingHistory { .. }
				| Command::CreateGoal { .. }
				| Command::CloseGoal { .. }
				| Command::ReopenGoal { .. }
				| Command::DismissGoalActivity { .. }
				| Command::RetargetGoal { .. }
				| Command::SetGoalIcon { .. }
				| Command::CreateAccount { .. }
				| Command::CloseAccount { .. }
				| Command::SetAccountOffBudget { .. }
				| Command::AddTransaction { .. }
				| Command::EditTransaction { .. }
				| Command::SaveTransactionWithEnvelope { .. }
				| Command::FileTransaction { .. }
				| Command::AddReconcileAdjustment { .. }
				| Command::CreateBill { .. }
				| Command::CreatePaycheckBill { .. }
				| Command::EditBill { .. }
				| Command::SaveBillWithEnvelope { .. }
				| Command::FileBill { .. }
				| Command::ResumeBill { .. }
				| Command::PayBill { .. }
				| Command::PostBillNow { .. }
				| Command::SetBillDateAmount { .. }
				| Command::RecordLoanPayment { .. }
				| Command::SaveCustomReport { .. }
				| Command::CreateCustomReport { .. }
				| Command::MakeTransfer { .. }
				| Command::MakeTransfers { .. }
				| Command::Wallet { .. }
		)
	}

	fn continues_last_step(&self) -> bool {
		matches!(
			self,
			Command::SetStatementPacket {
				is_continuing: true,
				..
			}
		)
	}

	fn load_source(&self) -> Option<veritas_engine::Envelope> {
		match self {
			Command::Wallet { command, .. } => command.core().ok()?.load_source(),
			_ => None,
		}
	}

	fn clears_schedule_run(&self, data: &BudgetData, today: CivilDate) -> bool {
		let ending = |id: &str| {
			data.schedules
				.get(&ScheduleId::new(id))
				.is_some_and(|schedule| !schedule.completed)
				&& bills::clears_schedule_run(data, &ScheduleId::new(id))
		};
		match self {
			Command::CreateBill { bill, .. }
			| Command::EditBill { bill, .. }
			| Command::SaveBillWithEnvelope { bill, .. } => bill.auto_post,
			Command::PauseBill { bill_id }
			| Command::EndBill { bill_id }
			| Command::DeleteBill { bill_id } => ending(bill_id),
			Command::ResumeBill { bill_id } => {
				bills::clears_schedule_run(data, &ScheduleId::new(bill_id.as_str()))
			}
			Command::PostBillNow {
				bill_id,
				occurrence,
				showed,
				dated_today,
			} => post_request(occurrence, *showed, *dated_today).is_ok_and(|request| {
				let id = ScheduleId::new(bill_id.as_str());
				bills::post_clears_schedule_run(data, &id, &request, today)
			}),
			Command::PayBill { payment } => payment.request().is_ok_and(|request| {
				bills::pay_clears_schedule_run(data, &payment.id(), &request, today)
			}),
			_ => false,
		}
	}

	fn plan_with_sheet(
		&self,
		data: &BudgetData,
		sheet: &EnvelopeSheet,
	) -> Result<Vec<Row>, CoreError> {
		match self {
			Command::Wallet { command, .. } => command.core()?.plan_with_sheet(data, sheet),
			Command::SetBudget {
				month,
				category_id,
				amount,
			} => edit(data, sheet, *month, |editor, month| {
				editor.set_budget(month, &live_category(data, category_id)?, money(*amount))
			}),
			Command::MoveBudget {
				month,
				amount,
				from_category_id,
				to_category_id,
			} => edit(
				data,
				sheet,
				*month,
				|editor, month| match from_category_id {
					Some(from) => editor.move_budget(
						month,
						money(*amount),
						&live_category(data, from)?,
						&envelope(to_category_id),
					),
					None => match to_category_id {
						Some(to) => editor.fund_from_to_budget(
							month,
							money(*amount),
							&live_category(data, to)?,
						),
						None => Err(CoreError::Invalid(
							"Choose an envelope to move budget to or from.".to_owned(),
						)),
					},
				},
			),
			Command::CoverOverspending {
				month,
				category_id,
				from_category_id,
				amount,
			} => edit(data, sheet, *month, |editor, month| {
				editor.cover_overspending(
					month,
					&live_category(data, category_id)?,
					&envelope(from_category_id),
					amount.map(money),
				)
			}),
			Command::CoverFromSeveral {
				month,
				category_id,
				rows,
			} => veritas_session::closing::cover_from_several(
				data,
				sheet,
				&live_category(data, category_id)?,
				year_month(*month)?,
				&closing::rows(rows),
			),
			Command::HoldForNextMonth { month, amount } => {
				edit(data, sheet, *month, |editor, month| {
					editor
						.hold_for_next_month(month, money(*amount))?
						.ok_or_else(|| {
							CoreError::Invalid("There's nothing in To Budget to hold.".to_owned())
						})
				})
			}
			Command::ResetHold { month } => edit(data, sheet, *month, |editor, month| {
				Ok(editor.reset_hold(month))
			}),
			Command::AssignToUnderfunded { month } => edit(data, sheet, *month, |editor, month| {
				crate::to_budget::plan_assign(editor, month)?.writes()
			}),
			Command::FundGoalsMonthly { month } => {
				let current = sheet.today().year_month();
				edit(data, sheet, *month, |editor, month| {
					crate::to_budget::plan_fund_goals(editor, month, current)?.writes()
				})
			}
			Command::AssignWithholding { transaction_id } => {
				crate::withholding::assign(data, sheet, transaction_id)
			}
			Command::SetCarryover {
				month,
				category_id,
				carryover,
			} => edit(data, sheet, *month, |editor, month| {
				editor.set_carryover(month, &live_category(data, category_id)?, *carryover)
			}),
			Command::CloseEnvelope {
				category_id,
				balance,
				rows,
				move_later_to,
			} => veritas_session::closing::close_envelope(
				data,
				sheet,
				&live_category(data, category_id)?,
				money(*balance),
				&closing::rows(rows),
				move_later_to.as_ref().map(closing::place).as_ref(),
			),
			Command::ArchiveCategory { category_id } => categories::archive_category(
				data,
				&CategoryId::new(category_id.as_str()),
				sheet.today(),
			),
			Command::DeleteCategoryMovingHistory {
				category_id,
				to_category_id,
			} => categories::delete_category_moving_history(
				data,
				sheet.months(),
				&CategoryId::new(category_id.as_str()),
				&CategoryId::new(to_category_id.as_str()),
			),
			Command::CreateGoal {
				name,
				target,
				target_date,
				icon,
				color,
			} => goals::create_goal(
				data,
				sheet,
				goals::NewGoal {
					name,
					target: money(*target),
					target_date: date(target_date)?,
					icon: icon.clone(),
					color: color.clone(),
				},
			)
			.map(|(rows, _)| rows),
			Command::CloseGoal {
				goal_id,
				balance,
				rows,
				move_later_to,
			} => goals::close_goal(
				data,
				sheet,
				&GoalId::new(goal_id.as_str()),
				money(*balance),
				&closing::rows(rows),
				move_later_to.as_ref().map(closing::place).as_ref(),
			),
			Command::ReopenGoal { goal_id } => {
				goals::reopen_goal(data, sheet, &GoalId::new(goal_id.as_str()))
			}
			Command::DismissGoalActivity { goal_id } => {
				goals::dismiss_goal_activity(data, sheet, &GoalId::new(goal_id.as_str()))
			}
			Command::SetGoalIcon { goal_id, icon } => {
				goals::set_goal_icon(data, &GoalId::new(goal_id.as_str()), icon.as_deref())
			}
			Command::RetargetGoal {
				goal_id,
				target,
				target_date,
			} => goals::retarget_goal(
				data,
				sheet,
				&GoalId::new(goal_id.as_str()),
				money(*target),
				date(target_date)?,
			),
			Command::CreateAccount {
				account: account @ NewAccount {
					savings_rate: Some(rate),
					..
				},
			} => accounts::create_with_rate(
				data,
				&veritas_domain::NewAccount::from(account),
				&rate.core()?,
				sheet.today(),
				now_ms(),
			),
			Command::CreateAccount { account } => accounts::create_account(
				data,
				&veritas_domain::NewAccount::from(account),
				sheet.today(),
				now_ms(),
			)
			.map(|(rows, _)| rows),
			Command::SetAccountOffBudget {
				account_id,
				off_budget,
				interest_category_id,
			} => accounts::set_off_budget(
				data,
				&AccountId::new(account_id.as_str()),
				*off_budget,
				interest_category_id
					.as_deref()
					.map(CategoryId::new)
					.as_ref(),
				sheet.today(),
			),
			Command::CloseAccount {
				account_id,
				transfer_to_account_id,
				category_id,
				final_interest: Some(interest),
			} => accounts::close_with_interest(
				data,
				&AccountId::new(account_id.as_str()),
				veritas_domain::Money::from_minor(*interest),
				transfer_to_account_id
					.as_deref()
					.map(AccountId::new)
					.as_ref(),
				category_id.as_deref().map(CategoryId::new).as_ref(),
				sheet.today(),
				now_ms(),
			),
			Command::CloseAccount {
				account_id,
				transfer_to_account_id,
				category_id,
				final_interest: None,
			} => accounts::close_account(
				data,
				&AccountId::new(account_id.as_str()),
				transfer_to_account_id
					.as_deref()
					.map(AccountId::new)
					.as_ref(),
				category_id.as_deref().map(CategoryId::new).as_ref(),
				sheet.today(),
				now_ms(),
			),
			Command::AddTransaction { transaction } => {
				let (mut rows, draft) = crate::accounts::draft(data, transaction)?;
				let with = writes::applied(data, &rows);
				let book = RuleBook::new(&with);
				let planned = transactions::add(&with, &draft, &book, now_ms())?;
				rows.extend(planned.rows);
				learn(data, rows, &planned.id, sheet.today())
			}
			Command::EditTransaction {
				transaction_id,
				transaction,
			} => {
				let (mut rows, draft) = crate::accounts::draft(data, transaction)?;
				let with = writes::applied(data, &rows);
				let book = RuleBook::new(&with);
				let id = TransactionId::new(transaction_id.as_str());
				rows.extend(transactions::edit(
					&with,
					&id,
					&draft,
					Some(&book),
					now_ms(),
				)?);
				learn(data, rows, &id, sheet.today())
			}
			Command::SaveTransactionWithEnvelope {
				envelope,
				transaction_id,
				transaction,
			} => {
				if !transaction.splits.is_empty() {
					return Err(CoreError::Invalid(
						"Choose the envelope for each line of a split instead.".to_owned(),
					));
				}
				let (mut rows, category) = envelope_rows(data, envelope)?;
				let with_envelope = writes::applied(data, &rows);
				let transaction = crate::accounts::TransactionDraft {
					category_id: Some(category.to_string()),
					..transaction.clone()
				};
				let save = match transaction_id {
					Some(id) => Command::EditTransaction {
						transaction_id: id.clone(),
						transaction,
					},
					None => Command::AddTransaction { transaction },
				};
				rows.extend(save.plan_with_sheet(&with_envelope, sheet)?);
				Ok(rows)
			}
			Command::FileTransaction {
				transaction_id,
				envelope,
			} => {
				let (mut rows, category) = envelope_rows(data, envelope)?;
				let with_envelope = writes::applied(data, &rows);
				rows.extend(transactions::file(
					&with_envelope,
					&TransactionId::new(transaction_id.as_str()),
					&category,
				)?);
				Ok(rows)
			}
			Command::AddReconcileAdjustment {
				account_id,
				statement_balance,
			} => payees::reconcile_adjustment(
				data,
				&AccountId::new(account_id.as_str()),
				money(*statement_balance),
				&RuleBook::new(data),
				sheet.today(),
				now_ms(),
			)
			.map(|planned| planned.rows),
			Command::CreateBill { bill_id, bill } => {
				let id = ScheduleId::new(
					bill_id
						.clone()
						.unwrap_or_else(veritas_actual::new_id)
						.as_str(),
				);
				crate::bill_editor::save(data, None, &id, bill, sheet.today())
			}
			Command::CreatePaycheckBill {
				amount,
				cadence,
				account_id,
				next_payday,
			} => {
				let account = account_id.as_deref().map(AccountId::new);
				let next_payday = next_payday
					.as_deref()
					.map(crate::budget::civil_date)
					.transpose()?;
				match veritas_session::paycheck_bill::paycheck_bill(
					data,
					money(*amount),
					(*cadence).into(),
					account.as_ref(),
					next_payday,
					sheet.today(),
				)? {
					Some(bill) => bills::create_bill(
						data,
						&ScheduleId::new(veritas_actual::new_id().as_str()),
						&bill,
						sheet.today(),
					),
					None => Ok(Vec::new()),
				}
			}
			Command::EditBill { bill_id, bill } => {
				let id = ScheduleId::new(bill_id.as_str());
				crate::bill_editor::save(data, Some(&id), &id, bill, sheet.today())
			}
			Command::SaveBillWithEnvelope {
				envelope,
				bill_id,
				bill,
			} => {
				let (mut rows, category) = envelope_rows(data, envelope)?;
				let with_envelope = writes::applied(data, &rows);
				let bill = BillDraft {
					category_id: Some(category.to_string()),
					..bill.clone()
				};
				let save = match bill_id {
					Some(id) => Command::EditBill {
						bill_id: id.clone(),
						bill,
					},
					None => Command::CreateBill {
						bill_id: None,
						bill,
					},
				};
				rows.extend(save.plan_with_sheet(&with_envelope, sheet)?);
				Ok(rows)
			}
			Command::FileBill { bill_id, filing } => veritas_session::filing::file_schedule(
				data,
				&ScheduleId::new(bill_id.as_str()),
				(*filing).into(),
				sheet.today(),
			),
			Command::ResumeBill { bill_id } => {
				bills::resume_bill(data, &ScheduleId::new(bill_id.as_str()), sheet.today())
			}
			Command::PayBill { payment } => bills::pay_bill(
				data,
				&payment.id(),
				&payment.request()?,
				payment.budget_principal,
				sheet.today(),
				now_ms(),
			),
			Command::PostBillNow {
				bill_id,
				occurrence,
				showed,
				dated_today,
			} => bills::post_bill_now(
				data,
				&ScheduleId::new(bill_id.as_str()),
				&post_request(occurrence, *showed, *dated_today)?,
				sheet.today(),
				now_ms(),
			),
			Command::SetBillDateAmount {
				bill_id,
				date,
				amount,
			} => bills::set_date_amount(
				data,
				&ScheduleId::new(bill_id.as_str()),
				civil_date(date)?,
				amount.map(money),
				sheet.today(),
			),
			// The report editor holds a static range to today (reportRanges.ts
			// `boundedRange`), the session's date as the sheet carries it.
			Command::SaveCustomReport { settings } => {
				custom_reports::save_custom_report(data, settings, sheet.today())
			}
			Command::CreateCustomReport { settings } => {
				Ok(vec![custom_reports::create_custom_report(
					data,
					veritas_domain::CustomReportId::new(veritas_actual::new_id()),
					settings,
					sheet.today(),
				)?])
			}
			Command::MakeTransfer {
				transaction_ids,
				envelope,
			} => {
				let ids: Vec<TransactionId> = transaction_ids
					.iter()
					.map(|id| TransactionId::new(id.as_str()))
					.collect();
				let Some(envelope) = envelope else {
					return make_transfer(data, &ids, None, sheet.today());
				};
				let (mut rows, category) = envelope_rows(data, envelope)?;
				let with_envelope = writes::applied(data, &rows);
				rows.extend(make_transfer(
					&with_envelope,
					&ids,
					Some(&category),
					sheet.today(),
				)?);
				Ok(rows)
			}
			Command::RecordLoanPayment { payment } => {
				crate::money::record_loan_payment(data, payment, sheet.today(), now_ms())
			}
			Command::MakeTransfers { pairs } => {
				crate::csv_imports::make_transfers(data, pairs, sheet.today())
			}
			_ => self.plan_plain(data),
		}
	}
}

pub(crate) fn now_ms() -> f64 {
	std::time::SystemTime::now()
		.duration_since(std::time::UNIX_EPOCH)
		.map_or(0.0, |elapsed| elapsed.as_millis() as f64)
}

/// Adds the rules `learn_categories` writes for the saved row and its lines,
/// as Actual's desktop register does with its default `learn-categories` on.
/// v13. What "What is this?" does to the envelope before saving the
/// transaction in it.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum EnvelopeChange {
	/// v80. No change: the category as it is.
	Existing { category_id: String },
	/// `setCategoryKind`'s change on an existing category.
	SetKind {
		category_id: String,
		kind: crate::money::CategoryKind,
	},
	/// `createKindCategory`'s new category.
	CreateKind {
		kind: crate::money::CategoryKind,
		name: String,
		unhide_group: bool,
	},
	/// `reviveKindCategory`'s hidden or archived category.
	Revive {
		kind: crate::money::CategoryKind,
		category_id: String,
	},
}

fn envelope_rows(
	data: &BudgetData,
	envelope: &EnvelopeChange,
) -> Result<(Vec<Row>, CategoryId), CoreError> {
	match envelope {
		EnvelopeChange::Existing { category_id } => {
			Ok((Vec::new(), CategoryId::new(category_id.as_str())))
		}
		EnvelopeChange::SetKind { category_id, kind } => {
			let id = CategoryId::new(category_id.as_str());
			Ok((
				veritas_session::kinds::set_kind(data, &id, (*kind).into())?,
				id,
			))
		}
		EnvelopeChange::CreateKind {
			kind,
			name,
			unhide_group,
		} => veritas_session::kinds::create_kind_category(data, (*kind).into(), name, *unhide_group),
		EnvelopeChange::Revive { kind, category_id } => {
			let id = CategoryId::new(category_id.as_str());
			Ok((
				veritas_session::kinds::revive_kind_category(data, (*kind).into(), &id)?,
				id,
			))
		}
	}
}

fn learn(
	data: &BudgetData,
	mut rows: Vec<Row>,
	id: &TransactionId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let saved: Vec<TransactionId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(t) if !t.tombstone => Some(t),
			_ => None,
		})
		.filter(|t| {
			&t.id == id
				|| matches!(&t.split, veritas_domain::SplitRole::Child { parent } if parent == id)
		})
		.map(|t| t.id.clone())
		.collect();
	let learned = transactions::learn_categories(data, &rows, &saved, today)?;
	rows.extend(learned);
	Ok(rows)
}

fn post_request(
	occurrence: &str,
	showed: Option<crate::BillFigure>,
	dated_today: bool,
) -> Result<PostRequest, CoreError> {
	Ok(PostRequest {
		occurrence: civil_date(occurrence)?,
		showed: showed.map(crate::bill_tools::range),
		dated_today,
	})
}

fn date(text: &Option<String>) -> Result<Option<CivilDate>, CoreError> {
	text.as_deref().map(civil_date).transpose()
}

impl Command {
	/// The rows an import command would write, planned on `data`.
	pub(crate) fn import_rows(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		match self {
			Command::ImportTransactions { .. } | Command::ImportCsv { .. } => self.plan_plain(data),
			_ => Err(CoreError::Invalid(
				"Only an import is checked this way.".to_owned(),
			)),
		}
	}

	/// The shell's local date a command carries. `Core::perform` pins the
	/// session's date to it before planning, as every call carrying `today`
	/// does (v15), so the sheet the plan reads is that day's too.
	pub(crate) fn local_today(&self) -> Option<&str> {
		match self {
			Command::CreateScenario {
				today: Some(today), ..
			}
			| Command::AddScenarioEvent { today, .. }
			| Command::EditScenarioEvent { today, .. }
			| Command::Interest { today, .. }
			| Command::Wallet { today, .. } => Some(today),
			Command::ImportTransactions { request, .. } => Some(&request.today),
			Command::ImportCsv { request, .. } => Some(&request.today),
			_ => None,
		}
	}

	/// Commands that don't read the envelope sheet.
	/// The import this is of a bank or CSV file, which `cancel` can stop.
	/// `None` for every other command.
	pub(crate) fn file_import(
		&self,
		cancel: &CancelToken,
	) -> Result<Option<Box<dyn veritas_session::Command>>, CoreError> {
		Ok(Some(match self {
			Command::ImportTransactions {
				request,
				choices,
				mark_cleared,
				confirm_currency,
				value,
			} => Box::new(crate::imports::transaction_import(
				request,
				choices,
				*mark_cleared,
				*confirm_currency,
				value.as_ref(),
				cancel,
			)?),
			Command::ImportCsv {
				request,
				choices,
				mark_cleared,
				batch,
				value,
			} => Box::new(crate::csv_imports::csv_import(
				request,
				choices,
				*mark_cleared,
				batch,
				value.as_ref(),
				cancel,
			)?),
			_ => return Ok(None),
		}))
	}

	fn plan_plain(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let category = |id: &String| CategoryId::new(id.as_str());
		let group = |id: &String| CategoryGroupId::new(id.as_str());
		match self {
			Command::ImportTransactions { .. } | Command::ImportCsv { .. } => {
				match self.file_import(&CancelToken::default())? {
					Some(import) => import.plan(data),
					None => Ok(Vec::new()),
				}
			}
			Command::RenameAccount { account_id, name } => {
				accounts::rename_account(data, &AccountId::new(account_id.as_str()), name)
			}
			Command::SetCategoryNote { category_id, text } => {
				let id = live_category(data, category_id)?;
				let text = text.trim();
				Ok(vec![Row::Note(Note {
					id: id.to_string(),
					text: (!text.is_empty()).then(|| text.to_owned()),
				})])
			}
			Command::SetCategoryGroupNote { group_id, text } => {
				categories::set_group_note(data, &group(group_id), text)
			}
			Command::CreateCategory { group_id, name } => {
				categories::create_category(data, &group(group_id), name).map(|(rows, _)| rows)
			}
			Command::RenameCategory { category_id, name } => {
				categories::rename_category(data, &category(category_id), name)
			}
			Command::MoveCategory {
				category_id,
				group_id,
				before_category_id,
			} => categories::move_category(
				data,
				&category(category_id),
				&group(group_id),
				before_category_id.as_ref().map(category).as_ref(),
			),
			Command::SetCategoryHidden {
				category_id,
				hidden,
			} => categories::set_category_hidden(data, &category(category_id), *hidden),
			Command::DeleteCategory { category_id } => {
				categories::delete_category(data, &category(category_id))
			}
			Command::CreateCategoryGroup { name } => {
				categories::create_group(data, name).map(|(rows, _)| rows)
			}
			Command::RenameCategoryGroup { group_id, name } => {
				categories::rename_group(data, &group(group_id), name)
			}
			Command::MoveCategoryGroup {
				group_id,
				before_group_id,
			} => categories::move_group(
				data,
				&group(group_id),
				before_group_id.as_ref().map(group).as_ref(),
			),
			Command::SetCategoryGroupHidden { group_id, hidden } => {
				categories::set_group_hidden(data, &group(group_id), *hidden)
			}
			Command::MoveAccount {
				account_id,
				before_account_id,
			} => accounts::move_account(
				data,
				&AccountId::new(account_id.as_str()),
				before_account_id.as_deref().map(AccountId::new).as_ref(),
			),
			Command::SetAccountIdentity { account_id, pick } => identity::set_account_identity(
				data,
				&AccountId::new(account_id.as_str()),
				&pick.into(),
			),
			Command::SetCategoryEmoji { category_id, pick } => identity::set_category_emoji(
				data,
				&CategoryId::new(category_id.as_str()),
				&pick.into(),
			),
			Command::SetAccountGroup {
				account_id,
				group_id,
			} => accounts::set_account_group(
				data,
				&AccountId::new(account_id.as_str()),
				group_id.as_deref().map(AccountGroupId::new).as_ref(),
			),
			Command::CreateAccountGroup { name } => {
				accounts::create_account_group(data, name).map(|(rows, _)| rows)
			}
			Command::RenameAccountGroup { group_id, name } => {
				accounts::rename_account_group(data, &AccountGroupId::new(group_id.as_str()), name)
			}
			Command::MoveAccountGroup {
				group_id,
				before_group_id,
			} => accounts::move_account_group(
				data,
				&AccountGroupId::new(group_id.as_str()),
				before_group_id.as_deref().map(AccountGroupId::new).as_ref(),
			),
			Command::DeleteAccountGroup { group_id } => {
				accounts::delete_account_group(data, &AccountGroupId::new(group_id.as_str()))
			}
			Command::SetAccountNote { account_id, text } => {
				accounts::set_account_note(data, &AccountId::new(account_id.as_str()), text)
			}
			Command::ReopenAccount { account_id } => {
				accounts::reopen_account(data, &AccountId::new(account_id.as_str()))
			}
			Command::DeleteTransaction { transaction_id } => {
				transactions::delete(data, &TransactionId::new(transaction_id.as_str()))
			}
			Command::DeleteTransactions { transaction_ids } => {
				let ids: Vec<TransactionId> = transaction_ids
					.iter()
					.map(|id| TransactionId::new(id.as_str()))
					.collect();
				transactions::delete_many(data, &ids)
			}
			Command::DuplicateTransaction {
				transaction_id,
				new_id,
			} => transactions::duplicate(
				data,
				&TransactionId::new(transaction_id.as_str()),
				new_id.as_deref().map(TransactionId::new),
				Some(&RuleBook::new(data)),
				now_ms(),
			)
			.map(|planned| planned.rows),
			Command::SetCleared {
				transaction_ids,
				cleared,
			} => {
				let ids: Vec<TransactionId> = transaction_ids
					.iter()
					.map(|id| TransactionId::new(id.as_str()))
					.collect();
				transactions::set_cleared(data, &ids, *cleared)
			}
			Command::SetCategoryKind { category_id, kind } => {
				veritas_session::kinds::set_kind(data, &category(category_id), (*kind).into())
			}
			Command::CreateKindCategory {
				kind,
				name,
				unhide_group,
			} => veritas_session::kinds::create_kind_category(
				data,
				(*kind).into(),
				name,
				*unhide_group,
			)
			.map(|(rows, _)| rows),
			Command::ReviveKindCategory { kind, category_id } => {
				veritas_session::kinds::revive_kind_category(
					data,
					(*kind).into(),
					&category(category_id),
				)
			}
			Command::SetAccountType { account_id, label } => {
				veritas_session::account_type::set_account_label(
					data,
					&AccountId::new(account_id.as_str()),
					crate::account_type::label(label)?,
				)
			}
			Command::SetLoanTerms { account_id, terms } => {
				crate::money::set_loan_terms(data, account_id, terms, today(data))
			}
			Command::SetAssetValue {
				account_id,
				date,
				value,
				note,
				today,
			} => crate::valuations::set_value(
				data,
				account_id,
				date,
				*value,
				note.as_deref(),
				today,
				now_ms() as i64,
			),
			Command::SetStatementValue {
				account_id,
				date,
				value,
				today,
			} => crate::valuations::set_statement_value(
				data,
				account_id,
				date,
				*value,
				today,
				now_ms() as i64,
			),
			Command::EditAssetValue {
				value_id,
				date,
				value,
				note,
				today,
			} => crate::valuations::edit_value(data, value_id, date, *value, note.as_deref(), today),
			Command::DeleteAssetValue { value_id } => veritas_session::valuations::delete_value(
				data,
				&veritas_domain::ValuationId::new(value_id.as_str()),
				now_ms() as i64,
			),
			Command::SetAssetValueCadence {
				account_id,
				cadence,
			} => veritas_session::valuations::set_cadence(
				data,
				&AccountId::new(account_id.as_str()),
				(*cadence).into(),
			),
			Command::UpdateAssetValues {
				values,
				today,
				rates,
			} => {
				let mut rows = crate::valuations::update_all(data, values, today, now_ms() as i64)?;
				let today = crate::budget::civil_date(today)?;
				rows.extend(crate::interest::answer_rates(data, rates, today)?);
				Ok(rows)
			}
			Command::Interest {
				command,
				today,
				shown,
				previewed,
			} => command.plan(data, today, shown.as_ref(), previewed.as_ref()),
			Command::CloseValuedAccount {
				account_id,
				date,
				value,
				today,
			} => crate::valuations::close_with_value(
				data,
				account_id,
				date,
				*value,
				today,
				now_ms() as i64,
			),
			Command::UnlockReconciled { transaction_id } => {
				transactions::unreconcile(data, &TransactionId::new(transaction_id.as_str()))
			}
			Command::FinishReconcile {
				account_id,
				statement_balance,
			} => payees::finish_reconcile(
				data,
				&AccountId::new(account_id.as_str()),
				money(*statement_balance),
				now_ms(),
			)
			.map(|(rows, _)| rows),
			Command::RenamePayee { payee_id, name } => {
				payees::rename_payee(data, &PayeeId::new(payee_id.as_str()), name)
			}
			Command::MergePayees {
				target_payee_id,
				payee_ids,
			} => {
				let sources: Vec<PayeeId> = payee_ids
					.iter()
					.map(|id| PayeeId::new(id.as_str()))
					.collect();
				payees::merge_payees(data, &PayeeId::new(target_payee_id.as_str()), &sources)
			}
			Command::SetPayeeFavorite { payee_id, favorite } => {
				payees::set_favorite(data, &PayeeId::new(payee_id.as_str()), *favorite)
			}
			Command::SetPayeeLearnCategories { payee_id, learn } => {
				payees::set_learn_categories(data, &PayeeId::new(payee_id.as_str()), *learn)
			}
			Command::PlaceWidget {
				widget_id,
				x,
				y,
				width,
				height,
			} => dashboards::place_widget(data, widget_id, (*x, *y, *width, *height)),
			Command::SetBillIcon { bill_id, pick } => veritas_session::filing::set_bill_icon(
				data,
				&ScheduleId::new(bill_id.as_str()),
				&pick.into(),
			),
			Command::PauseBill { bill_id } => {
				bills::end_bill(data, &ScheduleId::new(bill_id.as_str()), true)
			}
			Command::EndBill { bill_id } => {
				bills::end_bill(data, &ScheduleId::new(bill_id.as_str()), false)
			}
			Command::DeleteBill { bill_id } => {
				bills::delete_bill(data, &ScheduleId::new(bill_id.as_str()))
			}
			Command::SkipBill {
				bill_id,
				occurrence,
			} => bills::skip_bill(data, &ScheduleId::new(bill_id.as_str()), date(occurrence)?),
			Command::CreateRule { draft } => rules::create(data, draft),
			Command::EditRule { rule_id, draft } => rules::edit(data, rule_id, draft),
			Command::DeleteRule { rule_id } => rules::delete(data, rule_id),
			Command::ApplyRule {
				source,
				transaction_ids,
			} => rules::apply(data, source, transaction_ids, now_ms()),
			Command::AddWidget {
				page_id,
				kind,
				x,
				y,
				width,
				height,
				config,
			} => dashboards::add_widget(data, page_id, kind, (*x, *y, *width, *height), config),
			Command::RemoveWidget { widget_id } => dashboards::remove_widget(data, widget_id),
			Command::DuplicateWidget { widget_id } => dashboards::duplicate_widget(data, widget_id),
			Command::MoveWidgetToPage { widget_id, page_id } => {
				reports::move_card_to_page(data, widget_id, page_id)
			}
			Command::SetWidgetConfig { widget_id, config } => {
				dashboards::set_widget_config(data, widget_id, config)
			}
			Command::CreateDashboard { name } => dashboards::create_dashboard(data, name),
			Command::RenameDashboard { page_id, name } => reports::rename_page(data, page_id, name),
			Command::MoveDashboard {
				page_id,
				before_page_id,
			} => reports::move_page(data, page_id, before_page_id.as_deref()),
			Command::DeleteDashboard { page_id } => reports::delete_page(data, page_id),
			Command::CreateScenario {
				name,
				first_event,
				today,
			} => {
				let first_event = match (first_event, today) {
					(Some(change), Some(today)) => Some((
						ScenarioEventId::new(veritas_actual::new_id()),
						core_change(change)?,
						civil_date(today)?,
					)),
					(Some(_), None) => {
						return Err(CoreError::Invalid(
							"A what-if's first event needs today's date.".to_owned(),
						));
					}
					(None, _) => None,
				};
				scenarios::create_scenario(
					data,
					ScenarioId::new(veritas_actual::new_id()),
					name,
					now_ms() as i64,
					first_event,
				)
			}
			Command::RenameScenario { scenario_id, name } => {
				scenarios::rename_scenario(data, &ScenarioId::new(scenario_id.as_str()), name)
			}
			Command::DeleteScenario { scenario_id } => {
				scenarios::delete_scenario(data, &ScenarioId::new(scenario_id.as_str()))
			}
			Command::AddScenarioEvent {
				scenario_id,
				change,
				today,
			} => scenarios::add_scenario_event(
				data,
				&ScenarioId::new(scenario_id.as_str()),
				ScenarioEventId::new(veritas_actual::new_id()),
				core_change(change)?,
				civil_date(today)?,
			),
			Command::EditScenarioEvent {
				scenario_id,
				event_id,
				change,
				today,
			} => scenarios::edit_scenario_event(
				data,
				&ScenarioId::new(scenario_id.as_str()),
				&ScenarioEventId::new(event_id.as_str()),
				core_change(change)?,
				civil_date(today)?,
			),
			Command::RemoveScenarioEvent {
				scenario_id,
				event_id,
			} => scenarios::remove_scenario_event(
				data,
				&ScenarioId::new(scenario_id.as_str()),
				&ScenarioEventId::new(event_id.as_str()),
			),
			Command::SetEntityName { name } => {
				veritas_session::settings::set_entity_name(data, name)
			}
			Command::SetStatementPacket { year, content, .. } => Ok(
				veritas_session::packets::set_statement_packet(data, *year, content.as_deref()),
			),
			Command::SetPins { pins } => Ok(veritas_session::packets::set_pins(data, pins)),
			Command::MoveIntoFile { packets, pins } => Ok(packets
				.iter()
				.flat_map(|packet| {
					veritas_session::packets::set_statement_packet(
						data,
						packet.year,
						Some(&packet.content),
					)
				})
				.chain(veritas_session::packets::set_pins(data, pins))
				.collect()),
			Command::SetCurrency { code } => veritas_session::settings::set_currency(data, code),
			Command::SetNumberFormat { style } => veritas_session::settings::set_number_format(
				data,
				veritas_domain::NumberStyle::from(*style).actual_value(),
			),
			Command::SetHideFraction { hidden } => {
				veritas_session::settings::set_hide_fraction(data, *hidden)
			}
			Command::SetSymbolPosition { symbol_first } => {
				veritas_session::settings::set_symbol_position(
					data,
					if *symbol_first { "before" } else { "after" },
				)
			}
			Command::SetSymbolSpace { space } => {
				veritas_session::settings::set_symbol_space(data, *space)
			}
			Command::SetCategoryTaxBucket {
				category_id,
				bucket,
			} => veritas_session::tax::set_category_tax_bucket(
				data,
				&category(category_id),
				bucket.map(Into::into),
			),
			Command::SetTaxBuckets { categories, tags } => {
				let categories: Vec<_> = categories
					.iter()
					.map(|change| (category(&change.category_id), change.bucket.map(Into::into)))
					.collect();
				let tags: Vec<_> = tags
					.iter()
					.map(|change| (change.tag.clone(), change.meaning.map(Into::into)))
					.collect();
				veritas_session::tax::set_tax_buckets(data, &categories, &tags)
			}
			Command::SetTaxTag { tag, meaning } => {
				veritas_session::tax::set_tax_tag(data, tag, meaning.map(Into::into))
			}
			Command::SetTagColor { tag, color } => {
				veritas_session::tags::set_tag_color(data, tag, color.as_deref())
			}
			Command::CreateTag { tag } => veritas_session::tags::create_tag(data, tag),
			Command::AddTag {
				tag,
				color,
				description,
			} => veritas_session::tags::add_tag(data, tag, color.as_deref(), description.as_deref()),
			Command::RenameTag { tag, name } => veritas_session::tags::rename_tag(data, tag, name),
			Command::SetTagDescription { tag, description } => {
				veritas_session::tags::set_tag_description(data, tag, description)
			}
			Command::SetTagsHidden { tags, hidden } => {
				veritas_session::tags::set_tags_hidden(data, tags, *hidden)
			}
			Command::DeleteTags { tags } => veritas_session::tags::delete_tags(data, tags),
			Command::DiscoverTags => Ok(veritas_session::tags::discover_tags(data)),
			_ => Err(CoreError::Internal(
				"a budget command was planned without the envelope sheet".to_owned(),
			)),
		}
	}
}

pub(crate) fn live_category(data: &BudgetData, id: &str) -> Result<CategoryId, CoreError> {
	let id = CategoryId::new(id);
	match data.categories.get(&id) {
		Some(category) if !category.tombstone => Ok(id),
		_ => Err(CoreError::NotFound {
			entity: "category",
			id: id.to_string(),
		}),
	}
}

/// The sheet's date when a command runs outside a session, as tests do: the
/// latest month the budget touches, so every month it has is covered.
fn today(data: &BudgetData) -> veritas_domain::CivilDate {
	data.budget_cells
		.keys()
		.map(|(month, _)| month.first_day())
		.chain(data.transactions.values().map(|t| t.date))
		.max()
		.unwrap_or_else(|| veritas_domain::CivilDate::from(chrono::NaiveDate::default()))
}
