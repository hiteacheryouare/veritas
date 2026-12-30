use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, PeriodStatus, Row, Transaction, UnpaidFigureId,
};
use veritas_rules::{Entry, InterestBook, LinkedRows};

use super::entries::{booked, ours, push_once, recorded};

/// The entries a run adds, oldest first in each account.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Added {
	/// The last day of each period.
	pub ends: Vec<CivilDate>,
	/// The date of each entry for unpaid interest the person typed.
	pub unpaid: Vec<CivilDate>,
}

impl Added {
	pub fn is_empty(&self) -> bool {
		self.entries() == 0
	}

	pub fn entries(&self) -> usize {
		self.ends.len() + self.unpaid.len()
	}

	pub fn push(&mut self, end: CivilDate, is_unpaid: bool) {
		if is_unpaid {
			self.unpaid.push(end);
		} else {
			self.ends.push(end);
		}
	}

	pub fn extend(&mut self, more: Added) {
		self.ends.extend(more.ends);
		self.unpaid.extend(more.unpaid);
	}
}

/// What the daily run writes. `held` comes first and outside undo, so undoing
/// the run leaves its interest waiting (INT-6.9).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Daily {
	pub held: Vec<Row>,
	pub booked: Vec<Row>,
	pub added: Added,
	/// Those of `held` for what the person typed as unpaid that can't be added
	/// without asking.
	unpaid_waits: Vec<Row>,
	/// The accounts whose interest can't be worked out, in their own order.
	pub skipped: Vec<AccountId>,
}

/// Every period that ended and can be booked without asking: a loan's while
/// nobody pays it, and a savings account's when the person chose Add it
/// (INT-6.1).
pub fn daily(data: &BudgetData, today: CivilDate, now_ms: f64) -> Result<Daily, CoreError> {
	run(data, (|_| true, |_| true), today, now_ms)
}

/// `rows`, and the interest they make due on the account that needn't be asked
/// about, so one undo takes back both.
pub fn with_due(
	data: &BudgetData,
	account: &AccountId,
	mut rows: Vec<Row>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let after = crate::writes::applied(data, &rows);
	let due = run(&after, (|found| found == account, |_| true), today, now_ms)?;
	rows.extend(due.unpaid_waits);
	rows.extend(due.booked);
	Ok(rows)
}

/// The same for the entries of what the person typed as unpaid alone, which a
/// change to the register can bring back from nothing (INT-11.1). One that only
/// a row marked cleared or reconciled, or no longer so, makes due waits for the
/// person.
pub(super) fn with_unpaid_due(
	data: &BudgetData,
	account: &AccountId,
	mut rows: Vec<Row>,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let after = crate::writes::applied(data, &rows);
	let due = |data: &BudgetData, books_it: &dyn Fn(&UnpaidFigureId) -> bool| {
		let typed = |entry: &Entry| entry.unpaid.as_ref().is_some_and(books_it);
		run(data, (|found| found == account, typed), today, now_ms)
	};
	let all = due(&after, &|_| true)?;
	let unmarked = without_marks(data, &rows);
	if all.held.is_empty() || unmarked == rows {
		rows.extend(all.booked);
		return Ok(rows);
	}
	let without = due(&crate::writes::applied(data, &unmarked), &|_| true)?;
	let without: BTreeSet<_> = without.held.iter().filter_map(figure_of).collect();
	rows.extend(due(&after, &|id| !without.contains(id))?.held);
	let is_as_it_was = |row: &Row| matches!(row, Row::Transaction(row) if data.transactions.get(&row.id) == Some(row));
	if !unmarked.iter().all(is_as_it_was) {
		rows.extend(due(&after, &|id| without.contains(id))?.booked);
	}
	Ok(rows)
}

fn figure_of(row: &Row) -> Option<UnpaidFigureId> {
	match row {
		Row::UnpaidFigure(figure) => Some(figure.id.clone()),
		_ => None,
	}
}

/// `rows` with every row already in the budget cleared and reconciled as it was.
fn without_marks(data: &BudgetData, rows: &[Row]) -> Vec<Row> {
	let unmarked = |row: &Row| {
		let Row::Transaction(after) = row else {
			return row.clone();
		};
		let Some(before) = data.transactions.get(&after.id) else {
			return row.clone();
		};
		Row::Transaction(Transaction {
			cleared: before.cleared,
			reconciled: before.reconciled,
			..after.clone()
		})
	};
	rows.iter().map(unmarked).collect()
}

fn run(
	data: &BudgetData,
	(looks_at, books_it): (impl Fn(&AccountId) -> bool, impl Fn(&Entry) -> bool),
	today: CivilDate,
	now_ms: f64,
) -> Result<Daily, CoreError> {
	let mut run = Daily::default();
	if !data
		.account_interest
		.values()
		.any(|settings| settings.active)
	{
		return Ok(run);
	}
	let linked = LinkedRows::new(data);
	let (book, failed) = InterestBook::read(&linked, today, looks_at);
	run.skipped = failed.into_keys().cloned().collect();
	let mut payee_made = false;
	for account in book.accounts() {
		let Ok(due) = book.to_book(account) else {
			run.skipped.push(account.clone());
			continue;
		};
		for (entry, books) in due.into_iter().filter(|(entry, _)| books_it(entry)) {
			let held = recorded(data, &entry, PeriodStatus::Held, None, None)?;
			if entry.unpaid.is_some() && !books {
				run.unpaid_waits.push(held.clone());
			}
			run.held.push(held);
			if books {
				// With no income envelope left to file it in, it waits.
				let Ok(rows) = booked(data, &entry, ours(&entry), now_ms) else {
					break;
				};
				push_once(&mut run.booked, rows, &mut payee_made);
				run.added.push(entry.end, entry.unpaid.is_some());
			}
		}
	}
	run.skipped.sort_by(|a, b| {
		let place = |account| data.accounts.get(account).map(|found| found.sort_order);
		place(a)
			.partial_cmp(&place(b))
			.unwrap_or(std::cmp::Ordering::Equal)
	});
	Ok(run)
}
