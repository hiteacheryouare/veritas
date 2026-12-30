use super::{MAX_LOAN_RATE_E8, MAX_SAVINGS_RATE_E8, day_after, days_between};
use crate::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, Money, SplitRole, Transaction,
	TransactionId, UnpaidFigure, UnpaidFigureId,
};

macro_rules! stored {
	($ty:ident { $($variant:ident => $text:literal),* $(,)? }) => {
		impl $ty {
			pub fn stored(self) -> &'static str {
				match self {
					$($ty::$variant => $text,)*
				}
			}

			pub fn from_stored(text: &str) -> Option<Self> {
				match text {
					$($text => Some($ty::$variant),)*
					_ => None,
				}
			}
		}
	};
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum RateBasis {
	/// The interest rate, before compounding.
	Nominal,
	Apy,
}

stored!(RateBasis { Nominal => "nominal", Apy => "apy" });

/// The yearly rate an account has from one day on.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountRate {
	pub account: AccountId,
	/// `None` is from the beginning. Only one rate per account may have it.
	pub from: Option<CivilDate>,
	/// The rate as a fraction, times 100,000,000. 4.625% is 4,625,000.
	pub rate_e8: i64,
	pub basis: RateBasis,
	/// Interest a payment doesn't cover is forgiven (INT-4.11).
	pub waives_unpaid: bool,
}

impl AccountRate {
	/// An interest rate the account has had from the beginning.
	pub fn first(account: AccountId, rate_e8: i64) -> Self {
		AccountRate {
			account,
			from: None,
			rate_e8,
			basis: RateBasis::Nominal,
			waives_unpaid: false,
		}
	}

	pub fn key(&self) -> (AccountId, Option<CivilDate>) {
		(self.account.clone(), self.from)
	}
}

/// What happens on a savings account's interest day (INT-6.4).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum Posting {
	#[default]
	Ask,
	Auto,
}

stored!(Posting { Ask => "ask", Auto => "auto" });

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum PaidEvery {
	#[default]
	Month,
	Quarter,
}

stored!(PaidEvery { Month => "monthly", Quarter => "quarterly" });

impl PaidEvery {
	pub fn months(self) -> usize {
		match self {
			PaidEvery::Month => 1,
			PaidEvery::Quarter => 3,
		}
	}

	pub fn a_year(self) -> u32 {
		match self {
			PaidEvery::Month => 12,
			PaidEvery::Quarter => 4,
		}
	}
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum SavingsCompounding {
	#[default]
	Daily,
	WhenPaid,
}

impl SavingsCompounding {
	/// How often interest compounds in a year (INT-2.10).
	pub fn a_year(self, paid_every: PaidEvery) -> u32 {
		match self {
			SavingsCompounding::Daily => 365,
			SavingsCompounding::WhenPaid => paid_every.a_year(),
		}
	}
}

stored!(SavingsCompounding { Daily => "daily", WhenPaid => "when_paid" });

/// Whether interest added to a loan is charged interest itself (INT-4.6).
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum AddedInterest {
	#[default]
	Simple,
	Capitalizing,
}

stored!(AddedInterest { Simple => "simple", Capitalizing => "capitalizing" });

/// How a loan's interest builds (INT-4.2).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum LoanMethod {
	Monthly,
	Daily365,
	Daily36525,
}

stored!(LoanMethod {
	Monthly => "monthly",
	Daily365 => "daily_365",
	Daily36525 => "daily_36525",
});

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InterestKind {
	Savings {
		posting: Posting,
		paid_every: PaidEvery,
		compounding: SavingsCompounding,
		/// Where on-budget interest is filed (INT-3.2).
		category: Option<CategoryId>,
	},
	Loan {
		method: LoanMethod,
		added: AddedInterest,
	},
}

/// [`InterestKind`] as the columns every store keeps it in. A loan has a
/// `loan_method`, and a savings account doesn't.
#[derive(Clone, Copy, Debug)]
pub struct InterestColumns<'a> {
	pub posting: &'a str,
	pub paid_every: &'a str,
	pub compounding: &'a str,
	pub loan_method: Option<&'a str>,
	pub category: Option<&'a str>,
}

impl<'a> InterestColumns<'a> {
	pub fn of(kind: &'a InterestKind) -> Self {
		match kind {
			InterestKind::Savings {
				posting,
				paid_every,
				compounding,
				category,
			} => InterestColumns {
				posting: posting.stored(),
				paid_every: paid_every.stored(),
				compounding: compounding.stored(),
				loan_method: None,
				category: category.as_ref().map(CategoryId::as_str),
			},
			InterestKind::Loan { method, added } => InterestColumns {
				posting: Posting::Auto.stored(),
				paid_every: PaidEvery::Month.stored(),
				compounding: added.stored(),
				loan_method: Some(method.stored()),
				category: None,
			},
		}
	}

	pub fn kind(self) -> Result<InterestKind, &'static str> {
		Ok(match self.loan_method {
			Some(method) => InterestKind::Loan {
				method: LoanMethod::from_stored(method).ok_or("unknown loan method")?,
				added: AddedInterest::from_stored(self.compounding).ok_or("unknown compounding")?,
			},
			None => InterestKind::Savings {
				posting: Posting::from_stored(self.posting).ok_or("unknown posting")?,
				paid_every: PaidEvery::from_stored(self.paid_every)
					.ok_or("unknown interest frequency")?,
				compounding: SavingsCompounding::from_stored(self.compounding)
					.ok_or("unknown compounding")?,
				category: self.category.map(CategoryId::new),
			},
		})
	}
}

/// How one account's interest is worked out and booked (INT-11).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AccountInterest {
	pub account: AccountId,
	/// Off keeps the settings and every booked row (INT-6.10).
	pub active: bool,
	pub kind: InterestKind,
	/// 1 to 31. A month without the day uses its last one.
	pub interest_day: u8,
	pub accrue_from: CivilDate,
	/// Where a savings account's periods are counted from (INT-5.7).
	pub periods_from: CivilDate,
	pub unpaid_at_start: Option<Money>,
	/// When we last asked whether the loan is still being paid (INT-4.1c).
	pub unpaid_asked_on: Option<CivilDate>,
	/// 1, 3, 6 or 12. `None` never asks.
	pub rate_check_months: Option<u8>,
	pub rate_confirmed_on: Option<CivilDate>,
	/// Finding a rate we don't know (INT-8): when to ask, and the balances
	/// given so far, the older one only while two rates still fit.
	pub remind_on: Option<CivilDate>,
	pub known_balance: Option<(CivilDate, Money)>,
	pub earlier_balance: Option<(CivilDate, Money)>,
	/// The last payment before `accrue_from`. `None` for a loan never paid.
	pub last_paid: Option<CivilDate>,
	/// The last payment it was set up with, while a stretch has its start at an
	/// earlier one.
	pub set_up_paid: Option<CivilDate>,
	/// The first due date a loan never paid was set up with, or the day it was
	/// lent. `None` when it was set up as not being paid.
	pub first_due: Option<CivilDate>,
	/// The balance the loan was added with has its interest through this day.
	pub included_through: Option<CivilDate>,
	/// What the payments through a day left unpaid, by the person's count.
	pub left_unpaid: Option<(CivilDate, Money)>,
}

impl AccountInterest {
	pub fn problem(&self) -> Option<&'static str> {
		if !(1..=31).contains(&self.interest_day) {
			Some("its interest day isn't 1 to 31")
		} else if self
			.rate_check_months
			.is_some_and(|months| ![1, 3, 6, 12].contains(&months))
		{
			Some("how often its rate is checked isn't 1, 3, 6 or 12 months")
		} else if [self.unpaid_at_start, self.left_unpaid.map(|(_, left)| left)]
			.into_iter()
			.flatten()
			.any(Money::is_negative)
		{
			Some("its unpaid interest is below 0")
		} else {
			None
		}
	}

	/// The first day whose interest isn't in the balance or covered.
	pub fn counts_from(&self) -> Result<CivilDate, CoreError> {
		let after = self.included_through.map(day_after).transpose()?;
		Ok(after.map_or(self.accrue_from, |after| after.max(self.accrue_from)))
	}

	pub fn is_loan(&self) -> bool {
		matches!(self.kind, InterestKind::Loan { .. })
	}

	pub fn loan_method(&self) -> Option<LoanMethod> {
		match self.kind {
			InterestKind::Loan { method, .. } => Some(method),
			InterestKind::Savings { .. } => None,
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum SpanReason {
	NotPaying,
	/// Payments are recorded as one whole transfer (INT-4.7).
	WholeTransfers,
}

stored!(SpanReason { NotPaying => "not_paying", WholeTransfers => "whole_transfers" });

/// Days a loan's interest is added to its balance (INT-4.1a), both ends
/// included.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterestSpan {
	pub account: AccountId,
	pub from: CivilDate,
	pub until: Option<CivilDate>,
	/// From this day the interest added before it is charged interest too.
	pub capitalizes_on: Option<CivilDate>,
	pub reason: SpanReason,
	/// "Are you paying again?" was answered (INT-4.1f).
	pub asked_paying: bool,
}

impl InterestSpan {
	pub fn covers(&self, date: CivilDate) -> bool {
		self.from <= date && self.until.is_none_or(|until| date <= until)
	}

	pub fn problem(&self) -> Option<&'static str> {
		self.until
			.is_some_and(|until| until < self.from)
			.then_some("it ends before it starts")
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum PeriodStatus {
	Booked,
	/// Skipped, or its row was deleted. It never comes back by itself.
	Rejected,
	/// Still waiting, and never booked without asking.
	Held,
}

stored!(PeriodStatus { Booked => "booked", Rejected => "rejected", Held => "held" });

/// The first and last day whose interest a figure holds. Together they say
/// which days are answered for when a loan's setup changes (INT-6.15).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct HeldDays {
	pub from: CivilDate,
	pub through: CivilDate,
}

impl HeldDays {
	/// How many of these days none of `others` holds.
	pub fn without(self, others: &[HeldDays]) -> Result<i64, CoreError> {
		let mut others = others.to_vec();
		others.sort_unstable_by_key(|other| other.from);
		let (mut from, mut days) = (self.from, 0);
		for other in others {
			if other.through < from || other.from > self.through {
				continue;
			}
			days += days_between(from, other.from);
			from = day_after(other.through)?;
		}
		Ok(days + days_between(from, day_after(self.through)?))
	}
}

/// What became of one period's interest (INT-6.3).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterestPeriod {
	pub account: AccountId,
	pub start: CivilDate,
	pub end: CivilDate,
	pub status: PeriodStatus,
	pub transaction: Option<TransactionId>,
	/// Our figure, signed as its row is. `None` once the figure is the
	/// person's own (INT-3.6).
	pub computed: Option<Money>,
	/// `None` for savings, whose figure is for the period's own days, and when
	/// nothing says.
	pub holds: Option<HeldDays>,
	/// How much of what the person typed as unpaid went into its figure, above
	/// 0. `None` when nothing did (INT-11.1).
	pub took_unpaid: Option<Money>,
}

impl InterestPeriod {
	pub fn problem(&self) -> Option<&'static str> {
		if self.end < self.start {
			Some("it ends before it starts")
		} else if (self.status == PeriodStatus::Booked) != self.transaction.is_some() {
			Some("only a booked period has a transaction")
		} else if self.holds.is_some_and(|days| days.through < days.from) {
			Some("the days it holds end before they start")
		} else if self.took_unpaid.is_some_and(|took| took <= Money::ZERO) {
			Some("what it took of the unpaid interest isn't above 0")
		} else {
			None
		}
	}

	/// The days its figure is for, as far as the record says.
	pub fn days(&self) -> HeldDays {
		self.holds.unwrap_or(HeldDays {
			from: self.start,
			through: self.end,
		})
	}

	/// Whether it holds days from before `start`, the day interest counts from.
	/// Those days can't be worked out again, so neither can it.
	pub fn is_settled(&self, start: CivilDate) -> bool {
		self.start < start
	}
}

macro_rules! entry {
	($row:ident of $value:ident by { $($field:ident: $ty:ty),* $(,)? }) => {
		#[derive(Clone, Debug, PartialEq)]
		pub struct $row {
			$(pub $field: $ty,)*
			pub value: Option<$value>,
		}

		impl From<$value> for $row {
			fn from(value: $value) -> Self {
				$row {
					$($field: value.$field.clone(),)*
					value: Some(value),
				}
			}
		}
	};
}

entry!(AccountInterestRow of AccountInterest by { account: AccountId });
entry!(AccountRateRow of AccountRate by { account: AccountId, from: Option<CivilDate> });
entry!(InterestSpanRow of InterestSpan by { account: AccountId, from: CivilDate });
entry!(InterestPeriodRow of InterestPeriod by { account: AccountId, end: CivilDate });
entry!(UnpaidFigureRow of UnpaidFigure by { account: AccountId, id: UnpaidFigureId });

impl BudgetData {
	/// An account's rates, the one from the beginning first.
	pub fn rates_of<'a>(&'a self, account: &AccountId) -> impl Iterator<Item = &'a AccountRate> {
		let account = account.clone();
		self.account_rates
			.range((account.clone(), None)..)
			.take_while(move |((of, _), _)| *of == account)
			.map(|(_, rate)| rate)
	}

	/// The highest rate an account can have (INT-2.1). One with no settings is
	/// a loan whose interest nobody has turned on.
	pub fn max_rate_of(&self, account: &AccountId) -> i64 {
		match self.account_interest.get(account) {
			Some(settings) if !settings.is_loan() => MAX_SAVINGS_RATE_E8,
			_ => MAX_LOAN_RATE_E8,
		}
	}

	/// The entry in effect on a day, in the basis it was typed.
	pub fn rate_entry_on(&self, account: &AccountId, day: CivilDate) -> Option<&AccountRate> {
		self.rates_of(account)
			.take_while(|rate| rate.from.is_none_or(|from| from <= day))
			.last()
	}

	/// A loan's yearly interest rate on a day. `None` is no rate, not 0%.
	pub fn rate_on(&self, account: &AccountId, day: CivilDate) -> Option<i64> {
		self.rate_entry_on(account, day).map(|rate| rate.rate_e8)
	}

	/// A loan's stretches of added interest, oldest first.
	pub fn spans_of<'a>(&'a self, account: &AccountId) -> impl Iterator<Item = &'a InterestSpan> {
		let account = account.clone();
		self.interest_spans
			.iter()
			.skip_while({
				let account = account.clone();
				move |((of, _), _)| *of < account
			})
			.take_while(move |((of, _), _)| *of == account)
			.map(|(_, span)| span)
	}

	/// An account's answered and held periods, oldest first.
	pub fn periods_of<'a>(
		&'a self,
		account: &AccountId,
	) -> impl Iterator<Item = &'a InterestPeriod> {
		let account = account.clone();
		self.interest_periods
			.iter()
			.skip_while({
				let account = account.clone();
				move |((of, _), _)| *of < account
			})
			.take_while(move |((of, _), _)| *of == account)
			.map(|(_, period)| period)
	}

	/// The row that booked a period, while it is live and in the account.
	pub fn interest_row(&self, period: &InterestPeriod) -> Option<&Transaction> {
		if period.status != PeriodStatus::Booked {
			return None;
		}
		self.transactions
			.get(period.transaction.as_ref()?)
			.filter(|row| !row.tombstone && row.account == period.account)
	}

	/// The last day of a stretch another record already had when this one was
	/// cut to it. It kept its own `end`, and only its row has that date
	/// (INT-4.1a).
	fn cut_onto(&self, period: &InterestPeriod) -> Option<CivilDate> {
		let through = period.holds?.through;
		let row = self.interest_row(period)?;
		let taken = || (self.interest_periods).contains_key(&(period.account.clone(), through));
		(through < period.end && row.date == through && taken()).then_some(through)
	}

	/// The day a period's row is dated when it's added.
	pub fn last_day(&self, period: &InterestPeriod) -> CivilDate {
		self.cut_onto(period).unwrap_or(period.end)
	}

	/// Whether a stretch is the one a period was added in.
	pub fn is_added_in(&self, period: &InterestPeriod, span: &InterestSpan) -> bool {
		span.covers(self.last_day(period))
	}

	/// The row that booked a period while it is still our estimate: nobody
	/// cleared it, split it or changed its figure.
	pub fn estimate_row(&self, period: &InterestPeriod) -> Option<&Transaction> {
		self.interest_row(period).filter(|row| {
			!row.cleared
				&& !row.reconciled
				&& row.split == SplitRole::None
				&& period.computed == Some(row.amount)
		})
	}

	/// The period a row booked.
	pub fn interest_period_of(&self, row: &TransactionId) -> Option<&InterestPeriod> {
		self.interest_periods.values().find(|period| {
			period.status == PeriodStatus::Booked && period.transaction.as_ref() == Some(row)
		})
	}

	/// The settings of an account whose interest is being kept track of.
	pub fn tracked_interest(&self, account: &AccountId) -> Option<&AccountInterest> {
		self.account_interest
			.get(account)
			.filter(|settings| settings.active)
	}
}
