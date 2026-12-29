use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, PeriodStatus, Row, TransactionId,
};

use super::spans::start_by_payments;
use super::{put_period, put_settings};

/// Adds to a command's `rows` what they mean for the interest kept track of.
pub(crate) fn add_followed(
	data: &BudgetData,
	rows: &mut Vec<Row>,
	today: Option<CivilDate>,
) -> Result<(), CoreError> {
	add_answers(data, rows);
	if let Some(today) = today {
		rows.extend(moved_starts(data, rows, today)?);
	}
	Ok(())
}

/// The loans whose start these payments move (INT-4.1a). A command that writes
/// a loan's settings has said where it starts.
fn moved_starts(data: &BudgetData, rows: &[Row], today: CivilDate) -> Result<Vec<Row>, CoreError> {
	let said = |loan: &AccountId| {
		let mut rows = rows.iter();
		rows.any(|row| matches!(row, Row::AccountInterest(settings) if &settings.account == loan))
	};
	let loans: Vec<_> = data
		.account_interest
		.values()
		.filter(|settings| settings.active && settings.set_up_paid.is_some())
		.filter(|settings| !said(&settings.account))
		.collect();
	if loans.is_empty() || !rows.iter().any(|row| matches!(row, Row::Transaction(_))) {
		return Ok(Vec::new());
	}
	let changed = crate::writes::applied(data, rows);
	let mut moved = Vec::new();
	for settings in loans {
		moved.extend(start_by_payments(&changed, settings, today)?.map(put_settings));
	}
	Ok(moved)
}

/// Adds to a command's `rows` what an edit to an interest row means for its
/// period: a row split or with a changed amount or date is the person's own
/// figure (INT-3.6), and one deleted or moved to another account is a skipped
/// period (INT-6.9). A command that writes the period itself has said what it
/// means.
fn add_answers(data: &BudgetData, rows: &mut Vec<Row>) {
	if data.interest_periods.is_empty() {
		return;
	}
	let said: BTreeSet<(&AccountId, CivilDate)> = rows
		.iter()
		.filter_map(|row| match row {
			Row::InterestPeriod(period) => Some((&period.account, period.end)),
			_ => None,
		})
		.collect();
	let periods: BTreeMap<&TransactionId, &InterestPeriod> = data
		.interest_periods
		.values()
		.filter(|period| period.status == PeriodStatus::Booked)
		.filter(|period| !said.contains(&(&period.account, period.end)))
		.filter_map(|period| Some((period.transaction.as_ref()?, period)))
		.collect();
	let mut added = Vec::new();
	for row in rows.iter() {
		let Row::Transaction(after) = row else {
			continue;
		};
		let Some((period, before)) = periods.get(&after.id).zip(data.transactions.get(&after.id))
		else {
			continue;
		};
		if (after.tombstone && !before.tombstone) || after.account != before.account {
			added.push(put_period(InterestPeriod {
				status: PeriodStatus::Rejected,
				transaction: None,
				computed: None,
				..(*period).clone()
			}));
		} else if (after.amount, after.date, &after.split)
			!= (before.amount, before.date, &before.split)
			&& period.computed.is_some()
		{
			added.push(put_period(InterestPeriod {
				computed: None,
				..(*period).clone()
			}));
		}
	}
	rows.extend(added);
}
