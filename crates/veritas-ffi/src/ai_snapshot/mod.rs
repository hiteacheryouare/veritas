//! The snapshot export of D87 Decision 1: one value, written as JSON and as
//! Markdown, with redaction applied before either is written. Veritas sends
//! nothing anywhere; the app copies or saves the text.

mod build;
mod conventions;
mod json;
mod markdown;
mod redact;
mod text;
mod value;

#[cfg(test)]
mod tests;

use veritas_domain::CoreError;

use crate::FfiError;
use crate::budget::civil_date;
use crate::session::Session;

/// The most transactions one snapshot lists.
pub const MAX_TRANSACTIONS: usize = 2_000;

/// The longest range of transactions a snapshot offers, in months.
pub const MAX_TRANSACTION_MONTHS: u32 = 24;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum AiSnapshotAmounts {
	Exact,
	/// To the nearest 10 in the budget's currency, halves away from zero.
	RoundTo10,
	RoundTo100,
	/// v62. No amounts: shares of one base per section (SNAP-7.8 to 7.15).
	Percent,
}

/// v44. What a snapshot hides and how much it lists.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AiSnapshotOptions {
	/// Payee names become "Payee 1", "Payee 2"; ids stay.
	pub hide_payees: bool,
	/// Transaction and split notes are left out.
	pub hide_notes: bool,
	pub amounts: AiSnapshotAmounts,
	/// Transactions from the first day of the month this many months back
	/// (1 is this month) through today. `None` leaves the list out.
	pub transaction_months: Option<u32>,
	/// v62. Accounts left out by id (SNAP-0.8.1).
	pub left_out_account_ids: Vec<String>,
	/// v62. Categories left out by id (SNAP-0.8.2).
	pub left_out_category_ids: Vec<String>,
	/// v62. Appends the Veritas Proposal instructions to the Markdown.
	pub append_instructions: bool,
}

/// v44. A snapshot written both ways from one value.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct AiSnapshotExport {
	pub json: String,
	pub markdown: String,
	/// Transactions listed.
	pub transactions_listed: u32,
	/// Transactions in the range, listed or not.
	pub transactions_in_range: u32,
}

/// v44. Ryan's defaults (D87 decision 1): notes hidden, payees shown, exact
/// amounts, three months of transactions.
#[uniffi::export]
pub fn ai_snapshot_defaults() -> AiSnapshotOptions {
	AiSnapshotOptions {
		hide_payees: false,
		hide_notes: true,
		amounts: AiSnapshotAmounts::Exact,
		transaction_months: Some(3),
		left_out_account_ids: Vec::new(),
		left_out_category_ids: Vec::new(),
		append_instructions: false,
	}
}

fn as_of(text: &str) -> Result<(), CoreError> {
	chrono::NaiveDateTime::parse_from_str(text, "%Y-%m-%dT%H:%M:%SZ")
		.map(|_| ())
		.map_err(|_| {
			CoreError::Invalid(format!(
				"{text} isn't a UTC time like 2026-12-05T14:02:11Z."
			))
		})
}

fn redacted<B: veritas_session::Backend>(
	session: &mut veritas_session::Session<B>,
	options: &AiSnapshotOptions,
	today: veritas_domain::CivilDate,
	as_of_text: &str,
	cap: usize,
) -> Result<value::Snapshot, CoreError> {
	as_of(as_of_text)?;
	if let Some(months) = options.transaction_months
		&& !(1..=MAX_TRANSACTION_MONTHS).contains(&months)
	{
		return Err(CoreError::Invalid(format!(
			"Transactions go back 1 to {MAX_TRANSACTION_MONTHS} months."
		)));
	}
	let mut snapshot = build::build(session, options, today, as_of_text, cap)?;
	redact::apply(&mut snapshot)?;
	Ok(snapshot)
}

/// The bridge's copy: the snapshot JSON and its SNAP-0.10 notices.
pub(crate) fn export_for_bridge<B: veritas_session::Backend>(
	session: &mut veritas_session::Session<B>,
	options: &AiSnapshotOptions,
	today: veritas_domain::CivilDate,
	as_of_text: &str,
	cap: usize,
) -> Result<(String, serde_json::Value), CoreError> {
	let snapshot = redacted(session, options, today, as_of_text, cap)?;
	Ok((
		json::render(&snapshot)?,
		conventions::bridge_notices(&snapshot),
	))
}

pub(crate) fn export<B: veritas_session::Backend>(
	session: &mut veritas_session::Session<B>,
	options: &AiSnapshotOptions,
	today: veritas_domain::CivilDate,
	as_of_text: &str,
	cap: usize,
) -> Result<AiSnapshotExport, CoreError> {
	let snapshot = redacted(session, options, today, as_of_text, cap)?;
	let json = json::render(&snapshot)?;
	let listed = snapshot
		.transactions
		.as_ref()
		.map_or(0, |list| list.rows.len());
	let in_range = snapshot
		.transactions
		.as_ref()
		.map_or(0, |list| list.total_matching);
	Ok(AiSnapshotExport {
		json,
		markdown: markdown::render(&snapshot)?,
		transactions_listed: u32::try_from(listed).unwrap_or(u32::MAX),
		transactions_in_range: u32::try_from(in_range).unwrap_or(u32::MAX),
	})
}

#[uniffi::export]
impl Session {
	/// v44. A redacted snapshot of the budget as of `today` (`YYYY-MM-DD`,
	/// local) and `as_of` (a UTC time like `2026-12-05T14:02:11Z`), as JSON
	/// and Markdown. Writes nothing and sends nothing.
	pub fn ai_snapshot(
		&self,
		options: AiSnapshotOptions,
		today: String,
		as_of: String,
	) -> Result<AiSnapshotExport, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			export(session, &options, today, &as_of, MAX_TRANSACTIONS)
		})
	}
}
