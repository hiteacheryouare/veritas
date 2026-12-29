//! docs/finance/valuations.md: stating, editing and deleting the value of an
//! asset, the update sheet's figures, and the cadence and its badge. Every
//! function plans rows over a budget that holds its derived rows; the bus
//! derives the adjustment rows again after each commit.

use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AccountMetaRow, AssetValuation, AssetValuationRow,
	BudgetData, CivilDate, CoreError, Money, Row, SplitRole, Transaction, TransactionId,
	ValuationCadence, ValuationId, ValuationSource, YearMonth, derive, due_date, eligible,
	exported_id, materialize, real_rows, valuations_of,
};

use crate::accounts::live_account;
use crate::csv_import::money_text;
use crate::interest::words;
use crate::writes::applied;

pub const BUDGET_ACCOUNT: &str = "A budget account's balance comes from its transactions, so use Reconcile to match a statement.";
pub const FUTURE_DATE: &str = "A value can't be dated in the future.";
pub const BELOW_ZERO: &str = "A value can't be below 0.";
pub const SET_TYPE_FIRST: &str = "Set the account type first.";
pub const CLOSED_ACCOUNT: &str = "This account is closed.";
pub const KEEP_OFF_BUDGET: &str =
	"This account has a value history, so it can't move on budget until you delete its values.";
pub const NO_LOAN_LABEL: &str =
	"This account has a value history, so it can't be a loan until you delete its values.";
pub const CLOSING_VALUE: &str = "Enter what it was worth on the closing date, or 0 if it's gone.";
pub const NOT_FOUND: &str = "That value no longer exists.";
/// VAL-3.9 and VAL-5.4: how a derived row reads wherever it is listed.
pub const VALUE_UPDATE: &str = "Value update";

fn invalid(text: impl Into<String>) -> CoreError {
	CoreError::Invalid(text.into())
}

/// "Jan 31, 2027", the date as the core writes it in a sentence.
pub fn date_text(date: CivilDate) -> String {
	date.naive().format("%b %-d, %Y").to_string()
}

fn month_text(month: YearMonth) -> String {
	month.first_day().naive().format("%B %Y").to_string()
}

pub fn has_valuations(data: &BudgetData, account: &AccountId) -> bool {
	data.asset_valuations
		.values()
		.any(|valuation| &valuation.account == account)
}

fn is_real(data: &BudgetData, row: &Transaction) -> bool {
	if row.tombstone || data.value_updates.contains_key(&row.id) {
		return false;
	}
	match &row.split {
		SplitRole::None => true,
		SplitRole::Parent => false,
		SplitRole::Child { parent } => data
			.transactions
			.get(parent)
			.is_some_and(|parent| !parent.tombstone),
	}
}

fn real_dates(data: &BudgetData, account: &AccountId) -> Option<(CivilDate, CivilDate)> {
	let mut dates = data
		.transactions
		.values()
		.filter(|row| &row.account == account && is_real(data, row))
		.map(|row| row.date);
	let first = dates.next()?;
	Some(dates.fold((first, first), |(low, high), date| {
		(low.min(date), high.max(date))
	}))
}

/// VAL-2.1, VAL-2.2 and VAL-2.6: whether `account` may take a new value
/// today, and the reason it may not.
fn check_account(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<(), CoreError> {
	let row = live_account(data, account)?;
	if row.closed {
		return Err(invalid(CLOSED_ACCOUNT));
	}
	if !row.off_budget {
		return Err(invalid(BUDGET_ACCOUNT));
	}
	if data.tracked_interest(account).is_some() {
		return Err(invalid(words::TRACKED));
	}
	if !eligible(data, account, today)? {
		return Err(invalid(SET_TYPE_FIRST));
	}
	Ok(())
}

/// VAL-2.4 and VAL-2.5.
fn check_entry(
	data: &BudgetData,
	account: &AccountId,
	date: CivilDate,
	value: Money,
	today: CivilDate,
) -> Result<(), CoreError> {
	if date > today {
		return Err(invalid(FUTURE_DATE));
	}
	if value.is_negative() {
		return Err(invalid(BELOW_ZERO));
	}
	if let Some((first, _)) = real_dates(data, account)
		&& date < first
	{
		return Err(invalid(format!(
			"This account has no entries before {}.",
			date_text(first)
		)));
	}
	Ok(())
}

/// VAL-2.1: the first value on a kind-unset account pins kind Asset, in the
/// same undo step.
fn pin_asset(data: &BudgetData, account: &AccountId) -> Option<Row> {
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	if meta.kind.is_some() {
		return None;
	}
	Some(Row::AccountMeta(AccountMetaRow {
		account: account.clone(),
		meta: AccountMeta {
			kind: Some(AccountKind::Asset),
			..meta
		},
	}))
}

fn on_date<'a>(
	data: &'a BudgetData,
	account: &AccountId,
	date: CivilDate,
) -> Option<&'a AssetValuation> {
	data.asset_valuations
		.values()
		.find(|valuation| &valuation.account == account && valuation.date == date)
}

fn put(valuation: AssetValuation) -> Row {
	Row::AssetValuation(AssetValuationRow {
		id: valuation.id.clone(),
		value: Some(valuation),
	})
}

fn remove(id: &ValuationId) -> Row {
	Row::AssetValuation(AssetValuationRow {
		id: id.clone(),
		value: None,
	})
}

/// What the person typed on the update sheet.
#[derive(Clone, Debug, PartialEq)]
pub struct ValueEntry {
	pub account: AccountId,
	pub date: CivilDate,
	pub value: Money,
	pub note: Option<String>,
	pub source: ValuationSource,
}

fn note(text: Option<&str>) -> Option<String> {
	text.map(str::trim)
		.filter(|text| !text.is_empty())
		.map(str::to_owned)
}

/// VAL-2.4: a new value, or the replacement of the one already on that
/// date, which keeps its id so its exported row keeps its id too.
pub fn set_value(
	data: &BudgetData,
	entry: &ValueEntry,
	today: CivilDate,
	now_ms: i64,
) -> Result<Vec<Row>, CoreError> {
	check_account(data, &entry.account, today)?;
	check_entry(data, &entry.account, entry.date, entry.value, today)?;
	let valuation = match on_date(data, &entry.account, entry.date) {
		Some(existing) => AssetValuation {
			value: entry.value,
			source: entry.source,
			note: note(entry.note.as_deref()),
			needs_review: false,
			previous_value: None,
			..existing.clone()
		},
		None => AssetValuation {
			id: ValuationId::new(veritas_actual::new_id()),
			account: entry.account.clone(),
			date: entry.date,
			value: entry.value,
			source: entry.source,
			note: note(entry.note.as_deref()),
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: now_ms,
		},
	};
	let mut rows: Vec<Row> = pin_asset(data, &entry.account).into_iter().collect();
	rows.push(put(valuation));
	Ok(rows)
}

/// VAL-10.3: a statement's value. The same statement value already on that
/// date changes nothing, so importing the same file twice adds no step.
pub fn set_statement_value(
	data: &BudgetData,
	account: &AccountId,
	on: CivilDate,
	value: Money,
	today: CivilDate,
	now_ms: i64,
) -> Result<Vec<Row>, CoreError> {
	let same = on_date(data, account, on).is_some_and(|valuation| {
		valuation.value == value && valuation.source == ValuationSource::Statement
	});
	if same {
		return Ok(Vec::new());
	}
	let entry = ValueEntry {
		account: account.clone(),
		date: on,
		value,
		note: None,
		source: ValuationSource::Statement,
	};
	set_value(data, &entry, today, now_ms)
}

/// What a file says an account is worth, as its review shows it (VAL-10).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatementReview {
	pub date: Option<CivilDate>,
	pub value: Option<Money>,
	/// VAL-10.3's "Value on {date} changes from {old} to {new}."
	pub replaces_line: Option<String>,
	/// The account already has this value from a statement on that date.
	pub unchanged: bool,
	/// VAL-10.5's "Money in minus money out is {amount} on the statement, and {amount} for the transfers already recorded in this account on those dates."
	pub moved_line: Option<String>,
	/// CSV-4.12: how many position values were summed.
	pub summed_rows: Option<usize>,
	/// VAL-10.1: the file's value is below 0, so `value` is empty.
	pub below_zero_line: Option<String>,
}

/// VAL-10.1's line for a statement whose value is below 0.
pub fn statement_below_zero(data: &BudgetData, value: Money) -> String {
	format!(
		"This statement's value is {}, which is below 0, so we won't record it. You can still import its deposits and withdrawals.",
		money_text(data, value.minor())
	)
}

/// VAL-10.1 to VAL-10.5 for `account`. `legs` are every cash leg the file
/// holds, deduped or not, and `start` and `end` bound its transaction list.
pub fn statement_review(
	data: &BudgetData,
	account: &AccountId,
	date: Option<CivilDate>,
	value: Option<Money>,
	(start, end): (Option<CivilDate>, Option<CivilDate>),
	legs: &[(CivilDate, Money)],
	today: CivilDate,
) -> Result<StatementReview, CoreError> {
	check_account(data, account, today)?;
	let below_zero_line = value
		.filter(|value| value.is_negative())
		.map(|value| statement_below_zero(data, value));
	let value = value.filter(|value| !value.is_negative());
	let existing = date.and_then(|on| on_date(data, account, on));
	if let (Some(on), Some(value)) = (date, value) {
		preview(data, account, on, value, existing.map(|v| &v.id), today)?;
	}
	let unchanged = existing.zip(value).is_some_and(|(valuation, value)| {
		valuation.value == value && valuation.source == ValuationSource::Statement
	});
	let replaces_line = existing
		.zip(value)
		.filter(|(valuation, value)| valuation.value != *value)
		.map(|(valuation, value)| {
			format!(
				"Value on {} changes from {} to {}.",
				date_text(valuation.date),
				money_text(data, valuation.value.minor()),
				money_text(data, value.minor())
			)
		});
	Ok(StatementReview {
		date,
		value,
		replaces_line,
		unchanged,
		moved_line: moved_line(data, account, (start, end.or(date)), legs)?,
		summed_rows: None,
		below_zero_line,
	})
}

/// VAL-10.5: the file's cash legs against the account's transfer rows
/// (CLS-1) over the same days, before the import. Hidden when both are 0.
fn moved_line(
	data: &BudgetData,
	account: &AccountId,
	(start, end): (Option<CivilDate>, Option<CivilDate>),
	legs: &[(CivilDate, Money)],
) -> Result<Option<String>, CoreError> {
	let earliest = legs.iter().map(|(on, _)| *on).min();
	let latest = legs.iter().map(|(on, _)| *on).max();
	let first = [start, earliest].into_iter().flatten().min();
	let last = [end, latest].into_iter().flatten().max();
	let in_file = Money::checked_sum(legs.iter().map(|(_, amount)| *amount))?;
	let recorded = match first.zip(last) {
		Some((first, last)) => Money::checked_sum(
			real_rows(data, &[account])
				.remove(account)
				.unwrap_or_default()
				.into_iter()
				.filter(|row| row.transfer && row.date >= first && row.date <= last)
				.map(|row| row.amount),
		)?,
		None => Money::ZERO,
	};
	if in_file == Money::ZERO && recorded == Money::ZERO {
		return Ok(None);
	}
	Ok(Some(format!(
		"Money in minus money out is {} on the statement, and {} for the transfers already recorded in this account on those dates.",
		money_text(data, in_file.minor()),
		money_text(data, recorded.minor())
	)))
}

fn existing<'a>(data: &'a BudgetData, id: &ValuationId) -> Result<&'a AssetValuation, CoreError> {
	data.asset_valuations
		.get(id)
		.ok_or_else(|| invalid(NOT_FOUND))
}

/// VAL-2.7 and VAL-3.4: changing a value's date, amount or note is one edit.
/// Moving it onto the date of another value replaces that one (VAL-2.4).
pub fn edit_value(
	data: &BudgetData,
	id: &ValuationId,
	date: CivilDate,
	value: Money,
	note_text: Option<&str>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let current = existing(data, id)?;
	let account = current.account.clone();
	let row = live_account(data, &account)?;
	if !row.off_budget {
		return Err(invalid(BUDGET_ACCOUNT));
	}
	check_entry(data, &account, date, value, today)?;
	let mut rows = Vec::new();
	if let Some(other) = on_date(data, &account, date).filter(|other| &other.id != id) {
		rows.push(remove(&other.id));
	}
	rows.push(put(AssetValuation {
		date,
		value,
		note: note(note_text),
		source: ValuationSource::Manual,
		needs_review: false,
		previous_value: None,
		..current.clone()
	}));
	Ok(rows)
}

/// The derived row a valuation has in `data`, if its adjustment isn't 0.
fn derived_row<'a>(data: &'a BudgetData, valuation: &AssetValuation) -> Option<&'a Transaction> {
	data.transactions
		.get(&exported_id(&valuation.id, valuation.release))
		.filter(|row| data.value_updates.contains_key(&row.id))
}

/// VAL-3.4: deleting the opening value keeps its amount as a real starting
/// balance when anything else on the account depends on it. Returns that
/// amount.
fn kept_opening(data: &BudgetData, valuation: &AssetValuation) -> Option<Money> {
	let row = derived_row(data, valuation).filter(|row| row.starting_balance)?;
	let others = data
		.asset_valuations
		.values()
		.any(|other| other.account == valuation.account && other.id != valuation.id);
	let real = real_dates(data, &valuation.account).is_some();
	(others || real).then_some(row.amount)
}

/// VAL-3.4's delete prompt, when the delete keeps a starting balance.
pub fn delete_prompt(data: &BudgetData, id: &ValuationId) -> Result<Option<String>, CoreError> {
	let valuation = existing(data, id)?;
	Ok(kept_opening(data, valuation).map(|amount| {
		format!(
			"Deleting the opening value keeps it as the account's starting balance of {}.",
			money_text(data, amount.minor())
		)
	}))
}

pub fn delete_value(
	data: &BudgetData,
	id: &ValuationId,
	now_ms: i64,
) -> Result<Vec<Row>, CoreError> {
	let valuation = existing(data, id)?;
	let mut rows = vec![remove(id)];
	if let Some(amount) = kept_opening(data, valuation) {
		rows.push(Row::Transaction(Transaction {
			id: TransactionId::new(veritas_actual::new_id()),
			account: valuation.account.clone(),
			date: valuation.date,
			amount,
			payee: None,
			imported_payee: None,
			category: None,
			notes: None,
			cleared: true,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: true,
			sort_order: now_ms as f64,
			tombstone: false,
			split_error: None,
		}));
	}
	Ok(rows)
}

/// VAL-12.1: the cadence of an account that can take a value.
pub fn set_cadence(
	data: &BudgetData,
	account: &AccountId,
	cadence: ValuationCadence,
) -> Result<Vec<Row>, CoreError> {
	let row = live_account(data, account)?;
	if !row.off_budget {
		return Err(invalid(BUDGET_ACCOUNT));
	}
	if data.tracked_interest(account).is_some() {
		return Err(invalid(words::TRACKED));
	}
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	if meta.valuation_cadence == cadence {
		return Ok(Vec::new());
	}
	Ok(vec![Row::AccountMeta(AccountMetaRow {
		account: account.clone(),
		meta: AccountMeta {
			valuation_cadence: cadence,
			..meta
		},
	})])
}

/// VAL-2.6: the closing value, dated on or after the later of the
/// account's last real row and its latest value, then the close itself, in
/// one undo step. The balance stays in the account as a stated value.
pub fn close_with_value(
	data: &BudgetData,
	account: &AccountId,
	date: CivilDate,
	value: Money,
	today: CivilDate,
	now_ms: i64,
) -> Result<Vec<Row>, CoreError> {
	let row = live_account(data, account)?;
	if row.closed {
		return Err(invalid("This account is already closed."));
	}
	if let Some(latest) = valuations_of(data, account).last()
		&& date < latest.date
	{
		return Err(invalid(format!(
			"The closing value can't be dated before {}, the latest value on this account.",
			date_text(latest.date)
		)));
	}
	if let Some((_, last)) = real_dates(data, account)
		&& date < last
	{
		return Err(invalid(format!(
			"The closing value can't be dated before {}, the last entry on this account.",
			date_text(last)
		)));
	}
	let entry = ValueEntry {
		account: account.clone(),
		date,
		value,
		note: None,
		source: ValuationSource::Manual,
	};
	let mut rows = set_value(data, &entry, today, now_ms)?;
	rows.push(Row::Account(veritas_domain::Account {
		closed: true,
		..row.clone()
	}));
	Ok(rows)
}

/// VAL-2.6: a valued account whose balance isn't 0 closes only through
/// [`close_with_value`].
pub fn needs_closing_value(data: &BudgetData, account: &AccountId) -> Result<bool, CoreError> {
	if !has_valuations(data, account) {
		return Ok(false);
	}
	let balance = Money::checked_sum(
		data.transactions
			.values()
			.filter(|row| &row.account == account)
			.filter(|row| data.value_updates.contains_key(&row.id) || is_real(data, row))
			.map(|row| row.amount),
	)?;
	Ok(balance != Money::ZERO)
}

/// VAL-8.4's prompt for one valued account a saved row leaves below 0.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BelowZero {
	pub account: AccountId,
	/// The row's date, which the Update value sheet opens on.
	pub date: CivilDate,
	pub message: String,
}

/// An account's end-of-day balances from a day up to, not including, its next
/// valuation date.
struct Stretch {
	lowest: Money,
	first_below_zero: Option<CivilDate>,
}

fn stretch(
	data: &BudgetData,
	account: &AccountId,
	from: CivilDate,
	left_out: impl Fn(&Transaction) -> bool,
) -> Result<Stretch, CoreError> {
	let next = valuations_of(data, account)
		.into_iter()
		.map(|valuation| valuation.date)
		.find(|date| *date > from);
	let mut rows: Vec<(CivilDate, Money)> = data
		.transactions
		.values()
		.filter(|row| &row.account == account)
		.filter(|row| data.value_updates.contains_key(&row.id) || is_real(data, row))
		.filter(|row| !left_out(row))
		.filter(|row| next.is_none_or(|next| row.date < next))
		.map(|row| (row.date, row.amount))
		.collect();
	rows.sort_by_key(|(date, _)| *date);
	let mut balance = Money::ZERO;
	let mut lowest: Option<Money> = None;
	let mut first_below_zero = None;
	for (at, (date, amount)) in rows.iter().enumerate() {
		balance = balance.checked_add(*amount)?;
		let ends_day = rows.get(at + 1).is_none_or(|(later, _)| later != date);
		if ends_day && *date >= from {
			lowest = Some(lowest.map_or(balance, |low| low.min(balance)));
			if balance.is_negative() && first_below_zero.is_none() {
				first_below_zero = Some(*date);
			}
		}
	}
	Ok(Stretch {
		lowest: lowest.unwrap_or(balance),
		first_below_zero,
	})
}

/// The lowest end-of-day balance of `account` from `from` up to, not
/// including, its next valuation date, leaving out the row `without`.
fn lowest_until_next_value(
	data: &BudgetData,
	account: &AccountId,
	from: CivilDate,
	without: Option<&TransactionId>,
) -> Result<Money, CoreError> {
	let left_out = |row: &Transaction| {
		without.is_some_and(|id| {
			&row.id == id || matches!(&row.split, SplitRole::Child { parent } if parent == id)
		})
	};
	Ok(stretch(data, account, from, left_out)?.lowest)
}

fn below_zero_message(data: &BudgetData, account: &AccountId) -> String {
	let name = data
		.accounts
		.get(account)
		.map_or("", |found| found.name.as_str());
	format!("This leaves {name} below 0. Enter its value after this transfer? (0 if it is gone.)")
}

/// VAL-8.4 after an import: `rows` are what the import writes, planned on
/// `data`. Each valued account the import added rows to (either leg) whose
/// balance, with those rows, goes below 0 and lower than without them, in
/// any stretch between valuations. A row is not tested when the same import
/// saves a value for its account dated on or after it. One prompt per
/// account, dated the first day below 0, ordered by date then account name.
pub fn below_zero_after_import(
	data: &BudgetData,
	rows: &[Row],
) -> Result<Vec<BelowZero>, CoreError> {
	let after = materialize(applied(data, rows))?;
	let saved: Vec<&AssetValuation> = rows
		.iter()
		.filter_map(|row| match row {
			Row::AssetValuation(AssetValuationRow {
				value: Some(valuation),
				..
			}) => Some(valuation),
			_ => None,
		})
		.collect();
	let mut tested: BTreeMap<&AccountId, Vec<&Transaction>> = BTreeMap::new();
	for row in rows {
		let Row::Transaction(added) = row else {
			continue;
		};
		if data.transactions.contains_key(&added.id) {
			continue;
		}
		let Some(added) = after.transactions.get(&added.id) else {
			continue;
		};
		let account = &added.account;
		if !is_real(&after, added)
			|| !has_valuations(&after, account)
			|| !veritas_domain::applies_to(&after, account)
		{
			continue;
		}
		if saved
			.iter()
			.any(|value| &value.account == account && value.date >= added.date)
		{
			continue;
		}
		tested.entry(account).or_default().push(added);
	}
	let mut out = Vec::new();
	for (account, added) in tested {
		let mut starts: BTreeMap<Option<CivilDate>, CivilDate> = BTreeMap::new();
		for row in &added {
			let next = valuations_of(&after, account)
				.into_iter()
				.map(|valuation| valuation.date)
				.find(|date| *date > row.date);
			let start = starts.entry(next).or_insert(row.date);
			*start = (*start).min(row.date);
		}
		let mut froms: Vec<CivilDate> = starts.into_values().collect();
		froms.sort();
		let ids: Vec<&TransactionId> = added.iter().map(|row| &row.id).collect();
		for from in froms {
			let previous = valuations_of(&after, account)
				.into_iter()
				.map(|valuation| valuation.date)
				.rfind(|date| *date <= from);
			let imported_in_stretch = |row: &Transaction| {
				ids.contains(&&row.id) && previous.is_none_or(|previous| row.date > previous)
			};
			let with = stretch(&after, account, from, |_| false)?;
			let without = stretch(&after, account, from, imported_in_stretch)?;
			if let (true, Some(date)) = (with.lowest < without.lowest, with.first_below_zero) {
				out.push(BelowZero {
					account: account.clone(),
					date,
					message: below_zero_message(&after, account),
				});
				break;
			}
		}
	}
	let name = |id: &AccountId| {
		let name = after
			.accounts
			.get(id)
			.map(|found| found.name.clone())
			.unwrap_or_default();
		(name.to_lowercase(), name)
	};
	out.sort_by_cached_key(|prompt| (prompt.date, name(&prompt.account)));
	Ok(out)
}

/// VAL-8.4: after `transaction` is added or edited, each valued account it
/// touches (either leg) whose lowest balance from the row's date to its next
/// value is below 0 and lower than without the row. Source account first.
pub fn below_zero_after(
	data: &BudgetData,
	transaction: &TransactionId,
) -> Result<Vec<BelowZero>, CoreError> {
	let Some(row) = data
		.transactions
		.get(transaction)
		.filter(|row| !row.tombstone)
	else {
		return Ok(Vec::new());
	};
	let partner = row
		.transfer
		.as_ref()
		.and_then(|id| data.transactions.get(id))
		.filter(|other| !other.tombstone);
	let mut legs: Vec<&Transaction> = std::iter::once(row).chain(partner).collect();
	legs.sort_by_key(|leg| !leg.amount.is_negative());
	let mut out = Vec::new();
	for leg in legs {
		let account = &leg.account;
		if !has_valuations(data, account) || !veritas_domain::applies_to(data, account) {
			continue;
		}
		let with = lowest_until_next_value(data, account, leg.date, None)?;
		let without = lowest_until_next_value(data, account, leg.date, Some(&leg.id))?;
		if with.is_negative() && with < without {
			out.push(BelowZero {
				account: account.clone(),
				date: leg.date,
				message: below_zero_message(data, account),
			});
		}
	}
	Ok(out)
}

/// VAL-12.4's "Update all values" sheet: one value today per account, each
/// planned over the budget the earlier ones leave.
pub fn update_all(
	data: &BudgetData,
	values: &[(AccountId, Money)],
	today: CivilDate,
	now_ms: i64,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	let mut after = data.clone();
	for (account, value) in values {
		let entry = ValueEntry {
			account: account.clone(),
			date: today,
			value: *value,
			note: None,
			source: ValuationSource::Manual,
		};
		let planned = set_value(&after, &entry, today, now_ms)?;
		after = applied(&after, &planned);
		rows.extend(planned);
	}
	Ok(rows)
}

/// The update sheet's figures (VAL-8.3) and the VAL-2.7 line.
#[derive(Clone, Debug, PartialEq)]
pub struct ValuePreview {
	/// `B_i`.
	pub balance_before: Money,
	/// `V_i`.
	pub value: Money,
	/// `A_i`.
	pub change: Money,
	/// `M_i`.
	pub moved: Money,
	/// `N_i`.
	pub other: Money,
	/// VAL-4.2: the value is the account's starting balance.
	pub opening: bool,
	/// VAL-10.3: the value already on that date, which this replaces.
	pub replaces: Option<Money>,
	pub effect: Option<String>,
}

/// The adjustments of one account by month, split into starting balance
/// and change in value.
fn by_month(
	data: &BudgetData,
	account: &AccountId,
) -> Result<BTreeMap<(YearMonth, bool), Money>, CoreError> {
	let mut sums: BTreeMap<(YearMonth, bool), Money> = BTreeMap::new();
	for row in derive(data)?
		.into_iter()
		.filter(|row| &row.account == account)
	{
		let sum = sums
			.entry((row.date.year_month(), row.opening))
			.or_insert(Money::ZERO);
		*sum = sum.checked_add(row.amount)?;
	}
	Ok(sums)
}

/// VAL-2.7: the line that says how a back-dated, edited or deleted value
/// moves change in value between months that have ended.
pub fn effect_line(
	before: &BudgetData,
	after: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<String>, CoreError> {
	let was = by_month(before, account)?;
	let now = by_month(after, account)?;
	let current = today.year_month();
	let mut opening = Money::ZERO;
	let mut deltas: Vec<(YearMonth, Money)> = Vec::new();
	let keys: std::collections::BTreeSet<&(YearMonth, bool)> =
		was.keys().chain(now.keys()).collect();
	for key in keys {
		let delta = now
			.get(key)
			.copied()
			.unwrap_or(Money::ZERO)
			.checked_sub(was.get(key).copied().unwrap_or(Money::ZERO))?;
		if delta == Money::ZERO {
			continue;
		}
		if key.1 {
			opening = opening.checked_add(delta)?;
		} else {
			deltas.push((key.0, delta));
		}
	}
	if opening != Money::ZERO {
		return Ok(Some(format!(
			"This moves {} between starting balance and change in value.",
			money_text(after, opening.checked_abs()?.minor())
		)));
	}
	if deltas.iter().any(|(month, _)| *month >= current) {
		return Ok(None);
	}
	Ok(match deltas.as_slice() {
		[(month, delta)]
			if now
				.get(&(*month, false))
				.is_none_or(|left| *left == Money::ZERO) =>
		{
			Some(format!(
				"This removes {} of change in value from {}.",
				money_text(after, delta.checked_abs()?.minor()),
				month_text(*month)
			))
		}
		[(first, a), (second, b)] if a.checked_add(*b)? == Money::ZERO => {
			let (from, to) = if a.is_negative() {
				(first, second)
			} else {
				(second, first)
			};
			Some(format!(
				"This moves {} of change in value from {} to {}.",
				money_text(after, a.checked_abs()?.minor()),
				month_text(*from),
				month_text(*to)
			))
		}
		_ => None,
	})
}

/// The figures the update sheet shows for `value` on `date`, as an edit of
/// `editing` when given.
pub fn preview(
	data: &BudgetData,
	account: &AccountId,
	date: CivilDate,
	value: Money,
	editing: Option<&ValuationId>,
	today: CivilDate,
) -> Result<ValuePreview, CoreError> {
	let rows = match editing {
		Some(id) => edit_value(data, id, date, value, None, today)?,
		None => {
			let entry = ValueEntry {
				account: account.clone(),
				date,
				value,
				note: None,
				source: ValuationSource::Manual,
			};
			set_value(data, &entry, today, 0)?
		}
	};
	let after = materialize(applied(data, &rows))?;
	let planned = rows.iter().find_map(|row| match row {
		Row::AssetValuation(AssetValuationRow {
			value: Some(valuation),
			..
		}) => Some(valuation.id.clone()),
		_ => None,
	});
	let derived = derive(&after)?
		.into_iter()
		.find(|row| Some(&row.valuation) == planned.as_ref())
		.ok_or_else(|| CoreError::Internal("the new value has no derived row".to_owned()))?;
	let replaces = on_date(data, account, date)
		.filter(|other| Some(&other.id) != editing)
		.map(|other| other.value);
	let effect = if editing.is_some() || date.year_month() < today.year_month() {
		effect_line(data, &after, account, today)?
	} else {
		None
	};
	Ok(ValuePreview {
		balance_before: derived.balance_before,
		value,
		change: derived.amount,
		moved: derived.moved,
		other: derived.other,
		opening: derived.opening,
		replaces,
		effect,
	})
}

/// The VAL-2.7 line for deleting a value.
pub fn delete_effect(
	data: &BudgetData,
	id: &ValuationId,
	today: CivilDate,
) -> Result<Option<String>, CoreError> {
	let valuation = existing(data, id)?;
	let after = materialize(applied(data, &delete_value(data, id, 0)?))?;
	effect_line(data, &after, &valuation.account, today)
}

/// One value in an account's history (VAL-6.2, VAL-11.4).
#[derive(Clone, Debug, PartialEq)]
pub struct HistoryEntry {
	pub valuation: AssetValuation,
	/// `A_i`, 0 when it has no derived row.
	pub change: Money,
	pub opening: bool,
	/// VAL-11.4's audit line, when an import set the value.
	pub review: Option<String>,
}

pub fn review_line(data: &BudgetData, valuation: &AssetValuation) -> Option<String> {
	if !valuation.needs_review {
		return None;
	}
	let new = money_text(data, valuation.value.minor());
	let date = date_text(valuation.date);
	Some(match valuation.previous_value {
		Some(old) if old != valuation.value => format!(
			"Value on {date} reads {new} in this file. Veritas had {}.",
			money_text(data, old.minor())
		),
		_ => format!("Value on {date} reads {new} in this file."),
	})
}

/// The account's values, oldest first.
pub fn history(data: &BudgetData, account: &AccountId) -> Result<Vec<HistoryEntry>, CoreError> {
	let derived: BTreeMap<ValuationId, (Money, bool)> = derive(data)?
		.into_iter()
		.filter(|row| &row.account == account)
		.map(|row| (row.valuation, (row.amount, row.opening)))
		.collect();
	Ok(valuations_of(data, account)
		.into_iter()
		.map(|valuation| {
			let (change, opening) = derived
				.get(&valuation.id)
				.copied()
				.unwrap_or((Money::ZERO, false));
			HistoryEntry {
				review: review_line(data, valuation),
				valuation: valuation.clone(),
				change,
				opening,
			}
		})
		.collect())
}

/// VAL-12.4: "Last updated {Mon d}", with the year when it isn't this year.
pub fn badge_text(anchor: CivilDate, today: CivilDate) -> String {
	let format = if anchor.year_month().year() == today.year_month().year() {
		"%b %-d"
	} else {
		"%b %-d, %Y"
	};
	format!("Last updated {}", anchor.naive().format(format))
}

/// An account's place in the update cadence (VAL-12).
#[derive(Clone, Debug, PartialEq)]
pub struct ValueStatus {
	pub account: AccountId,
	pub eligible: bool,
	pub cadence: ValuationCadence,
	pub latest: Option<AssetValuation>,
	pub due: Option<CivilDate>,
	pub overdue: bool,
	/// The badge, only when overdue.
	pub badge: Option<String>,
}

pub fn status(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<ValueStatus, CoreError> {
	let cadence = data
		.account_meta
		.get(account)
		.map(|meta| meta.valuation_cadence)
		.unwrap_or_default();
	let anchor = veritas_domain::anchor(data, account, today);
	let overdue = veritas_domain::is_overdue(data, account, today)?;
	Ok(ValueStatus {
		account: account.clone(),
		eligible: eligible(data, account, today)?,
		cadence,
		latest: valuations_of(data, account).last().map(|v| (*v).clone()),
		due: anchor.and_then(|anchor| due_date(anchor, cadence)),
		overdue,
		badge: anchor
			.filter(|_| overdue)
			.map(|anchor| badge_text(anchor, today)),
	})
}

/// Every open account past its update date today, in sidebar order.
pub fn overdue(data: &BudgetData, today: CivilDate) -> Result<Vec<ValueStatus>, CoreError> {
	let mut accounts: Vec<&veritas_domain::Account> = data
		.accounts
		.values()
		.filter(|account| !account.tombstone && !account.closed)
		.collect();
	accounts.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	let mut found = Vec::new();
	for account in accounts {
		if veritas_domain::is_overdue(data, &account.id, today)? {
			found.push(status(data, &account.id, today)?);
		}
	}
	Ok(found)
}

/// VAL-5.7 and VAL-7.2: valued accounts past their update date today.
pub fn overdue_valued(data: &BudgetData, today: CivilDate) -> Result<usize, CoreError> {
	Ok(overdue(data, today)?
		.iter()
		.filter(|status| status.latest.is_some())
		.count())
}

/// VAL-5.7: the net worth footnote for today, singular or plural.
pub fn past_update_footnote(count: usize) -> Option<String> {
	match count {
		0 => None,
		1 => Some("1 asset value is past its update date.".to_owned()),
		n => Some(format!("{n} asset values are past their update date.")),
	}
}

/// VAL-7.2: the projection's note when the budget has a valued account.
pub fn forecast_note(data: &BudgetData, today: CivilDate) -> Result<Option<String>, CoreError> {
	let valued = data.accounts.values().any(|account| {
		!account.tombstone
			&& veritas_domain::applies_to(data, &account.id)
			&& has_valuations(data, &account.id)
	});
	if !valued {
		return Ok(None);
	}
	let mut text =
		"The forecast assumes no gain or loss on accounts with a value history.".to_owned();
	match overdue_valued(data, today)? {
		0 => {}
		1 => text.push_str(" 1 is past its update date."),
		n => text.push_str(&format!(" {n} are past their update date.")),
	}
	Ok(Some(text))
}
