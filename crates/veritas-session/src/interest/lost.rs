use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, AccountInterest, BudgetData, CivilDate, CoreError, InterestPeriod,
	LOAN_INTEREST_NOTE, LoanMethod, PeriodStatus, Row, SplitRole, Transaction, day_after,
};
use veritas_rules::can_be_interest;

use super::finding::unset;
use super::loan::usual_method;
use super::spans::due_on;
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

/// INT-13: the first day of a rebuilt record with no added interest before it.
fn first_day(data: &BudgetData, row: &Transaction, end: CivilDate) -> Result<CivilDate, CoreError> {
	let account = &row.account;
	let settings = data.account_interest.get(account);
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	let method = settings
		.and_then(AccountInterest::loan_method)
		.unwrap_or_else(|| usual_method(&meta));
	if method == LoanMethod::Monthly {
		let tracked = data.tracked_interest(account);
		let due = tracked
			.map(|settings| settings.interest_day)
			.or(meta.loan_payment_day)
			.map_or_else(|| u8::try_from(row.date.day()), Ok)
			.map_err(|_| CoreError::Overflow)?;
		return due_on(end, due);
	}
	let stretches = data.spans_of(account).map(|span| span.from);
	let stretch = stretches.filter(|from| *from <= end).max();
	let month = end.year_month().first_day();
	Ok(stretch.map_or(month, |from| from.max(month)))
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
		let kept = data
			.periods_of(&row.account)
			.filter(|period| period.status == PeriodStatus::Booked && period.end < end)
			.map(|period| period.end);
		let start = match kept.chain(before.get(&row.account).copied()).max() {
			Some(last) => day_after(last)?,
			None => first_day(data, row, end)?,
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
