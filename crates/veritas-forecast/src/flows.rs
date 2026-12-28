use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, ScheduleId, SplitRole,
	YearMonth,
};
use veritas_rules::Ledger;

use crate::math::{median, round_half_up, to_money};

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
}

impl KnownFlow {
	/// Its effect on net worth: the amount for income and expenses, 0 for transfers.
	pub fn net_income(&self) -> Money {
		match self.kind {
			FlowKind::Income | FlowKind::Expense => self.amount,
			FlowKind::Transfer { .. } => Money::ZERO,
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

#[derive(Clone, Debug, PartialEq)]
pub struct LoanSplit {
	pub flows: Vec<KnownFlow>,
	pub shortfalls: Vec<Shortfall>,
}

/// A loan payment schedule to expand into known flows (FC-2).
#[derive(Clone, Debug, PartialEq)]
pub struct LoanPayment {
	pub from: AccountId,
	pub loan: AccountId,
	pub name: String,
	/// The whole payment, a positive magnitude.
	pub payment: Money,
	pub rate_bps: Option<i64>,
	/// The last payment's interest, used when there's no rate.
	pub last_interest: Money,
	/// The last payment's escrow (DEBT-3), repeated every payment.
	pub escrow: Money,
	/// `-balance` of the loan account before the first payment.
	pub outstanding: Money,
	pub interest_category: Option<CategoryId>,
	pub escrow_category: Option<CategoryId>,
	pub principal_category: Option<CategoryId>,
}

impl LoanPayment {
	/// FC-2's split of each payment, in DEBT-2.1a's order: the payment covers interest
	/// (`round_half_up(outstanding * rate_bps / 120000)`), then escrow, then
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
		let escrow = self.escrow.minor();
		if escrow < 0 || dates.iter().any(|(_, payment)| payment.is_negative()) {
			return Err(CoreError::Invalid(format!(
				"{}: a loan payment and its escrow can't be negative",
				self.name
			)));
		}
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
		let mut flows = Vec::new();
		let mut shortfalls = Vec::new();
		let mut start = 0;
		while let Some(first) = dates.get(start) {
			if outstanding == 0 {
				break;
			}
			let month = first.0.year_month();
			let before = entered_ahead(counted..Some(month))?;
			outstanding = outstanding.saturating_sub(before.minor()).max(0);
			let count = dates[start..]
				.iter()
				.take_while(|(date, _)| date.year_month() == month)
				.count();
			let shares = self.month_interest(outstanding, month, count, so_far)?;
			counted = Some(month.offset(1)?);
			let this_month = entered_ahead(Some(month)..counted)?;
			outstanding = outstanding.saturating_sub(this_month.minor()).max(0);
			let is_paid_off_ahead = outstanding == 0;
			if is_paid_off_ahead && self.rate_bps.is_none() {
				break;
			}
			let escrow = if is_paid_off_ahead { 0 } else { escrow };
			for ((date, payment), interest) in dates[start..start + count].iter().zip(shares) {
				let payment = payment.minor();
				if outstanding == 0 && !is_paid_off_ahead {
					break;
				}
				let owed = interest.checked_add(escrow).ok_or(CoreError::Overflow)?;
				if payment < owed {
					shortfalls.push(Shortfall {
						date: *date,
						loan: self.loan.clone(),
						uncovered: Money::from_minor(owed - payment),
					});
				}
				let paid_interest = interest.min(payment);
				let paid_escrow = escrow.min(payment - paid_interest);
				let principal = (payment - paid_interest - paid_escrow).min(outstanding);
				outstanding = outstanding
					.checked_sub(principal)
					.ok_or(CoreError::Overflow)?;
				let flow = |amount: i64, kind: FlowKind, category: &Option<CategoryId>| KnownFlow {
					date: *date,
					account: self.from.clone(),
					amount: Money::from_minor(-amount),
					kind,
					category: category.clone(),
					schedule: None,
					name: self.name.clone(),
					certainty: Certainty::Exact,
				};
				for (amount, category) in [
					(paid_interest, &self.interest_category),
					(paid_escrow, &self.escrow_category),
				] {
					if amount > 0 {
						flows.push(flow(amount, FlowKind::Expense, category));
					}
				}
				if principal > 0 {
					flows.push(flow(
						principal,
						FlowKind::Transfer {
							counterpart: self.loan.clone(),
						},
						&self.principal_category,
					));
				}
			}
			start += count;
		}
		Ok(LoanSplit { flows, shortfalls })
	}

	/// FC-2: interest accrues per calendar month and is shared among that
	/// month's `count` payments, leftover cents to the earliest. With no rate
	/// each payment repeats the last payment's interest.
	fn month_interest(
		&self,
		outstanding: i64,
		month: YearMonth,
		count: usize,
		so_far: &[MonthSoFar],
	) -> Result<Vec<i64>, CoreError> {
		let Some(rate) = self.rate_bps else {
			return Ok(vec![self.last_interest.minor().max(0); count]);
		};
		let this_month = || so_far.iter().filter(|paid| paid.month == month);
		let already_taken = this_month().filter(|paid| !paid.is_ahead);
		let start = outstanding
			.checked_add(Money::checked_sum(already_taken.map(|paid| paid.principal))?.minor())
			.ok_or(CoreError::Overflow)?;
		let total = i64::try_from(round_half_up(i128::from(start) * i128::from(rate), 120_000))
			.map_err(|_| CoreError::Overflow)?;
		let booked = Money::checked_sum(this_month().map(|paid| paid.interest))?.minor();
		let total = total.checked_sub(booked).ok_or(CoreError::Overflow)?.max(0);
		let n = i64::try_from(count)
			.map_err(|_| CoreError::Overflow)?
			.max(1);
		let (share, extra) = (total / n, total % n);
		Ok((0..n).map(|k| share + i64::from(k < extra)).collect())
	}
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
