use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, LoanPart, Money, RateHistory,
	ScheduleId, SmallestUnit, SplitRole, TransactionId, YearMonth, month_interest,
};
use veritas_rules::Ledger;

use crate::math::{median, to_money};

/// How a known flow moves net worth (FC-2, FC-3).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum FlowKind {
	Income,
	Expense,
	/// Money between two of the user's accounts: `account` moves by `amount`,
	/// `counterpart` by `-amount`, and net worth doesn't move. Card payments,
	/// savings moves and loan principal are transfers.
	Transfer {
		counterpart: AccountId,
	},
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Certainty {
	/// An exact bill, exact income or a loan payment.
	Exact,
	/// An `isapprox` or `isbetween` amount.
	Estimate,
}

/// One dated cash flow the forecast knows about ahead of time: a bill or
/// income schedule occurrence, a loan payment part. Built by the caller from
/// the recurrence engine; the forecast only reads the list.
#[derive(Clone, Debug, PartialEq)]
pub struct KnownFlow {
	pub date: CivilDate,
	pub account: AccountId,
	/// Actual's sign, seen from `account`.
	pub amount: Money,
	pub kind: FlowKind,
	pub category: Option<CategoryId>,
	pub schedule: Option<ScheduleId>,
	pub name: String,
	pub certainty: Certainty,
	/// The row the register already has that it was made from.
	pub row: Option<TransactionId>,
}

impl KnownFlow {
	/// Whether the flow is a row in the register that no schedule made.
	pub(crate) fn is_typed(&self) -> bool {
		self.row.is_some() && self.schedule.is_none()
	}

	/// Its effect on net worth: the amount for income and expenses, 0 for transfers.
	pub fn net_income(&self) -> Money {
		match self.kind {
			FlowKind::Income | FlowKind::Expense => self.amount,
			FlowKind::Transfer { .. } => Money::ZERO,
		}
	}
}

/// What the forecast knows ahead of time.
#[derive(Clone, Copy, Debug, Default)]
pub struct Known<'a> {
	pub flows: &'a [KnownFlow],
	/// Rows its flows repeat, which no baseline counts (FC-1).
	pub repeated: Option<&'a BTreeSet<TransactionId>>,
}

impl Known<'_> {
	pub(crate) fn repeats(&self, row: &TransactionId) -> bool {
		self.repeated.is_some_and(|rows| rows.contains(row))
	}
}

impl<'a, T: AsRef<[KnownFlow]> + ?Sized> From<&'a T> for Known<'a> {
	fn from(flows: &'a T) -> Self {
		Known {
			flows: flows.as_ref(),
			repeated: None,
		}
	}
}

/// A schedule's amount condition (`amount` with `is`, `isapprox` or `isbetween`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScheduleAmount {
	Is(Money),
	IsApprox(Money),
	IsBetween(Money, Money),
}

impl ScheduleAmount {
	/// FC-2's amount per occurrence. `isapprox` uses the median of the last
	/// up to `WINDOW` dates paid, or rows linked without a payment record,
	/// else the stated amount.
	pub fn per_occurrence(
		self,
		budget: &BudgetData,
		ledger: &Ledger,
		schedule: &ScheduleId,
	) -> Result<(Money, Certainty), CoreError> {
		match self {
			ScheduleAmount::Is(amount) => Ok((amount, Certainty::Exact)),
			// Actual's `getScheduledAmount` is `Math.round` of the middle
			// (`shared/schedules.ts:367-368`), which sends a tie toward +∞:
			// -1001 to -1000 is -1000.
			ScheduleAmount::IsBetween(low, high) => Ok((
				to_money((i128::from(low.minor()) + i128::from(high.minor()) + 1).div_euclid(2))?,
				Certainty::Estimate,
			)),
			ScheduleAmount::IsApprox(stated) => {
				let mut linked: Vec<_> = budget
					.transactions
					.values()
					.filter(|row| {
						!row.tombstone
							&& row.schedule.as_ref() == Some(schedule)
							&& !budget.bill_payments.contains_key(&row.id)
							&& !matches!(row.split, SplitRole::Child { .. })
					})
					.map(|row| (row.date, &row.id, row.amount.minor()))
					.chain(
						ledger
							.date_totals()
							.into_iter()
							.map(|(row, total)| (row.date, &row.id, total.minor())),
					)
					.collect();
				linked.sort();
				let recent: Vec<i64> = linked
					.iter()
					.rev()
					.take(usize::try_from(crate::baseline::WINDOW).unwrap_or(6))
					.map(|(_, _, amount)| *amount)
					.collect();
				let amount = median(&recent).map_or(stated, Money::from_minor);
				Ok((amount, Certainty::Estimate))
			}
		}
	}
}

/// A payment date where the payment is below interest plus escrow. The
/// uncovered part is not recorded (DEBT-2.6); the screen warns (DEBT-2.2).
#[derive(Clone, Debug, PartialEq)]
pub struct Shortfall {
	pub date: CivilDate,
	pub loan: AccountId,
	pub uncovered: Money,
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct LoanSplit {
	pub flows: Vec<KnownFlow>,
	pub shortfalls: Vec<Shortfall>,
	/// The parts of each payment, `None` for its principal.
	pub(crate) parts: Vec<(CivilDate, Option<LoanPart>, Money)>,
}

/// A loan payment schedule to expand into known flows (FC-2).
#[derive(Clone, Debug, PartialEq)]
pub struct LoanPayment {
	pub from: AccountId,
	pub loan: AccountId,
	pub name: String,
	/// The whole payment, a positive magnitude.
	pub payment: Money,
	pub rates: RateHistory,
	/// The last payment's interest, used when there's no rate.
	pub last_interest: Money,
	/// The last payment's escrow (DEBT-3), repeated every payment.
	pub escrow: Money,
	/// `-balance` of the loan account before the first payment.
	pub outstanding: Money,
	pub interest_category: Option<CategoryId>,
	pub escrow_category: Option<CategoryId>,
	pub principal_category: Option<CategoryId>,
	/// What interest is rounded to (INT-9.2).
	pub unit: SmallestUnit,
}

impl LoanPayment {
	/// FC-2's split of each payment, in DEBT-2.1a's order: the payment covers interest
	/// (`round_half_up(outstanding x rate_e8 / 1200000000)`), then escrow, then
	/// principal, which is capped at what is still owed so the last payment is
	/// smaller. A shortfall never capitalizes (DEBT-2.2, DEBT-2.6): interest
	/// and escrow are booked up to what the payment covers, and the loan
	/// balance moves only by principal. A month whose principal was all entered
	/// ahead still books the interest it owes, and nothing else.
	pub fn flows(&self, dates: &[CivilDate]) -> Result<Vec<KnownFlow>, CoreError> {
		Ok(self.split(dates)?.flows)
	}

	/// The same flows plus the dates where the payment doesn't cover interest
	/// and escrow, which the screen warns about (FC-2, DEBT-2.2).
	pub fn split(&self, dates: &[CivilDate]) -> Result<LoanSplit, CoreError> {
		self.split_from(dates, &[])
	}

	/// `split` when some months are already part paid: FC-2 starts each from
	/// what was owed before its own payments, and books only the month's
	/// interest not yet booked.
	pub fn split_from(
		&self,
		dates: &[CivilDate],
		so_far: &[MonthSoFar],
	) -> Result<LoanSplit, CoreError> {
		let dues: Vec<_> = dates.iter().map(|date| (*date, self.payment)).collect();
		self.split_dues(&dues, so_far)
	}

	/// [`Self::split_from`] where each date pays its own amount.
	pub fn split_dues(
		&self,
		dates: &[(CivilDate, Money)],
		so_far: &[MonthSoFar],
	) -> Result<LoanSplit, CoreError> {
		self.split_after(dates, so_far, &[])
	}

	/// [`Self::split_dues`] where each date pays only what its month's
	/// `regular` payments left.
	pub(crate) fn split_after(
		&self,
		dates: &[(CivilDate, Money)],
		so_far: &[MonthSoFar],
		regular: &[RegularPayment],
	) -> Result<LoanSplit, CoreError> {
		let dues: Vec<LoanDue> = dates
			.iter()
			.map(|(date, amount)| LoanDue {
				date: *date,
				amount: *amount,
				takes_charges: true,
				escrow: self.escrow,
			})
			.collect();
		let mut split = LoanSplit::default();
		for (at, parts) in self.parts_after(&dues, so_far, regular)? {
			split.add(self, dues[at].date, &parts);
		}
		Ok(split)
	}

	/// The parts of each of `dues` that pays something, by its place in them.
	pub(crate) fn parts_after(
		&self,
		dues: &[LoanDue],
		so_far: &[MonthSoFar],
		regular: &[RegularPayment],
	) -> Result<Vec<(usize, Parts)>, CoreError> {
		self.check(dues.iter().map(|due| due.amount))?;
		let so_far = &in_their_months(so_far, regular);
		let entered_ahead = |months: std::ops::Range<Option<YearMonth>>| {
			Money::checked_sum(
				so_far
					.iter()
					.filter(|paid| paid.is_ahead && months.contains(&Some(paid.month)))
					.map(|paid| paid.principal),
			)
		};
		let mut counted = None;
		let mut outstanding = self.outstanding.minor().max(0);
		let mut all = Vec::new();
		let mut start = 0;
		while let Some(first) = dues.get(start) {
			if outstanding == 0 {
				break;
			}
			let month = first.date.year_month();
			let before = entered_ahead(counted..Some(month))?;
			outstanding = outstanding.saturating_sub(before.minor()).max(0);
			let of_month: Vec<LoanDue> = dues[start..]
				.iter()
				.copied()
				.take_while(|due| due.date.year_month() == month)
				.collect();
			let charged = of_month.iter().filter(|due| due.takes_charges);
			let charged: Vec<CivilDate> = charged.map(|due| due.date).collect();
			let shares = self.month_interest(outstanding, month, &charged, so_far)?;
			let mut shares = shares.into_iter();
			counted = Some(month.offset(1)?);
			let this_month = entered_ahead(Some(month)..counted)?;
			outstanding = outstanding.saturating_sub(this_month.minor()).max(0);
			let is_paid_off_ahead = outstanding == 0;
			let later = so_far
				.iter()
				.filter(|paid| paid.is_ahead && Some(paid.month) >= counted)
				.map(|paid| paid.principal);
			let later = Money::checked_sum(later)?;
			for (at, due) in (start..).zip(&of_month) {
				let (date, payment) = (&due.date, &due.amount);
				let interest = if due.takes_charges {
					shares.next().unwrap_or(0)
				} else {
					0
				};
				let escrow = if is_paid_off_ahead {
					Money::ZERO
				} else {
					due.escrow
				};
				if is_paid_off_ahead && self.rates.on(*date).is_none() {
					continue;
				}
				if outstanding == 0 && !is_paid_off_ahead {
					break;
				}
				let owed = less(Money::from_minor(outstanding), later);
				let due = if is_paid_off_ahead {
					Some((*payment, escrow))
				} else {
					left_to_pay(regular, *date, (*payment, escrow))
				};
				let Some((payment, escrow)) = due else {
					continue;
				};
				let mut interest = Money::from_minor(interest);
				if self.rates.on(*date).is_none() {
					let of_month = regular.iter().filter(|paid| paid.month == month);
					interest = of_month.fold(interest, |left, paid| less(left, paid.interest));
				}
				let parts = self.pay((*date, payment), (interest, escrow), owed)?;
				outstanding -= parts.principal.minor();
				all.push((at, parts));
			}
			start += of_month.len();
		}
		Ok(all)
	}

	pub(crate) fn check(&self, mut payments: impl Iterator<Item = Money>) -> Result<(), CoreError> {
		if self.escrow.is_negative() || payments.any(Money::is_negative) {
			return Err(CoreError::Invalid(format!(
				"{}'s payment and escrow can't be below 0.",
				self.name
			)));
		}
		Ok(())
	}

	/// What one payment is made of when `interest` and `escrow` are due and
	/// `owed` is left.
	pub(crate) fn pay(
		&self,
		(date, payment): (CivilDate, Money),
		(interest, escrow): (Money, Money),
		owed: Money,
	) -> Result<Parts, CoreError> {
		let due = interest.checked_add(escrow)?;
		let paid_interest = interest.min(payment);
		let left = payment.checked_sub(paid_interest)?;
		let escrow = escrow.min(left);
		Ok(Parts {
			interest: paid_interest,
			escrow,
			principal: left.checked_sub(escrow)?.min(owed),
			short: (payment < due)
				.then(|| due.checked_sub(payment))
				.transpose()?
				.map(|uncovered| Shortfall {
					date,
					loan: self.loan.clone(),
					uncovered,
				}),
		})
	}

	/// FC-2: interest accrues per calendar month and is shared among that
	/// month's payments, what doesn't divide to the earliest. With no rate
	/// each payment repeats the last payment's interest.
	fn month_interest(
		&self,
		outstanding: i64,
		month: YearMonth,
		days: &[CivilDate],
		so_far: &[MonthSoFar],
	) -> Result<Vec<i64>, CoreError> {
		let this_month = || so_far.iter().filter(|paid| paid.month == month);
		let already_taken = this_month().filter(|paid| !paid.is_ahead);
		let start = outstanding
			.checked_add(Money::checked_sum(already_taken.map(|paid| paid.principal))?.minor())
			.ok_or(CoreError::Overflow)?;
		let booked = Money::checked_sum(this_month().map(|paid| paid.interest))?.minor();
		let n = i64::try_from(days.len())
			.map_err(|_| CoreError::Overflow)?
			.max(1);
		let share = |(k, date): (i64, &CivilDate)| {
			let Some(rate) = self.rates.on(*date) else {
				return Ok(self.last_interest.minor().max(0));
			};
			let total = month_interest(Money::from_minor(start), rate, self.unit)?.minor();
			let total = total.checked_sub(booked).ok_or(CoreError::Overflow)?.max(0);
			Ok(self.unit.share(Money::from_minor(total), n, k).minor())
		};
		(0..n).zip(days).map(share).collect()
	}
}

/// One date a loan is paid on.
#[derive(Clone, Copy, Debug)]
pub(crate) struct LoanDue {
	pub(crate) date: CivilDate,
	pub(crate) amount: Money,
	/// It takes the month's interest and its bill's escrow. The rest is principal.
	pub(crate) takes_charges: bool,
	pub(crate) escrow: Money,
}

/// One payment to a loan, as magnitudes.
pub(crate) struct Parts {
	pub(crate) interest: Money,
	pub(crate) escrow: Money,
	pub(crate) principal: Money,
	pub(crate) short: Option<Shortfall>,
}

impl Parts {
	pub(crate) fn lines(&self) -> [(Option<LoanPart>, Money); 3] {
		[
			(Some(LoanPart::Interest), self.interest),
			(Some(LoanPart::Escrow), self.escrow),
			(None, self.principal),
		]
	}
}

impl LoanSplit {
	pub(crate) fn add(&mut self, payment: &LoanPayment, date: CivilDate, parts: &Parts) {
		let to_loan = FlowKind::Transfer {
			counterpart: payment.loan.clone(),
		};
		let lines = [
			(
				parts.interest,
				FlowKind::Expense,
				&payment.interest_category,
			),
			(parts.escrow, FlowKind::Expense, &payment.escrow_category),
			(parts.principal, to_loan, &payment.principal_category),
		];
		for (amount, kind, category) in lines {
			if amount > Money::ZERO {
				self.flows.push(KnownFlow {
					date,
					account: payment.from.clone(),
					amount: Money::from_minor(-amount.minor()),
					kind,
					category: category.clone(),
					schedule: None,
					name: payment.name.clone(),
					certainty: Certainty::Exact,
					row: None,
				});
			}
		}
		let lines = parts.lines().into_iter();
		self.parts
			.extend(lines.map(|(part, amount)| (date, part, amount)));
		self.shortfalls.extend(parts.short.clone());
	}
}

/// A payment that is its month's regular one (FC-2, A payment already in the
/// month), or a one-time extra, whose `amount` is 0: it takes nothing off the
/// stored payment, but its interest and escrow aren't paid again.
#[derive(Clone, Copy, Debug)]
pub(crate) struct RegularPayment {
	/// The month of the due date it is for, which can be the one before or after
	/// its own.
	pub(crate) month: YearMonth,
	pub(crate) date: CivilDate,
	pub(crate) amount: Money,
	pub(crate) interest: Money,
	pub(crate) escrow: Money,
	pub(crate) principal: Money,
}

/// `so_far` with the interest of each late or early payment in the month it was
/// for.
fn in_their_months(so_far: &[MonthSoFar], regular: &[RegularPayment]) -> Vec<MonthSoFar> {
	let mut months = so_far.to_vec();
	for paid in regular {
		let paid_in = paid.date.year_month();
		let has_principal = paid.principal > Money::ZERO;
		if paid.month == paid_in && has_principal {
			continue;
		}
		let counted = |of: &&mut MonthSoFar| has_principal && of.month == paid_in;
		for month in months.iter_mut().filter(counted) {
			month.interest = less(month.interest, paid.interest);
			if !month.is_ahead {
				month.principal = less(month.principal, paid.principal);
			}
		}
		months.push(MonthSoFar {
			month: paid.month,
			interest: paid.interest,
			principal: Money::ZERO,
			is_ahead: true,
		});
	}
	months
}

/// What a stored payment and its escrow still come to on `date`, or `None` when
/// its month is already paid.
pub(crate) fn left_to_pay(
	regular: &[RegularPayment],
	date: CivilDate,
	(payment, escrow): (Money, Money),
) -> Option<(Money, Money)> {
	let mut of_month = regular
		.iter()
		.filter(|paid| paid.month == date.year_month())
		.peekable();
	if of_month.peek().is_none() {
		return Some((payment, escrow));
	}
	let (payment, escrow) = of_month.fold((payment, escrow), |(payment, escrow), paid| {
		(less(payment, paid.amount), less(escrow, paid.escrow))
	});
	(payment > Money::ZERO).then_some((payment, escrow))
}

pub(crate) fn less(a: Money, b: Money) -> Money {
	Money::from_minor(a.minor().saturating_sub(b.minor()).max(0))
}

/// What a loan's own rows already pay in one month.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct MonthSoFar {
	pub month: YearMonth,
	pub interest: Money,
	pub principal: Money,
	/// Dated after today, so today's balance still owes this principal.
	pub is_ahead: bool,
}
