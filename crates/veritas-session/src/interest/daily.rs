use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, PeriodStatus, Row,
};
use veritas_rules::{InterestBook, LinkedRows};

use super::entries::{booked, ours, push_once};
use super::put_period;

/// What the daily run writes. `held` comes first and outside undo, so undoing
/// the run leaves its interest waiting (INT-6.9).
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Daily {
	pub held: Vec<Row>,
	pub booked: Vec<Row>,
	/// The last day of each period it adds.
	pub added: Vec<CivilDate>,
	/// The accounts whose interest can't be worked out, in their own order.
	pub skipped: Vec<AccountId>,
}

/// Every period that ended and can be booked without asking: a loan's while
/// nobody pays it, and a savings account's when the person chose Add it
/// (INT-6.1).
pub fn daily(data: &BudgetData, today: CivilDate, now_ms: f64) -> Result<Daily, CoreError> {
	run(data, |_| true, today, now_ms)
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
	let due = run(&after, |found| found == account, today, now_ms)?;
	rows.extend(due.booked);
	Ok(rows)
}

fn run(
	data: &BudgetData,
	looks_at: impl Fn(&AccountId) -> bool,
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
		for (entry, books) in due {
			run.held.push(put_period(InterestPeriod {
				account: entry.account.clone(),
				start: entry.start,
				end: entry.end,
				status: PeriodStatus::Held,
				transaction: None,
				computed: None,
			}));
			if books {
				// With no income envelope left to file it in, it waits.
				let Ok(rows) = booked(data, &entry, ours(&entry), now_ms) else {
					break;
				};
				push_once(&mut run.booked, rows, &mut payee_made);
				run.added.push(entry.end);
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
