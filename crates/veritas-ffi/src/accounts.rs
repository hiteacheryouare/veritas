use veritas_domain::{
	AccountId, BudgetData, CategoryId, CoreError, Money, PayeeId, PeriodStatus, Row, TransactionId,
};
use veritas_session::register::{self, Filter, Scope, Sort, SortKey, Status};
use veritas_session::transactions::{Draft, Line};
use veritas_session::{accounts, payees, transactions};

use crate::budget::civil_date;
use crate::wallet::{CardSetAside, moved_with};

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountDetail {
	pub id: String,
	pub name: String,
	pub off_budget: bool,
	pub closed: bool,
	pub group_id: Option<String>,
	pub cleared: i64,
	pub uncleared: i64,
	pub total: i64,
	pub note: Option<String>,
	/// Epoch milliseconds as Actual stores them, when a reconcile last finished.
	pub last_reconciled: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountGroupDetail {
	pub id: String,
	pub name: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountList {
	/// Open accounts on budget, then off budget, then closed, each in Actual's order.
	pub accounts: Vec<AccountDetail>,
	pub groups: Vec<AccountGroupDetail>,
}

/// What the register shows: one account, the open on-budget or off-budget
/// accounts, or every account, closed ones included.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum RegisterScope {
	Account { account_id: String },
	OnBudget,
	OffBudget,
	All,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ClearedStatus {
	Uncleared,
	Cleared,
	Reconciled,
}

#[derive(Debug, Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct RegisterFilter {
	pub search: Option<String>,
	pub status: Option<ClearedStatus>,
	/// `YYYY-MM-DD`, inclusive.
	pub from: Option<String>,
	pub to: Option<String>,
	pub category_id: Option<String>,
	pub payee_id: Option<String>,
	pub uncategorized: bool,
	/// v9. Rows whose notes, or a line's notes, carry exactly this tag.
	#[uniffi(default = None)]
	pub tag: Option<String>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RegisterSortKey {
	Date,
	Account,
	Payee,
	Category,
	Notes,
	Amount,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct RegisterSort {
	pub key: RegisterSortKey,
	pub ascending: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RegisterLine {
	pub id: String,
	pub amount: i64,
	pub payee_id: Option<String>,
	pub payee_name: Option<String>,
	pub category_id: Option<String>,
	pub category_name: Option<String>,
	pub notes: Option<String>,
	pub transfer_account_id: Option<String>,
	pub counterpart_id: Option<String>,
	/// v81. The budget that moved with this line, on a gift or transit card.
	#[uniffi(default = None)]
	pub set_aside: Option<CardSetAside>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RegisterRow {
	pub id: String,
	pub account_id: String,
	pub account_name: String,
	pub date: String,
	pub amount: i64,
	pub payee_id: Option<String>,
	pub payee_name: Option<String>,
	pub category_id: Option<String>,
	pub category_name: Option<String>,
	pub notes: Option<String>,
	pub tags: Vec<String>,
	pub cleared: bool,
	pub reconciled: bool,
	pub transfer_account_id: Option<String>,
	pub counterpart_id: Option<String>,
	/// v9. When the other side is a split line, its split's id: deleting this
	/// row deletes that whole split (DEBT-6 A.5).
	pub counterpart_parent_id: Option<String>,
	pub lines: Vec<RegisterLine>,
	pub split_difference: Option<i64>,
	pub starting_balance: bool,
	pub schedule_id: Option<String>,
	pub needs_actual: Option<String>,
	pub running_balance: Option<i64>,
	/// v12. An About or Between bill's row that still holds the estimate
	/// Actual posts for it (not cleared or reconciled, amount unchanged):
	/// show the "estimate" marker until the user edits or clears it.
	#[uniffi(default = false)]
	pub is_unconfirmed_estimate: bool,
	/// v63, VAL-3.9: derived from a stated value. Label it "Value update",
	/// keep it read-only, and open its value (`assetValueId`) to edit it.
	#[uniffi(default = false)]
	pub value_update: bool,
	#[uniffi(default = None)]
	pub asset_value_id: Option<String>,
	/// v81. The budget that moved with this row, on a gift or transit card
	/// (GC-2.2). A split's is on its lines.
	#[uniffi(default = None)]
	pub set_aside: Option<CardSetAside>,
	/// v88. It is recorded as interest already, so it can't be marked again.
	#[uniffi(default = false)]
	pub is_interest: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RegisterPage {
	pub total: u64,
	pub rows: Vec<RegisterRow>,
}

/// The register header's figures (v47, ST-12): sums over every row of the
/// scope, in minor units, whatever the filter. `filtered` is set only while a
/// filter is active.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RegisterTotals {
	pub balance: i64,
	pub cleared: i64,
	pub uncleared: i64,
	pub filtered: Option<i64>,
}

/// What deleting transactions takes beyond the rows chosen (v97, DEBT-6 A.5).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum AlsoDeleted {
	/// The whole payment a loan's row came from.
	Payment { paid_from: String },
	/// A transfer's rows in one other account.
	Rows { account_name: String, rows: u32 },
	/// Rows in other accounts, and whether whole loan payments went too.
	Several { payments: bool },
}

/// What a delete does that the rows chosen don't show (v97).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DeletePreview {
	/// `nil` when nothing but the rows chosen goes.
	pub also: Option<AlsoDeleted>,
	/// Names of the accounts losing a reconciled row, by either side.
	pub reconciled_accounts: Vec<String>,
}

pub(crate) fn delete_preview(
	data: &BudgetData,
	ids: &[TransactionId],
) -> Result<DeletePreview, CoreError> {
	use transactions::AlsoDeleted as Found;
	let name = |id: &AccountId| {
		let account = data.accounts.get(id);
		account.map(|it| it.name.clone()).unwrap_or_default()
	};
	let preview = transactions::delete_preview(data, ids)?;
	Ok(DeletePreview {
		reconciled_accounts: preview.reconciled.iter().map(name).collect(),
		also: preview.also.map(|found| match found {
			Found::Payment { paid_from } => AlsoDeleted::Payment {
				paid_from: name(&paid_from),
			},
			Found::Rows { account, rows } => AlsoDeleted::Rows {
				account_name: name(&account),
				rows: u32::try_from(rows).unwrap_or(u32::MAX),
			},
			Found::Several { payments } => AlsoDeleted::Several { payments },
		}),
	})
}

/// A transaction as the register or quick entry edits it. A payee is
/// `payeeId`, or `payeeName`, reused case-insensitively or created.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct TransactionDraft {
	/// For `addTransaction`, the new row's id if the app picks it (a UUID),
	/// so it can select the row; `nil` lets the core pick. Ignored by an edit.
	pub id: Option<String>,
	pub account_id: String,
	pub date: String,
	pub amount: i64,
	pub payee_id: Option<String>,
	pub payee_name: Option<String>,
	pub category_id: Option<String>,
	pub notes: Option<String>,
	pub cleared: bool,
	/// Empty for a plain transaction. Lines must add up to `amount`.
	pub splits: Vec<SplitLineDraft>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SplitLineDraft {
	/// An existing line's id when editing, so it keeps its row; `nil` is new.
	pub id: Option<String>,
	pub amount: i64,
	pub payee_id: Option<String>,
	pub payee_name: Option<String>,
	pub category_id: Option<String>,
	pub notes: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PayeeDetail {
	pub id: String,
	/// An account's name for a transfer payee.
	pub name: String,
	pub transfer_account_id: Option<String>,
	pub favorite: bool,
	pub learn_categories: bool,
	pub transactions: u64,
}

/// D38: quick entry's fill for a known payee.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PayeeMemory {
	pub category_id: Option<String>,
	pub amount: i64,
	pub date: String,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct Reconciliation {
	pub cleared: i64,
	/// Statement minus cleared. Zero means Finish locks the cleared rows.
	pub difference: i64,
	/// False on a valued account: Update Value fixes a difference there, not an adjustment (VAL-12.6).
	pub offers_adjustment: bool,
}

pub(crate) fn account_list(data: &BudgetData) -> Result<AccountList, CoreError> {
	let mut live: Vec<_> = data.accounts.values().filter(|a| !a.tombstone).collect();
	live.sort_by(|a, b| {
		(a.closed, a.off_budget)
			.cmp(&(b.closed, b.off_budget))
			.then(a.sort_order.total_cmp(&b.sort_order))
			.then_with(|| a.id.cmp(&b.id))
	});
	let all = accounts::all_balances(data)?;
	let mut accounts = Vec::new();
	for account in live {
		let balances = all.get(&account.id).copied().unwrap_or_default();
		accounts.push(AccountDetail {
			id: account.id.to_string(),
			name: account.name.clone(),
			off_budget: account.off_budget,
			closed: account.closed,
			group_id: account.group.as_ref().map(ToString::to_string),
			cleared: balances.cleared.minor(),
			uncleared: balances.uncleared.minor(),
			total: balances.total.minor(),
			note: data
				.notes
				.get(&accounts::note_id(&account.id))
				.cloned()
				.flatten(),
			last_reconciled: account.last_reconciled.clone(),
		});
	}
	let mut groups: Vec<_> = data
		.account_groups
		.values()
		.filter(|g| !g.tombstone)
		.collect();
	groups.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	Ok(AccountList {
		accounts,
		groups: groups
			.into_iter()
			.map(|g| AccountGroupDetail {
				id: g.id.to_string(),
				name: g.name.clone(),
			})
			.collect(),
	})
}

fn date(text: &Option<String>) -> Result<Option<veritas_domain::CivilDate>, CoreError> {
	text.as_deref().map(civil_date).transpose()
}

pub(crate) fn core_scope(scope: &RegisterScope) -> Scope {
	match scope {
		RegisterScope::Account { account_id } => {
			Scope::Account(AccountId::new(account_id.as_str()))
		}
		RegisterScope::OnBudget => Scope::OnBudget,
		RegisterScope::OffBudget => Scope::OffBudget,
		RegisterScope::All => Scope::All,
	}
}

fn core_filter(filter: &RegisterFilter) -> Result<Filter, CoreError> {
	Ok(Filter {
		search: filter.search.clone(),
		status: filter.status.map(|status| match status {
			ClearedStatus::Uncleared => Status::Uncleared,
			ClearedStatus::Cleared => Status::Cleared,
			ClearedStatus::Reconciled => Status::Reconciled,
		}),
		from: date(&filter.from)?,
		to: date(&filter.to)?,
		category: filter.category_id.as_deref().map(CategoryId::new),
		payee: filter.payee_id.as_deref().map(PayeeId::new),
		uncategorized: filter.uncategorized,
		tag: filter.tag.clone(),
	})
}

pub(crate) fn register_page<S: veritas_session::Backend>(
	session: &mut veritas_session::Session<S>,
	scope: &RegisterScope,
	filter: &RegisterFilter,
	sort: RegisterSort,
	offset: u64,
	limit: u64,
) -> Result<RegisterPage, CoreError> {
	let scope = core_scope(scope);
	let filter = core_filter(filter)?;
	let sort = Sort {
		key: match sort.key {
			RegisterSortKey::Date => SortKey::Date,
			RegisterSortKey::Account => SortKey::Account,
			RegisterSortKey::Payee => SortKey::Payee,
			RegisterSortKey::Category => SortKey::Category,
			RegisterSortKey::Notes => SortKey::Notes,
			RegisterSortKey::Amount => SortKey::Amount,
		},
		ascending: sort.ascending,
	};
	let offset = usize::try_from(offset).unwrap_or(usize::MAX);
	let limit = usize::try_from(limit).unwrap_or(usize::MAX);
	let page = session.register_page(&scope, &filter, sort, offset, limit)?;
	let data = session.data()?;
	Ok(RegisterPage {
		total: page.total as u64,
		rows: page
			.rows
			.into_iter()
			.map(|row| shown_row(data, row))
			.collect(),
	})
}

pub(crate) fn register_totals(
	data: &BudgetData,
	scope: &RegisterScope,
	filter: &RegisterFilter,
) -> Result<RegisterTotals, CoreError> {
	let totals = register::totals(data, &core_scope(scope), &core_filter(filter)?)?;
	Ok(RegisterTotals {
		balance: totals.balance.minor(),
		cleared: totals.cleared.minor(),
		uncleared: totals.uncleared.minor(),
		filtered: totals.filtered.map(|filtered| filtered.minor()),
	})
}

pub(crate) fn register_row(data: &BudgetData, id: &str) -> Result<RegisterRow, CoreError> {
	register::row(data, &TransactionId::new(id)).map(|row| shown_row(data, row))
}

fn text(id: &Option<impl ToString>) -> Option<String> {
	id.as_ref().map(ToString::to_string)
}

fn shown_line(data: &BudgetData, line: register::Line) -> RegisterLine {
	RegisterLine {
		set_aside: moved_with(data, line.id.as_str()),
		id: line.id.to_string(),
		amount: line.amount.minor(),
		payee_id: text(&line.payee),
		payee_name: line.payee_name,
		category_id: text(&line.category),
		category_name: line.category_name,
		notes: line.notes,
		transfer_account_id: text(&line.transfer_account),
		counterpart_id: text(&line.counterpart),
	}
}

fn shown_row(data: &BudgetData, row: register::RegisterRow) -> RegisterRow {
	RegisterRow {
		is_interest: data.unpaid_figure_of(&row.id).is_some()
			|| data.periods_of(&row.account).any(|period| {
				period.status == PeriodStatus::Booked
					&& period.transaction.as_ref() == Some(&row.id)
			}),
		set_aside: moved_with(data, row.id.as_str()),
		id: row.id.to_string(),
		account_id: row.account.to_string(),
		account_name: row.account_name,
		date: row.date.to_string(),
		amount: row.amount.minor(),
		payee_id: text(&row.payee),
		payee_name: row.payee_name,
		category_id: text(&row.category),
		category_name: row.category_name,
		notes: row.notes,
		tags: row.tags,
		cleared: row.cleared,
		reconciled: row.reconciled,
		transfer_account_id: text(&row.transfer_account),
		counterpart_id: text(&row.counterpart),
		counterpart_parent_id: text(&row.counterpart_parent),
		lines: row
			.lines
			.into_iter()
			.map(|line| shown_line(data, line))
			.collect(),
		split_difference: row.split_difference.map(Money::minor),
		starting_balance: row.starting_balance,
		schedule_id: text(&row.schedule),
		needs_actual: row.needs_actual,
		running_balance: row.running_balance.map(Money::minor),
		is_unconfirmed_estimate: row.is_unconfirmed_estimate,
		value_update: row.value_update.is_some(),
		asset_value_id: row.value_update.map(|id| id.to_string()),
	}
}

/// The session's draft, and the rows for any payee named but not yet made.
pub(crate) fn draft(
	data: &BudgetData,
	input: &TransactionDraft,
) -> Result<(Vec<Row>, Draft), CoreError> {
	let mut rows = Vec::new();
	let mut payee = |id: &Option<String>,
	                 name: &Option<String>,
	                 data: &BudgetData|
	 -> Result<Option<PayeeId>, CoreError> {
		match (id, name.as_deref().map(str::trim).filter(|n| !n.is_empty())) {
			(Some(id), _) => Ok(Some(PayeeId::new(id.as_str()))),
			(None, Some(name)) => {
				let with = veritas_session::writes::applied(data, &rows);
				let (made, id) = transactions::payee_named(&with, name)?;
				rows.extend(made);
				Ok(Some(id))
			}
			(None, None) => Ok(None),
		}
	};
	let top = payee(&input.payee_id, &input.payee_name, data)?;
	let mut splits = Vec::new();
	for line in &input.splits {
		splits.push(Line {
			id: line.id.as_deref().map(TransactionId::new),
			amount: Money::from_minor(line.amount),
			payee: payee(&line.payee_id, &line.payee_name, data)?,
			category: line.category_id.as_deref().map(CategoryId::new),
			notes: line.notes.clone(),
		});
	}
	Ok((
		rows,
		Draft {
			id: input.id.as_deref().map(TransactionId::new),
			account: AccountId::new(input.account_id.as_str()),
			date: civil_date(&input.date)?,
			amount: Money::from_minor(input.amount),
			payee: top,
			category: input.category_id.as_deref().map(CategoryId::new),
			notes: input.notes.clone(),
			cleared: input.cleared,
			splits,
		},
	))
}

pub(crate) fn payee_list(data: &BudgetData) -> Vec<PayeeDetail> {
	payees::payees(data)
		.into_iter()
		.map(|summary| PayeeDetail {
			id: summary.payee.id.to_string(),
			name: summary.account_name.unwrap_or(summary.payee.name),
			transfer_account_id: text(&summary.payee.transfer_account),
			favorite: summary.payee.favorite,
			learn_categories: summary.payee.learn_categories,
			transactions: summary.transactions as u64,
		})
		.collect()
}

pub(crate) fn payee_memory(data: &BudgetData, payee: &str) -> Option<PayeeMemory> {
	payees::payee_memory(data, &PayeeId::new(payee)).map(|memory| PayeeMemory {
		category_id: text(&memory.category),
		amount: memory.amount.minor(),
		date: memory.date.to_string(),
	})
}

pub(crate) fn reconciliation(
	data: &BudgetData,
	account: &str,
	statement: i64,
) -> Result<Reconciliation, CoreError> {
	let state =
		payees::reconciliation(data, &AccountId::new(account), Money::from_minor(statement))?;
	Ok(Reconciliation {
		cleared: state.cleared.minor(),
		difference: state.difference.minor(),
		offers_adjustment: state.offers_adjustment,
	})
}
