use std::collections::BTreeMap;

use veritas_domain::{
	AccountId, BudgetData, CivilDate, CoreError, InterestPeriod, Money, PeriodStatus, ScheduleId,
	TransactionId, UnpaidFigureId, day_after, interest_day_from, interest_day_until,
};

use super::{
	LoanBook, facts, first_after, kept_where_paid, month_end, more, paying_lines, pays_out,
	times_a_year,
};
use crate::interest::{BillDate, LeftUnpaid, LoanInterest};
use crate::lines::BillLine;
use crate::linked::LinkedRows;
use crate::posting::is_one_time;

/// How far a payment is from the bill's date it was for.
const NEAR: u64 = 7;

/// What a loan's register and bills say about it, for its details form
/// (INT-11.1).
pub struct LoanFacts {
	book: LoanBook,
	today: CivilDate,
	pub bill: Option<LoanBill>,
}

/// The repeating bill that pays a loan the most and pays no other loan.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanBill {
	pub id: ScheduleId,
	pub paused: bool,
}

/// One day of a loan's register.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct LoanDay {
	/// How much less is owed, before any interest we added.
	pub lowered: Money,
	/// The interest parts of its payments.
	pub interest: Money,
	pub payments: u32,
}

/// A payment that took more off the balance than it should have.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct WholePayment {
	pub transaction: TransactionId,
	pub on: CivilDate,
	pub amount: Money,
	pub interest: Money,
}

impl LoanFacts {
	pub fn new(
		linked: &LinkedRows,
		loan: &AccountId,
		today: CivilDate,
	) -> Result<LoanFacts, CoreError> {
		let budget = linked.budget();
		Ok(LoanFacts {
			book: LoanBook::new(budget, linked, loan, (today, month_end(today)), None)?,
			bill: main_bill(budget, linked, loan, today)?,
			today,
		})
	}

	/// The latest payment made to it.
	pub fn last_paid(&self) -> Option<CivilDate> {
		let dates = self.book.payments.iter().map(|paid| paid.on);
		dates.filter(|on| *on <= self.today).max()
	}

	/// The first day it was owed on.
	pub fn opened(&self) -> Option<CivilDate> {
		self.book.opened
	}

	pub fn owed(&self) -> Money {
		self.book.owed(self.today)
	}

	/// Its balance today when that is above 0.
	pub fn overpaid(&self) -> Option<Money> {
		Some(self.book.overpaid(self.today)).filter(|over| *over > Money::ZERO)
	}

	/// The oldest payment recorded as one transfer since interest was last
	/// paid that had interest due in it, with that interest (INT-4.1d).
	pub fn whole_payment(&self) -> Result<Option<WholePayment>, CoreError> {
		let Some(tracked) = &self.book.tracked else {
			return Ok(None);
		};
		let payments = &tracked.payments;
		let last = payments
			.iter()
			.filter(|paid| paid.interest > Money::ZERO)
			.map(|paid| paid.on)
			.max();
		let whole = self.book.payments.iter().zip(payments).filter(|(paid, _)| {
			paid.whole && paid.on <= self.today && last.is_none_or(|last| paid.on > last)
		});
		for (known, paid) in whole {
			let Some(transaction) = known.row.clone() else {
				continue;
			};
			let before = LoanInterest {
				payments: payments
					.iter()
					.filter(|other| other.row.as_ref() != Some(&transaction))
					.cloned()
					.collect(),
				..tracked.clone()
			};
			if let Ok(due) = before.due_with(paid)?
				&& due > Money::ZERO
			{
				return Ok(Some(WholePayment {
					transaction,
					on: paid.on,
					amount: paid.total,
					interest: due.min(paid.total),
				}));
			}
		}
		Ok(None)
	}

	/// The payments on the days asked about that have no interest part though
	/// some was due.
	pub fn missing_interest(
		&self,
		asked: impl Fn(CivilDate) -> bool,
	) -> Result<Vec<(CivilDate, Money)>, CoreError> {
		let Some(tracked) = &self.book.tracked else {
			return Ok(Vec::new());
		};
		let found = tracked.missing_interest(self.today, asked)?.into_iter();
		Ok(found.map(|paid| (paid.on, paid.total)).collect())
	}

	/// What its register says happened after one day through another, by day.
	pub fn moved(&self, after: CivilDate, through: CivilDate) -> BTreeMap<CivilDate, LoanDay> {
		let mut days: BTreeMap<CivilDate, LoanDay> = BTreeMap::new();
		for row in self.book.rows.iter().filter(|row| row.adds.is_none()) {
			let day = days.entry(row.date).or_default();
			day.lowered = more(day.lowered, row.amount);
		}
		for paid in &self.book.payments {
			let day = days.entry(paid.on).or_default();
			day.interest = more(day.interest, paid.interest);
			day.payments += 1;
		}
		days.retain(|on, _| *on > after && *on <= through);
		days
	}

	/// Interest unpaid just after `last_payment`, or when a loan never paid
	/// starts. `None` when its interest isn't being kept track of.
	pub fn left_unpaid(
		&self,
		last_payment: Option<CivilDate>,
	) -> Result<Option<LeftUnpaid>, CoreError> {
		let tracked = self.book.tracked.as_ref();
		let stood = tracked.map(|tracked| tracked.stood(last_payment, self.today));
		stood.transpose()
	}

	/// Added interest nobody answered yet that ended before a day, with the
	/// figure each came to.
	pub fn waiting_before(
		&self,
		before: CivilDate,
		loan: &AccountId,
	) -> Result<Vec<InterestPeriod>, CoreError> {
		let Some(tracked) = &self.book.tracked else {
			return Ok(Vec::new());
		};
		let tiles = tracked.tiles(self.today)?.into_iter();
		tiles
			.filter(|tile| tile.end < before && tile.unpaid.is_none())
			.filter(|tile| tile.state.open() && tile.interest != Money::ZERO)
			.map(|tile| {
				Ok(InterestPeriod {
					account: loan.clone(),
					start: tile.start,
					end: tile.end,
					status: PeriodStatus::Held,
					transaction: None,
					computed: Some(tile.interest.checked_neg()?),
					holds: tile.holds,
				})
			})
			.collect()
	}

	/// What a person typed as unpaid that nobody answered yet and is dated by a
	/// day, with what each entry came to.
	pub fn unpaid_waiting(
		&self,
		through: CivilDate,
	) -> Result<Vec<(UnpaidFigureId, Money)>, CoreError> {
		let Some(tracked) = &self.book.tracked else {
			return Ok(Vec::new());
		};
		let tiles = tracked.tiles(self.today)?.into_iter();
		let open = tiles.filter(|tile| tile.state.open() && tile.end <= through);
		let waiting = open.filter_map(|tile| Some((tile.unpaid?, tile.interest)));
		Ok(waiting.filter(|(_, left)| *left != Money::ZERO).collect())
	}

	/// The last payment made on or before a day.
	pub fn paid_by(&self, on: CivilDate) -> Option<CivilDate> {
		let dates = self.book.payments.iter().map(|paid| paid.on);
		dates.filter(|paid| *paid <= on).max()
	}

	/// The day of each payment made to it, by its row.
	pub fn payments(&self) -> impl Iterator<Item = (Option<&TransactionId>, CivilDate)> {
		let payments = self.book.payments.iter();
		payments.map(|paid| (paid.row.as_ref(), paid.on))
	}

	/// Whether the person typed what was unpaid just after a payment on `on`.
	pub fn has_unpaid_after(&self, on: CivilDate) -> bool {
		self.has_unpaid(|day, never_paid| day == on && !never_paid)
	}

	/// The same for a loan never paid.
	pub fn has_unpaid_at_start(&self) -> bool {
		self.has_unpaid(|_, never_paid| never_paid)
	}

	fn has_unpaid(&self, about: impl Fn(CivilDate, bool) -> bool) -> bool {
		let mut figures = self
			.book
			.tracked
			.iter()
			.flat_map(|tracked| &tracked.figures);
		figures.any(|figure| figure.is_live() && about(figure.day, figure.never_paid))
	}

	/// The first payment with an interest part from `from` through `until`.
	pub fn interest_paid_in(&self, from: CivilDate, until: Option<CivilDate>) -> Option<CivilDate> {
		let inside = |on: CivilDate| on >= from && until.is_none_or(|until| on <= until);
		let paid = self.book.payments.iter();
		paid.filter(|paid| paid.interest > Money::ZERO && inside(paid.on))
			.map(|paid| paid.on)
			.min()
	}

	/// The first day a monthly loan's interest isn't covered through, once a
	/// payment was made on `paid`: the day after the last due date it covered.
	pub fn uncovered_from(&self, paid: CivilDate, due_day: u8) -> Result<CivilDate, CoreError> {
		let mut covered = interest_day_until(paid, due_day)?;
		for of in self.dates_of(paid, due_day)? {
			let next = interest_day_from(day_after(of.date)?, due_day)?;
			covered = covered.max(if of.ahead.is_some_and(|ahead| next < ahead) {
				next
			} else {
				interest_day_until(of.date, due_day)?
			});
		}
		day_after(covered)
	}

	/// The same looking no further than the payment's own day and bill dates.
	pub fn uncovered_by_own_dates(
		&self,
		paid: CivilDate,
		due_day: u8,
	) -> Result<CivilDate, CoreError> {
		let dates = self.dates_of(paid, due_day)?;
		let last = dates.iter().map(|of| of.date).fold(paid, CivilDate::max);
		day_after(interest_day_until(last, due_day)?)
	}

	fn dates_of(&self, paid: CivilDate, due_day: u8) -> Result<Vec<BillDate>, CoreError> {
		let made = self.book.payments.iter().rfind(|made| made.on == paid);
		if let Some(made) = made {
			let dates = if made.dates.is_empty() {
				vec![paid]
			} else {
				made.dates.clone()
			};
			return self.book.bill_dates(made.bill.as_ref(), &dates, due_day);
		}
		let bill = self.bill.as_ref().map(|bill| &bill.id);
		let near = bill
			.and_then(|bill| self.book.every.get(bill))
			.and_then(|every| {
				let before = paid.naive().checked_sub_days(chrono::Days::new(NEAR + 1))?;
				let after = paid.naive().checked_add_days(chrono::Days::new(NEAR))?;
				first_after(every, before.into()).filter(|date| *date <= after.into())
			});
		let bill = bill.filter(|bill| self.book.every.contains_key(*bill));
		let date = near.unwrap_or(paid);
		let mut dates = self.book.bill_dates(bill, &[date], due_day)?;
		// The bill may have been added after the payment, with its next date
		// months away.
		let month_later = date.naive().checked_add_months(chrono::Months::new(1));
		for of in &mut dates {
			of.ahead = of
				.ahead
				.zip(month_later)
				.map(|(ahead, later)| ahead.min(later.into()));
		}
		Ok(dates)
	}
}

fn main_bill(
	budget: &BudgetData,
	linked: &LinkedRows,
	loan: &AccountId,
	today: CivilDate,
) -> Result<Option<LoanBill>, CoreError> {
	let mut found = Vec::new();
	for schedule in budget.schedules.values().filter(|bill| !bill.tombstone) {
		let id = &schedule.id;
		let paused =
			schedule.completed && budget.schedule_meta.get(id).is_some_and(|meta| meta.paused);
		if (schedule.completed && !paused) || is_one_time(budget, id) == Some(true) {
			continue;
		}
		let account = |line: &BillLine| super::transfer_to(budget, line.payee.as_ref()).cloned();
		let paid = if let Some((into, _)) = kept_where_paid(budget, id) {
			vec![into]
		} else if pays_out(budget, id) {
			let lines = paying_lines(budget, linked, id, today)?;
			lines.iter().flatten().filter_map(account).collect()
		} else {
			continue;
		};
		let mut loans = Vec::new();
		for to in paid {
			if super::is_loan(budget, linked, &to, today)? {
				loans.push(to);
			}
		}
		if loans.is_empty() || loans.iter().any(|to| to != loan) {
			continue;
		}
		let every = facts(schedule, budget).and_then(|facts| facts.date);
		let each = super::usual_terms(budget, id).map_or(Money::ZERO, |terms| terms.amount);
		let yearly = i128::from(each.minor()) * times_a_year(every.as_ref());
		found.push((!paused, yearly, std::cmp::Reverse(id), paused));
	}
	let most = found.into_iter().max();
	Ok(most.map(|(.., id, paused)| LoanBill {
		id: id.0.clone(),
		paused,
	}))
}
