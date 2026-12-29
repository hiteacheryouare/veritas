//! What the screens show of an account's interest.

use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, AccountKind, AccountLabel, AccountMeta, AccountRate, BudgetData, CivilDate,
	CoreError, InterestSpan, Money, PeriodStatus, Posting, SpanReason, SplitRole, day_before,
};
use veritas_rules::{
	Entry, InterestBook, LinkedRows, LoanFacts, LoanQuestion, Revised, WholePayment,
};

use super::finding::finding_of;
use super::loan::charged_on_added;
use super::{ChargedOnAdded, Look, check_due};
use crate::accounts::live_account;
use crate::transactions::alive;

/// Whether an account can have interest, and as what (INT-1).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum InterestHome {
	/// Closed, a card, or an account with values.
	None,
	/// `usual` for one kept as savings, where a missing rate stands out.
	Savings {
		usual: bool,
	},
	Loan,
	/// It has to move off budget first.
	BudgetLoan,
}

pub fn interest_home(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<InterestHome, CoreError> {
	home(data, account, || {
		crate::loans::balance_on(data, account, today)
	})
}

fn home(
	data: &BudgetData,
	account: &AccountId,
	balance: impl FnOnce() -> Result<Money, CoreError>,
) -> Result<InterestHome, CoreError> {
	let found = live_account(data, account)?;
	let none = AccountMeta::default();
	let meta = data.account_meta.get(account).unwrap_or(&none);
	let label = meta.label.as_deref().and_then(AccountLabel::from_code);
	if found.closed
		|| data.stored_value_card(account).is_some()
		|| label == Some(AccountLabel::CreditCard)
		|| crate::valuations::has_valuations(data, account)
	{
		return Ok(InterestHome::None);
	}
	if !found.off_budget {
		let loan = label.is_some_and(|label| label.kind() == AccountKind::Liability)
			|| meta.loan_payment.is_some()
			|| meta.loan_payment_day.is_some()
			|| meta.lender.is_some();
		return Ok(if loan {
			InterestHome::BudgetLoan
		} else if owes_untyped(data, account, balance)? {
			InterestHome::None
		} else {
			InterestHome::Savings {
				usual: label == Some(AccountLabel::Savings),
			}
		});
	}
	Ok(
		if veritas_reports::placement(data, account, balance()?).liability {
			InterestHome::Loan
		} else {
			InterestHome::Savings { usual: false }
		},
	)
}

/// Whether an account on budget is listed under Credit because it owes money
/// and has no type. One whose interest is kept track of stays as it is.
pub(super) fn owes_on_credit(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	owes_untyped(data, account, || {
		crate::loans::balance_on(data, account, today)
	})
}

fn owes_untyped(
	data: &BudgetData,
	account: &AccountId,
	balance: impl FnOnce() -> Result<Money, CoreError>,
) -> Result<bool, CoreError> {
	if live_account(data, account)?.off_budget || data.tracked_interest(account).is_some() {
		return Ok(false);
	}
	Ok(veritas_reports::placement(data, account, balance()?).liability)
}

/// How near our figure came to the bank's (INT-5.9).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HowClose {
	pub end: CivilDate,
	pub ours: Money,
	pub banks: Money,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NotPaying {
	pub since: CivilDate,
	/// The interest added since, as a magnitude.
	pub added: Money,
	pub charged_on_added: ChargedOnAdded,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanToday {
	pub owed: Money,
	/// Its balance when that is above 0.
	pub overpaid: Option<Money>,
	/// About how much interest no payment has covered and no row has added.
	pub unpaid: Money,
	pub not_paying: Option<NotPaying>,
	pub question: Option<LoanQuestion>,
	/// A payment recorded as one transfer that could be split (INT-4.1d).
	pub whole_payment: Option<WholePayment>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountToday {
	pub home: InterestHome,
	pub tracked: bool,
	pub rate: Option<AccountRate>,
	/// The first rate that starts after today.
	pub next_rate: Option<AccountRate>,
	/// The last balance given while its rate is being found, and when to ask.
	pub finding: Option<(Look, CivilDate)>,
	/// Oldest first. Only the first can be answered.
	pub waiting: Vec<Entry>,
	pub revised: Vec<Revised>,
	pub how_close: Option<HowClose>,
	pub loan: Option<LoanToday>,
}

/// Whether the bill that pays a loan has a date after today.
fn coming(data: &BudgetData, facts: &LoanFacts, today: CivilDate) -> bool {
	facts
		.bill
		.as_ref()
		.filter(|bill| !bill.paused)
		.and_then(|bill| data.schedules.get(&bill.id)?.next_date)
		.is_some_and(|next| next > today)
}

fn question(
	book: &InterestBook,
	facts: &LoanFacts,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<LoanQuestion>, CoreError> {
	book.question(account, coming(book.budget(), facts, today))
}

fn how_close(data: &BudgetData, account: &AccountId) -> Option<HowClose> {
	let last = data
		.periods_of(account)
		.filter(|period| period.status == PeriodStatus::Booked)
		.last()?;
	let row = data.interest_row(last).filter(|row| row.cleared)?;
	Some(HowClose {
		end: last.end,
		ours: last.computed?,
		banks: row.amount,
	})
}

/// The interest booked in a stretch, as a magnitude.
fn added_in(data: &BudgetData, span: &InterestSpan) -> Result<Money, CoreError> {
	data.periods_of(&span.account)
		.filter(|period| data.is_added_in(period, span))
		.filter_map(|period| data.interest_row(period))
		.try_fold(Money::ZERO, |total, row| {
			total.checked_add(row.amount.checked_abs()?)
		})
}

fn loan_today(
	book: &InterestBook,
	facts: &LoanFacts,
	account: &AccountId,
	today: CivilDate,
) -> Result<LoanToday, CoreError> {
	let data = book.budget();
	let settings = data.tracked_interest(account);
	let span = data.spans_of(account).find(|span| {
		settings.is_some() && span.reason == SpanReason::NotPaying && span.covers(today)
	});
	Ok(LoanToday {
		owed: facts.owed(),
		overpaid: facts.overpaid(),
		unpaid: book
			.unpaid(account, today)?
			.map_or(Money::ZERO, |unpaid| unpaid.interest),
		not_paying: span
			.map(|span| {
				Ok::<_, CoreError>(NotPaying {
					since: span.from,
					added: added_in(data, span)?,
					charged_on_added: charged_on_added(settings, span),
				})
			})
			.transpose()?,
		question: question(book, facts, account, today)?,
		whole_payment: facts.whole_payment()?,
	})
}

pub fn account_today(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<AccountToday, CoreError> {
	let home = interest_home(data, account, today)?;
	let linked = LinkedRows::new(data);
	let book = InterestBook::of_account(&linked, today, account)?;
	let loan = match home {
		InterestHome::Loan => {
			let facts = LoanFacts::new(&linked, account, today)?;
			Some(loan_today(&book, &facts, account, today)?)
		}
		_ => None,
	};
	Ok(AccountToday {
		home,
		tracked: data.tracked_interest(account).is_some(),
		rate: data.rate_entry_on(account, today).cloned(),
		next_rate: data
			.rates_of(account)
			.find(|rate| rate.from.is_some_and(|from| from > today))
			.cloned(),
		finding: data.account_interest.get(account).and_then(finding_of),
		waiting: book.waiting(account)?,
		revised: book.revised(account)?,
		how_close: how_close(data, account).filter(|_| loan.is_none()),
		loan,
	})
}

/// One account's row on Accounts.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountWaiting {
	pub account: AccountId,
	pub waiting: Vec<Entry>,
	pub question: Option<LoanQuestion>,
	/// It is time for the next balance, and this was the last one.
	pub finding: Option<Look>,
	/// When its rate was last checked, once it is due again. `Some(None)` was
	/// never checked.
	pub check_rate: Option<Option<CivilDate>>,
}

/// Every open account that has something to answer or a rate to check, in the
/// order the accounts are kept. One that can't be worked out is left out, and
/// the daily run names it.
pub fn overview(data: &BudgetData, today: CivilDate) -> Result<Vec<AccountWaiting>, CoreError> {
	if data.account_interest.is_empty() {
		return Ok(Vec::new());
	}
	let linked = LinkedRows::new(data);
	let (book, _) = InterestBook::read(&linked, today, |_| true);
	let mut finding: BTreeMap<_, _> = super::finding_due(data, today).into_iter().collect();
	let mut found = Vec::new();
	for settings in data.account_interest.values() {
		let account = &settings.account;
		let tracked = book.tracks(account);
		let asked = || -> Result<_, CoreError> {
			let waiting = book.waiting(account)?;
			if !tracked || !settings.is_loan() {
				return Ok((waiting, None));
			}
			let facts = LoanFacts::new(&linked, account, today)?;
			Ok((waiting, question(&book, &facts, account, today)?))
		};
		let Ok((waiting, question)) = asked() else {
			continue;
		};
		let row = AccountWaiting {
			account: account.clone(),
			waiting,
			question,
			finding: finding.remove(account),
			check_rate: (tracked && settings.is_loan() && check_due(settings, today))
				.then_some(settings.rate_confirmed_on),
		};
		if !row.waiting.is_empty()
			|| row.question.is_some()
			|| row.finding.is_some()
			|| row.check_rate.is_some()
		{
			found.push(row);
		}
	}
	found.sort_by(|a, b| {
		let place = |row: &AccountWaiting| data.accounts.get(&row.account).map(|a| a.sort_order);
		place(a)
			.partial_cmp(&place(b))
			.unwrap_or(std::cmp::Ordering::Equal)
			.then_with(|| a.account.cmp(&b.account))
	});
	Ok(found)
}

/// Every open account with a rate that can have savings interest, and how it is
/// added. One whose interest is off is here too.
pub fn savings_postings(
	data: &BudgetData,
	today: CivilDate,
) -> Result<Vec<(AccountId, Posting)>, CoreError> {
	let mut amounts: BTreeMap<&AccountId, Vec<Money>> = data
		.account_rates
		.values()
		.map(|rate| (&rate.account, Vec::new()))
		.collect();
	if amounts.is_empty() {
		return Ok(Vec::new());
	}
	for row in data.transactions.values() {
		if row.date <= today
			&& row.split != SplitRole::Parent
			&& let Some(amounts) = amounts.get_mut(&row.account)
			&& alive(data, row)
		{
			amounts.push(row.amount);
		}
	}
	let mut found = Vec::new();
	for (account, amounts) in amounts {
		let kept = data.accounts.get(account);
		if kept.is_none_or(|account| account.closed || account.tombstone)
			|| !matches!(
				home(data, account, || Money::checked_sum(amounts))?,
				InterestHome::Savings { .. }
			) {
			continue;
		}
		let form = super::savings_form(data, account, today)?;
		if form.rated {
			found.push((account.clone(), form.settings.posting));
		}
	}
	Ok(found)
}

/// How many entries Add All adds: each account's, up to the first that asks
/// something other than an amount.
pub fn can_add(waiting: &[Entry]) -> usize {
	waiting.iter().take_while(|entry| !entry.asks()).count()
}

/// One rate and the days it covers.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct RateDays {
	pub rate: AccountRate,
	/// `None` for the last one.
	pub until: Option<CivilDate>,
}

/// Oldest first.
pub fn rate_days(data: &BudgetData, account: &AccountId) -> Result<Vec<RateDays>, CoreError> {
	let rates: Vec<&AccountRate> = data.rates_of(account).collect();
	let next = rates.iter().skip(1).map(|rate| rate.from);
	rates
		.iter()
		.zip(next.chain(std::iter::once(None)))
		.map(|(rate, next)| {
			Ok(RateDays {
				rate: (*rate).clone(),
				until: next.map(day_before).transpose()?,
			})
		})
		.collect()
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SpanDays {
	pub span: InterestSpan,
	pub added: Money,
}

/// The days a loan's interest was added to its balance, oldest first.
pub fn span_days(data: &BudgetData, account: &AccountId) -> Result<Vec<SpanDays>, CoreError> {
	data.spans_of(account)
		.map(|span| {
			Ok(SpanDays {
				added: added_in(data, span)?,
				span: span.clone(),
			})
		})
		.collect()
}
