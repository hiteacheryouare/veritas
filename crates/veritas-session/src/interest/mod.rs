//! docs/finance/interest.md: rates, turning interest on for a savings account
//! or a loan, and what happens to each period's interest.

mod changes;
mod cut;
mod daily;
mod elsewhere;
mod entries;
mod finding;
mod followed;
mod imports;
mod loan;
mod lost;
mod page;
mod rates;
mod redo;
mod savings;
mod short_list;
mod spans;
mod unpaid;
pub mod words;

use veritas_domain::{
	AccountId, AccountInterest, AccountInterestRow, AccountRate, AccountRateRow, BudgetData,
	CivilDate, CoreError, InterestPeriod, InterestPeriodRow, InterestSpan, InterestSpanRow,
	PeriodStatus, Row,
};
use veritas_rules::{InterestBook, LinkedRows};

pub use changes::{Adds, InterestChanges, with_changes};
pub use daily::{Added, Daily, daily, with_due};
pub use elsewhere::{CountedElsewhere, counted_elsewhere};
pub(crate) use entries::refuse_waiting;
pub use entries::{
	Answered, EntryKey, add, add_all, add_own, confirm, final_interest, keep, mark, skip, use_new,
};
pub use finding::{
	Finding, FoundRate, Look, Reading, ask_on, can_find_rate, finding_due, method_of,
	start_finding, stop_finding, use_found, wait_for_next, work_out,
};
pub(crate) use followed::add_followed;
pub(crate) use imports::{as_interest, link, match_interest};
pub(crate) use loan::change_loan;
pub use loan::{
	BillSwitch, ChargedOnAdded, InBalance, LoanChange, LoanDetails, LoanForm, Paying,
	StillBuilding, in_balance_after, loan_form, save_loan,
};
pub use lost::{count_lost_interest, lost_loan_interest};
pub use page::{
	AccountToday, AccountWaiting, HowClose, InterestHome, LoanToday, NotPaying, RateDays, SpanDays,
	account_today, can_add, interest_home, overview, rate_days, savings_postings, span_days,
};
pub use rates::{
	RateAnswer, RateEntry, answer_rate, check_due, confirm_rate, delete_rate, replace_rate,
	set_rate,
};
pub use redo::{Figure, Fixed, Reworked, Stays};
pub use savings::{
	SavingsForm, SavingsSettings, always_add, interest_category, save_savings, savings_form,
	start_savings,
};
pub(crate) use savings::{booked_rows, moved_on_budget};
pub use short_list::{HiddenEntries, HiddenRevisions, hidden_entries, hidden_revisions};
pub use spans::{
	Removed, RemovedPayment, SpanChange, SpanEntry, just_this_once, move_to_principal, set_span,
	still_paying,
};

fn invalid(text: impl Into<String>) -> CoreError {
	CoreError::Invalid(text.into())
}

fn put_settings(settings: AccountInterest) -> Row {
	Row::AccountInterest(AccountInterestRow::from(settings))
}

fn put_rate(rate: AccountRate) -> Row {
	Row::AccountRate(AccountRateRow::from(rate))
}

fn remove_rate(rate: &AccountRate) -> Row {
	Row::AccountRate(AccountRateRow {
		account: rate.account.clone(),
		from: rate.from,
		value: None,
	})
}

fn put_period(period: InterestPeriod) -> Row {
	Row::InterestPeriod(InterestPeriodRow::from(period))
}

fn remove_period(period: &InterestPeriod) -> Row {
	Row::InterestPeriod(InterestPeriodRow {
		account: period.account.clone(),
		end: period.end,
		value: None,
	})
}

fn put_span(span: InterestSpan) -> Row {
	Row::InterestSpan(InterestSpanRow::from(span))
}

fn remove_span(span: &InterestSpan) -> Row {
	Row::InterestSpan(InterestSpanRow {
		account: span.account.clone(),
		from: span.from,
		value: None,
	})
}

fn settings_of<'a>(
	data: &'a BudgetData,
	account: &AccountId,
) -> Result<&'a AccountInterest, CoreError> {
	data.tracked_interest(account)
		.ok_or_else(|| invalid(words::NOT_TRACKED))
}

/// The records of periods still waiting, which end with the tracking. What the
/// person typed as unpaid stays, but its entry waits no more.
fn without_held(data: &BudgetData, account: &AccountId) -> Vec<Row> {
	let typed = data.unpaid_of(account).into_iter();
	let typed = typed.filter(|figure| figure.status == PeriodStatus::Held);
	let typed = typed.map(|figure| unpaid::put_unpaid(unpaid::without_entry(figure)));
	data.periods_of(account)
		.filter(|period| period.status == PeriodStatus::Held)
		.map(remove_period)
		.chain(typed)
		.collect()
}

/// Records with no figure from before an account's interest starts, or of days
/// a loan's stretches no longer cover, which undoing a change leaves behind.
/// The next change starts without them, so its days don't wait.
fn stranded(data: &BudgetData, account: &AccountId) -> Vec<Row> {
	let settings = data.account_interest.get(account);
	let owed = |end: CivilDate| {
		settings.is_some_and(|settings| {
			settings.counts_from().is_ok_and(|from| end >= from)
				&& (!settings.is_loan() || data.spans_of(account).any(|span| span.covers(end)))
		})
	};
	data.periods_of(account)
		.filter(|period| {
			period.status == PeriodStatus::Held && period.computed.is_none() && !owed(period.end)
		})
		.map(remove_period)
		.collect()
}

/// Turns interest off. Rates, settings and every booked row stay (INT-6.10).
fn off(data: &BudgetData, settings: &AccountInterest) -> Vec<Row> {
	let mut rows = vec![put_settings(AccountInterest {
		active: false,
		..settings.clone()
	})];
	rows.extend(without_held(data, &settings.account));
	rows
}

/// A record for each period that ended and nobody answered, so a change of
/// settings leaves its days as they are (INT-5.7, INT-6.4).
fn hold_waiting(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<InterestPeriod>, CoreError> {
	let linked = LinkedRows::new(data);
	let book = InterestBook::of_account(&linked, today, account)?;
	let open = book.entries(account)?.into_iter();
	Ok(open
		.filter(|entry| entry.state.open())
		.map(|entry| entry.record(PeriodStatus::Held, None, None))
		.collect())
}
