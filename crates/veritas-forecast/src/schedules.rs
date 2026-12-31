use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CategoryKind, CivilDate, ConditionsOp, CoreError, LoanPart,
	Money, PayeeId, RateHistory, Schedule, ScheduleId, Transaction, TransactionId, YearMonth,
	payee_key,
};
use veritas_reports::{ClassifiedRow, Period};
use veritas_rules::{
	Action, AmountSign, BillLine, Coming, ComingPayments, ConditionValue, DateValue, Field, Ledger,
	LinkedRows, Op, PaidLine, ParsedRule, SetField, schedule_dates,
};

use crate::baseline::WINDOW;
use crate::flows::{
	Certainty, FlowKind, Known, KnownFlow, LoanDue, LoanPayment, LoanSplit, MonthSoFar, Parts,
	RegularPayment, ScheduleAmount, Shortfall, left_to_pay, less,
};
use crate::history::balances;
use crate::lender_rows::{Lent, Recorded};
use crate::math::round_half_up;
use crate::projection::Forecaster;
use crate::shared_splits::{is_other_line, loans_on, pays_into};

/// A schedule or loan the forecast couldn't turn into flows, and why. It is
/// listed next to the forecast, never silently dropped.
#[derive(Clone, Debug, PartialEq)]
pub struct Unforecast {
	pub schedule: Option<ScheduleId>,
	pub loan: Option<AccountId>,
	pub reason: String,
}

impl Unforecast {
	fn schedule(id: &ScheduleId, reason: &str) -> Self {
		Unforecast {
			schedule: Some(id.clone()),
			loan: None,
			reason: format!("{reason}."),
		}
	}

	fn loan(id: &AccountId, reason: &str) -> Self {
		Unforecast {
			schedule: None,
			loan: Some(id.clone()),
			reason: format!("{reason}."),
		}
	}
}

/// FC-2: a loan forecast from its stored payment, and a bill that may be the
/// same payment: one linked to it went into the loan, or it pays the lender.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct LoanCountedTwice {
	pub loan: AccountId,
	pub bill: ScheduleId,
	/// Empty for a bill with no name and no payee.
	pub bill_name: String,
	/// Its payees are on its lines.
	pub is_split: bool,
}

/// Known flows (FC-2) from the budget's bills, income schedules and loans.
#[derive(Clone, Debug, PartialEq)]
pub struct ScheduledFlows {
	/// Unpaid dates only (BL-6 rule 2), so one dated today or earlier is due
	/// or missed and the projection counts it now, plus the bill payments
	/// entered with a date after today.
	pub flows: Vec<KnownFlow>,
	pub unforecast: Vec<Unforecast>,
	/// Shown only. No figure depends on it.
	pub counted_twice: Vec<LoanCountedTwice>,
	/// Loan payments below interest plus escrow, for the screen's warning.
	pub shortfalls: Vec<Shortfall>,
	/// Parts of a loan's last payment the forecast doesn't repeat (fees),
	/// for "Not repeated: {category} {amount}" (FC-2).
	pub not_repeated: Vec<NotRepeated>,
	/// The part of each loan's last payment taken as escrow (FC-2), for
	/// "Escrow taken from {category} {amount}".
	pub escrow_sources: Vec<EscrowSource>,
	/// Loans whose last payment has no usable D76 mapping, so its split was
	/// estimated from the amounts and its flows are `estimated` (FC-2):
	/// "Estimated from the amounts".
	pub estimated_splits: Vec<AccountId>,
	/// Loans with a known split, no interest line and no rate, so interest is
	/// taken as 0 (FC-2): "No interest recorded on its last payment, so
	/// its interest counts as 0". The flag is the core's, so the screen never infers it.
	pub interest_assumed_zero: Vec<AccountId>,
	/// Loans forecast from their bill before any payment to them, whose flows
	/// are `estimated` (FC-2).
	pub never_paid: Vec<AccountId>,
	/// The ones among them that can have escrow (LN-3).
	pub no_escrow_known: Vec<AccountId>,
	/// Every loan whose payment the forecast splits into flows (FC-2), with
	/// or without a note.
	pub loans: Vec<AccountId>,
	/// The interest and escrow lines already paid on loans forecast from their
	/// stored payment, which these flows repeat (FC-1).
	pub repeated: BTreeSet<TransactionId>,
}

impl<'a> From<&'a ScheduledFlows> for Known<'a> {
	fn from(scheduled: &'a ScheduledFlows) -> Self {
		Known {
			flows: &scheduled.flows,
			repeated: Some(&scheduled.repeated),
		}
	}
}

/// FC-2's label for a loan in `interest_assumed_zero`.
pub const NO_INTEREST_LINE: &str =
	"No interest recorded on its last payment, so its interest counts as 0";

/// FC-2's label for a loan in `estimated_splits`.
pub const ESTIMATED_SPLIT: &str = "Estimated from the amounts";

/// FC-2's labels for a loan in `never_paid`: with a rate, with none, and one
/// in `no_escrow_known`.
pub const INTEREST_FROM_RATE: &str =
	"Interest comes from its rate, since no payment is recorded yet";
pub const NO_RATE_YET: &str =
	"Interest counts as 0 until you add a rate, since no payment is recorded yet";
pub const NO_ESCROW_YET: &str = "No escrow is counted until a recorded payment includes some, so any escrow in the bill leaves less for the loan than shown";

#[derive(Clone, Debug, PartialEq)]
pub struct EscrowSource {
	pub loan: AccountId,
	pub category: Option<CategoryId>,
	pub amount: Money,
	pub same_category_as_interest: bool,
}

impl EscrowSource {
	/// "Escrow taken from {category} {amount}", plus ", the same envelope as
	/// the interest" when the two share one.
	pub fn text(&self, budget: &BudgetData) -> String {
		let name = self
			.category
			.as_ref()
			.and_then(|id| budget.categories.get(id))
			.map_or("Uncategorized", |category| category.name.as_str());
		let shared = if self.same_category_as_interest {
			", the same envelope as the interest"
		} else {
			""
		};
		format!(
			"Escrow taken from {name} {}{shared}",
			veritas_engine::currency_text(self.amount, &budget.format)
		)
	}
}

#[derive(Clone, Debug, PartialEq)]
pub struct NotRepeated {
	pub loan: AccountId,
	pub category: Option<CategoryId>,
	pub amount: Money,
}

/// A loan's payment read from its last payment, the parts not repeated,
/// where the escrow came from, what this month has already paid, and
/// whether the split is known (D76's mapping, or no expense lines at all;
/// else estimated), and whether interest is taken as 0 for want of an
/// interest line and a rate.
type Inferred = (
	LoanPayment,
	Vec<NotRepeated>,
	Option<EscrowSource>,
	Vec<MonthSoFar>,
	bool,
	bool,
);

const NEVER_OWED: &str = "nothing owed on this loan is recorded yet, so we can't work out its payments until you enter what you owe";

fn compare_order(
	a: &(f64, f64, Option<CategoryId>),
	b: &(f64, f64, Option<CategoryId>),
) -> std::cmp::Ordering {
	a.0.total_cmp(&b.0)
		.then_with(|| a.1.total_cmp(&b.1))
		.then_with(|| a.2.cmp(&b.2))
}

const UNREADABLE: &str = "one of its conditions can't be read";

/// What a schedule's rule says the transaction looks like.
pub(crate) struct Bill {
	pub date: DateValue,
	pub account: AccountId,
	pub payee: Option<String>,
	pub amount: ScheduleAmount,
	pub category: Option<CategoryId>,
}

/// One date a schedule still needs money for.
struct Due {
	date: CivilDate,
	amount: Money,
	certainty: Certainty,
}

/// A bill whose money goes to several lines, or to a loan's parts.
struct InLines<'a> {
	schedule: ScheduleId,
	ledger: Ledger<'a>,
	account: AccountId,
	/// What one of its dates usually takes.
	amount: Money,
	lines: Vec<BillLine>,
	/// It is active and repeats.
	goes_on: bool,
	dues: Vec<Due>,
	name: String,
}

/// What schedules pay loans and cards that may have a stored payment.
#[derive(Default)]
struct PaidBySchedule {
	/// The ones an active, repeating schedule pays.
	replaced: BTreeSet<AccountId>,
	/// The loans whose own rows, ahead ones too, set what is paid.
	counted: BTreeSet<AccountId>,
	/// What each other schedule pays on a date.
	once: BTreeMap<(AccountId, CivilDate, ScheduleId), OncePaid>,
	/// When the first part was paid of each date a paused or ended bill has
	/// some left on.
	first_parts: BTreeMap<(ScheduleId, CivilDate), CivilDate>,
	/// The active, repeating bills that pay no account.
	outside: Vec<OutsideBill>,
}

struct OutsideBill {
	schedule: ScheduleId,
	account: AccountId,
	name: String,
	is_split: bool,
	/// Who it and its lines pay, as [`payee_key`] compares them.
	payees: BTreeSet<String>,
}

#[derive(Clone, Copy, Default)]
struct OncePaid {
	amount: Money,
	interest: Money,
	escrow: Money,
	principal: Money,
	/// When the first part was paid, for the rest of a date.
	first_part: Option<CivilDate>,
}

impl PaidBySchedule {
	fn add_once(
		&mut self,
		(loan, date, schedule): (&AccountId, CivilDate, &ScheduleId),
		part: Option<LoanPart>,
		amount: Money,
	) -> Result<(), CoreError> {
		let key = (loan.clone(), date, schedule.clone());
		let paid = self.once.entry(key).or_default();
		paid.amount = paid.amount.checked_add(amount)?;
		let of_part = match part {
			None => &mut paid.principal,
			Some(LoanPart::Interest) => &mut paid.interest,
			Some(LoanPart::Escrow) => &mut paid.escrow,
			Some(LoanPart::Fees) => return Ok(()),
		};
		*of_part = of_part.checked_add(amount)?;
		Ok(())
	}

	fn once_to(&self, loan: &AccountId) -> Vec<(CivilDate, OncePaid)> {
		let paid = self.once.iter().filter(|((to, ..), _)| to == loan);
		paid.map(|((_, date, schedule), paid)| {
			let part = self.first_parts.get(&(schedule.clone(), *date));
			let first_part = part.copied();
			(
				*date,
				OncePaid {
					first_part,
					..*paid
				},
			)
		})
		.collect()
	}
}

fn cents(value: f64) -> Result<Money, String> {
	let rounded = value.round();
	if !value.is_finite() || rounded != value || rounded.abs() > 9.0e15 {
		return Err(format!("the amount {value} isn't a whole number of cents"));
	}
	Ok(Money::from_minor(rounded as i64))
}

pub(crate) fn bill(rule: &ParsedRule) -> Result<Bill, String> {
	if rule.unreadable.is_some() {
		return Err(UNREADABLE.to_owned());
	}
	if rule.conditions_op != ConditionsOp::And {
		return Err("it has settings only Actual can apply".to_owned());
	}
	let (mut date, mut account, mut payee, mut amount, mut category) =
		(None, None, None, None, None);
	for item in &rule.conditions {
		let Ok(condition) = &item.parsed else {
			return Err(UNREADABLE.to_owned());
		};
		let signed = |value: f64| {
			cents(value).map(|amount| match condition.sign {
				AmountSign::Outflow => Money::from_minor(-amount.minor()),
				AmountSign::Inflow | AmountSign::Any => amount,
			})
		};
		match (condition.field, condition.op, &condition.value) {
			(Field::Date, _, ConditionValue::Date(value)) => date = Some(value.clone()),
			(Field::Account, Op::Is, ConditionValue::Id(Some(id))) => {
				account = Some(AccountId::new(id.clone()));
			}
			(Field::Payee, Op::Is, ConditionValue::Id(id)) => payee = id.clone(),
			(Field::Amount, Op::Is, ConditionValue::Number(value)) => {
				amount = Some(ScheduleAmount::Is(signed(*value)?));
			}
			(Field::Amount, Op::IsApprox, ConditionValue::Number(value)) => {
				amount = Some(ScheduleAmount::IsApprox(signed(*value)?));
			}
			(Field::Amount, Op::IsBetween, ConditionValue::Between(low, high)) => {
				amount = Some(ScheduleAmount::IsBetween(signed(*low)?, signed(*high)?));
			}
			_ => {}
		}
	}
	for item in &rule.actions {
		if let Ok(Action::Set(SetField::Category(Some(id)))) = &item.parsed {
			category = Some(id.clone());
		}
	}
	Ok(Bill {
		date: date.ok_or("it has no date")?,
		account: account.ok_or("it has no account")?,
		payee,
		amount: amount.ok_or("it has no amount")?,
		category,
	})
}

impl Forecaster<'_> {
	/// The last day FC-3 projects: the end of the 12th month after today's.
	pub fn horizon_end(today: CivilDate) -> Result<CivilDate, CoreError> {
		Ok(Period::month(today.year_month().offset(12)?).last())
	}

	/// Every active bill and income schedule expanded into dated flows after
	/// `today` through `through` with Actual's recurrence, plus loan payments
	/// from loan metadata where no schedule pays the loan.
	pub fn scheduled_flows(
		&self,
		today: CivilDate,
		through: CivilDate,
	) -> Result<ScheduledFlows, CoreError> {
		let mut paid = PaidBySchedule::default();
		let mut result = ScheduledFlows {
			flows: Vec::new(),
			unforecast: Vec::new(),
			counted_twice: Vec::new(),
			shortfalls: Vec::new(),
			not_repeated: Vec::new(),
			escrow_sources: Vec::new(),
			estimated_splits: Vec::new(),
			interest_assumed_zero: Vec::new(),
			never_paid: Vec::new(),
			no_escrow_known: Vec::new(),
			loans: Vec::new(),
			repeated: BTreeSet::new(),
		};
		let linked = &self.linked;
		let mut in_lines = Vec::new();
		for schedule in self.budget.schedules.values() {
			if schedule.tombstone {
				continue;
			}
			let ledger = Ledger::new(self.budget, linked, &schedule.id);
			if schedule.completed && ledger.rests(schedule.next_date).is_empty() {
				continue;
			}
			if let Err(reason) = self.schedule_flows(
				schedule,
				ledger,
				today,
				through,
				linked,
				(&mut in_lines, &mut paid),
				&mut result,
			)? {
				let missed = Unforecast::schedule(&schedule.id, &reason);
				result.unforecast.push(missed);
			}
		}
		let mut coming = ComingPayments::new(self.budget, linked, today, through);
		self.line_flows(in_lines, linked, today, &mut coming, &mut paid, &mut result)?;
		self.loan_flows(today, through, &paid, &mut coming, &mut result)?;
		self.paid_by_hand(today, &paid, &mut result)?;
		self.added_interest(today, through, &mut coming, &mut result)?;
		let ahead = self.entered_ahead(today, through, &paid.counted)?;
		result.flows.extend(ahead);
		result
			.flows
			.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.name.cmp(&b.name)));
		Ok(result)
	}

	#[allow(clippy::too_many_arguments)]
	fn schedule_flows<'a>(
		&self,
		schedule: &Schedule,
		ledger: Ledger<'a>,
		today: CivilDate,
		through: CivilDate,
		linked: &LinkedRows,
		(in_lines, paid): (&mut Vec<InLines<'a>>, &mut PaidBySchedule),
		result: &mut ScheduledFlows,
	) -> Result<Result<(), String>, CoreError> {
		let Some(rule) = self
			.budget
			.rules
			.get(&schedule.rule)
			.filter(|rule| !rule.tombstone)
		else {
			return Ok(Err("its settings are missing".to_owned()));
		};
		let bill = match bill(&ParsedRule::parse(rule)) {
			Ok(bill) => bill,
			Err(reason) => return Ok(Err(reason)),
		};
		if let Some(next) = schedule
			.next_date
			.filter(|next| !schedule.completed && *next <= through)
			&& let Err(error) = schedule_dates(&bill.date, next, Some(through), None)
		{
			return Ok(Err(error.to_string()));
		}
		let mut dates =
			veritas_rules::unpaid_dates(self.budget, linked, &schedule.id, through, today)?;
		dates.retain(|date| *date <= through);
		let (amount, certainty) = bill
			.amount
			.per_occurrence(self.budget, &ledger, &schedule.id)?;
		let dues: Vec<Due> = dates
			.into_iter()
			.map(|date| match ledger.own_terms(date) {
				Some(terms) => Due {
					date,
					amount: Money::from_minor(
						terms.left_after(ledger.paid(date)).minor() * amount.minor().signum(),
					),
					certainty: if terms.paid_from < terms.amount {
						Certainty::Estimate
					} else {
						Certainty::Exact
					},
				},
				None => Due {
					date,
					amount,
					certainty,
				},
			})
			.collect();
		let payee = bill.payee.as_ref().map(|id| PayeeId::new(id.clone()));
		let (kind, payee_name) =
			self.kind_on(&schedule.id, amount, payee.as_ref(), bill.category.as_ref());
		let name = schedule.name.clone().or(payee_name).unwrap_or_default();
		let lines = veritas_rules::paying_lines(self.budget, linked, &schedule.id, today)?;
		let payees = match &lines {
			Some(lines) => lines.iter().map(|line| line.payee.as_ref()).collect(),
			None => vec![payee.as_ref()],
		};
		let into: Vec<AccountId> = payees
			.iter()
			.filter_map(|payee| match self.kind_of(*payee, None).0 {
				FlowKind::Transfer { counterpart } if amount.is_negative() => Some(counterpart),
				FlowKind::Transfer { .. } => Some(bill.account.clone()),
				_ => None,
			})
			.collect();
		let repeats = veritas_rules::is_one_time(self.budget, &schedule.id) == Some(false);
		let goes_on = repeats && !schedule.completed;
		if goes_on {
			let is_ahead = dues.iter().any(|due| due.date > today);
			if into.is_empty() && amount.is_negative() && is_ahead {
				let names = payees
					.iter()
					.filter_map(|payee| self.kind_of(*payee, None).1);
				paid.outside.push(OutsideBill {
					schedule: schedule.id.clone(),
					account: bill.account.clone(),
					name: name.clone(),
					is_split: lines.is_some(),
					payees: names.map(|name| payee_key(&name)).collect(),
				});
			}
			paid.replaced.extend(into.iter().cloned());
		} else if repeats {
			for due in &dues {
				let parts = self.budget.bill_payments.values();
				let parts = parts.filter(|part| part.bill == schedule.id && part.date == due.date);
				let rows = parts.filter_map(|part| self.budget.transactions.get(&part.transaction));
				let first = rows.filter(|row| !row.tombstone).map(|row| row.date).min();
				let of = (schedule.id.clone(), due.date);
				paid.first_parts.insert(of, first.unwrap_or(due.date));
			}
		}
		if let Some(lines) = lines {
			in_lines.push(InLines {
				schedule: schedule.id.clone(),
				ledger,
				account: bill.account,
				amount,
				lines,
				goes_on,
				dues,
				name,
			});
			return Ok(Ok(()));
		}
		for into in into.iter().filter(|_| !goes_on) {
			for due in &dues {
				let to = (into, due.date, &schedule.id);
				paid.add_once(to, None, due.amount.checked_abs()?)?;
			}
		}
		for due in dues {
			result.flows.push(KnownFlow {
				date: due.date,
				account: bill.account.clone(),
				amount: due.amount,
				kind: kind.clone(),
				category: bill.category.clone(),
				schedule: Some(schedule.id.clone()),
				name: name.clone(),
				certainty: due.certainty,
				row: None,
			});
		}
		Ok(Ok(()))
	}

	/// The dates of bills with lines and of bills that pay a loan, in the order
	/// they come, so several bills on one loan share it as their posts do.
	/// `counted` are the loans whose own rows, ahead ones too, set what is paid.
	fn line_flows(
		&self,
		bills: Vec<InLines>,
		linked: &LinkedRows,
		today: CivilDate,
		coming: &mut ComingPayments,
		paid: &mut PaidBySchedule,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		for flow in &result.flows {
			let Some(bill) = &flow.schedule else { continue };
			coming.moved(bill, &flow.account, flow.date, flow.amount)?;
			if let FlowKind::Transfer { counterpart } = &flow.kind {
				coming.moved(bill, counterpart, flow.date, flow.amount.checked_neg()?)?;
			}
		}
		let mut dues = Vec::new();
		let mut unread = BTreeSet::new();
		let mut guessed = BTreeSet::new();
		let mut together: BTreeMap<AccountId, Vec<(usize, Inferred)>> = BTreeMap::new();
		let mut unknown_of = Vec::new();
		let mut repeated: BTreeMap<AccountId, BTreeSet<TransactionId>> = BTreeMap::new();
		for bill in &bills {
			unknown_of.push(coming.unknown(&bill.schedule, &bill.ledger, &bill.lines)?);
		}
		let alone = |bill: &InLines| bill.lines.len() == 1 && !bill.dues.is_empty();
		let estimated: BTreeSet<&AccountId> = bills
			.iter()
			.zip(&unknown_of)
			.filter(|(bill, _)| alone(bill))
			.flat_map(|(_, unknown)| unknown)
			.collect();
		for (at, (bill, unknown)) in bills.iter().zip(&unknown_of).enumerate() {
			let mut is_together = false;
			for line in &bill.lines {
				let Some(loan) = self.loan_paid(line, bill.amount, linked, today)? else {
					continue;
				};
				if bill.dues.is_empty() {
					continue;
				}
				if !self.has_owed(&loan) {
					let missed = Unforecast::loan(&loan, NEVER_OWED);
					if !result.unforecast.contains(&missed) {
						result.unforecast.push(missed);
					}
					if bill.goes_on {
						paid.counted.insert(loan.clone());
					}
					unread.insert((at, loan));
					continue;
				}
				let amount = bill.amount.checked_neg()?;
				let payments = self.payments_to(&loan)?;
				if !payments.iter().any(|paid| paid.date <= today) {
					if bill.goes_on || self.stored_payment(&loan).is_none() {
						paid.counted.insert(loan.clone());
					}
					self.never_paid(&loan, today, result)?;
					guessed.insert((at, loan));
					continue;
				}
				let found =
					self.loan_payment(&loan, bill.name.clone(), amount, today, &payments)?;
				if let Ok((payment, fees, ..)) = &found
					&& bill.goes_on
				{
					let payments = payments_like(payments, payment, fees);
					let lines = payments.iter().flat_map(|paid| &paid.lines);
					let lines = lines.filter(|line| line.is_interest_or_escrow());
					let rows = repeated.entry(loan.clone()).or_default();
					rows.extend(lines.map(|line| line.row.clone()));
				}
				if let Ok(found) = &found
					&& estimated.contains(&loan)
					&& alone(bill)
				{
					together.entry(loan).or_default().push((at, found.clone()));
					is_together = true;
					continue;
				}
				if bill.goes_on || self.stored_payment(&loan).is_none() {
					paid.counted.insert(loan.clone());
				}
				match found {
					Ok((_, not_repeated, _, _, _, zero_interest)) => {
						if !result.loans.contains(&loan) {
							result.loans.push(loan.clone());
							result.not_repeated.extend(not_repeated);
							if zero_interest {
								result.interest_assumed_zero.push(loan.clone());
							}
							if unknown.contains(&loan) {
								result.estimated_splits.push(loan);
							}
						}
					}
					Err(reason) => {
						let missed = Unforecast::schedule(&bill.schedule, &reason);
						result.unforecast.push(missed);
						unread.insert((at, loan));
					}
				}
			}
			if !is_together {
				dues.extend((0..bill.dues.len()).map(|due| (bill.dues[due].date, at, due)));
			}
		}
		for (loan, found) in together {
			let found = found.into_iter().map(|(at, found)| (&bills[at], found));
			self.estimated_loan(&loan, found.collect(), coming, paid, result)?;
		}
		dues.sort_unstable();
		while let Some(&(date, ..)) = dues.first() {
			let same_day = dues.partition_point(|due| due.0 == date);
			let first = if same_day > 1 {
				let same_day = dues[..same_day].iter();
				coming.first_of(same_day.map(|(_, at, _)| &bills[*at].schedule), date)
			} else {
				0
			};
			let (_, at, due) = dues.remove(first);
			let bill = &bills[at];
			let due = &bill.dues[due];
			let size = |amount: Money| Money::from_minor(amount.minor().saturating_abs());
			let split = coming.next(
				&bill.schedule,
				&bill.ledger,
				&bill.lines,
				Coming {
					date,
					left: size(due.amount),
					whole: size(bill.amount),
				},
			)?;
			let known = |line: &PaidLine| match &line.loan {
				Some(loan) => !unread.contains(&(at, loan.clone())),
				None => true,
			};
			for line in split.lines.into_iter().filter(known) {
				let amount = line.amount.minor() * bill.amount.minor().signum();
				let (kind, _) = self.kind_on(
					&bill.schedule,
					Money::from_minor(amount),
					line.payee.as_ref(),
					line.category.as_ref(),
				);
				let is_guess = |loan: &AccountId| guessed.contains(&(at, loan.clone()));
				let certainty = if line.loan.as_ref().is_some_and(is_guess) {
					Certainty::Estimate
				} else {
					due.certainty
				};
				let into = match (&line.loan, &kind) {
					(Some(loan), _) => Some(loan),
					(None, FlowKind::Transfer { counterpart }) if amount < 0 => Some(counterpart),
					(None, FlowKind::Transfer { .. }) => Some(&bill.account),
					_ => None,
				};
				if let Some(into) = into.filter(|_| !bill.goes_on) {
					paid.add_once((into, date, &bill.schedule), line.part, line.amount)?;
				}
				result.flows.push(KnownFlow {
					date,
					account: bill.account.clone(),
					amount: Money::from_minor(amount),
					kind,
					category: line.category,
					schedule: Some(bill.schedule.clone()),
					name: bill.name.clone(),
					certainty,
					row: None,
				});
			}
			result.shortfalls.extend(
				split
					.uncovered
					.into_iter()
					.filter(|(loan, _)| !unread.contains(&(at, loan.clone())))
					.map(|(loan, uncovered)| Shortfall {
						date,
						loan,
						uncovered,
					}),
			);
		}
		for (loan, rows) in repeated {
			if !result.shortfalls.iter().any(|short| short.loan == loan) {
				result.repeated.extend(rows);
			}
		}
		Ok(())
	}

	/// FC-2: a loan with a bill and no payment yet. Its interest comes from its
	/// rate and its escrow counts as 0.
	fn never_paid(
		&self,
		loan: &AccountId,
		today: CivilDate,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		if result.never_paid.contains(loan) {
			return Ok(());
		}
		let rate = RateHistory::of(self.budget, loan, 12)?.on(today);
		result.loans.push(loan.clone());
		if rate.is_none() {
			result.interest_assumed_zero.push(loan.clone());
		}
		if veritas_rules::takes_escrow(self.budget, loan) {
			result.no_escrow_known.push(loan.clone());
		}
		result.never_paid.push(loan.clone());
		Ok(())
	}

	/// The loan a bill's line pays.
	fn loan_paid(
		&self,
		line: &BillLine,
		amount: Money,
		linked: &LinkedRows,
		today: CivilDate,
	) -> Result<Option<AccountId>, CoreError> {
		if !amount.is_negative() {
			return Ok(None);
		}
		let (FlowKind::Transfer { counterpart }, _) = self.kind_of(line.payee.as_ref(), None)
		else {
			return Ok(None);
		};
		let splits = veritas_rules::splits_payments(self.budget, linked, &counterpart, today)?;
		Ok(splits.then_some(counterpart))
	}

	/// Whether any row, one ahead too, ever took a loan below 0.
	fn has_owed(&self, loan: &AccountId) -> bool {
		self.budget
			.transactions
			.values()
			.any(|row| !row.tombstone && row.account == *loan && row.amount.is_negative())
	}

	/// FC-2: the bills on a loan whose last payment's parts nothing recorded.
	/// They are read from the amounts, as one run against one balance.
	fn estimated_loan(
		&self,
		loan: &AccountId,
		bills: Vec<(&InLines, Inferred)>,
		coming: &mut ComingPayments,
		paid: &mut PaidBySchedule,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		let mut dues = Vec::new();
		for (at, (bill, (own, ..))) in bills.iter().enumerate() {
			for due in &bill.dues {
				let takes_charges = coming.takes_interest(loan, &bill.schedule, due.date)?;
				let of_loan = LoanDue {
					date: due.date,
					amount: due.amount.checked_neg()?,
					takes_charges,
					escrow: if takes_charges {
						own.escrow
					} else {
						Money::ZERO
					},
				};
				dues.push((of_loan, at, due.certainty));
			}
		}
		dues.sort_by_key(|(due, at, _)| (due.date, !due.takes_charges, *at));
		let charged = dues.iter().find(|(due, ..)| due.takes_charges);
		let Some((_, lead, _)) = charged.or(dues.first()) else {
			return Ok(());
		};
		let (payment, not_repeated, _, so_far, known, zero_interest) = &bills[*lead].1;
		let of_loan: Vec<LoanDue> = dues.iter().map(|(due, ..)| *due).collect();
		let all = match self.tracked_parts(payment, &bills, &dues, coming)? {
			Some(all) => all,
			None => payment.parts_after(&of_loan, so_far, &[])?,
		};
		for (at, parts) in all {
			let (due, of, certainty) = &dues[at];
			let (bill, (own, _, source, ..)) = &bills[*of];
			if parts.escrow > Money::ZERO
				&& let Some(source) = source
				&& !result.escrow_sources.contains(source)
			{
				result.escrow_sources.push(source.clone());
			}
			let payment = LoanPayment {
				from: bill.account.clone(),
				name: own.name.clone(),
				principal_category: own.principal_category.clone(),
				escrow_category: own.escrow_category.clone(),
				..payment.clone()
			};
			let mut split = LoanSplit::default();
			split.add(&payment, due.date, &parts);
			if !bill.goes_on {
				for (date, part, amount) in split.parts {
					paid.add_once((loan, date, &bill.schedule), part, amount)?;
				}
			}
			result
				.flows
				.extend(split.flows.into_iter().map(|flow| KnownFlow {
					schedule: Some(bill.schedule.clone()),
					certainty: if *known {
						*certainty
					} else {
						Certainty::Estimate
					},
					..flow
				}));
			result.shortfalls.extend(split.shortfalls);
		}
		result.loans.push(loan.clone());
		result.not_repeated.extend(not_repeated.iter().cloned());
		if !known {
			result.estimated_splits.push(loan.clone());
		}
		if *zero_interest {
			result.interest_assumed_zero.push(loan.clone());
		}
		Ok(())
	}

	/// The same for a loan whose interest is tracked, by its own method. `None`
	/// for any other loan.
	fn tracked_parts(
		&self,
		payment: &LoanPayment,
		bills: &[(&InLines, Inferred)],
		dues: &[(LoanDue, usize, Certainty)],
		coming: &mut ComingPayments,
	) -> Result<Option<Vec<(usize, Parts)>>, CoreError> {
		payment.check(dues.iter().map(|(due, ..)| due.amount))?;
		let mut all = Vec::new();
		for (at, (due, of, _)) in dues.iter().enumerate() {
			let bill = Some(&bills[*of].0.schedule);
			let Some(owing) = coming.owing(&payment.loan, bill, due.date)? else {
				return Ok(None);
			};
			if owing.owed == Money::ZERO {
				break;
			}
			let charges = (owing.interest, due.escrow);
			let parts = payment.pay((due.date, due.amount), charges, owing.owed)?;
			coming.paid(&payment.loan, bill, due.date, &parts.lines())?;
			all.push((at, parts));
		}
		Ok(Some(all))
	}

	/// [`Self::kind_of`] on a schedule. Money in with no category is
	/// income, unless its payments were spending coming back (FC-2).
	fn kind_on(
		&self,
		schedule: &ScheduleId,
		amount: Money,
		payee: Option<&PayeeId>,
		category: Option<&CategoryId>,
	) -> (FlowKind, Option<String>) {
		let (kind, name) = self.kind_of(payee, category);
		let is_deposit = kind == FlowKind::Expense
			&& category.is_none()
			&& amount > Money::ZERO
			&& veritas_rules::direction(self.budget, schedule) == veritas_rules::Direction::In
			&& !self.is_spending_back(schedule);
		if is_deposit {
			(FlowKind::Income, name)
		} else {
			(kind, name)
		}
	}

	/// How money to a payee moves net worth, and the payee's name.
	fn kind_of(
		&self,
		payee: Option<&PayeeId>,
		category: Option<&CategoryId>,
	) -> (FlowKind, Option<String>) {
		let resolved = payee
			.and_then(|payee| self.budget.resolve_payee(payee))
			.and_then(|payee| self.budget.payees.get(payee));
		let kind = match (
			resolved.and_then(|payee| payee.transfer_account.clone()),
			category,
		) {
			(Some(counterpart), _) => FlowKind::Transfer { counterpart },
			(None, Some(category))
				if self.budget.category_kind(category) == CategoryKind::Income =>
			{
				FlowKind::Income
			}
			(None, _) => FlowKind::Expense,
		};
		(kind, resolved.map(|payee| payee.name.clone()))
	}

	/// FC-2's payment split inferred from the payments to `loan` (DEBT-3): the
	/// paying account of its last regular payment, the principal category of the
	/// last regular one with principal, if any has, and the rest from the last
	/// with interest or escrow that paid it in full. `Err` says why it can't be
	/// inferred.
	fn loan_payment(
		&self,
		loan: &AccountId,
		name: String,
		payment: Money,
		today: CivilDate,
		payments: &[LoanPaid],
	) -> Result<Result<Inferred, String>, CoreError> {
		let latest_first = || payments.iter().rev().filter(|paid| paid.date <= today);
		let Some(latest) = latest_first().next() else {
			return Ok(Err(
				"no payment to this loan from a budget account is recorded yet, so we can't tell how its payments split"
					.to_owned(),
			));
		};
		let (mut whole, mut with_lines, mut regular, mut principal) = (None, None, None, None);
		for paid in latest_first() {
			let total = paid.total(|_| true)?;
			let has_lines = paid.may_carry();
			if has_lines || total == payment {
				regular.get_or_insert(paid);
				principal = principal.or(paid.row);
			}
			if has_lines {
				with_lines.get_or_insert(paid);
				if total >= payment {
					whole.get_or_insert(paid);
				}
			}
			if whole.is_some() && principal.is_some() {
				break;
			}
		}
		let last = whole.or(with_lines).unwrap_or(latest);
		let from = regular.unwrap_or(latest).from;
		let principal = principal.or_else(|| latest_first().find_map(|paid| paid.row));
		let found = self.read_payment(loan, name, payment, today, last)?;
		Ok(found.map(|found| {
			let payment = LoanPayment {
				unit: self.budget.format.smallest_unit(),
				from: from.clone(),
				principal_category: principal.and_then(|row| row.category.clone()),
				..found.0
			};
			(payment, found.1, found.2, found.3, found.4, found.5)
		}))
	}

	/// A loan's payment split the way `last` was.
	fn read_payment(
		&self,
		loan: &AccountId,
		name: String,
		payment: Money,
		today: CivilDate,
		last: &LoanPaid,
	) -> Result<Result<Inferred, String>, CoreError> {
		let rates = RateHistory::of(self.budget, loan, 12)?;
		let rate = rates.on(today);
		let parts: Vec<&ClassifiedRow> = match last.split {
			Some(parent) => {
				self.classification
					.rows()
					.iter()
					.filter(|row| {
						row.parent.as_ref() == Some(parent)
							&& is_other_line(row) && !self.shared_splits.is_anothers(&row.id, loan)
					})
					.collect()
			}
			None => Vec::new(),
		};
		let mapped = last
			.split
			.map(|parent| self.parts_for(parent, loan))
			.unwrap_or_default();
		// FC-2: a payment with no expense lines has nothing to identify, so
		// its split is known like a mapped one.
		if !mapped.is_empty() || parts.is_empty() {
			return self
				.mapped_payment(loan, name, payment, today, last, &parts, &mapped, rates)
				.map(Ok);
		}
		let order = |row: &&ClassifiedRow| self.category_order(row.category.as_ref());
		let by_order = |a: &&ClassifiedRow, b: &&ClassifiedRow| compare_order(&order(a), &order(b));
		let interest = match (parts.as_slice(), rate) {
			([], _) => None,
			([only], _) => Some(*only),
			(_, Some(rate)) => {
				let before = last
					.date
					.naive()
					.pred_opt()
					.map_or(last.date, CivilDate::from);
				let owed_then = balances(self.budget, &self.classification, before)?
					.get(loan)
					.copied()
					.unwrap_or(0);
				let estimate = round_half_up(
					i128::from(owed_then).abs() * i128::from(rate),
					1_200_000_000,
				);
				let distance =
					|row: &&ClassifiedRow| (i128::from(row.amount.minor()).abs() - estimate).abs();
				parts
					.iter()
					.min_by(|a, b| distance(a).cmp(&distance(b)).then_with(|| by_order(a, b)))
					.copied()
			}
			(_, None) => {
				return Ok(Err(
					"the last payment has several expense parts and no rate tells interest from escrow"
						.to_owned(),
				));
			}
		};
		// FL-5: of every part but the interest, the largest is the escrow,
		// whatever its category. Every other part is a fee and isn't repeated.
		let interest_category = interest.and_then(|row| row.category.clone());
		let others: Vec<&ClassifiedRow> = parts
			.iter()
			.copied()
			.filter(|row| interest.is_none_or(|interest| interest.id != row.id))
			.collect();
		let escrow = others.iter().copied().min_by(|a, b| {
			i128::from(b.amount.minor())
				.abs()
				.cmp(&i128::from(a.amount.minor()).abs())
				.then_with(|| by_order(a, b))
		});
		let escrow_source = match escrow {
			Some(row) => Some(EscrowSource {
				loan: loan.clone(),
				category: row.category.clone(),
				amount: row.amount.checked_neg()?,
				same_category_as_interest: row.category.is_some()
					&& row.category == interest_category,
			}),
			None => None,
		};
		let mut not_repeated: Vec<NotRepeated> = others
			.into_iter()
			.filter(|row| escrow.is_none_or(|escrow| escrow.id != row.id))
			.map(|row| {
				Ok(NotRepeated {
					loan: loan.clone(),
					category: row.category.clone(),
					amount: row.amount.checked_neg()?,
				})
			})
			.collect::<Result<_, CoreError>>()?;
		not_repeated.sort_by(|a, b| a.amount.cmp(&b.amount).reverse());
		let magnitude = |row: Option<&ClassifiedRow>| -> Result<Money, CoreError> {
			row.map_or(Ok(Money::ZERO), |row| row.amount.checked_neg())
		};
		let owed = balances(self.budget, &self.classification, today)?
			.get(loan)
			.copied()
			.unwrap_or(0);
		let so_far = self.months_so_far(loan, interest_category.as_ref(), today)?;
		Ok(Ok((
			LoanPayment {
				unit: self.budget.format.smallest_unit(),
				from: last.from.clone(),
				loan: loan.clone(),
				name,
				payment,
				rates,
				last_interest: magnitude(interest)?,
				escrow: magnitude(escrow)?,
				outstanding: Money::from_minor(owed).checked_neg()?,
				interest_category,
				escrow_category: escrow.and_then(|row| row.category.clone()),
				principal_category: last.row.and_then(|row| row.category.clone()),
			},
			not_repeated,
			escrow_source,
			so_far,
			false,
			false,
		)))
	}

	/// FC-2 case 1: the last payment's parts as D76 recorded them. Interest
	/// and escrow are the mapped lines (interest's amount is used only with
	/// no rate), mapped fees and any line with no mapping row are listed and
	/// not repeated, and the split is known.
	#[allow(clippy::too_many_arguments)]
	fn mapped_payment(
		&self,
		loan: &AccountId,
		name: String,
		payment: Money,
		today: CivilDate,
		last: &LoanPaid,
		parts: &[&ClassifiedRow],
		mapped: &[(LoanPart, &Transaction)],
		rates: RateHistory,
	) -> Result<Inferred, CoreError> {
		let line = |wanted: LoanPart| {
			mapped
				.iter()
				.find(|(part, _)| *part == wanted)
				.and_then(|(_, line)| parts.iter().copied().find(|row| row.id == line.id))
		};
		let (interest, escrow) = (line(LoanPart::Interest), line(LoanPart::Escrow));
		let used = |row: &ClassifiedRow| {
			[interest, escrow]
				.iter()
				.flatten()
				.any(|kept| kept.id == row.id)
		};
		let mut not_repeated: Vec<NotRepeated> = parts
			.iter()
			.filter(|row| !used(row))
			.map(|row| {
				Ok(NotRepeated {
					loan: loan.clone(),
					category: row.category.clone(),
					amount: row.amount.checked_neg()?,
				})
			})
			.collect::<Result<_, CoreError>>()?;
		not_repeated.sort_by(|a, b| a.amount.cmp(&b.amount).reverse());
		let magnitude = |row: Option<&ClassifiedRow>| -> Result<Money, CoreError> {
			row.map_or(Ok(Money::ZERO), |row| row.amount.checked_neg())
		};
		let interest_category = interest.and_then(|row| row.category.clone());
		let no_rate = rates.on(today).is_none();
		let owed = balances(self.budget, &self.classification, today)?
			.get(loan)
			.copied()
			.unwrap_or(0);
		let so_far = self.months_so_far(loan, interest_category.as_ref(), today)?;
		Ok((
			LoanPayment {
				unit: self.budget.format.smallest_unit(),
				from: last.from.clone(),
				loan: loan.clone(),
				name,
				payment,
				rates,
				last_interest: magnitude(interest)?,
				escrow: magnitude(escrow)?,
				outstanding: Money::from_minor(owed).checked_neg()?,
				interest_category,
				escrow_category: escrow.and_then(|row| row.category.clone()),
				principal_category: last.row.and_then(|row| row.category.clone()),
			},
			not_repeated,
			None,
			so_far,
			true,
			interest.is_none() && no_rate,
		))
	}

	/// The budget screen's order of a category: group, then category, then id.
	fn category_order(&self, category: Option<&CategoryId>) -> (f64, f64, Option<CategoryId>) {
		let found = category.and_then(|id| self.budget.categories.get(id));
		let group = found.and_then(|found| self.budget.category_groups.get(&found.group));
		(
			group.map_or(f64::MAX, |group| group.sort_order),
			found.map_or(f64::MAX, |found| found.sort_order),
			category.cloned(),
		)
	}

	/// FC-2's months with payments to `loan` already in them, this month's and
	/// any entered ahead, so no month's interest is booked twice.
	fn months_so_far(
		&self,
		loan: &AccountId,
		interest_category: Option<&CategoryId>,
		today: CivilDate,
	) -> Result<Vec<MonthSoFar>, CoreError> {
		let this_month = today.year_month();
		let paid = self
			.classification
			.within(Period::new(this_month.first_day(), today)?);
		let mut months = Vec::new();
		months.extend(self.month_so_far(loan, interest_category, this_month, paid, false)?);
		let ahead = &self.classification.rows()[self.classification.through(today).len()..];
		for rows in ahead.chunk_by(|a, b| a.date.year_month() == b.date.year_month()) {
			let month = rows[0].date.year_month();
			months.extend(self.month_so_far(loan, interest_category, month, rows, true)?);
		}
		Ok(months)
	}

	fn month_so_far(
		&self,
		loan: &AccountId,
		interest_category: Option<&CategoryId>,
		month: YearMonth,
		rows: &[ClassifiedRow],
		is_ahead: bool,
	) -> Result<Option<MonthSoFar>, CoreError> {
		let payments: Vec<&ClassifiedRow> = rows
			.iter()
			.filter(|row| pays_into(row) == Some(loan) && (!is_ahead || self.bill_rows.has(row)))
			.collect();
		if payments.is_empty() {
			return Ok(None);
		}
		let principal = Money::checked_sum(payments.iter().map(|row| row.amount))?.checked_neg()?;
		let interest = Money::checked_sum(
			rows.iter()
				.filter(|row| {
					is_other_line(row)
						&& row.category.as_ref() == interest_category
						&& !self.shared_splits.is_anothers(&row.id, loan)
						&& payments.iter().any(|payment| payment.parent == row.parent)
				})
				.map(|row| row.amount),
		)?
		.checked_neg()?;
		Ok(Some(MonthSoFar {
			month,
			interest,
			principal,
			is_ahead,
		}))
	}

	/// The recorded parts of a payment that are for one loan (D76).
	fn parts_for(
		&self,
		payment: &TransactionId,
		loan: &AccountId,
	) -> Vec<(LoanPart, &Transaction)> {
		let mut parts = self.budget.loan_payment_parts_for(payment, loan);
		parts.retain(|(_, line)| !self.shared_splits.is_anothers(&line.id, loan));
		parts
	}

	/// Every payment to a loan in the register, future ones too, oldest first.
	/// One with no principal is only known by the parts it is mapped to.
	fn payments_to(&self, loan: &AccountId) -> Result<Vec<LoanPaid<'_>>, CoreError> {
		let rows = self.classification.rows();
		let mut found: BTreeMap<&TransactionId, LoanPaid> = BTreeMap::new();
		for row in rows {
			if pays_into(row) == Some(loan) {
				let id = row.parent.as_ref().unwrap_or(&row.id);
				let paid = found.entry(id).or_insert(LoanPaid::on(
					row.date,
					&row.account,
					row.parent.as_ref(),
				));
				paid.principal = paid.principal.checked_sub(row.amount)?;
				paid.row = Some(row);
			}
		}
		for part in self.budget.loan_payment_parts.values() {
			if part.loan.as_ref() == Some(loan)
				&& let Some(payment) = self.budget.transactions.get(&part.payment)
			{
				let paid = LoanPaid::on(payment.date, &payment.account, Some(&part.payment));
				found.entry(&part.payment).or_insert(paid);
			}
		}
		for row in rows {
			if let Some(paid) = row.parent.as_ref().and_then(|id| found.get_mut(id))
				&& is_other_line(row)
				&& !self.shared_splits.is_anothers(&row.id, loan)
			{
				paid.lines.push(LoanLine {
					row: &row.id,
					part: None,
					category: row.category.as_ref(),
					amount: row.amount,
				});
			}
		}
		for (id, paid) in &mut found {
			let mapped = self.parts_for(id, loan);
			if !mapped.is_empty() {
				let lines = mapped.into_iter();
				paid.lines = lines
					.map(|(part, row)| LoanLine {
						row: &row.id,
						part: Some(part),
						category: row.category.as_ref(),
						amount: row.amount,
					})
					.collect();
			} else if paid.row.is_none() {
				paid.lines.clear();
			}
		}
		let mut payments: Vec<LoanPaid> = found.into_values().collect();
		payments.retain(|paid| paid.row.is_some() || paid.carries());
		payments.sort_by_key(|paid| paid.date);
		Ok(payments)
	}

	fn bill_of(&self, payment: &LoanPaid) -> Option<&ScheduleId> {
		let bill = payment.row.and_then(|row| self.bill_rows.bill(row));
		bill.or_else(|| self.bill_rows.of(payment.split?))
	}

	/// FC-2, A payment already in the month: the payments into a loan that carry
	/// its interest or escrow, or are exactly its stored payment. One a one-time
	/// schedule makes has to be exactly that. One entered ahead is only here when
	/// [`Self::entered_ahead`] forecasts it.
	fn regular_payments(
		&self,
		payment: &LoanPayment,
		payments: &[LoanPaid],
		once: &[(CivilDate, OncePaid)],
		day: u8,
		today: CivilDate,
	) -> Result<Vec<RegularPayment>, CoreError> {
		let loan = &payment.loan;
		let is_tracked = self.budget.tracked_interest(loan).is_some();
		let mut all: Vec<(CivilDate, OncePaid, (bool, bool))> = Vec::new();
		for found in payments {
			let bill = self.bill_of(found);
			if found.date > today && !is_tracked && bill.is_none() {
				continue;
			}
			let of = OncePaid {
				amount: found.total(|part| part.is_some())?,
				interest: found.of(LoanPart::Interest)?,
				escrow: found.of(LoanPart::Escrow)?,
				principal: found.principal,
				first_part: None,
			};
			let is_once = bill
				.is_some_and(|bill| veritas_rules::is_one_time(self.budget, bill) == Some(true));
			all.push((found.date, of, (found.carries(), is_once)));
		}
		all.extend(once.iter().map(|(date, of)| {
			let carries = of.interest > Money::ZERO || of.escrow > Money::ZERO;
			let is_rest = of.first_part.is_some();
			(*date, *of, (carries || is_rest, !is_rest))
		}));
		all.sort_by_key(|(date, of, _)| of.first_part.unwrap_or(*date));
		let mut regular: Vec<RegularPayment> = Vec::new();
		let mut paid: BTreeMap<YearMonth, Money> = BTreeMap::new();
		for (date, of, (carries, is_once)) in all {
			let OncePaid {
				amount,
				interest,
				escrow,
				principal,
				first_part,
			} = of;
			if amount != payment.payment {
				if !carries {
					continue;
				}
				if is_once {
					regular.push(RegularPayment {
						month: date.year_month(),
						date,
						amount: Money::ZERO,
						interest,
						escrow,
						principal,
					});
					continue;
				}
			}
			let paid_on = first_part.unwrap_or(date);
			let mut last = paid_on.year_month();
			if due_in(last, day) > paid_on {
				last = last.offset(-1)?;
			}
			let next = last.offset(1)?;
			let days = |from: CivilDate, to: CivilDate| (to.naive() - from.naive()).num_days();
			let is_full = paid.get(&last).is_some_and(|paid| *paid >= payment.payment);
			let is_recent = days(due_in(last, day), paid_on) <= LATE_DAYS;
			let is_early = days(paid_on, due_in(next, day)) <= EARLY_DAYS;
			let month = if is_full || (is_early && !is_recent) {
				next
			} else {
				last
			};
			let of_month = paid.entry(month).or_insert(Money::ZERO);
			*of_month = of_month.checked_add(amount)?;
			regular.push(RegularPayment {
				month,
				date,
				amount,
				interest,
				escrow,
				principal,
			});
		}
		Ok(regular)
	}

	/// FC-2's payments entered ahead: a bill's, and any other that moves a loan
	/// with tracked interest or one of the `counted` ones. Today's balances stop
	/// before them, and nothing else counts them.
	fn entered_ahead(
		&self,
		today: CivilDate,
		through: CivilDate,
		counted: &BTreeSet<AccountId>,
	) -> Result<Vec<KnownFlow>, CoreError> {
		let all = self.classification.rows();
		let paid = self.classification.through(today).len();
		let ahead = &all[paid..self.classification.through(through).len().max(paid)];
		let by_id: BTreeMap<_, _> = ahead.iter().map(|row| (&row.id, row)).collect();
		let is_counted = |account: &AccountId| {
			let settings = self.budget.tracked_interest(account);
			counted.contains(account)
				|| settings.is_some_and(|settings| settings.loan_method().is_some())
		};
		let moves_a_loan = |row: &ClassifiedRow| {
			is_counted(&row.account) || row.transfer_account.as_ref().is_some_and(is_counted)
		};
		let parts = self.budget.loan_payment_parts.values();
		let mapped =
			parts.filter(|part| !part.tombstone && part.loan.as_ref().is_some_and(is_counted));
		let loan_splits: BTreeSet<_> = ahead
			.iter()
			.filter(|row| moves_a_loan(row))
			.filter_map(|row| row.parent.as_ref())
			.chain(mapped.map(|part| &part.payment))
			.collect();
		let counts = |row: &ClassifiedRow| {
			let parent = row.parent.as_ref();
			self.bill_rows.has(row)
				|| moves_a_loan(row)
				|| parent.is_some_and(|parent| loan_splits.contains(parent))
		};
		let mut flows = Vec::new();
		for row in ahead {
			let other = row.partner.as_ref().and_then(|partner| {
				let found = by_id.get(&partner.id).copied();
				found.or_else(|| all[..paid].iter().find(|row| row.id == partner.id))
			});
			if !counts(row) && !other.is_some_and(counts) {
				continue;
			}
			let bill = self.bill_rows.bill(row);
			let bill = bill.or_else(|| self.bill_rows.bill(other?));
			let pair = other.filter(|other| {
				other.date == row.date && row.amount.checked_neg().ok() == Some(other.amount)
			});
			let bills_side = |row: &ClassifiedRow| {
				let is_payment = self.budget.bill_payments.contains_key(&row.id);
				(row.is_primary(), is_payment, row.amount.is_negative())
			};
			if pair.is_some_and(|other| bills_side(other) > bills_side(row)) {
				continue;
			}
			let kind = match (pair, &row.category) {
				(Some(other), _) => FlowKind::Transfer {
					counterpart: other.account.clone(),
				},
				(None, Some(category))
					if self.budget.category_kind(category) == CategoryKind::Income =>
				{
					FlowKind::Income
				}
				(None, _) => FlowKind::Expense,
			};
			let named = bill.and_then(|bill| self.budget.schedules.get(bill));
			let payee = self.budget.transactions.get(&row.id);
			let payee = payee.and_then(|row| self.kind_of(row.payee.as_ref(), None).1);
			flows.push(KnownFlow {
				date: row.date,
				account: row.account.clone(),
				amount: row.amount,
				kind,
				category: row.category.clone(),
				schedule: bill.cloned(),
				name: named
					.and_then(|bill| bill.name.clone())
					.or(payee)
					.unwrap_or_default(),
				certainty: Certainty::Exact,
				row: Some(row.id.clone()),
			});
		}
		Ok(flows)
	}

	fn stored_payment(&self, loan: &AccountId) -> Option<(Money, u8)> {
		let meta = self.budget.account_meta.get(loan)?;
		meta.loan_payment.zip(meta.loan_payment_day)
	}

	/// FC-2 loan payments for loans with a payment amount and day in their
	/// metadata and no repeating schedule paying them, from the last payment's
	/// account.
	fn loan_flows(
		&self,
		today: CivilDate,
		through: CivilDate,
		paid: &PaidBySchedule,
		coming: &mut ComingPayments,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		let mut booked = Vec::new();
		for loan in self.budget.account_meta.keys() {
			let Some((payment, day)) = self.stored_payment(loan) else {
				continue;
			};
			let off_budget = self
				.budget
				.accounts
				.get(loan)
				.is_some_and(|account| account.off_budget);
			if !off_budget
				|| !veritas_reports::placement(self.budget, loan, Money::ZERO).liability
				|| paid.replaced.contains(loan)
			{
				continue;
			}
			let name = self
				.budget
				.accounts
				.get(loan)
				.map(|account| account.name.clone())
				.unwrap_or_default();
			let payments = self.payments_to(loan)?;
			let (loan_payment, not_repeated, escrow_source, so_far, known, zero_interest) =
				match self.loan_payment(loan, name, payment, today, &payments)? {
					Ok(found) => found,
					Err(reason) => {
						result.unforecast.push(Unforecast::loan(loan, &reason));
						continue;
					}
				};
			let mut dates = Vec::new();
			let mut month = today.year_month();
			while month <= through.year_month() {
				let date = due_in(month, day);
				if today < date && date <= through {
					dates.push((date, payment));
				}
				month = month.offset(1)?;
			}
			let paid_by: BTreeSet<_> = payments
				.iter()
				.filter_map(|paid| self.bill_of(paid))
				.collect();
			let payments = payments_like(payments, &loan_payment, &not_repeated);
			let lines = payments.iter().flat_map(|paid| &paid.lines);
			let repeated = lines.filter(|line| line.is_interest_or_escrow());
			result
				.repeated
				.extend(repeated.map(|line| line.row.clone()));
			let once = paid.once_to(loan);
			let so_far = with_once(so_far, &once)?;
			let regular = self.regular_payments(&loan_payment, &payments, &once, day, today)?;
			let split = loan_split(&loan_payment, &dates, (&so_far, &regular), coming)?;
			if !split.flows.is_empty() {
				let twice = self.may_be_its_payment(loan, &paid.outside, &paid_by);
				result.counted_twice.extend(twice);
				if self.is_owed(loan, today)? {
					let regular =
						self.regular_payments(&loan_payment, &payments, &[], day, today)?;
					let regular = regular.iter().filter(|paid| paid.amount != Money::ZERO);
					booked.push(Lent::new(
						self.budget,
						loan,
						(payment, day),
						&recorded(&payments)?,
						regular.map(|paid| paid.month),
					)?);
				}
			}
			if !result.loans.contains(loan) {
				result.loans.push(loan.clone());
				result.not_repeated.extend(not_repeated);
				if zero_interest {
					result.interest_assumed_zero.push(loan.clone());
				}
			}
			let pays_escrow = split
				.parts
				.iter()
				.any(|(_, part, amount)| *part == Some(LoanPart::Escrow) && *amount > Money::ZERO);
			if pays_escrow && !result.escrow_sources.iter().any(|of| of.loan == *loan) {
				result.escrow_sources.extend(escrow_source);
			}
			if known {
				result.flows.extend(split.flows);
			} else {
				if !result.estimated_splits.contains(loan) {
					result.estimated_splits.push(loan.clone());
				}
				result
					.flows
					.extend(split.flows.into_iter().map(|flow| KnownFlow {
						certainty: Certainty::Estimate,
						..flow
					}));
			}
			result.shortfalls.extend(split.shortfalls);
		}
		let rivals = |booked: &BTreeSet<&AccountId>| self.rivals(booked, today);
		let rows = self.lender_rows(booked, rivals, today)?;
		result.repeated.extend(rows);
		Ok(())
	}

	fn is_owed(&self, loan: &AccountId, today: CivilDate) -> Result<bool, CoreError> {
		let account = self.budget.accounts.get(loan);
		Ok(account.is_some_and(|loan| !loan.closed)
			&& self.linked.balance_on(loan, today)?.is_negative())
	}

	/// LR-5: the other loans a row to a lender may be for.
	fn rivals(
		&self,
		booked: &BTreeSet<&AccountId>,
		today: CivilDate,
	) -> Result<Vec<Lent<'_>>, CoreError> {
		let mut rivals = Vec::new();
		for loan in loans_on(self.budget, &self.linked, today)? {
			if booked.contains(loan) || !self.is_owed(loan, today)? {
				continue;
			}
			let payments = recorded(&self.payments_to(loan)?)?;
			if let Some(latest) = payments.iter().rev().find(|paid| paid.date <= today) {
				rivals.push(Lent::rival(self.budget, loan, latest.total, &payments)?);
			}
		}
		Ok(rivals)
	}

	/// FC-2, Double counting: the bills that look like `loan`'s own payment. One
	/// of its payments went into the loan, or it pays the loan's lender by name.
	fn may_be_its_payment(
		&self,
		loan: &AccountId,
		bills: &[OutsideBill],
		paid_by: &BTreeSet<&ScheduleId>,
	) -> Vec<LoanCountedTwice> {
		let meta = self.budget.account_meta.get(loan);
		let lender = meta.and_then(|meta| meta.lender.as_deref()).map(payee_key);
		let lender = lender.filter(|lender| !lender.is_empty());
		let pays_it = |bill: &&OutsideBill| {
			let is_lender = |lender| bill.payees.contains(lender);
			bill.account != *loan
				&& (paid_by.contains(&bill.schedule) || lender.as_ref().is_some_and(is_lender))
		};
		let found = bills.iter().filter(pays_it).map(|bill| LoanCountedTwice {
			loan: loan.clone(),
			bill: bill.schedule.clone(),
			bill_name: bill.name.clone(),
			is_split: bill.is_split,
		});
		found.collect()
	}

	/// FC-2: loans with payments of late and nothing that says what comes next.
	fn paid_by_hand(
		&self,
		today: CivilDate,
		paid: &PaidBySchedule,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		let current = today.year_month();
		let first = current.offset(-WINDOW)?.first_day();
		let recent = Period::new(first, Period::month(current).last())?;
		let rows = self.classification.within(recent);
		let paid_lately: BTreeSet<_> = rows.iter().filter_map(pays_into).collect();
		for loan in paid_lately {
			let is_open = self
				.budget
				.accounts
				.get(loan)
				.is_some_and(|loan| !loan.closed);
			if is_open
				&& self.stored_payment(loan).is_none()
				&& !paid.replaced.contains(loan)
				&& veritas_rules::splits_payments(self.budget, &self.linked, loan, today)?
				&& self.linked.balance_on(loan, today)?.is_negative()
			{
				let reason = "no repeating bill pays it. If a bill pays its lender, open that bill and set Pay to this loan. If not, add a payment amount and day in Loan Details";
				result.unforecast.push(Unforecast::loan(loan, reason));
			}
		}
		Ok(())
	}

	/// INT-12: the interest a loan's balance takes while it is added there. No
	/// cash moves, but the debt grows. What nothing has added yet counts now.
	fn added_interest(
		&self,
		today: CivilDate,
		through: CivilDate,
		coming: &mut ComingPayments,
		result: &mut ScheduledFlows,
	) -> Result<(), CoreError> {
		for (loan, date, amount) in coming.added(through)? {
			let name = self.budget.accounts.get(&loan);
			result.flows.push(KnownFlow {
				date: date.max(today),
				amount: amount.checked_neg()?,
				kind: FlowKind::Expense,
				category: None,
				schedule: None,
				name: name.map(|loan| loan.name.clone()).unwrap_or_default(),
				certainty: Certainty::Estimate,
				account: loan,
				row: None,
			});
		}
		Ok(())
	}
}

fn recorded<'a>(payments: &[LoanPaid<'a>]) -> Result<Vec<Recorded<'a>>, CoreError> {
	let recorded = payments.iter().filter_map(|paid| {
		let row = paid.split.or(paid.row.map(|row| &row.id))?;
		Some(paid.total(|_| true).map(|total| Recorded {
			row,
			date: paid.date,
			from: paid.from,
			total,
		}))
	});
	recorded.collect()
}

/// `so_far` with the payments schedules make once. One with no principal is only
/// counted by [`Forecaster::regular_payments`].
fn with_once(
	mut so_far: Vec<MonthSoFar>,
	once: &[(CivilDate, OncePaid)],
) -> Result<Vec<MonthSoFar>, CoreError> {
	for (date, paid) in once {
		if paid.principal == Money::ZERO {
			continue;
		}
		let month = date.year_month();
		let ahead = |of: &&mut MonthSoFar| of.is_ahead && of.month == month;
		if let Some(of) = so_far.iter_mut().find(ahead) {
			of.interest = of.interest.checked_add(paid.interest)?;
			of.principal = of.principal.checked_add(paid.principal)?;
		} else {
			so_far.push(MonthSoFar {
				month,
				interest: paid.interest,
				principal: paid.principal,
				is_ahead: true,
			});
		}
	}
	Ok(so_far)
}

/// `payments` with the part of each line nothing mapped read from its category,
/// as `payment` repeats it.
fn payments_like<'a>(
	mut payments: Vec<LoanPaid<'a>>,
	payment: &LoanPayment,
	fees: &[NotRepeated],
) -> Vec<LoanPaid<'a>> {
	let part = |category: Option<&CategoryId>| {
		let is = |of: Option<&CategoryId>| of.is_some() && category == of;
		if is(payment.interest_category.as_ref()) {
			Some(LoanPart::Interest)
		} else if is(payment.escrow_category.as_ref()) {
			Some(LoanPart::Escrow)
		} else {
			let mut fees = fees.iter().map(|fee| fee.category.as_ref());
			fees.any(is).then_some(LoanPart::Fees)
		}
	};
	for line in payments.iter_mut().flat_map(|paid| &mut paid.lines) {
		line.part = line.part.or_else(|| part(line.category));
	}
	payments
}

/// Its part is only known when it was mapped, or by its category.
struct LoanLine<'a> {
	row: &'a TransactionId,
	part: Option<LoanPart>,
	category: Option<&'a CategoryId>,
	amount: Money,
}

impl LoanLine<'_> {
	fn is_interest_or_escrow(&self) -> bool {
		matches!(self.part, Some(LoanPart::Interest | LoanPart::Escrow))
	}
}

/// One payment to a loan as the register has it.
struct LoanPaid<'a> {
	date: CivilDate,
	from: &'a AccountId,
	/// The split its parts are lines of.
	split: Option<&'a TransactionId>,
	/// The row that pays its principal.
	row: Option<&'a ClassifiedRow>,
	principal: Money,
	lines: Vec<LoanLine<'a>>,
}

impl<'a> LoanPaid<'a> {
	fn on(date: CivilDate, from: &'a AccountId, split: Option<&'a TransactionId>) -> Self {
		LoanPaid {
			date,
			from,
			split,
			row: None,
			principal: Money::ZERO,
			lines: Vec::new(),
		}
	}

	fn carries(&self) -> bool {
		self.lines.iter().any(LoanLine::is_interest_or_escrow)
	}

	/// As [`Self::carries`], where a line nothing mapped may be either.
	fn may_carry(&self) -> bool {
		let mut lines = self.lines.iter();
		lines.any(|line| line.part.is_none() || line.is_interest_or_escrow())
	}

	/// Its principal and the lines `counts` takes.
	fn total(&self, counts: impl Fn(Option<LoanPart>) -> bool) -> Result<Money, CoreError> {
		let lines = self.lines.iter().filter(|line| counts(line.part));
		let lines = Money::checked_sum(lines.map(|line| line.amount))?;
		self.principal.checked_sub(lines)
	}

	fn of(&self, wanted: LoanPart) -> Result<Money, CoreError> {
		let lines = self.lines.iter().filter(|line| line.part == Some(wanted));
		Money::checked_sum(lines.map(|line| line.amount))?.checked_neg()
	}
}

/// FC-2: how long after a due date a payment is for it before the next one can
/// take it.
const LATE_DAYS: i64 = 15;
/// FC-2: how long before a due date a payment is for it though the last one
/// isn't paid in full.
const EARLY_DAYS: i64 = 7;

/// The day in `month` a stored payment is due.
pub(crate) fn due_in(month: YearMonth, day: u8) -> CivilDate {
	CivilDate::new(month.year(), month.month(), u32::from(day))
		.unwrap_or(Period::month(month).last())
}

/// Divides a loan's stored payments, by its own method when its interest is
/// tracked. One that isn't being paid has none.
fn loan_split(
	payment: &LoanPayment,
	dues: &[(CivilDate, Money)],
	(so_far, regular): (&[MonthSoFar], &[RegularPayment]),
	coming: &mut ComingPayments,
) -> Result<LoanSplit, CoreError> {
	payment.check(dues.iter().map(|(_, amount)| *amount))?;
	let mut split = LoanSplit::default();
	for (date, amount) in dues {
		let Some(owing) = coming.owing(&payment.loan, None, *date)? else {
			return payment.split_after(dues, so_far, regular);
		};
		let (mut owed, mut interest) = (owing.owed, owing.interest);
		let mut settled_later = false;
		if owing.not_paying {
			continue;
		}
		let month = date.year_month();
		let mut last = Period::month(month).last();
		for later in regular {
			if later.month == month && later.date > *date {
				interest = less(interest, later.interest);
				settled_later |= later.interest > Money::ZERO;
				last = last.max(later.date);
			}
		}
		if let Some(then) = coming.owing(&payment.loan, None, last)? {
			owed = owed.min(then.owed);
		}
		let is_paid_off = owed == Money::ZERO;
		owed = owed.min(coming.owed_at_end(&payment.loan)?);
		let due = if is_paid_off {
			(interest > Money::ZERO).then_some((*amount, Money::ZERO))
		} else {
			left_to_pay(regular, *date, (*amount, payment.escrow))
		};
		let Some((amount, escrow)) = due else {
			continue;
		};
		let parts = payment.pay((*date, amount), (interest, escrow), owed)?;
		if settled_later {
			coming.principal_paid(&payment.loan, *date, parts.principal)?;
		} else {
			coming.paid(&payment.loan, None, *date, &parts.lines())?;
		}
		split.add(payment, *date, &parts);
	}
	Ok(split)
}
