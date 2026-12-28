use veritas_domain::{BudgetData, CivilDate, CoreError, InterestPeriod, PeriodStatus, Row};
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
}

/// Every period that ended and can be booked without asking: a loan's while
/// nobody pays it, and a savings account's when the person chose Add it
/// (INT-6.1).
pub fn daily(data: &BudgetData, today: CivilDate, now_ms: f64) -> Result<Daily, CoreError> {
	let mut run = Daily::default();
	if !data
		.account_interest
		.values()
		.any(|settings| settings.active)
	{
		return Ok(run);
	}
	let linked = LinkedRows::new(data);
	let book = InterestBook::new(&linked, today)?;
	let mut payee_made = false;
	for account in book.accounts() {
		// One account that can't be worked out never stops the others.
		let Ok(due) = book.to_book(account) else {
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
	Ok(run)
}
