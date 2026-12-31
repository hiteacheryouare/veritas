use std::collections::BTreeMap;
use std::fmt::Debug;

use crate::{
	Account, AccountGroup, AccountGroupId, AccountId, AccountIdentity, AccountInterestRow,
	AccountMeta, AccountRateRow, AiDecisionRow, AiProposalDecision, AiProposalRow,
	BillOccurrenceRow, BillPaymentRow, BudgetCell, BudgetData, CardId, CardMoveRow, CardRow,
	Category, CategoryEmoji, CategoryGroup, CategoryGroupId, CategoryId, CategoryMeta, CivilDate,
	CustomReportId, CustomReportRow, DashboardPage, DashboardPageId, FormatPrefs, Goal, GoalId,
	ImportSourceRow, InterestPeriodRow, InterestSpanRow, LoanPaymentPart, LoanPaymentPartId,
	MigrationApplied, Money, Payee, PayeeId, ProposalChangeKey, ProposalId, ReportCardId, Rule,
	RuleId, Scenario, ScenarioId, Schedule, ScheduleId, ScheduleJsonPaths, ScheduleMeta,
	SettingKey, Tag, TagId, Transaction, TransactionId, TransactionMeta, UnpaidFigureId,
	UnpaidFigureRow, ValuationId, Widget, WidgetId, WidgetOverride, YearMonth,
};

/// One row a subscriber may need to refetch after a commit.
#[derive(Clone, Debug, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum EntityRef {
	Account(AccountId),
	AccountGroup(AccountGroupId),
	CategoryGroup(CategoryGroupId),
	Category(CategoryId),
	Payee(PayeeId),
	Transaction(TransactionId),
	BudgetCell(YearMonth, CategoryId),
	Hold(YearMonth),
	Rule(RuleId),
	Schedule(ScheduleId),
	Tag(TagId),
	Note(String),
	CategoryMapping(CategoryId),
	PayeeMapping(PayeeId),
	CategoryMeta(CategoryId),
	AccountMeta(AccountId),
	TransactionMeta(TransactionId),
	LoanPaymentPart(LoanPaymentPartId),
	TaxTag(String),
	Setting(SettingKey),
	/// The budget's number-format preferences, as one row.
	Format,
	Goal(GoalId),
	CustomReport(CustomReportId),
	DashboardPage(DashboardPageId),
	Widget(WidgetId),
	Scenario(ScenarioId),
	WidgetOverride(WidgetId),
	MigrationApplied(String),
	AccountIdentity(AccountId),
	CategoryEmoji(CategoryId),
	ImportSource(TransactionId),
	AiProposal(ProposalId),
	AiDecision(ProposalChangeKey),
	AssetValuation(ValuationId),
	ReportCard(ReportCardId),
	StatementPacket(i32),
	Pin(String),
	BillOccurrence(ScheduleId, CivilDate),
	BillPayment(TransactionId),
	AccountInterest(AccountId),
	AccountRate(AccountId, Option<CivilDate>),
	InterestSpan(AccountId, CivilDate),
	InterestPeriod(AccountId, CivilDate),
	/// The loan it is on, and its own id.
	UnpaidFigure(AccountId, UnpaidFigureId),
	Card(CardId),
	/// The set-aside of one card row (GC-2.6).
	CardMove(TransactionId),
}

#[derive(Clone, Debug, PartialEq)]
pub struct Hold {
	pub month: YearMonth,
	pub amount: Option<Money>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Note {
	pub id: String,
	pub text: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CategoryMapping {
	pub from: CategoryId,
	pub to: CategoryId,
}

#[derive(Clone, Debug, PartialEq)]
pub struct PayeeMapping {
	pub from: PayeeId,
	pub to: PayeeId,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CategoryMetaRow {
	pub category: CategoryId,
	pub meta: CategoryMeta,
}

#[derive(Clone, Debug, PartialEq)]
pub struct AccountMetaRow {
	pub account: AccountId,
	pub meta: AccountMeta,
}

/// `veritas_tax_tag`: which TAX-2 bucket an Actual tag (without `#`) means.
/// A row with no bucket takes the mapping away.
#[derive(Clone, Debug, PartialEq)]
pub struct TaxTag {
	pub tag: String,
	pub bucket: Option<String>,
}

/// A `veritas_meta` row Veritas lets the user set. No value removes the row.
#[derive(Clone, Debug, PartialEq)]
pub struct Setting {
	pub key: SettingKey,
	pub value: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct TransactionMetaRow {
	pub transaction: TransactionId,
	pub meta: TransactionMeta,
}

/// The store upserts the four columns by `schedule_id`, never with
/// `INSERT OR REPLACE` (docs/actual-format.md decision 4).
#[derive(Clone, Debug, PartialEq)]
pub struct ScheduleJsonPathsRow {
	pub schedule: ScheduleId,
	pub paths: ScheduleJsonPaths,
}

/// `setNextDate({reset: true})`: the date goes into `base_next_date` with a
/// new `base_next_date_ts`, so `v_schedules` reads the base pair from then
/// on. A changed `Schedule.next_date` is the other, local, write.
#[derive(Clone, Debug, PartialEq)]
pub struct NextDateReset {
	pub schedule: ScheduleId,
	pub date: Option<CivilDate>,
}

/// A what-if scenario with its events (R-FC-2), as one row: `None` is a
/// deleted scenario. The store writes `veritas_scenario` and diffs
/// `veritas_scenario_event` by event id, and touches no other table.
#[derive(Clone, Debug, PartialEq)]
pub struct ScenarioRow {
	pub id: ScenarioId,
	pub scenario: Option<Scenario>,
}

/// `veritas_widget_override` (MIG-3.4) as a row a command may also delete:
/// `None` is no row. Always read as a row, like [`ScenarioRow`].
#[derive(Clone, Debug, PartialEq)]
pub struct WidgetOverrideRow {
	pub widget: WidgetId,
	pub value: Option<WidgetOverride>,
}

/// `veritas_migration_applied` (MIG-7.1), deletable the same way.
#[derive(Clone, Debug, PartialEq)]
pub struct MigrationAppliedRow {
	pub key: String,
	pub value: Option<MigrationApplied>,
}

/// A goal's `veritas_goal` row, read so a command can delete it (MIG-4.7's
/// Revert). `None` is no row. Undo puts back what was there.
#[derive(Clone, Debug, PartialEq)]
pub struct GoalRemoval {
	pub id: GoalId,
	pub goal: Option<Goal>,
}

/// `veritas_account_identity` as a row a command may also delete: `None` is
/// no row, which shows the monogram.
#[derive(Clone, Debug, PartialEq)]
pub struct AccountIdentityRow {
	pub account: AccountId,
	pub value: Option<AccountIdentity>,
}

/// One of Veritas's own dashboard cards, or its removal: undoing a card's
/// first change puts a default one back.
#[derive(Clone, Debug, PartialEq)]
pub struct ReportCardRow {
	pub id: ReportCardId,
	pub value: Option<crate::ReportCard>,
}

/// The statement packet laid out for one statement year, or its removal.
/// `content` is the app's own JSON, which the core stores and never reads.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatementPacketRow {
	pub year: i32,
	pub content: Option<String>,
}

/// Something pinned to the sidebar and its place in the order, or its removal.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PinRow {
	pub pin: String,
	pub position: Option<i64>,
}

/// `veritas_category_emoji`, deletable the same way: `None` is no row, which
/// shows the name's suggestion.
/// A valuation (D88), or its removal. Valuations are Veritas's own, so undo
/// of a new one removes it.
#[derive(Clone, Debug, PartialEq)]
pub struct AssetValuationRow {
	pub id: ValuationId,
	pub value: Option<crate::AssetValuation>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CategoryEmojiRow {
	pub category: CategoryId,
	pub value: Option<CategoryEmoji>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct ScheduleMetaRow {
	pub schedule: ScheduleId,
	pub meta: ScheduleMeta,
}

/// What undo writes for a row that a command created.
pub enum Retired<T> {
	Becomes(T),
	Removed,
	Kept,
}

/// A row kind the command bus can write: how to find it in memory, put it
/// back, and retire it on undo.
pub trait Record: Clone + PartialEq + Debug + Sized {
	type Key: Clone + PartialEq + Debug;

	fn key(&self) -> Self::Key;
	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self>;
	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>);
	fn retired(created: &Self) -> Retired<Self>;
	fn entity(key: &Self::Key) -> EntityRef;
}

/// One row before and after a command. `before` is always what memory and
/// storage held when the change was made, so a store can update only the
/// columns that differ. `after: None` means the row goes away, which only
/// happens on undo for `veritas_*` rows.
#[derive(Clone, Debug, PartialEq)]
pub struct Delta<T: Record> {
	pub key: T::Key,
	pub before: Option<T>,
	pub after: Option<T>,
}

impl<T: Record> Delta<T> {
	fn against(data: &BudgetData, key: T::Key, after: Option<T>) -> Self {
		let before = T::read(data, &key);
		Delta { key, before, after }
	}

	fn undo(&self, data: &BudgetData) -> Option<Self> {
		let target = match (&self.before, &self.after) {
			(Some(before), _) => Some(before.clone()),
			(None, Some(created)) => match T::retired(created) {
				Retired::Becomes(row) => Some(row),
				Retired::Removed => None,
				Retired::Kept => return None,
			},
			(None, None) => return None,
		};
		Some(Delta::against(data, self.key.clone(), target))
	}

	fn redo(&self, data: &BudgetData) -> Self {
		Delta::against(data, self.key.clone(), self.after.clone())
	}

	fn apply(&self, data: &mut BudgetData) {
		T::write(data, &self.key, self.after.clone());
	}

	fn revert(&self, data: &mut BudgetData) {
		T::write(data, &self.key, self.before.clone());
	}

	fn starts_from(&self, data: &BudgetData) -> bool {
		T::read(data, &self.key) == self.before
	}

	fn is_noop(&self) -> bool {
		self.before == self.after
	}
}

macro_rules! rows {
	($($variant:ident($ty:ty)),* $(,)?) => {
		/// A row a command wants to exist after it runs.
		#[derive(Clone, Debug, PartialEq)]
		#[expect(
			clippy::large_enum_variant,
			reason = "a custom report row is large, and rows only live for one command"
		)]
		pub enum Row {
			$($variant($ty),)*
		}

		/// What a store writes: one row, before and after.
		#[derive(Clone, Debug, PartialEq)]
		#[expect(
			clippy::large_enum_variant,
			reason = "a custom report row is large, and changes only live for one command and its undo step"
		)]
		pub enum Change {
			$($variant(Delta<$ty>),)*
		}

		impl Change {
			/// The change that makes `row` exist, starting from what `data` holds.
			pub fn put(data: &BudgetData, row: Row) -> Change {
				match row {
					$(Row::$variant(after) => {
						Change::$variant(Delta::against(data, after.key(), Some(after)))
					})*
				}
			}

			/// The change that takes this one back, or `None` when Actual keeps the row.
			pub fn undo(&self, data: &BudgetData) -> Option<Change> {
				match self {
					$(Change::$variant(delta) => delta.undo(data).map(Change::$variant),)*
				}
			}

			pub fn redo(&self, data: &BudgetData) -> Change {
				match self {
					$(Change::$variant(delta) => Change::$variant(delta.redo(data)),)*
				}
			}

			/// Puts `before` back exactly, for rolling back a failed transaction.
			pub fn revert(&self, data: &mut BudgetData) {
				match self {
					$(Change::$variant(delta) => delta.revert(data),)*
				}
			}

			pub fn is_noop(&self) -> bool {
				match self {
					$(Change::$variant(delta) => delta.is_noop(),)*
				}
			}

			pub fn apply(&self, data: &mut BudgetData) {
				match self {
					$(Change::$variant(delta) => delta.apply(data),)*
				}
			}

			/// True when `before` is what `data` holds for this row.
			pub fn starts_from(&self, data: &BudgetData) -> bool {
				match self {
					$(Change::$variant(delta) => delta.starts_from(data),)*
				}
			}

			pub fn entity(&self) -> EntityRef {
				match self {
					$(Change::$variant(delta) => <$ty as Record>::entity(&delta.key),)*
				}
			}
		}
	};
}

rows!(
	Account(Account),
	AccountGroup(AccountGroup),
	CategoryGroup(CategoryGroup),
	Category(Category),
	Payee(Payee),
	Transaction(Transaction),
	Rule(Rule),
	Schedule(Schedule),
	NextDateReset(NextDateReset),
	ScheduleJsonPaths(ScheduleJsonPathsRow),
	ScheduleMeta(ScheduleMetaRow),
	Tag(Tag),
	BudgetCell(BudgetCell),
	Hold(Hold),
	Note(Note),
	CategoryMapping(CategoryMapping),
	PayeeMapping(PayeeMapping),
	CategoryMeta(CategoryMetaRow),
	AccountMeta(AccountMetaRow),
	TransactionMeta(TransactionMetaRow),
	LoanPaymentPart(LoanPaymentPart),
	TaxTag(TaxTag),
	Setting(Setting),
	Format(FormatPrefs),
	Goal(Goal),
	CustomReport(CustomReportRow),
	DashboardPage(DashboardPage),
	Widget(Widget),
	Scenario(ScenarioRow),
	WidgetOverride(WidgetOverrideRow),
	MigrationApplied(MigrationAppliedRow),
	GoalRemoval(GoalRemoval),
	AccountIdentity(AccountIdentityRow),
	CategoryEmoji(CategoryEmojiRow),
	ImportSource(ImportSourceRow),
	AiProposal(AiProposalRow),
	AiDecision(AiDecisionRow),
	AssetValuation(AssetValuationRow),
	ReportCard(ReportCardRow),
	StatementPacket(StatementPacketRow),
	Pin(PinRow),
	BillOccurrence(BillOccurrenceRow),
	BillPayment(BillPaymentRow),
	AccountInterest(AccountInterestRow),
	AccountRate(AccountRateRow),
	InterestSpan(InterestSpanRow),
	InterestPeriod(InterestPeriodRow),
	UnpaidFigure(UnpaidFigureRow),
	Card(CardRow),
	CardMove(CardMoveRow),
);

fn put<K: Ord + Clone, V>(map: &mut BTreeMap<K, V>, key: &K, value: Option<V>) {
	match value {
		Some(value) => {
			map.insert(key.clone(), value);
		}
		None => {
			map.remove(key);
		}
	}
}

// Undo of a created row follows Actual's undoMessage:
// reference/actual/packages/loot-core/src/server/undo.ts:161-203.
macro_rules! tombstoned {
	($($ty:ident in $field:ident by $key:ty),* $(,)?) => {$(
		impl Record for $ty {
			type Key = $key;

			fn key(&self) -> $key {
				self.id.clone()
			}

			fn read(data: &BudgetData, key: &$key) -> Option<Self> {
				data.$field.get(key).cloned()
			}

			fn write(data: &mut BudgetData, key: &$key, value: Option<Self>) {
				put(&mut data.$field, key, value);
			}

			fn retired(created: &Self) -> Retired<Self> {
				Retired::Becomes($ty {
					tombstone: true,
					..created.clone()
				})
			}

			fn entity(key: &$key) -> EntityRef {
				EntityRef::$ty(key.clone())
			}
		}
	)*};
}

tombstoned!(
	Account in accounts by AccountId,
	AccountGroup in account_groups by AccountGroupId,
	CategoryGroup in category_groups by CategoryGroupId,
	Category in categories by CategoryId,
	Payee in payees by PayeeId,
	Transaction in transactions by TransactionId,
	Rule in rules by RuleId,
	Schedule in schedules by ScheduleId,
	Tag in tags by TagId,
	DashboardPage in dashboard_pages by DashboardPageId,
	Widget in widgets by WidgetId,
);

impl Record for CustomReportRow {
	type Key = CustomReportId;

	fn key(&self) -> CustomReportId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &CustomReportId) -> Option<Self> {
		data.custom_reports.get(key).cloned()
	}

	fn write(data: &mut BudgetData, key: &CustomReportId, value: Option<Self>) {
		put(&mut data.custom_reports, key, value);
	}

	fn retired(created: &Self) -> Retired<Self> {
		Retired::Becomes(CustomReportRow {
			tombstone: true,
			..created.clone()
		})
	}

	fn entity(key: &CustomReportId) -> EntityRef {
		EntityRef::CustomReport(key.clone())
	}
}

impl Record for BudgetCell {
	type Key = (YearMonth, CategoryId);

	fn key(&self) -> Self::Key {
		(self.month, self.category.clone())
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		data.budget_cells.get(key).cloned()
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(&mut data.budget_cells, key, value);
	}

	/// MIG-7.5: a created cell keeps no goal figure either.
	fn retired(created: &Self) -> Retired<Self> {
		Retired::Becomes(BudgetCell {
			budgeted: Money::ZERO,
			carryover: false,
			goal: None,
			long_goal: false,
			..created.clone()
		})
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::BudgetCell(key.0, key.1.clone())
	}
}

impl Record for Hold {
	type Key = YearMonth;

	fn key(&self) -> YearMonth {
		self.month
	}

	fn read(data: &BudgetData, key: &YearMonth) -> Option<Self> {
		data.holds.get(key).map(|&amount| Hold {
			month: *key,
			amount,
		})
	}

	fn write(data: &mut BudgetData, key: &YearMonth, value: Option<Self>) {
		put(&mut data.holds, key, value.map(|hold| hold.amount));
	}

	fn retired(created: &Self) -> Retired<Self> {
		Retired::Becomes(Hold {
			month: created.month,
			amount: Some(Money::ZERO),
		})
	}

	fn entity(key: &YearMonth) -> EntityRef {
		EntityRef::Hold(*key)
	}
}

impl Record for Note {
	type Key = String;

	fn key(&self) -> String {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &String) -> Option<Self> {
		data.notes.get(key).map(|text| Note {
			id: key.clone(),
			text: text.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &String, value: Option<Self>) {
		put(&mut data.notes, key, value.map(|note| note.text));
	}

	/// Actual's undo of a new note writes NULL and keeps the row.
	fn retired(created: &Self) -> Retired<Self> {
		Retired::Becomes(Note {
			id: created.id.clone(),
			text: None,
		})
	}

	fn entity(key: &String) -> EntityRef {
		EntityRef::Note(key.clone())
	}
}

impl Record for CategoryMapping {
	type Key = CategoryId;

	fn key(&self) -> CategoryId {
		self.from.clone()
	}

	fn read(data: &BudgetData, key: &CategoryId) -> Option<Self> {
		data.category_mapping.get(key).map(|to| CategoryMapping {
			from: key.clone(),
			to: to.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &CategoryId, value: Option<Self>) {
		put(&mut data.category_mapping, key, value.map(|row| row.to));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Kept
	}

	fn entity(key: &CategoryId) -> EntityRef {
		EntityRef::CategoryMapping(key.clone())
	}
}

impl Record for PayeeMapping {
	type Key = PayeeId;

	fn key(&self) -> PayeeId {
		self.from.clone()
	}

	fn read(data: &BudgetData, key: &PayeeId) -> Option<Self> {
		data.payee_mapping.get(key).map(|to| PayeeMapping {
			from: key.clone(),
			to: to.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &PayeeId, value: Option<Self>) {
		put(&mut data.payee_mapping, key, value.map(|row| row.to));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Kept
	}

	fn entity(key: &PayeeId) -> EntityRef {
		EntityRef::PayeeMapping(key.clone())
	}
}

impl Record for CategoryMetaRow {
	type Key = CategoryId;

	fn key(&self) -> CategoryId {
		self.category.clone()
	}

	fn read(data: &BudgetData, key: &CategoryId) -> Option<Self> {
		data.category_meta.get(key).map(|meta| CategoryMetaRow {
			category: key.clone(),
			meta: meta.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &CategoryId, value: Option<Self>) {
		put(&mut data.category_meta, key, value.map(|row| row.meta));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &CategoryId) -> EntityRef {
		EntityRef::CategoryMeta(key.clone())
	}
}

impl Record for AccountMetaRow {
	type Key = AccountId;

	fn key(&self) -> AccountId {
		self.account.clone()
	}

	fn read(data: &BudgetData, key: &AccountId) -> Option<Self> {
		data.account_meta.get(key).map(|meta| AccountMetaRow {
			account: key.clone(),
			meta: meta.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &AccountId, value: Option<Self>) {
		put(&mut data.account_meta, key, value.map(|row| row.meta));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &AccountId) -> EntityRef {
		EntityRef::AccountMeta(key.clone())
	}
}

impl Record for TransactionMetaRow {
	type Key = TransactionId;

	fn key(&self) -> TransactionId {
		self.transaction.clone()
	}

	fn read(data: &BudgetData, key: &TransactionId) -> Option<Self> {
		data.transaction_meta
			.get(key)
			.map(|meta| TransactionMetaRow {
				transaction: key.clone(),
				meta: meta.clone(),
			})
	}

	fn write(data: &mut BudgetData, key: &TransactionId, value: Option<Self>) {
		put(&mut data.transaction_meta, key, value.map(|row| row.meta));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &TransactionId) -> EntityRef {
		EntityRef::TransactionMeta(key.clone())
	}
}

impl Record for NextDateReset {
	type Key = ScheduleId;

	fn key(&self) -> ScheduleId {
		self.schedule.clone()
	}

	fn read(data: &BudgetData, key: &ScheduleId) -> Option<Self> {
		data.schedules.get(key).map(|schedule| NextDateReset {
			schedule: key.clone(),
			date: schedule.next_date,
		})
	}

	fn write(data: &mut BudgetData, key: &ScheduleId, value: Option<Self>) {
		if let (Some(schedule), Some(value)) = (data.schedules.get_mut(key), value) {
			schedule.next_date = value.date;
		}
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Kept
	}

	fn entity(key: &ScheduleId) -> EntityRef {
		EntityRef::Schedule(key.clone())
	}
}

impl Record for ScheduleJsonPathsRow {
	type Key = ScheduleId;

	fn key(&self) -> ScheduleId {
		self.schedule.clone()
	}

	fn read(data: &BudgetData, key: &ScheduleId) -> Option<Self> {
		data.schedule_json_paths
			.get(key)
			.map(|paths| ScheduleJsonPathsRow {
				schedule: key.clone(),
				paths: paths.clone(),
			})
	}

	fn write(data: &mut BudgetData, key: &ScheduleId, value: Option<Self>) {
		put(
			&mut data.schedule_json_paths,
			key,
			value.map(|row| row.paths),
		);
	}

	/// Actual leaves a deleted schedule's row behind too; it is derived.
	fn retired(_: &Self) -> Retired<Self> {
		Retired::Kept
	}

	fn entity(key: &ScheduleId) -> EntityRef {
		EntityRef::Schedule(key.clone())
	}
}

/// Tombstoned on undo like Actual's rows; a change shows as its payment's.
impl Record for LoanPaymentPart {
	type Key = LoanPaymentPartId;

	fn key(&self) -> LoanPaymentPartId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &LoanPaymentPartId) -> Option<Self> {
		data.loan_payment_parts.get(key).cloned()
	}

	fn write(data: &mut BudgetData, key: &LoanPaymentPartId, value: Option<Self>) {
		put(&mut data.loan_payment_parts, key, value);
	}

	fn retired(created: &Self) -> Retired<Self> {
		Retired::Becomes(LoanPaymentPart {
			tombstone: true,
			..created.clone()
		})
	}

	fn entity(key: &LoanPaymentPartId) -> EntityRef {
		EntityRef::LoanPaymentPart(key.clone())
	}
}

impl Record for ScheduleMetaRow {
	type Key = ScheduleId;

	fn key(&self) -> ScheduleId {
		self.schedule.clone()
	}

	fn read(data: &BudgetData, key: &ScheduleId) -> Option<Self> {
		data.schedule_meta.get(key).map(|meta| ScheduleMetaRow {
			schedule: key.clone(),
			meta: meta.clone(),
		})
	}

	fn write(data: &mut BudgetData, key: &ScheduleId, value: Option<Self>) {
		put(&mut data.schedule_meta, key, value.map(|row| row.meta));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ScheduleId) -> EntityRef {
		EntityRef::Schedule(key.clone())
	}
}

impl Record for TaxTag {
	type Key = String;

	fn key(&self) -> String {
		self.tag.clone()
	}

	fn read(data: &BudgetData, key: &String) -> Option<Self> {
		data.tax_tags.get(key).map(|bucket| TaxTag {
			tag: key.clone(),
			bucket: Some(bucket.clone()),
		})
	}

	fn write(data: &mut BudgetData, key: &String, value: Option<Self>) {
		put(&mut data.tax_tags, key, value.and_then(|row| row.bucket));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &String) -> EntityRef {
		EntityRef::TaxTag(key.clone())
	}
}

impl Record for Setting {
	type Key = SettingKey;

	fn key(&self) -> SettingKey {
		self.key
	}

	fn read(data: &BudgetData, key: &SettingKey) -> Option<Self> {
		data.settings.get(key).map(|value| Setting {
			key: *key,
			value: Some(value.clone()),
		})
	}

	fn write(data: &mut BudgetData, key: &SettingKey, value: Option<Self>) {
		put(&mut data.settings, key, value.and_then(|row| row.value));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &SettingKey) -> EntityRef {
		EntityRef::Setting(*key)
	}
}

impl Record for FormatPrefs {
	type Key = ();

	fn key(&self) {}

	fn read(data: &BudgetData, (): &()) -> Option<Self> {
		Some(data.format.clone())
	}

	fn write(data: &mut BudgetData, (): &(), value: Option<Self>) {
		if let Some(format) = value {
			data.format = format;
		}
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Kept
	}

	fn entity((): &()) -> EntityRef {
		EntityRef::Format
	}
}

impl Record for Goal {
	type Key = GoalId;

	fn key(&self) -> GoalId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &GoalId) -> Option<Self> {
		data.goals.get(key).cloned()
	}

	fn write(data: &mut BudgetData, key: &GoalId, value: Option<Self>) {
		put(&mut data.goals, key, value);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &GoalId) -> EntityRef {
		EntityRef::Goal(key.clone())
	}
}

/// Always read as a row, so creating and deleting are both edits of one
/// value and undo puts back exactly what was there.
impl Record for ScenarioRow {
	type Key = ScenarioId;

	fn key(&self) -> ScenarioId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &ScenarioId) -> Option<Self> {
		Some(ScenarioRow {
			id: key.clone(),
			scenario: data.scenarios.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &ScenarioId, value: Option<Self>) {
		put(&mut data.scenarios, key, value.and_then(|row| row.scenario));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ScenarioId) -> EntityRef {
		EntityRef::Scenario(key.clone())
	}
}

impl Record for WidgetOverrideRow {
	type Key = WidgetId;

	fn key(&self) -> WidgetId {
		self.widget.clone()
	}

	fn read(data: &BudgetData, key: &WidgetId) -> Option<Self> {
		Some(WidgetOverrideRow {
			widget: key.clone(),
			value: data.widget_overrides.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &WidgetId, value: Option<Self>) {
		put(
			&mut data.widget_overrides,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &WidgetId) -> EntityRef {
		EntityRef::WidgetOverride(key.clone())
	}
}

impl Record for MigrationAppliedRow {
	type Key = String;

	fn key(&self) -> String {
		self.key.clone()
	}

	fn read(data: &BudgetData, key: &String) -> Option<Self> {
		Some(MigrationAppliedRow {
			key: key.clone(),
			value: data.migration_applied.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &String, value: Option<Self>) {
		put(
			&mut data.migration_applied,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &String) -> EntityRef {
		EntityRef::MigrationApplied(key.clone())
	}
}

impl Record for GoalRemoval {
	type Key = GoalId;

	fn key(&self) -> GoalId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &GoalId) -> Option<Self> {
		Some(GoalRemoval {
			id: key.clone(),
			goal: data.goals.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &GoalId, value: Option<Self>) {
		put(&mut data.goals, key, value.and_then(|row| row.goal));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &GoalId) -> EntityRef {
		EntityRef::Goal(key.clone())
	}
}

impl Record for AssetValuationRow {
	type Key = ValuationId;

	fn key(&self) -> ValuationId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &ValuationId) -> Option<Self> {
		Some(AssetValuationRow {
			id: key.clone(),
			value: data.asset_valuations.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &ValuationId, value: Option<Self>) {
		put(
			&mut data.asset_valuations,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ValuationId) -> EntityRef {
		EntityRef::AssetValuation(key.clone())
	}
}

impl Record for ReportCardRow {
	type Key = ReportCardId;

	fn key(&self) -> ReportCardId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &ReportCardId) -> Option<Self> {
		Some(ReportCardRow {
			id: key.clone(),
			value: data.report_cards.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &ReportCardId, value: Option<Self>) {
		put(&mut data.report_cards, key, value.and_then(|row| row.value));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ReportCardId) -> EntityRef {
		EntityRef::ReportCard(key.clone())
	}
}

impl Record for StatementPacketRow {
	type Key = i32;

	fn key(&self) -> i32 {
		self.year
	}

	fn read(data: &BudgetData, key: &i32) -> Option<Self> {
		Some(StatementPacketRow {
			year: *key,
			content: data.statement_packets.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &i32, value: Option<Self>) {
		put(
			&mut data.statement_packets,
			key,
			value.and_then(|row| row.content),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &i32) -> EntityRef {
		EntityRef::StatementPacket(*key)
	}
}

impl Record for PinRow {
	type Key = String;

	fn key(&self) -> String {
		self.pin.clone()
	}

	fn read(data: &BudgetData, key: &String) -> Option<Self> {
		Some(PinRow {
			pin: key.clone(),
			position: data.pins.get(key).copied(),
		})
	}

	fn write(data: &mut BudgetData, key: &String, value: Option<Self>) {
		put(&mut data.pins, key, value.and_then(|row| row.position));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &String) -> EntityRef {
		EntityRef::Pin(key.clone())
	}
}

impl Record for BillOccurrenceRow {
	type Key = (ScheduleId, CivilDate);

	fn key(&self) -> (ScheduleId, CivilDate) {
		(self.bill.clone(), self.date)
	}

	fn read(data: &BudgetData, key: &(ScheduleId, CivilDate)) -> Option<Self> {
		Some(BillOccurrenceRow {
			bill: key.0.clone(),
			date: key.1,
			value: data.bill_occurrences.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &(ScheduleId, CivilDate), value: Option<Self>) {
		put(
			&mut data.bill_occurrences,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &(ScheduleId, CivilDate)) -> EntityRef {
		EntityRef::BillOccurrence(key.0.clone(), key.1)
	}
}

impl Record for BillPaymentRow {
	type Key = TransactionId;

	fn key(&self) -> TransactionId {
		self.transaction.clone()
	}

	fn read(data: &BudgetData, key: &TransactionId) -> Option<Self> {
		Some(BillPaymentRow {
			transaction: key.clone(),
			value: data.bill_payments.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &TransactionId, value: Option<Self>) {
		put(
			&mut data.bill_payments,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &TransactionId) -> EntityRef {
		EntityRef::BillPayment(key.clone())
	}
}

impl Record for AccountInterestRow {
	type Key = AccountId;

	fn key(&self) -> Self::Key {
		self.account.clone()
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		Some(AccountInterestRow {
			account: key.clone(),
			value: data.account_interest.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(
			&mut data.account_interest,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::AccountInterest(key.clone())
	}
}

impl Record for AccountRateRow {
	type Key = (AccountId, Option<CivilDate>);

	fn key(&self) -> Self::Key {
		(self.account.clone(), self.from)
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		Some(AccountRateRow {
			account: key.0.clone(),
			from: key.1,
			value: data.account_rates.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(
			&mut data.account_rates,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::AccountRate(key.0.clone(), key.1)
	}
}

impl Record for InterestSpanRow {
	type Key = (AccountId, CivilDate);

	fn key(&self) -> Self::Key {
		(self.account.clone(), self.from)
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		Some(InterestSpanRow {
			account: key.0.clone(),
			from: key.1,
			value: data.interest_spans.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(
			&mut data.interest_spans,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::InterestSpan(key.0.clone(), key.1)
	}
}

impl Record for InterestPeriodRow {
	type Key = (AccountId, CivilDate);

	fn key(&self) -> Self::Key {
		(self.account.clone(), self.end)
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		Some(InterestPeriodRow {
			account: key.0.clone(),
			end: key.1,
			value: data.interest_periods.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(
			&mut data.interest_periods,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::InterestPeriod(key.0.clone(), key.1)
	}
}

impl Record for UnpaidFigureRow {
	type Key = (AccountId, UnpaidFigureId);

	fn key(&self) -> Self::Key {
		(self.account.clone(), self.id.clone())
	}

	fn read(data: &BudgetData, key: &Self::Key) -> Option<Self> {
		Some(UnpaidFigureRow {
			account: key.0.clone(),
			id: key.1.clone(),
			value: data.unpaid_figures.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &Self::Key, value: Option<Self>) {
		put(
			&mut data.unpaid_figures,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &Self::Key) -> EntityRef {
		EntityRef::UnpaidFigure(key.0.clone(), key.1.clone())
	}
}

impl Record for AccountIdentityRow {
	type Key = AccountId;

	fn key(&self) -> AccountId {
		self.account.clone()
	}

	fn read(data: &BudgetData, key: &AccountId) -> Option<Self> {
		Some(AccountIdentityRow {
			account: key.clone(),
			value: data.account_identities.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &AccountId, value: Option<Self>) {
		put(
			&mut data.account_identities,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &AccountId) -> EntityRef {
		EntityRef::AccountIdentity(key.clone())
	}
}

impl Record for CategoryEmojiRow {
	type Key = CategoryId;

	fn key(&self) -> CategoryId {
		self.category.clone()
	}

	fn read(data: &BudgetData, key: &CategoryId) -> Option<Self> {
		Some(CategoryEmojiRow {
			category: key.clone(),
			value: data.category_emoji.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &CategoryId, value: Option<Self>) {
		put(
			&mut data.category_emoji,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &CategoryId) -> EntityRef {
		EntityRef::CategoryEmoji(key.clone())
	}
}

impl Record for CardRow {
	type Key = CardId;

	fn key(&self) -> CardId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &CardId) -> Option<Self> {
		Some(CardRow {
			id: key.clone(),
			value: data.cards.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &CardId, value: Option<Self>) {
		put(&mut data.cards, key, value.and_then(|row| row.value));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &CardId) -> EntityRef {
		EntityRef::Card(key.clone())
	}
}

impl Record for CardMoveRow {
	type Key = TransactionId;

	fn key(&self) -> TransactionId {
		self.transaction.clone()
	}

	fn read(data: &BudgetData, key: &TransactionId) -> Option<Self> {
		Some(CardMoveRow {
			transaction: key.clone(),
			value: data.card_moves.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &TransactionId, value: Option<Self>) {
		put(&mut data.card_moves, key, value.and_then(|row| row.value));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &TransactionId) -> EntityRef {
		EntityRef::CardMove(key.clone())
	}
}

impl Record for ImportSourceRow {
	type Key = TransactionId;

	fn key(&self) -> TransactionId {
		self.transaction.clone()
	}

	fn read(data: &BudgetData, key: &TransactionId) -> Option<Self> {
		Some(ImportSourceRow {
			transaction: key.clone(),
			value: data.import_sources.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &TransactionId, value: Option<Self>) {
		put(
			&mut data.import_sources,
			key,
			value.and_then(|row| row.value),
		);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &TransactionId) -> EntityRef {
		EntityRef::ImportSource(key.clone())
	}
}

impl Record for AiProposalRow {
	type Key = ProposalId;

	fn key(&self) -> ProposalId {
		self.id.clone()
	}

	fn read(data: &BudgetData, key: &ProposalId) -> Option<Self> {
		Some(AiProposalRow {
			id: key.clone(),
			value: data.ai_proposals.get(key).cloned(),
		})
	}

	fn write(data: &mut BudgetData, key: &ProposalId, value: Option<Self>) {
		put(&mut data.ai_proposals, key, value.and_then(|row| row.value));
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ProposalId) -> EntityRef {
		EntityRef::AiProposal(key.clone())
	}
}

impl Record for AiDecisionRow {
	type Key = ProposalChangeKey;

	fn key(&self) -> ProposalChangeKey {
		self.key.clone()
	}

	fn read(data: &BudgetData, key: &ProposalChangeKey) -> Option<Self> {
		Some(AiDecisionRow {
			key: key.clone(),
			value: data.ai_decisions.get(key).map(|row| row.decision),
		})
	}

	fn write(data: &mut BudgetData, key: &ProposalChangeKey, value: Option<Self>) {
		let decision = value
			.and_then(|row| row.value)
			.map(|decision| AiProposalDecision {
				key: key.clone(),
				decision,
			});
		put(&mut data.ai_decisions, key, decision);
	}

	fn retired(_: &Self) -> Retired<Self> {
		Retired::Removed
	}

	fn entity(key: &ProposalChangeKey) -> EntityRef {
		EntityRef::AiDecision(key.clone())
	}
}

#[cfg(test)]
mod tests {
	use super::*;
	use crate::{AiProposal, BudgetType, ProposalDecision, ProposalSource};

	fn proposal() -> AiProposal {
		AiProposal {
			id: ProposalId::new("p1"),
			source: ProposalSource::Paste,
			received_at: 1_700_000_000_000,
			text: "{}".to_owned(),
		}
	}

	fn key() -> ProposalChangeKey {
		ProposalChangeKey {
			proposal: ProposalId::new("p1"),
			change: "c1".to_owned(),
		}
	}

	#[test]
	fn undoing_an_inserted_decision_removes_it() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		let change = Change::put(
			&data,
			Row::AiDecision(AiDecisionRow {
				key: key(),
				value: Some(ProposalDecision::Approved),
			}),
		);
		change.apply(&mut data);
		assert_eq!(
			data.ai_decisions[&key()].decision,
			ProposalDecision::Approved
		);
		let undo = change.undo(&data).unwrap();
		undo.apply(&mut data);
		assert!(data.ai_decisions.is_empty());
		assert_eq!(change.entity(), EntityRef::AiDecision(key()));
	}

	#[test]
	fn undoing_a_removed_proposal_restores_it() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		data.ai_proposals.insert(proposal().id, proposal());
		let change = Change::put(
			&data,
			Row::AiProposal(AiProposalRow {
				id: proposal().id,
				value: None,
			}),
		);
		change.apply(&mut data);
		assert!(data.ai_proposals.is_empty());
		let undo = change.undo(&data).unwrap();
		undo.apply(&mut data);
		assert_eq!(data.ai_proposals[&proposal().id], proposal());
	}
}
