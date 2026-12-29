use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, AccountInterest, BudgetData, CivilDate, CoreError, InterestPeriod,
	LOAN_INTEREST_NOTE, PeriodStatus, Row, SplitRole, Transaction, day_after,
};
use veritas_rules::can_be_interest;

use super::finding::unset;
use super::{invalid, put_period, put_settings, words};

fn note_without_mark(row: &Transaction) -> Option<Option<String>> {
	let note = row.notes.as_deref()?.strip_suffix(LOAN_INTEREST_NOTE)?;
	Some(match note.strip_suffix(' ') {
		Some(own) => Some(own.to_owned()),
		None if note.is_empty() => None,
		None => return None,
	})
}

/// The rows an export marked as interest added to a loan, in a file that came
/// back without their records, so Net Profit doesn't count them (INT-13).
/// Oldest first in each account.
pub fn lost_loan_interest(data: &BudgetData) -> Vec<&Transaction> {
	let mut marked: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| !row.tombstone && note_without_mark(row).is_some())
		.collect();
	if marked.is_empty() {
		return marked;
	}
	marked.retain(|row| {
		let off_budget = data
			.accounts
			.get(&row.account)
			.is_some_and(|account| account.off_budget && !account.tombstone);
		let earns = data
			.account_interest
			.get(&row.account)
			.is_some_and(|settings| !settings.is_loan());
		off_budget
			&& !earns && row.split == SplitRole::None
			&& row.amount.is_negative()
			&& can_be_interest(data, row)
			&& data.interest_period_of(&row.id).is_none()
	});
	marked.sort_by(|a, b| (&a.account, a.date, &a.id).cmp(&(&b.account, b.date, &b.id)));
	marked
}

/// Count in Net Profit: gives each of those rows its record back, and takes
/// the mark off its note. The loan's own settings stay as they are, off when
/// the file lost those too.
pub fn count_lost_interest(data: &BudgetData, today: CivilDate) -> Result<Vec<Row>, CoreError> {
	let lost = lost_loan_interest(data);
	if lost.is_empty() {
		return Err(invalid(words::NOTHING_LOST));
	}
	let mut rows = Vec::new();
	let mut before: BTreeMap<&AccountId, CivilDate> = BTreeMap::new();
	for row in lost {
		let mut end = row.date;
		while data
			.periods_of(&row.account)
			.any(|period| period.end == end)
			|| before.get(&row.account).is_some_and(|last| *last >= end)
		{
			end = day_after(end)?;
		}
		let start = match before.get(&row.account) {
			Some(last) => day_after(*last)?,
			None => end.year_month().first_day(),
		};
		before.insert(&row.account, end);
		rows.push(put_period(InterestPeriod {
			account: row.account.clone(),
			start: start.min(end),
			end,
			status: PeriodStatus::Booked,
			transaction: Some(row.id.clone()),
			computed: None,
			holds: None,
		}));
		rows.push(Row::Transaction(Transaction {
			notes: note_without_mark(row).flatten(),
			..row.clone()
		}));
	}
	for (account, last) in before {
		if !data.account_interest.contains_key(account) {
			rows.push(put_settings(AccountInterest {
				accrue_from: day_after(last)?,
				..unset(data, account, true, today)
			}));
		}
	}
	Ok(rows)
}
