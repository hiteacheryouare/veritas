//! docs/finance/interest.md INT-8: the rate of an account whose rate the person
//! doesn't know, from two balances and what happened between them.

use veritas_domain::{
	AccountId, AccountInterest, AddedInterest, BudgetData, Built, CivilDate, CoreError, DaysInYear,
	InterestKind, LoanMethod, Money, PaidEvery, Posting, RateBasis, Row, SavingsCompounding,
	SmallestUnit, Transaction, day_after, days_between, inferred_apy, inferred_rate,
	interest_day_from, interest_day_until, month_interest,
};
use veritas_rules::{LinkedRows, LoanFacts, can_be_interest};

use super::loan::{check_loan, usual_method};
use super::savings::{check_savings, interest_category};
use super::{
	LoanChange, RateEntry, SavingsSettings, change_loan, invalid, put_settings, save_savings,
	savings_form, set_rate, words,
};

/// How long we wait when we don't know when interest comes.
const USUAL_WAIT: u64 = 30;
/// Past these a rate is offered with a warning (INT-8.5).
const HIGH_SAVINGS_E8: i64 = 15_000_000;
const HIGH_LOAN_E8: i64 = 40_000_000;
/// Cents a rate can miss the next payment by and still fit it: half for each
/// figure's own rounding, on both payments.
const NEAR_UNITS: i64 = 2;

/// A balance the person read from their bank. A loan's is what it owes, above
/// 0.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Look {
	pub balance: Money,
	pub on: CivilDate,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Reading {
	pub look: Look,
	/// The interest line the bank shows. `None` says everything between is in
	/// the register.
	pub interest: Option<Money>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct FoundRate {
	pub rate_e8: i64,
	pub basis: RateBasis,
	/// How a loan's interest builds at this rate.
	pub method: Option<LoanMethod>,
	pub high: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Finding {
	Rate {
		interest: Money,
		rate: FoundRate,
	},
	/// One payment fits both, and another tells them apart (INT-8.4).
	Either {
		interest: Money,
		daily: FoundRate,
		monthly: FoundRate,
	},
	/// Two payments don't fit one rate, so this is the newer one's.
	Newer {
		interest: Money,
		rate: FoundRate,
	},
	LessThanRecorded {
		before: Look,
		recorded: Money,
		after: Look,
		missing: Money,
	},
	NoInterest,
	NotYet {
		since: CivilDate,
		after: CivilDate,
	},
	/// More than an account like it can have.
	TooHigh,
}

/// The interest between two balances and what it was charged or paid on.
struct Stretch {
	interest: Money,
	recorded: Money,
	/// Each day's balance, added up.
	daily: i128,
	/// The balance before each payment, added up.
	monthly: i128,
	days: u32,
}

fn is_loan(data: &BudgetData, account: &AccountId, today: CivilDate) -> Result<bool, CoreError> {
	if let Some(settings) = data.account_interest.get(account) {
		return Ok(settings.is_loan());
	}
	let off_budget = crate::accounts::live_account(data, account)?.off_budget;
	let balance = crate::loans::balance_on(data, account, today)?;
	Ok(off_budget && veritas_reports::placement(data, account, balance).liability)
}

fn plus(date: CivilDate, days: u64) -> Result<CivilDate, CoreError> {
	date.naive()
		.checked_add_days(chrono::Days::new(days))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)
}

/// The day interest next comes after `from`, when we know.
fn next_interest(
	data: &BudgetData,
	account: &AccountId,
	loan: bool,
	from: CivilDate,
) -> Result<Option<CivilDate>, CoreError> {
	let day = if loan {
		let meta = data.account_meta.get(account);
		meta.and_then(|meta| meta.loan_payment_day)
	} else {
		let settings = data.account_interest.get(account);
		settings.map(|settings| settings.interest_day)
	};
	day.map(|day| interest_day_from(day_after(from)?, day))
		.transpose()
}

/// When we suggest asking for the next balance (INT-8.1).
pub fn ask_on(
	data: &BudgetData,
	account: &AccountId,
	from: CivilDate,
	today: CivilDate,
) -> Result<CivilDate, CoreError> {
	let loan = is_loan(data, account, today)?;
	match next_interest(data, account, loan, from)? {
		Some(next) => day_after(next),
		None => plus(from, USUAL_WAIT),
	}
}

/// One quarterly payment would read as one month's (INT-8.1).
fn paid_monthly(data: &BudgetData, account: &AccountId) -> bool {
	data.account_interest
		.get(account)
		.is_none_or(|settings| match settings.kind {
			InterestKind::Savings { paid_every, .. } => paid_every == PaidEvery::Month,
			InterestKind::Loan { .. } => true,
		})
}

/// Whether "Don't Know the Rate?" can help with an account.
pub fn can_find_rate(data: &BudgetData, account: &AccountId, today: CivilDate) -> bool {
	check(data, account, today).is_ok()
}

fn check(data: &BudgetData, account: &AccountId, today: CivilDate) -> Result<bool, CoreError> {
	let loan = is_loan(data, account, today)?;
	if loan {
		check_loan(data, account)?;
	} else {
		check_savings(data, account, today)?;
		if !paid_monthly(data, account) {
			return Err(invalid(words::MONTHLY_ONLY));
		}
	}
	Ok(loan)
}

/// Settings for an account nobody turned interest on for, so there is a place
/// to keep the balances.
pub(super) fn unset(
	data: &BudgetData,
	account: &AccountId,
	loan: bool,
	today: CivilDate,
) -> AccountInterest {
	let meta = data.account_meta.get(account).cloned().unwrap_or_default();
	AccountInterest {
		account: account.clone(),
		active: false,
		kind: if loan {
			InterestKind::Loan {
				method: usual_method(&meta),
				added: AddedInterest::Simple,
			}
		} else {
			InterestKind::Savings {
				posting: Posting::Ask,
				paid_every: PaidEvery::Month,
				compounding: SavingsCompounding::Daily,
				category: interest_category(data),
			}
		},
		interest_day: 31,
		accrue_from: today,
		periods_from: today,
		unpaid_at_start: None,
		unpaid_asked_on: None,
		rate_check_months: None,
		rate_confirmed_on: None,
		remind_on: None,
		known_balance: None,
		earlier_balance: None,
		last_paid: None,
		first_due: None,
		included_through: None,
		set_up_paid: None,
		left_unpaid: None,
	}
}

/// The first balance, and when to ask for the next.
pub fn start_finding(
	data: &BudgetData,
	account: &AccountId,
	look: Look,
	ask: CivilDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let loan = check(data, account, today)?;
	if look.on > today {
		return Err(invalid(words::DATE_AHEAD));
	}
	if ask <= look.on || ask <= today {
		return Err(invalid(words::ASK_LATER));
	}
	let settings = data.account_interest.get(account).cloned();
	Ok(vec![put_settings(AccountInterest {
		remind_on: Some(ask),
		known_balance: Some((look.on, look.balance)),
		earlier_balance: None,
		..settings.unwrap_or_else(|| unset(data, account, loan, today))
	})])
}

/// Forgets the balances given so far.
pub fn stop_finding(data: &BudgetData, account: &AccountId) -> Vec<Row> {
	let finding = data
		.account_interest
		.get(account)
		.filter(|settings| settings.known_balance.is_some() || settings.remind_on.is_some());
	let stopped = finding.map(|settings| {
		put_settings(AccountInterest {
			remind_on: None,
			known_balance: None,
			earlier_balance: None,
			..settings.clone()
		})
	});
	stopped.into_iter().collect()
}

/// The last balance given while a rate is being found, and when to ask next.
pub(super) fn finding_of(settings: &AccountInterest) -> Option<(Look, CivilDate)> {
	let (on, balance) = settings.known_balance?;
	Some((Look { balance, on }, settings.remind_on?))
}

/// The open accounts whose next balance it is time to ask for, with the last
/// one given.
pub fn finding_due(data: &BudgetData, today: CivilDate) -> Vec<(AccountId, Look)> {
	data.account_interest
		.values()
		.filter(|settings| settings.remind_on.is_some_and(|on| on <= today))
		.filter(|settings| {
			let account = data.accounts.get(&settings.account);
			account.is_some_and(|account| !account.closed && !account.tombstone)
		})
		.filter_map(|settings| Some((settings.account.clone(), finding_of(settings)?.0)))
		.collect()
}

fn known<'a>(
	data: &'a BudgetData,
	account: &AccountId,
	reading: &Reading,
	today: CivilDate,
) -> Result<(&'a AccountInterest, Look), CoreError> {
	let settings = data.account_interest.get(account);
	let (settings, (on, balance)) = settings
		.and_then(|settings| Some((settings, settings.known_balance?)))
		.ok_or_else(|| invalid(words::NOT_FINDING))?;
	if reading.look.on > today {
		return Err(invalid(words::DATE_AHEAD));
	}
	if reading.look.on <= on {
		return Err(invalid(words::LATER_BALANCE));
	}
	if reading.interest.is_some_and(Money::is_negative) {
		return Err(invalid(words::PAID_BELOW_ZERO));
	}
	Ok((settings, Look { balance, on }))
}

/// Two rates fit, so the next balance decides.
pub fn wait_for_next(
	data: &BudgetData,
	account: &AccountId,
	reading: &Reading,
	ask: CivilDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let (settings, before) = known(data, account, reading, today)?;
	if ask <= today {
		return Err(invalid(words::ASK_LATER));
	}
	Ok(vec![put_settings(AccountInterest {
		remind_on: Some(ask),
		known_balance: Some((reading.look.on, reading.look.balance)),
		earlier_balance: Some((before.on, before.balance)),
		..settings.clone()
	})])
}

/// "Use {rate}%": the rate from now on, and interest turned on when it wasn't,
/// with what its form starts with. The balances have done their work.
pub fn use_found(
	data: &BudgetData,
	account: &AccountId,
	found: &FoundRate,
	today: CivilDate,
) -> Result<LoanChange, CoreError> {
	let loan = check(data, account, today)?;
	let mut change = if data.tracked_interest(account).is_some() && !loan {
		let entry = RateEntry {
			from: Some(today),
			rate_e8: found.rate_e8,
			basis: found.basis,
			waives_unpaid: false,
		};
		set_rate(data, account, &entry, today)?.into()
	} else if loan {
		change_loan(data, account, today, |details| {
			details.rate_e8 = Some(found.rate_e8);
			details.method = found.method.unwrap_or(details.method);
		})?
	} else {
		let settings = SavingsSettings {
			active: true,
			last_arrived: None,
			rate: Some((found.rate_e8, found.basis)),
			..savings_form(data, account, today)?.settings
		};
		save_savings(data, account, &settings, today)?.into()
	};
	let after = crate::writes::applied(data, &change.rows);
	change.rows.extend(stop_finding(&after, account));
	Ok(change)
}

/// How a loan's interest builds, as it is kept or by what kind of loan it is.
pub fn method_of(data: &BudgetData, account: &AccountId) -> LoanMethod {
	data.tracked_interest(account)
		.and_then(AccountInterest::loan_method)
		.unwrap_or_else(|| {
			let meta = data.account_meta.get(account).cloned().unwrap_or_default();
			usual_method(&meta)
		})
}

/// The rate that makes the two balances agree, or why there is none.
pub fn work_out(
	data: &BudgetData,
	account: &AccountId,
	reading: &Reading,
	today: CivilDate,
) -> Result<Finding, CoreError> {
	check(data, account, today)?;
	let (settings, before) = known(data, account, reading, today)?;
	let loan = settings.is_loan();
	let facts = loan
		.then(|| LoanFacts::new(&LinkedRows::new(data), account, today))
		.transpose()?;
	let stretch = match &facts {
		Some(facts) => loan_stretch(facts, before, reading.look, reading.interest)?,
		None => savings_stretch(data, settings, before, reading)?,
	};
	let Some(stretch) = stretch else {
		let after = next_interest(data, account, loan, reading.look.on)?;
		return Ok(Finding::NotYet {
			since: before.on,
			after: match after {
				Some(after) => after,
				None => plus(reading.look.on, USUAL_WAIT)?,
			},
		});
	};
	let interest = stretch.interest;
	let unit = data.format.smallest_unit();
	if interest == Money::ZERO {
		return Ok(Finding::NoInterest);
	}
	if interest.is_negative() {
		return Ok(Finding::LessThanRecorded {
			before,
			recorded: stretch.recorded,
			after: reading.look,
			missing: interest.checked_neg()?,
		});
	}
	let Some(facts) = &facts else {
		let found = inferred_apy(interest, stretch.daily, stretch.days, unit)?;
		return Ok(match found {
			Some(rate_e8) => Finding::Rate {
				interest,
				rate: FoundRate {
					rate_e8,
					basis: RateBasis::Apy,
					method: None,
					high: rate_e8 > HIGH_SAVINGS_E8,
				},
			},
			None => Finding::TooHigh,
		});
	};
	let usual = method_of(data, account);
	let daily = match usual {
		LoanMethod::Monthly => LoanMethod::Daily365,
		daily => daily,
	};
	let of = |stretch: &Stretch, method| charged(stretch, method, unit);
	let rates = [of(&stretch, daily)?, of(&stretch, LoanMethod::Monthly)?];
	let earlier = settings
		.earlier_balance
		.map(|(on, balance)| loan_stretch(facts, Look { balance, on }, before, None))
		.transpose()?
		.flatten()
		.filter(|earlier| earlier.interest > Money::ZERO);
	if let Some(earlier) = earlier {
		let mut fits = Vec::new();
		for method in [daily, LoanMethod::Monthly] {
			let Some(rate) = of(&earlier, method)? else {
				continue;
			};
			let apart = stretch
				.charge(rate.rate_e8, method, unit)?
				.checked_sub(interest)?;
			if apart.minor().abs() <= unit.times(NEAR_UNITS).minor() {
				fits.push(rate);
			}
		}
		return Ok(match (&fits[..], rates) {
			([rate], _) => Finding::Rate {
				interest,
				rate: *rate,
			},
			([daily, monthly], _) => Finding::Either {
				interest,
				daily: *daily,
				monthly: *monthly,
			},
			(_, [daily, monthly]) => {
				let own = if usual == LoanMethod::Monthly {
					monthly
				} else {
					daily
				};
				match own.or(daily).or(monthly) {
					Some(rate) => Finding::Newer { interest, rate },
					None => Finding::TooHigh,
				}
			}
		});
	}
	Ok(match rates {
		[Some(daily), Some(monthly)] => Finding::Either {
			interest,
			daily,
			monthly,
		},
		[Some(rate), None] | [None, Some(rate)] => Finding::Rate { interest, rate },
		[None, None] => Finding::TooHigh,
	})
}

fn charged(
	stretch: &Stretch,
	method: LoanMethod,
	unit: SmallestUnit,
) -> Result<Option<FoundRate>, CoreError> {
	let (base, per_year) = match method {
		LoanMethod::Monthly => (stretch.monthly, 1_200),
		LoanMethod::Daily365 => (stretch.daily, 36_500),
		LoanMethod::Daily36525 => (stretch.daily, 36_525),
	};
	let rate = inferred_rate(stretch.interest, base, per_year, unit)?;
	Ok(rate.map(|rate_e8| FoundRate {
		rate_e8,
		basis: RateBasis::Nominal,
		method: Some(method),
		high: rate_e8 > HIGH_LOAN_E8,
	}))
}

impl Stretch {
	/// What a rate would have charged over it.
	fn charge(
		&self,
		rate_e8: i64,
		method: LoanMethod,
		unit: SmallestUnit,
	) -> Result<Money, CoreError> {
		let base = |sum: i128| {
			i64::try_from(sum)
				.map(Money::from_minor)
				.map_err(|_| CoreError::Overflow)
		};
		match method {
			LoanMethod::Monthly => month_interest(base(self.monthly)?, rate_e8, unit),
			LoanMethod::Daily365 => {
				Built::day(base(self.daily)?, Built::ZERO, rate_e8, DaysInYear::D365)?.rounded(unit)
			}
			LoanMethod::Daily36525 => {
				Built::day(base(self.daily)?, Built::ZERO, rate_e8, DaysInYear::D36525)?
					.rounded(unit)
			}
		}
	}
}

/// From the last payment before the first balance to the last one before the
/// second (INT-8.4). `None` when nothing was paid between them.
fn loan_stretch(
	facts: &LoanFacts,
	before: Look,
	after: Look,
	given: Option<Money>,
) -> Result<Option<Stretch>, CoreError> {
	let moved = facts.moved(before.on, after.on);
	let paid = moved.iter().filter(|(_, day)| day.payments > 0);
	let Some(last) = paid.map(|(on, _)| *on).max() else {
		return Ok(None);
	};
	let start = facts.paid_by(before.on).unwrap_or(before.on);
	let mut owed = before.balance;
	let (mut from, mut daily, mut monthly) = (start, 0i128, 0i128);
	let mut recorded = Money::ZERO;
	for (on, day) in &moved {
		if *on <= last {
			daily += i128::from(owed.minor()) * i128::from(days_between(from, *on));
			from = *on;
			if day.payments > 0 {
				monthly += i128::from(owed.minor());
			}
		}
		owed = owed.checked_sub(day.lowered)?;
		recorded = recorded
			.checked_add(day.lowered)?
			.checked_add(day.interest)?;
	}
	let interest = match given {
		Some(given) => given,
		None => recorded.checked_sub(before.balance.checked_sub(after.balance)?)?,
	};
	Ok(Some(Stretch {
		interest,
		recorded,
		daily,
		monthly,
		days: days(start, last)?,
	}))
}

fn days(from: CivilDate, to: CivilDate) -> Result<u32, CoreError> {
	u32::try_from(days_between(from, to)).map_err(|_| CoreError::Overflow)
}

/// A row that already holds the interest the balance grew by.
fn says_interest(data: &BudgetData, row: &Transaction) -> bool {
	let payee = row.payee.as_ref();
	let payee = payee.map(|id| data.resolve_payee(id).unwrap_or(id));
	let payee = payee.and_then(|id| data.payees.get(id));
	let texts = [
		payee.map(|payee| payee.name.as_str()),
		row.imported_payee.as_deref(),
		row.notes.as_deref(),
	];
	row.amount > Money::ZERO
		&& can_be_interest(data, row)
		&& (data.is_added_interest(&row.id)
			|| texts
				.iter()
				.flatten()
				.any(|text| text.to_lowercase().contains("interest")))
}

/// Whole periods: from the day after the last interest day before the first
/// balance through the last one before the second (INT-8.2). `None` when no
/// interest day falls between.
fn savings_stretch(
	data: &BudgetData,
	settings: &AccountInterest,
	before: Look,
	reading: &Reading,
) -> Result<Option<Stretch>, CoreError> {
	let after = reading.look;
	let start = day_after(interest_day_until(before.on, settings.interest_day)?)?;
	let end = interest_day_until(after.on, settings.interest_day)?;
	if end <= before.on {
		return Ok(None);
	}
	let mut rows: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| {
			row.account == settings.account
				&& !matches!(row.split, veritas_domain::SplitRole::Parent)
				&& crate::transactions::alive(data, row)
				&& !says_interest(data, row)
		})
		.collect();
	rows.sort_by_key(|row| row.date);
	let sum = |keeps: &dyn Fn(CivilDate) -> bool| {
		Money::checked_sum(
			rows.iter()
				.filter(|row| keeps(row.date))
				.map(|row| row.amount),
		)
	};
	let recorded = sum(&|on| on > before.on && on <= after.on)?;
	let interest = match reading.interest {
		Some(given) => given,
		None => after
			.balance
			.checked_sub(before.balance)?
			.checked_sub(recorded)?,
	};
	let mut daily = 0i128;
	let mut day = start;
	let mut balance = before
		.balance
		.checked_sub(sum(&|on| on >= start && on <= before.on)?)?;
	let mut coming = rows
		.iter()
		.filter(|row| row.date >= start && row.date <= end)
		.peekable();
	while day <= end {
		while let Some(row) = coming.next_if(|row| row.date <= day) {
			balance = balance.checked_add(row.amount)?;
		}
		let next = match coming.peek() {
			Some(row) => row.date,
			None => day_after(end)?,
		};
		daily += i128::from(balance.minor().max(0)) * i128::from(days_between(day, next));
		day = next;
	}
	Ok(Some(Stretch {
		interest,
		recorded,
		daily,
		monthly: 0,
		days: days(start, day_after(end)?)?,
	}))
}
