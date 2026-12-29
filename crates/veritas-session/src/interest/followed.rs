use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, InterestPeriod, PeriodStatus, Row, TransactionId,
};

use super::put_period;

/// Adds to a command's `rows` what an edit to an interest row means for its
/// period: a row split or with a changed amount or date is the person's own
/// figure (INT-3.6), and one deleted or moved to another account is a skipped
/// period (INT-6.9). A command that writes the period itself has said what it
/// means.
pub(crate) fn add_followed(data: &BudgetData, rows: &mut Vec<Row>) {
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
