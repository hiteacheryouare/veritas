//! The cash flow card: `simpleCashFlow` (`spreadsheets/cash-flow-spreadsheet.tsx:18-72`),
//! money in and out of on-budget accounts, leaving out rows whose payee is a
//! transfer.

use chrono::{Datelike, Months, NaiveDate};
use veritas_domain::{Account, CoreError, LiveRow, LiveRows, Money};

use super::{TimeRange, calculate_time_range, meta_filter};
use crate::json::Json;
use crate::report_query::parse_date;

#[derive(Clone, Debug, PartialEq)]
pub struct CashFlowCard {
	/// The card's months, as `calculateTimeRange` gives them.
	pub range: TimeRange,
	pub income: Money,
	/// Negative, as Actual sums it.
	pub expense: Money,
}

fn first_day(month: &str) -> Option<NaiveDate> {
	parse_date(month).and_then(|date| date.with_day(1))
}

fn last_day(month: &str) -> Option<NaiveDate> {
	first_day(month)
		.and_then(|first| first.checked_add_months(Months::new(1)))
		.and_then(|next| next.pred_opt())
}

/// `'account.offbudget': false` and `'payee.transfer_acct': null`, read
/// through the joins AQL makes: a deleted account or payee isn't joined, and
/// neither is the transfer payee of a deleted account (`v_payees`,
/// `aql/schema/index.ts:317-328`).
fn counted(rows: &LiveRows, row: &LiveRow) -> bool {
	let budget = rows.budget();
	let live = |account: &&Account| !account.tombstone;
	let on_budget = rows
		.account_of(row)
		.filter(live)
		.is_some_and(|account| !account.off_budget);
	let transfer = row
		.transaction
		.payee
		.as_ref()
		.and_then(|id| budget.resolve_payee(id))
		.and_then(|id| budget.payees.get(id))
		.filter(|payee| !payee.tombstone)
		.and_then(|payee| budget.accounts.get(payee.transfer_account.as_ref()?))
		.is_some_and(|account| live(&account));
	on_budget && !transfer
}

pub fn cash_flow_card(
	rows: &LiveRows,
	meta: Option<&Json>,
	today: NaiveDate,
) -> Result<CashFlowCard, CoreError> {
	let current = today.format("%Y-%m").to_string();
	let range = calculate_time_range(
		meta.and_then(|meta| meta.get("timeFrame")),
		Some((&current, &current, "sliding-window")),
		Some(rows.bounds().map_or(today, |(_, latest)| latest)),
		today,
	);
	let invalid =
		|| CoreError::Invalid(format!("a cash flow range {}..{}", range.start, range.end));
	let start = first_day(&range.start).ok_or_else(invalid)?;
	let end = last_day(&range.end).ok_or_else(invalid)?.min(today);
	let filter = meta_filter(meta)?;
	let budget = rows.budget();
	let mut income = Money::ZERO;
	let mut expense = Money::ZERO;
	if start <= end {
		// Actual asks only for amounts above and below zero, so its conditions never
		// read a zero row (`cash-flow-spreadsheet.tsx:58-61`).
		for row in rows.rows() {
			if !(start..=end).contains(&row.date)
				|| row.amount == Money::ZERO
				|| !filter.matches(budget, row.transaction)?
				|| !counted(rows, row)
			{
				continue;
			}
			if row.amount > Money::ZERO {
				income = income.checked_add(row.amount)?;
			} else {
				expense = expense.checked_add(row.amount)?;
			}
		}
	}
	Ok(CashFlowCard {
		range,
		income,
		expense,
	})
}
