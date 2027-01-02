//! v63, docs/finance/valuations.md (D88): the values stated for an asset,
//! the update sheet's figures, and the cadence and its badge.

use veritas_domain::{
	AccountId, AssetValuation, BudgetData, CoreError, Money, TransactionId, ValuationCadence,
	ValuationId, ValuationSource,
};
use veritas_session::valuations as core;

use crate::budget::{civil_date, money};
use crate::session::Session;
use crate::{Command, FfiError};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ValueSource {
	Manual,
	Statement,
	Import,
}

impl From<ValuationSource> for ValueSource {
	fn from(value: ValuationSource) -> Self {
		match value {
			ValuationSource::Manual => ValueSource::Manual,
			ValuationSource::Statement => ValueSource::Statement,
			ValuationSource::Import => ValueSource::Import,
		}
	}
}

/// VAL-12.1.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ValueCadence {
	Off,
	Monthly,
	Quarterly,
	Yearly,
}

impl From<ValuationCadence> for ValueCadence {
	fn from(value: ValuationCadence) -> Self {
		match value {
			ValuationCadence::Off => ValueCadence::Off,
			ValuationCadence::Monthly => ValueCadence::Monthly,
			ValuationCadence::Quarterly => ValueCadence::Quarterly,
			ValuationCadence::Yearly => ValueCadence::Yearly,
		}
	}
}

impl From<ValueCadence> for ValuationCadence {
	fn from(value: ValueCadence) -> Self {
		match value {
			ValueCadence::Off => ValuationCadence::Off,
			ValueCadence::Monthly => ValuationCadence::Monthly,
			ValueCadence::Quarterly => ValuationCadence::Quarterly,
			ValueCadence::Yearly => ValuationCadence::Yearly,
		}
	}
}

/// One stated value in an account's history.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssetValue {
	pub id: String,
	pub account_id: String,
	pub date: String,
	pub value: i64,
	pub source: ValueSource,
	pub note: Option<String>,
	/// `A_i`, the change in value it books; 0 when nothing changed.
	pub change: i64,
	/// VAL-4.2: the account's starting balance rather than a change in value.
	pub opening: bool,
	/// VAL-11.4: an Actual import set the value from the file. `reviewLine`
	/// says from what to what.
	pub needs_review: bool,
	pub review_line: Option<String>,
}

fn asset_value(entry: core::HistoryEntry) -> AssetValue {
	let AssetValuation {
		id,
		account,
		date,
		value,
		source,
		note,
		needs_review,
		..
	} = entry.valuation;
	AssetValue {
		id: id.to_string(),
		account_id: account.to_string(),
		date: date.to_string(),
		value: value.minor(),
		source: source.into(),
		note,
		change: entry.change.minor(),
		opening: entry.opening,
		needs_review,
		review_line: entry.review,
	}
}

/// An account's place in the update cadence.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssetValueStatus {
	pub account_id: String,
	pub account_name: String,
	/// VAL-2.1: Update value… is offered.
	pub eligible: bool,
	pub cadence: ValueCadence,
	pub latest_value: Option<i64>,
	pub latest_date: Option<String>,
	pub due_date: Option<String>,
	pub overdue: bool,
	/// VAL-12.4's "Last updated {Mon d}", only when overdue.
	pub badge: Option<String>,
}

fn status(data: &BudgetData, status: core::ValueStatus) -> AssetValueStatus {
	AssetValueStatus {
		account_name: data
			.accounts
			.get(&status.account)
			.map(|account| account.name.clone())
			.unwrap_or_default(),
		account_id: status.account.to_string(),
		eligible: status.eligible,
		cadence: status.cadence.into(),
		latest_value: status.latest.as_ref().map(|latest| latest.value.minor()),
		latest_date: status.latest.as_ref().map(|latest| latest.date.to_string()),
		due_date: status.due.map(|due| due.to_string()),
		overdue: status.overdue,
		badge: status.badge,
	}
}

/// The update sheet's figures (VAL-8.3).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssetValuePreview {
	/// "Balance before this update", `B_i`.
	pub balance_before: i64,
	/// "New value", `V_i`.
	pub value: i64,
	/// "Change in value", `A_i`.
	pub change: i64,
	/// "Transfers in minus transfers out", `M_i`.
	pub moved: i64,
	/// "Other entries", `N_i`: show only when not 0.
	pub other: i64,
	/// VAL-4.2: saved as the starting balance, not a change in value.
	pub opening: bool,
	/// VAL-2.4: the value already on that date, which this replaces.
	pub replaces: Option<i64>,
	/// VAL-2.7's line, when the save moves change in value between months
	/// that have ended.
	pub effect: Option<String>,
}

/// What deleting a value does.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssetValueDelete {
	/// VAL-3.4: the amount that stays as the account's starting balance.
	pub starting_balance: Option<i64>,
	/// VAL-2.7's line.
	pub effect: Option<String>,
}

/// The notes asset values add to other screens.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AssetValueNotes {
	/// VAL-5.7: under today's net worth only. Never in a PDF or on the card.
	pub net_worth_footnote: Option<String>,
	/// VAL-7.2: replaces the projection's non-cash note when set.
	pub forecast_note: Option<String>,
}

/// One row of the Update all values sheet.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AccountValue {
	pub account_id: String,
	pub value: i64,
}

fn date(text: &str) -> Result<veritas_domain::CivilDate, CoreError> {
	civil_date(text).map_err(|_| CoreError::Invalid("That date isn't valid.".to_owned()))
}

pub(crate) fn set_value(
	data: &BudgetData,
	account_id: &str,
	on: &str,
	value: i64,
	note: Option<&str>,
	today: &str,
	now_ms: i64,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let entry = core::ValueEntry {
		account: AccountId::new(account_id),
		date: date(on)?,
		value: money(value),
		note: note.map(str::to_owned),
		source: ValuationSource::Manual,
	};
	core::set_value(data, &entry, date(today)?, now_ms)
}

/// VAL-10.3: a statement's value replaces one on the same date, and the same
/// file twice changes nothing.
pub(crate) fn set_statement_value(
	data: &BudgetData,
	account_id: &str,
	on: &str,
	value: i64,
	today: &str,
	now_ms: i64,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	core::set_statement_value(
		data,
		&AccountId::new(account_id),
		date(on)?,
		money(value),
		date(today)?,
		now_ms,
	)
}

pub(crate) fn edit_value(
	data: &BudgetData,
	value_id: &str,
	on: &str,
	value: i64,
	note: Option<&str>,
	today: &str,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	core::edit_value(
		data,
		&ValuationId::new(value_id),
		date(on)?,
		money(value),
		note,
		date(today)?,
	)
}

pub(crate) fn update_all(
	data: &BudgetData,
	values: &[AccountValue],
	today: &str,
	now_ms: i64,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	let values: Vec<(AccountId, veritas_domain::Money)> = values
		.iter()
		.map(|row| (AccountId::new(row.account_id.as_str()), money(row.value)))
		.collect();
	core::update_all(data, &values, date(today)?, now_ms)
}

pub(crate) fn close_with_value(
	data: &BudgetData,
	account_id: &str,
	on: &str,
	value: i64,
	today: &str,
	now_ms: i64,
) -> Result<Vec<veritas_domain::Row>, CoreError> {
	core::close_with_value(
		data,
		&AccountId::new(account_id),
		date(on)?,
		money(value),
		date(today)?,
		now_ms,
	)
}

/// v63, VAL-10: what an investment statement says the account is worth,
/// for the update sheet's editable "Value on {date}".
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AssetStatementValue {
	/// `None` when the file has no date: the user types one (VAL-10.1).
	pub date: Option<String>,
	/// v65: `None` when the statement's value is below 0 (VAL-10.1).
	pub value: Option<i64>,
	/// VAL-10.3's "Value on {date} changes from {old} to {new}.", when it replaces one.
	pub replaces_line: Option<String>,
	/// The account already has this statement's value on that date.
	pub unchanged: bool,
	/// VAL-10.8's "{n} short positions count against the value."
	#[uniffi(default = None)]
	pub short_line: Option<String>,
	/// v65, VAL-10.1's "This statement's value is {amount}, which is below 0,
	/// so it isn't recorded. …" when the value is below 0.
	#[uniffi(default = None)]
	pub below_zero_line: Option<String>,
}

fn short_line(shorts: usize) -> Option<String> {
	match shorts {
		0 => None,
		1 => Some("1 short position counts against the value.".to_owned()),
		n => Some(format!("{n} short positions count against the value.")),
	}
}

/// v63, VAL-8.4.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct ValueBelowZero {
	pub account_id: String,
	/// `YYYY-MM-DD`: the row's date, for the Update value sheet.
	pub date: String,
	pub message: String,
}

fn below_zero(found: core::BelowZero) -> ValueBelowZero {
	ValueBelowZero {
		account_id: found.account.to_string(),
		date: found.date.to_string(),
		message: found.message,
	}
}

#[uniffi::export]
impl Session {
	/// v63, VAL-10.1 to VAL-10.3: reads an OFX investment statement's value
	/// (positions plus available cash, rounded once to cents) for
	/// `accountId`. Writes nothing. `Invalid` for a file that isn't one or a
	/// statement in another currency. A value below 0 isn't refused: `value`
	/// is `None` and `belowZeroLine` says why (v65). Save it with
	/// `setStatementValue`.
	pub fn asset_statement_value(
		&self,
		account_id: String,
		file: Vec<u8>,
		today: String,
	) -> Result<AssetStatementValue, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let found =
				veritas_providers::investment_value(&file, data.format.currency_code.as_deref())?;
			let review = core::statement_review(
				data,
				&AccountId::new(account_id.as_str()),
				found.date,
				Some(found.value),
				(None, None),
				&[],
				date(&today)?,
			)?;
			Ok(AssetStatementValue {
				date: found.date.map(|on| on.to_string()),
				value: review.value.map(veritas_domain::Money::minor),
				replaces_line: review.replaces_line,
				unchanged: review.unchanged,
				short_line: short_line(found.shorts),
				below_zero_line: review.below_zero_line,
			})
		})
	}

	/// v63, VAL-8.4: after a row is added or edited, the valued accounts it
	/// leaves below 0, source account first. Each gets the prompt "This
	/// leaves {account} below 0. What is it worth after this move? Enter 0
	/// if it's gone." with Update value… (dated `date`) and Continue.
	pub fn value_below_zero(
		&self,
		transaction_id: String,
	) -> Result<Vec<ValueBelowZero>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			Ok(
				core::below_zero_after(data, &TransactionId::new(transaction_id.as_str()))?
					.into_iter()
					.map(below_zero)
					.collect(),
			)
		})
	}

	/// v65, VAL-8.4 after an import: the valued accounts `command`
	/// (`importTransactions` or `importCsv`) would leave below 0, in date
	/// order. Writes nothing. Call it just before performing the import and
	/// show the prompts once the import is applied.
	pub fn value_below_zero_for_import(
		&self,
		command: Command,
	) -> Result<Vec<ValueBelowZero>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let rows = command.import_rows(data)?;
			Ok(core::below_zero_after_import(data, &rows)?
				.into_iter()
				.map(below_zero)
				.collect())
		})
	}

	/// v63, VAL-6.2: the account's stated values, oldest first.
	pub fn asset_values(&self, account_id: String) -> Result<Vec<AssetValue>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			Ok(core::history(data, &AccountId::new(account_id.as_str()))?
				.into_iter()
				.map(asset_value)
				.collect())
		})
	}

	/// v63, VAL-12: whether the account takes a value, its cadence and its
	/// badge. `today` is the local date, `YYYY-MM-DD`.
	pub fn asset_value_status(
		&self,
		account_id: String,
		today: String,
	) -> Result<AssetValueStatus, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let found = core::status(data, &AccountId::new(account_id.as_str()), date(&today)?)?;
			Ok(status(data, found))
		})
	}

	/// v63, VAL-12.4: the accounts past their update date, in sidebar order.
	/// "Update all values…" shows when this isn't empty.
	pub fn overdue_asset_values(&self, today: String) -> Result<Vec<AssetValueStatus>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			Ok(core::overdue(data, date(&today)?)?
				.into_iter()
				.map(|found| status(data, found))
				.collect())
		})
	}

	/// v63, VAL-8.3 and VAL-2.7: what saving `value` on `date` would do, as an
	/// edit of `editingValueId` when given. Writes nothing. Refuses as the
	/// save would.
	pub fn asset_value_preview(
		&self,
		account_id: String,
		date_text: String,
		value: i64,
		editing_value_id: Option<String>,
		today: String,
	) -> Result<AssetValuePreview, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let editing = editing_value_id.as_deref().map(ValuationId::new);
			let preview = core::preview(
				data,
				&AccountId::new(account_id.as_str()),
				date(&date_text)?,
				money(value),
				editing.as_ref(),
				date(&today)?,
			)?;
			Ok(AssetValuePreview {
				balance_before: preview.balance_before.minor(),
				value: preview.value.minor(),
				change: preview.change.minor(),
				moved: preview.moved.minor(),
				other: preview.other.minor(),
				opening: preview.opening,
				replaces: preview.replaces.map(|old| old.minor()),
				effect: preview.effect,
			})
		})
	}

	/// v63, VAL-3.4 and VAL-2.7: what deleting a value would do.
	pub fn asset_value_delete_preview(
		&self,
		value_id: String,
		today: String,
	) -> Result<AssetValueDelete, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let id = ValuationId::new(value_id.as_str());
			Ok(AssetValueDelete {
				starting_balance: core::kept_by_delete(data, &id)?.map(Money::minor),
				effect: core::delete_effect(data, &id, date(&today)?)?,
			})
		})
	}

	/// v63, VAL-5.7 and VAL-7.2.
	pub fn asset_value_notes(&self, today: String) -> Result<AssetValueNotes, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			let today = date(&today)?;
			Ok(AssetValueNotes {
				net_worth_footnote: core::past_update_footnote(core::overdue_valued(data, today)?),
				forecast_note: core::forecast_note(data, today)?,
			})
		})
	}
}
