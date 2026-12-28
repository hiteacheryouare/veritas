//! What the YNAB CSV and the OFX export share: the rows, the identity check,
//! file names, the clock and the loss lines (XPR-1, XPR-2).

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	Account, AccountId, BudgetData, CivilDate, CoreError, Money, SplitRole, TransactionId,
};

use crate::ExportScope;
use crate::plan::{Loss, LossKind, plural};

/// The one clock input of XPR-1.1: an instant in UTC to the whole second.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub struct UtcInstant(i64);

impl UtcInstant {
	pub const fn from_unix_seconds(seconds: i64) -> Self {
		UtcInstant(seconds)
	}

	pub const fn unix_seconds(self) -> i64 {
		self.0
	}

	/// The UTC calendar date.
	pub fn date(self) -> Result<CivilDate, CoreError> {
		let (year, month, day) = civil_from_days(self.0.div_euclid(86_400));
		let year = i32::try_from(year)
			.map_err(|_| CoreError::Invalid("The export time is out of range.".to_owned()))?;
		CivilDate::new(year, month, day)
	}

	/// `YYYYMMDDHHMMSS`.
	pub fn compact(self) -> Result<String, CoreError> {
		let date = self.date()?;
		let seconds = self.0.rem_euclid(86_400);
		Ok(format!(
			"{:04}{:02}{:02}{:02}{:02}{:02}",
			date.year(),
			date.month(),
			date.day(),
			seconds / 3600,
			seconds % 3600 / 60,
			seconds % 60
		))
	}
}

/// Days since 1970-01-01 to a proleptic Gregorian date (Howard Hinnant's algorithm).
fn civil_from_days(days: i64) -> (i64, u32, u32) {
	let z = days + 719_468;
	let era = z.div_euclid(146_097);
	let day_of_era = z.rem_euclid(146_097);
	let year_of_era =
		(day_of_era - day_of_era / 1460 + day_of_era / 36_524 - day_of_era / 146_096) / 365;
	let day_of_year = day_of_era - (365 * year_of_era + year_of_era / 4 - year_of_era / 100);
	let shifted_month = (5 * day_of_year + 2) / 153;
	let day = day_of_year - (153 * shifted_month + 2) / 5 + 1;
	let month = if shifted_month < 10 {
		shifted_month + 3
	} else {
		shifted_month - 9
	};
	let year = year_of_era + era * 400 + i64::from(month <= 2);
	(year, month as u32, day as u32)
}

/// XPR-1.5: a magnitude with 2 decimals and no sign.
pub(crate) fn magnitude_text(amount: Money) -> String {
	let magnitude = amount.minor().unsigned_abs();
	format!("{}.{:02}", magnitude / 100, magnitude % 100)
}

/// XPR-1.5: the signed amount with 2 decimals. Zero is `0.00`.
pub(crate) fn signed_text(amount: Money) -> String {
	if amount.is_negative() {
		format!("-{}", magnitude_text(amount))
	} else {
		magnitude_text(amount)
	}
}

/// YEX-1.6: one leading apostrophe on text a spreadsheet could run.
pub(crate) fn guard(text: &str) -> (String, bool) {
	if text.starts_with(['=', '+', '-', '@', '\t', '\r']) {
		(format!("'{text}"), true)
	} else {
		(text.to_owned(), false)
	}
}

#[derive(Clone, Debug)]
pub(crate) struct ExportRow {
	pub id: String,
	pub date: CivilDate,
	pub amount: Money,
	/// Empty when the row has no payee.
	pub payee: String,
	pub notes: String,
	/// It is a period's interest (INT-13).
	pub interest: bool,
}

#[derive(Clone, Debug)]
pub(crate) struct AccountRows {
	pub id: AccountId,
	pub name: String,
	/// The stored account label code (ST-11.10.2), if any.
	pub label: Option<String>,
	pub rows: Vec<ExportRow>,
	/// Every live row that carries money (split children, not split parents),
	/// with its date. The balance reads from this, never from `rows`.
	ledger: Vec<(CivilDate, Money)>,
	/// The rows dated before the scope's start date, summed (XPR-1.6).
	pub balance_before: Money,
	/// `(date, payee)` of each row flagged as the opening balance.
	pub openings: Vec<(CivilDate, String)>,
}

impl AccountRows {
	/// XPR-1.6 and OEX-2.4: the sum of every live row dated on or before `upto`.
	pub fn balance_upto(&self, upto: Option<CivilDate>) -> Result<Money, CoreError> {
		Money::checked_sum(
			self.ledger
				.iter()
				.filter(|(date, _)| upto.is_none_or(|upto| *date <= upto))
				.map(|(_, amount)| *amount),
		)
	}

	pub fn latest_row(&self) -> Option<CivilDate> {
		self.ledger.iter().map(|(date, _)| *date).max()
	}

	pub fn net(&self) -> Result<Money, CoreError> {
		Money::checked_sum(self.rows.iter().map(|row| row.amount))
	}
}

/// What the written rows are, counted for XL2 to XL4, XL10 and XL11.
#[derive(Clone, Copy, Debug, Default)]
pub(crate) struct RowCounts {
	pub splits: usize,
	pub transfers: usize,
	pub openings: usize,
	pub reconciliations: usize,
	pub valuations: usize,
}

pub(crate) struct Collected {
	pub accounts: Vec<AccountRows>,
	pub counts: RowCounts,
}

/// XPR-1.3 and XPR-1.4: every live row of each exported account, one row per
/// non-child transaction, sorted by date and then id.
pub(crate) fn collect(data: &BudgetData, scope: &ExportScope) -> Result<Collected, CoreError> {
	let live = |row: &veritas_domain::Transaction| {
		!row.tombstone
			&& match &row.split {
				SplitRole::Child { parent } => data
					.transactions
					.get(parent)
					.is_some_and(|parent| !parent.tombstone),
				_ => true,
			}
	};
	let mut accounts: Vec<&Account> = data
		.accounts
		.values()
		.filter(|account| !account.tombstone)
		.filter(|account| {
			scope
				.accounts
				.as_ref()
				.is_none_or(|set| set.contains(&account.id))
		})
		.collect();
	accounts.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	let in_range = |date: CivilDate| {
		scope.from.is_none_or(|from| date >= from) && scope.to.is_none_or(|to| date <= to)
	};
	let interest: BTreeSet<&TransactionId> = data
		.interest_periods
		.values()
		.filter_map(|period| data.interest_row(period))
		.map(|row| &row.id)
		.collect();
	let mut counts = RowCounts::default();
	let mut out = Vec::new();
	let mut by_account: BTreeMap<&AccountId, Vec<&veritas_domain::Transaction>> = BTreeMap::new();
	for row in data.transactions.values().filter(|row| live(row)) {
		by_account.entry(&row.account).or_default().push(row);
	}
	for account in accounts {
		let mut mine = by_account.remove(&account.id).unwrap_or_default();
		mine.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
		let ledger: Vec<(CivilDate, Money)> = mine
			.iter()
			.filter(|row| row.split != SplitRole::Parent)
			.map(|row| (row.date, row.amount))
			.collect();
		let balance_before = match scope.from {
			Some(from) => Money::checked_sum(
				ledger
					.iter()
					.filter(|(date, _)| *date < from)
					.map(|(_, amount)| *amount),
			)?,
			None => Money::ZERO,
		};
		let mut rows = Vec::new();
		let mut openings = Vec::new();
		for row in mine
			.iter()
			.filter(|row| !matches!(row.split, SplitRole::Child { .. }) && in_range(row.date))
		{
			let payee = row
				.payee
				.as_ref()
				.map(|id| data.resolve_payee(id).unwrap_or(id))
				.and_then(|id| data.payees.get(id));
			let payee_text = match payee.and_then(|p| p.transfer_account.as_ref()) {
				Some(other) => {
					counts.transfers += 1;
					let name = data
						.accounts
						.get(other)
						.map_or_else(String::new, |a| a.name.clone());
					if row.amount.is_negative() {
						format!("Transfer to {name}")
					} else {
						format!("Transfer from {name}")
					}
				}
				None => payee.map_or_else(String::new, |p| p.name.clone()),
			};
			let notes = row.notes.clone().unwrap_or_default();
			if row.split == SplitRole::Parent {
				counts.splits += 1;
			}
			if row.starting_balance {
				counts.openings += 1;
				openings.push((row.date, payee_text.clone()));
			} else if data
				.transaction_meta
				.get(&row.id)
				.is_some_and(|meta| meta.adjustment)
			{
				counts.reconciliations += 1;
			} else if data.value_updates.contains_key(&row.id) {
				counts.valuations += 1;
			}
			rows.push(ExportRow {
				id: row.id.to_string(),
				date: row.date,
				amount: row.amount,
				payee: payee_text,
				notes,
				interest: interest.contains(&row.id),
			});
		}
		let collected = AccountRows {
			id: account.id.clone(),
			name: account.name.clone(),
			label: data
				.account_meta
				.get(&account.id)
				.and_then(|meta| meta.label.clone()),
			rows,
			ledger,
			balance_before,
			openings,
		};
		let expected = collected.balance_upto(scope.to)?;
		let found = collected.balance_before.checked_add(collected.net()?)?;
		if expected != found {
			return Err(CoreError::Invalid(format!(
				"{} doesn't add up to its balance: its rows give {found} and its balance is {expected}.{} Nothing was exported.",
				account.name,
				broken_split(data, &mine).map_or_else(String::new, |(date, payee)| format!(
					" The split on {date}{} doesn't add up to its parts.",
					if payee.is_empty() {
						String::new()
					} else {
						format!(" with {payee}")
					}
				))
			)));
		}
		out.push(collected);
	}
	Ok(Collected {
		accounts: out,
		counts,
	})
}

/// The first split whose parts don't sum to its total, as its date and payee.
fn broken_split(
	data: &BudgetData,
	rows: &[&veritas_domain::Transaction],
) -> Option<(CivilDate, String)> {
	let mut parts: BTreeMap<&veritas_domain::TransactionId, Option<i64>> = BTreeMap::new();
	for child in data.transactions.values().filter(|row| !row.tombstone) {
		if let SplitRole::Child { parent } = &child.split {
			let sum = parts.entry(parent).or_insert(Some(0));
			*sum = sum.and_then(|sum| sum.checked_add(child.amount.minor()));
		}
	}
	rows.iter()
		.filter(|row| row.split == SplitRole::Parent)
		.find(|row| parts.get(&row.id).copied().unwrap_or(Some(0)) != Some(row.amount.minor()))
		.map(|row| {
			let payee = row
				.payee
				.as_ref()
				.and_then(|id| data.payees.get(data.resolve_payee(id).unwrap_or(id)))
				.map_or_else(String::new, |payee| payee.name.clone());
			(row.date, payee)
		})
}

/// XPR-1.7: a file name stem for each account, in order.
pub(crate) fn file_stems(names: &[&str]) -> Vec<String> {
	const LIMIT: usize = 80;
	let cut = |text: &str, keep: usize| -> String { text.chars().take(keep).collect() };
	let mut used = BTreeSet::new();
	let mut next_number: BTreeMap<String, usize> = BTreeMap::new();
	let mut stems = Vec::new();
	for name in names {
		let cleaned: String = name
			.chars()
			.filter(|c| !matches!(c, '/' | '\\') && !c.is_control())
			.collect();
		let cleaned = cleaned.trim().trim_start_matches('.').trim();
		let base = if cleaned.is_empty() {
			"Account".to_owned()
		} else {
			cut(cleaned, LIMIT).trim_end().to_owned()
		};
		let mut candidate = base.clone();
		let counter = next_number.entry(base.to_lowercase()).or_insert(1);
		while !used.insert(candidate.to_lowercase()) {
			*counter += 1;
			let suffix = format!(" {counter}");
			candidate = format!(
				"{}{suffix}",
				cut(&base, LIMIT.saturating_sub(suffix.chars().count())).trim_end()
			);
		}
		stems.push(candidate);
	}
	stems
}

pub(crate) fn xl2(count: usize) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			LossKind::SplitsAsTotal,
			count,
			if count == 1 {
				"1 split transaction is written as one row with its total.".to_owned()
			} else {
				format!("{count} split transactions are written as one row with their total.")
			},
		)
	})
}

pub(crate) fn xl3(count: usize) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			LossKind::TransferLinkLost,
			count,
			if count == 1 {
				"1 transfer row is written as an ordinary row, with the other account in the payee. The link is lost.".to_owned()
			} else {
				format!("{count} transfer rows are written as ordinary rows, with the other account in the payee. The link between them is lost.")
			},
		)
	})
}

pub(crate) fn xl4(count: usize) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			LossKind::OpeningRowsOrdinary,
			count,
			if count == 1 {
				"1 opening-balance row is written as an ordinary row.".to_owned()
			} else {
				format!("{count} opening-balance rows are written as ordinary rows.")
			},
		)
	})
}

pub(crate) fn xl10(count: usize) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			LossKind::ReconciliationRowsOrdinary,
			count,
			format!(
				"{} written as {}.",
				plural(count, "reconciliation row is", "reconciliation rows are"),
				if count == 1 {
					"an ordinary row"
				} else {
					"ordinary rows"
				}
			),
		)
	})
}

pub(crate) fn xl11(count: usize) -> Option<Loss> {
	(count > 0).then(|| {
		Loss::new(
			LossKind::ValuationRowsOrdinary,
			count,
			format!(
				"{} written as {}.",
				plural(count, "valuation row is", "valuation rows are"),
				if count == 1 {
					"an ordinary row"
				} else {
					"ordinary rows"
				}
			),
		)
	})
}

/// The shared losses, in id order.
pub(crate) fn shared_losses(counts: RowCounts) -> [Option<Loss>; 5] {
	[
		xl2(counts.splits),
		xl3(counts.transfers),
		xl4(counts.openings),
		xl10(counts.reconciliations),
		xl11(counts.valuations),
	]
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn the_clock_reads_dates_and_times_in_utc() {
		let instant = UtcInstant::from_unix_seconds(1_769_947_200);
		assert_eq!(instant.date().unwrap().to_string(), "2026-02-01");
		assert_eq!(instant.compact().unwrap(), "20260201120000");
		let before_epoch = UtcInstant::from_unix_seconds(-1);
		assert_eq!(before_epoch.compact().unwrap(), "19691231235959");
		let leap = UtcInstant::from_unix_seconds(951_782_400);
		assert_eq!(leap.date().unwrap().to_string(), "2000-02-29");
	}

	#[test]
	fn amounts_are_exact_and_never_negative_zero() {
		assert_eq!(signed_text(Money::from_minor(-4599)), "-45.99");
		assert_eq!(signed_text(Money::from_minor(0)), "0.00");
		assert_eq!(signed_text(Money::from_minor(5)), "0.05");
		assert_eq!(magnitude_text(Money::from_minor(-150_050)), "1500.50");
		assert_eq!(
			magnitude_text(Money::from_minor(i64::MIN)),
			"92233720368547758.08"
		);
	}

	#[test]
	fn the_guard_covers_each_leading_character() {
		for lead in ["=", "+", "-", "@", "\t", "\r"] {
			let (text, changed) = guard(&format!("{lead}x"));
			assert!(changed && text.starts_with('\''), "{lead:?}");
		}
		assert_eq!(guard("plain"), ("plain".to_owned(), false));
		assert_eq!(guard(""), (String::new(), false));
	}
}
