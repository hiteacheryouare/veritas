//! What a bill payment is made of (docs/finance/loans.md LN-3, LN-16): the
//! bill's lines, and for each one that pays a loan its interest, escrow and
//! principal. Posting, Mark Paid and the forecast all divide money here.

mod facts;
mod prefill;

use std::collections::{BTreeMap, BTreeSet};

use chrono::NaiveDate;
use veritas_domain::{
	AccountId, AccountKind, AccountLabel, BudgetData, CategoryId, CategoryKind, CivilDate,
	CoreError, LoanPart, LoanPaymentPart, Money, Payee, PayeeId, RateHistory, Schedule, ScheduleId,
	SmallestUnit, SplitRole, Transaction, TransactionId, YearMonth, day_after, day_before,
	interest_day_from, interest_day_until, month_interest, placement,
};

use crate::action::RuleTransaction;
use crate::bill::read_bill;
use crate::bills_page::{live, on_budget, owner};
use crate::condition::DateValue;
use crate::interest::{BillDate, LoanInterest, LoanPayment, LoanRow, NoPrefill};
use crate::is_adjustment;
use crate::ledger::{Ledger, Terms, due_dates, usual_most, usual_terms};
use crate::lines::{BillLine, Division, bill_lines};
use crate::linked::LinkedRows;
use crate::posting::{facts, is_one_time, schedule_parts};
use crate::run::PayeeDirectory;
use crate::schedule::{before_weekend_move, next_date_after};
use crate::sides::{Joins, Sides, nearness, principal_line, unjoined};

pub use facts::{LoanBill, LoanDay, LoanFacts, WholePayment};
pub use prefill::{CountedTwice, Prefill, PrefillFor};

/// No balance at a rate up to 1,000% is too large to hold.
fn one_month(base: Money, rate_e8: i64, unit: SmallestUnit) -> Money {
	month_interest(base, rate_e8, unit).unwrap_or(Money::from_minor(i64::MAX))
}

pub(crate) fn less(a: Money, b: Money) -> Money {
	Money::from_minor(a.minor().saturating_sub(b.minor()).max(0))
}

pub(crate) fn more(a: Money, b: Money) -> Money {
	Money::from_minor(a.minor().saturating_add(b.minor()))
}

fn sum(amounts: impl Iterator<Item = Money>) -> Money {
	amounts.fold(Money::ZERO, more)
}

pub(crate) fn transfer_to<'a>(
	budget: &'a BudgetData,
	payee: Option<&PayeeId>,
) -> Option<&'a AccountId> {
	let payee = budget.resolve_payee(payee?).or(payee)?;
	budget.payees.get(payee)?.transfer_account.as_ref()
}

/// A split's lines in the order they are listed.
pub(crate) fn children<'a>(linked: &LinkedRows<'a>, row: &Transaction) -> Vec<&'a Transaction> {
	if row.split != SplitRole::Parent {
		return Vec::new();
	}
	let mut found = linked.lines_of(&row.id).to_vec();
	found.sort_by(|a, b| {
		b.sort_order
			.total_cmp(&a.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	found
}

/// The loan a split line's money went to, as a transfer or as a recorded part.
pub(crate) fn loan_of(budget: &BudgetData, line: &Transaction) -> Option<AccountId> {
	if let Some(account) = transfer_to(budget, line.payee.as_ref()) {
		return Some(account.clone());
	}
	budget
		.loan_payment_parts
		.values()
		.find(|part| part.line == line.id && !part.tombstone)
		.and_then(|part| part.loan.clone())
}

/// Whether a payment to `account` pays a debt: off budget, and a liability by
/// ST-9.1, or known as a loan by its label or by what was paid to it, so a loan
/// paid down to 0 is still one.
pub fn is_loan(
	budget: &BudgetData,
	linked: &LinkedRows,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let Some(found) = budget
		.accounts
		.get(account)
		.filter(|found| found.off_budget && !found.tombstone)
	else {
		return Ok(false);
	};
	if known_asset(budget, account) {
		return Ok(false);
	}
	let paid = || {
		budget
			.loan_payment_parts
			.values()
			.any(|part| !part.tombstone && part.loan.as_ref() == Some(account))
	};
	Ok(
		label(budget, account).map(AccountLabel::kind) == Some(AccountKind::Liability)
			|| placement(budget, account, linked.balance_on(&found.id, today)?).liability
			|| paid(),
	)
}

fn label(budget: &BudgetData, account: &AccountId) -> Option<AccountLabel> {
	let stored = budget.account_meta.get(account)?.label.as_deref()?;
	AccountLabel::from_code(stored)
}

/// What the person said the account is wins over anything paid to it.
fn known_asset(budget: &BudgetData, account: &AccountId) -> bool {
	let pinned = budget.account_meta.get(account).and_then(|meta| meta.kind);
	pinned.or_else(|| label(budget, account).map(AccountLabel::kind)) == Some(AccountKind::Asset)
}

/// Whether money paid to `account` is split into interest, escrow and
/// principal. A credit card's payment is one whole transfer.
pub fn splits_payments(
	budget: &BudgetData,
	linked: &LinkedRows,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	Ok(label(budget, account) != Some(AccountLabel::CreditCard)
		&& is_loan(budget, linked, account, today)?)
}

/// Whether the bill takes money out of the budget, so its lines can pay a loan.
/// Money coming in from one is borrowed.
pub(crate) fn pays_out(budget: &BudgetData, id: &ScheduleId) -> bool {
	schedule_parts(budget, id).is_some_and(|(_, account, amount)| {
		amount.unwrap_or(0) < 0 && on_budget(budget, account.as_ref())
	})
}

/// The account a repeating move is kept on when that is the one it pays into,
/// and the budget account it takes the money from.
pub fn kept_where_paid(budget: &BudgetData, id: &ScheduleId) -> Option<(AccountId, AccountId)> {
	let (payee, account, amount) = schedule_parts(budget, id)?;
	let from = transfer_to(budget, payee.as_ref())?;
	let is_paid = amount? > 0 && on_budget(budget, Some(from));
	(is_paid && is_one_time(budget, id) == Some(false)).then_some((account?, from.clone()))
}

/// The lines a bill's money goes to. A bill without lines has one when it pays
/// a loan. `None` for any other bill.
pub fn paying_lines(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Option<Vec<BillLine>>, CoreError> {
	let Some((payee, ..)) = schedule_parts(budget, id) else {
		return Ok(None);
	};
	if let Some(lines) = bill_lines(budget, id) {
		let own = lines.into_iter().map(|line| BillLine {
			payee: line.payee.or_else(|| payee.clone()),
			..line
		});
		return Ok(Some(own.collect()));
	}
	let Some(loan) = transfer_to(budget, payee.as_ref()) else {
		return Ok(None);
	};
	let pays = pays_out(budget, id) && splits_payments(budget, linked, loan, today)?;
	Ok(pays.then(|| {
		vec![BillLine {
			amount: None,
			payee,
			category: envelope(budget, id),
			notes: None,
		}]
	}))
}

fn envelope(budget: &BudgetData, id: &ScheduleId) -> Option<CategoryId> {
	let schedule = budget.schedules.get(id)?;
	read_bill(schedule, budget.rules.get(&schedule.rule), budget)
		.ok()?
		.bill
		.category
}

/// Whether a payment on `loan` can have escrow in it: a mortgage, or a loan
/// nothing says the kind of.
pub fn takes_escrow(budget: &BudgetData, loan: &AccountId) -> bool {
	!matches!(
		label(budget, loan),
		Some(
			AccountLabel::StudentLoan
				| AccountLabel::AutoLoan
				| AccountLabel::PersonalLoan
				| AccountLabel::OtherLoan
				| AccountLabel::LineOfCredit
		)
	)
}

/// One line of a payment, signed as its row is.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PaidLine {
	pub amount: Money,
	pub payee: Option<PayeeId>,
	/// `None` when the person has to choose one.
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
	/// The loan it pays.
	pub loan: Option<AccountId>,
	/// Which part of that loan's payment it is. `None` is the principal.
	pub part: Option<LoanPart>,
	/// It is the interest we worked out, as we worked it out (INT-3.3).
	pub estimate: bool,
}

/// Why a bill isn't posted until the person looks at it (LN-3, LN-16).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Wait {
	/// Every line pays a loan that owes nothing. The bill can end.
	PaidOff,
	/// The date's amount is less than the lines with a fixed amount.
	Lines,
	/// No earlier payment says what part is interest or escrow, or which
	/// envelope it takes.
	FirstPayment,
	/// The principal has no debt paydown envelope.
	Envelope,
	/// A loan with escrow, and an amount its last payment doesn't explain.
	Amount { last: Money, now: Money },
	/// More than one transaction in the loan's account could be this payment.
	OtherSide,
	/// A payment on this later day already has interest, which may be for the
	/// same days.
	LaterPayment(CivilDate),
}

impl Wait {
	/// What a person who asks for the post is told.
	pub fn refusal(self) -> &'static str {
		match self {
			Self::PaidOff => "This loan is paid off, so there is nothing left to pay.",
			Self::Lines => {
				"This amount doesn't cover the bill's split lines, so use Mark Paid to set what each line gets."
			}
			Self::FirstPayment => {
				"We don't know yet how much of this payment is interest or escrow, so use Mark Paid to fill in each part."
			}
			Self::Envelope => {
				"This bill's principal needs a debt paydown envelope, so edit the bill and choose one under Principal."
			}
			Self::Amount { .. } => {
				"This amount is different from your last payment, so the escrow may have changed. Use Mark Paid to check each part."
			}
			Self::OtherSide => {
				"More than one transaction in the loan's account could be this payment, so use Mark Paid to choose which one it is."
			}
			Self::LaterPayment(_) => {
				"A later payment on this loan already has interest that may cover the same days, so use Mark Paid to fill in the interest on this one."
			}
		}
	}
}

impl Wait {
	/// Only the person can say what the payment is made of.
	pub(crate) fn split_unknown(self) -> bool {
		matches!(self, Self::FirstPayment)
	}
}

/// One payment out of the budget toward a loan, as magnitudes.
#[derive(Clone, Debug)]
struct Paid {
	row: Option<TransactionId>,
	/// The whole row, lines for other things included.
	amount: Money,
	on: CivilDate,
	order: f64,
	bill: Option<ScheduleId>,
	/// The bill's dates its row pays, oldest first. Empty without a record.
	dates: Vec<CivilDate>,
	/// What the loan gets of the row's money on each of them. Empty when not
	/// known.
	on_each: Vec<Money>,
	/// The first and last date its record spans, when it paid several.
	several: Option<(CivilDate, CivilDate)>,
	/// None of them still needs money.
	settled: bool,
	interest: Money,
	escrow: Money,
	principal: Money,
	/// Everything that went to the loan, fees included.
	total: Money,
	/// Which part each line is, or that it has only principal.
	clear: bool,
	split: bool,
	/// Left whole though it may hold interest or escrow (LN-5.10).
	undivided: bool,
	/// One transfer, and nobody has said it is all principal.
	whole: bool,
}

impl Paid {
	/// What of the row is on its date at `at`, or all of it when not known.
	fn on(&self, at: usize) -> Money {
		self.on_each.get(at).copied().unwrap_or(self.total)
	}

	fn each_date(&self) -> impl Iterator<Item = (&ScheduleId, CivilDate)> {
		let bill = self.bill.iter();
		bill.flat_map(|bill| self.dates.iter().map(move |date| (bill, *date)))
	}
}

/// For each payment, what it put on each of its dates.
type OnDates = Vec<Vec<Money>>;

/// One date's part of what its month still needs: the same for each date
/// waiting, with what doesn't divide to the earliest.
fn one_share(
	left: Money,
	waiting: &BTreeSet<(CivilDate, &ScheduleId)>,
	of: (CivilDate, &ScheduleId),
	unit: SmallestUnit,
) -> Money {
	let count = i64::try_from(waiting.len().max(1)).unwrap_or(1);
	let at = waiting.iter().position(|one| *one == of);
	let at = at.and_then(|at| i64::try_from(at).ok()).unwrap_or(0);
	unit.share(left, count, at)
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Pattern {
	interest: Money,
	escrow: Money,
	total: Money,
}

/// What a bill's earlier payments say the next one is made of.
#[derive(Clone, Copy, Debug)]
struct Patterns {
	/// The latest date paid in full.
	usual: Pattern,
	/// The latest date, which may have been closed short.
	latest: Pattern,
	/// No payment says what a whole one is made of, so its escrow may be too
	/// small or missing.
	last_resort: bool,
}

impl Patterns {
	/// The one a payment of `whole` repeats.
	fn of(&self, whole: Money) -> Pattern {
		if self.latest.total == whole {
			self.latest
		} else {
			self.usual
		}
	}
}

#[derive(Clone, Debug)]
struct PayingBill {
	id: ScheduleId,
	repeats: bool,
	/// What it pays the loan on each date.
	each: Money,
	/// The least that pays a date in full, of the same.
	least: Money,
	/// The same on dates with an amount of their own.
	own: BTreeMap<CivilDate, Money>,
	/// What it pays the loan in a year.
	yearly: i128,
	/// The first and last month it has a date in, open where it has no end.
	runs: (Option<YearMonth>, Option<YearMonth>),
	unpaid: BTreeSet<CivilDate>,
}

impl PayingBill {
	fn runs_in(&self, month: YearMonth) -> bool {
		self.runs.0.is_none_or(|first| first <= month)
			&& self.runs.1.is_none_or(|last| last >= month)
	}

	/// Whether it starts in the two months after `month` and `other` is still
	/// running by then.
	fn joins(&self, other: &PayingBill, month: YearMonth) -> bool {
		self.runs.0.is_some_and(|first| {
			first > month
				&& month.offset(2).is_ok_and(|soon| first <= soon)
				&& other.runs.1.is_none_or(|last| last >= first)
		})
	}
}

/// One loan's balance and payments, and the bills that pay it.
#[derive(Clone, Debug)]
pub(crate) struct LoanBook {
	pub(crate) loan: AccountId,
	rates: RateHistory,
	unit: SmallestUnit,
	/// Its interest is worked out by INT-4.2 instead of LN-3.
	tracked: Option<LoanInterest>,
	mortgage: bool,
	closed: bool,
	rows: Vec<LoanRow>,
	/// Those of `rows` a payment could be the other side of.
	unjoined: BTreeMap<TransactionId, LoanRow>,
	payments: Vec<Paid>,
	/// The one left out because it is being edited.
	edited: Option<Paid>,
	bills: Vec<PayingBill>,
	interest_category: Option<CategoryId>,
	escrow_category: Option<CategoryId>,
	/// By bill, and by whether it takes the interest.
	patterns: BTreeMap<(ScheduleId, bool), Option<Patterns>>,
	/// When each bill comes.
	every: BTreeMap<ScheduleId, DateValue>,
	/// The first day it was owed on.
	opened: Option<CivilDate>,
	today: CivilDate,
}

/// What a payment has to cover for one loan before any principal.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
struct Charges {
	interest: Money,
	escrow: Money,
}

impl LoanBook {
	fn new(
		budget: &BudgetData,
		linked: &LinkedRows,
		loan: &AccountId,
		(today, through): (CivilDate, CivilDate),
		without: Option<&TransactionId>,
	) -> Result<LoanBook, CoreError> {
		let mut book = LoanBook {
			loan: loan.clone(),
			rates: RateHistory::of(budget, loan, 12)?,
			unit: budget.format.smallest_unit(),
			tracked: LoanInterest::of(budget, loan)?,
			mortgage: takes_escrow(budget, loan),
			closed: budget
				.accounts
				.get(loan)
				.is_none_or(|account| account.closed || account.tombstone),
			rows: Vec::new(),
			unjoined: BTreeMap::new(),
			payments: Vec::new(),
			edited: None,
			bills: Vec::new(),
			interest_category: None,
			escrow_category: None,
			patterns: BTreeMap::new(),
			every: BTreeMap::new(),
			opened: None,
			today,
		};
		book.read_payments(budget, linked, without)?;
		book.opened = crate::interest::first_owed(book.rows.iter());
		book.read_bills(budget, linked, through)?;
		book.read_shares();
		let paid = book.payments.iter().filter_map(|paid| paid.bill.clone());
		let bills: BTreeSet<ScheduleId> = paid
			.chain(book.bills.iter().map(|paying| paying.id.clone()))
			.collect();
		for id in bills {
			let date = budget
				.schedules
				.get(&id)
				.and_then(|schedule| facts(schedule, budget)?.date);
			if let Some(date) = date {
				book.every.insert(id, date);
			}
		}
		if book.tracked.is_some() {
			let payments = book.payments.iter().zip(book.after_escrow(budget, linked));
			let payments = payments.map(|(paid, on_each)| book.toward_interest(paid, on_each));
			let payments = payments.collect::<Result<_, _>>()?;
			if let Some(tracked) = &mut book.tracked {
				tracked.rows.clone_from(&book.rows);
				tracked.payments = payments;
				let mut bills: Vec<_> = book.bills.iter().collect();
				bills.sort_by_key(|bill| (!bill.repeats, -bill.yearly));
				let bills = bills.into_iter();
				tracked.bills = bills.map(|bill| (bill.id.clone(), bill.least)).collect();
				let about = tracked.figures.iter();
				let days: Vec<_> = about
					.map(|figure| (figure.day, figure.never_paid))
					.collect();
				tracked.workable = tracked.workable_across(&days)?;
			}
		}
		Ok(book)
	}

	fn read_payments(
		&mut self,
		budget: &BudgetData,
		linked: &LinkedRows,
		without: Option<&TransactionId>,
	) -> Result<(), CoreError> {
		let mut parts: BTreeMap<&TransactionId, Vec<&LoanPaymentPart>> = BTreeMap::new();
		for part in budget.loan_payment_parts.values() {
			if !part.tombstone {
				parts.entry(&part.payment).or_default().push(part);
			}
		}
		let mut paying: BTreeSet<&TransactionId> = parts
			.iter()
			.filter(|(_, parts)| {
				parts
					.iter()
					.any(|part| part.loan.as_ref() == Some(&self.loan))
			})
			.map(|(payment, _)| *payment)
			.collect();
		let added = self
			.tracked
			.as_ref()
			.map(LoanInterest::booked)
			.unwrap_or_default();
		for row in linked.off_budget_rows(&self.loan) {
			let other = row
				.transfer
				.as_ref()
				.and_then(|id| budget.transactions.get(id));
			let payment = other.map(|other| match &other.split {
				SplitRole::Child { parent } => parent,
				_ => &other.id,
			});
			if payment.is_some() && payment == without {
				paying.extend(payment);
				continue;
			}
			let unjoined = unjoined(budget, row);
			let own = row.ids().find_map(|id| added.get_key_value(id));
			let entry = LoanRow {
				id: own
					.map(|(id, _)| id)
					.or(row.ids().last().filter(|_| unjoined))
					.cloned(),
				date: row.date,
				amount: row.amount,
				adds: own.map(|(_, adds)| adds.clone()),
				paid: row.amount > Money::ZERO
					&& (row.transfer.is_some() || unjoined && !is_adjustment(budget, row)),
				waits: false,
			};
			if unjoined {
				self.unjoined.insert(row.id.clone(), entry.clone());
			}
			self.rows.push(entry);
			paying.extend(payment.filter(|_| row.amount > Money::ZERO));
		}
		let mut ledgers: BTreeMap<&ScheduleId, Ledger> = BTreeMap::new();
		let mut latest: [Option<(CivilDate, f64, CategoryId)>; 2] = [None, None];
		for id in paying {
			let Some(row) = budget.transactions.get(id) else {
				continue;
			};
			if !live(budget, row) || !on_budget(budget, Some(&row.account)) {
				continue;
			}
			let children = match linked.lines_of(id) {
				[] => std::slice::from_ref(&row),
				lines => lines,
			};
			let parts: Vec<(LoanPart, &Transaction, bool)> = parts
				.get(id)
				.into_iter()
				.flatten()
				.filter_map(|part| {
					let line = budget.loan_part_line(part)?;
					let ours = part.loan.as_ref().is_none_or(|loan| *loan == self.loan);
					Some((part.part, line, ours))
				})
				.collect();
			let of = |wanted: Option<LoanPart>| {
				let found = parts
					.iter()
					.filter(|(part, _, ours)| *ours && wanted.is_none_or(|wanted| *part == wanted))
					.map(|(_, line, _)| turned(line.amount));
				Money::from_minor(found.fold(0, |all, one| all + one.minor()))
			};
			let principal = Money::from_minor(
				children
					.iter()
					.filter(|line| transfer_to(budget, line.payee.as_ref()) == Some(&self.loan))
					.fold(0, |all, line| all + turned(line.amount).minor()),
			);
			let total = more(principal, of(None));
			if total <= Money::ZERO {
				continue;
			}
			let bill = owner(budget, row).cloned();
			let mut dates = Vec::new();
			let mut on_each = Vec::new();
			let mut settled = true;
			let mut undivided = false;
			if let Some(payment) = budget.bill_payments.get(id) {
				undivided = payment.undivided && parts.is_empty();
				let ledger = ledgers
					.entry(&payment.bill)
					.or_insert_with(|| Ledger::new(budget, linked, &payment.bill));
				let mut shares: Vec<(CivilDate, Money)> = ledger
					.shares()
					.iter()
					.filter(|share| share.row.id == *id)
					.map(|share| (share.date, share.amount))
					.collect();
				shares.sort_by_key(|(date, _)| *date);
				(dates, on_each) = shares.into_iter().unzip();
				if dates.len() == 1 {
					on_each = vec![total];
				}
				settled = dates.iter().all(|date| ledger.settled(*date));
			}
			let unnamed = children.iter().any(|line| {
				transfer_to(budget, line.payee.as_ref()).is_none()
					&& !parts.iter().any(|(_, named, _)| named.id == line.id)
			});
			let has_lines = bill
				.as_ref()
				.is_some_and(|bill| bill_lines(budget, bill).is_some());
			for (part, at) in [(LoanPart::Interest, 0), (LoanPart::Escrow, 1)] {
				for (_, line, _) in parts
					.iter()
					.filter(|(found, _, ours)| *ours && *found == part)
				{
					let Some(category) = &line.category else {
						continue;
					};
					let newer = latest[at].as_ref().is_none_or(|(date, order, _)| {
						(row.date, row.sort_order) >= (*date, *order)
					});
					if newer {
						latest[at] = Some((row.date, row.sort_order, category.clone()));
					}
				}
			}
			let paid = Paid {
				row: Some(id.clone()),
				amount: Money::from_minor(row.amount.minor().saturating_abs()),
				on: row.date,
				order: row.sort_order,
				bill,
				dates,
				on_each,
				several: budget
					.bill_payments
					.get(id)
					.and_then(|payment| Some((payment.date, payment.through?))),
				settled,
				interest: of(Some(LoanPart::Interest)),
				escrow: of(Some(LoanPart::Escrow)),
				principal,
				total,
				clear: !undivided && (!parts.is_empty() || !unnamed || has_lines),
				split: !parts.is_empty(),
				undivided,
				whole: row.split == SplitRole::None
					&& parts.is_empty()
					&& (undivided || !budget.bill_payments.contains_key(id)),
			};
			if Some(id) == without {
				self.edited = Some(paid);
			} else {
				self.payments.push(paid);
			}
		}
		let [interest, escrow] = latest;
		let offered = |category: &CategoryId| budget.can_choose(category);
		self.interest_category = interest.map(|(.., category)| category).filter(offered);
		self.escrow_category = escrow.map(|(.., category)| category).filter(offered);
		self.payments
			.sort_by(|a, b| a.on.cmp(&b.on).then(a.order.total_cmp(&b.order)));
		Ok(())
	}

	/// Leaves out a row a payment is the other side of.
	fn hide(&mut self, row: &TransactionId) {
		if !self.unjoined.contains_key(row) {
			return;
		}
		for rows in self.all_rows() {
			if let Some(at) = rows.iter().position(|known| known.id.as_ref() == Some(row)) {
				rows.swap_remove(at);
			}
		}
	}

	fn show(&mut self, row: &TransactionId) {
		if let Some(row) = self.unjoined.get(row).cloned() {
			self.all_rows().for_each(|rows| rows.push(row.clone()));
		}
	}

	fn all_rows(&mut self) -> impl Iterator<Item = &mut Vec<LoanRow>> {
		let tracked = self.tracked.as_mut().map(|tracked| &mut tracked.rows);
		std::iter::once(&mut self.rows).chain(tracked)
	}

	fn pay(&mut self, paid: Paid) -> Result<(), CoreError> {
		let payment = self.toward_interest(&paid, paid.on_each.clone())?;
		if let Some(tracked) = &mut self.tracked {
			tracked.payments.push(payment);
		}
		self.payments.push(paid);
		Ok(())
	}

	/// What of each payment's interest and principal is on each of its dates.
	/// Dates paid together at one amount had the same escrow each. Otherwise,
	/// and until all of them are paid, it is the pattern's.
	fn after_escrow(&self, budget: &BudgetData, linked: &LinkedRows) -> OnDates {
		let mut on_each: OnDates = self
			.payments
			.iter()
			.map(|paid| paid.on_each.clone())
			.collect();
		let several = |paid: &&Paid| paid.dates.len() > 1;
		let bills: BTreeSet<&ScheduleId> = self
			.payments
			.iter()
			.filter(several)
			.filter_map(|paid| paid.bill.as_ref())
			.collect();
		for bill in bills {
			let of_bill = |paid: &&Paid| paid.bill.as_ref() == Some(bill);
			let mut runs: Vec<(CivilDate, CivilDate)> = Vec::new();
			let mut spans: Vec<_> = self
				.payments
				.iter()
				.filter(of_bill)
				.filter(several)
				.filter_map(|paid| Some((*paid.dates.first()?, *paid.dates.last()?)))
				.collect();
			spans.sort_unstable();
			for (first, last) in spans {
				match runs.last_mut() {
					Some(run) if first <= run.1 => run.1 = run.1.max(last),
					_ => runs.push((first, last)),
				}
			}
			let mut pattern = None;
			let each: Vec<(CivilDate, Money)> = runs
				.iter()
				.map(|(first, last)| {
					let run = first..=last;
					let rows = self.payments.iter().filter(of_bill);
					let rows: Vec<&Paid> = rows
						.filter(|paid| paid.dates.iter().any(|date| run.contains(&date)))
						.collect();
					let mut dates: BTreeMap<CivilDate, Money> = BTreeMap::new();
					for (date, on) in rows
						.iter()
						.flat_map(|paid| paid.dates.iter().zip(&paid.on_each))
					{
						let date = dates.entry(*date).or_default();
						*date = more(*date, *on);
					}
					let count = i64::try_from(dates.len()).unwrap_or(1).max(1);
					let mut amounts = dates.values();
					let first = amounts.next();
					let same = amounts.all(|amount| Some(amount) == first);
					let escrow = if same && rows.iter().all(|paid| paid.settled) {
						let all = sum(rows.iter().map(|paid| paid.escrow));
						Money::from_minor(all.minor() / count)
					} else {
						*pattern
							.get_or_insert_with(|| self.usual_escrow(budget, linked, bill, *last))
					};
					(*last, escrow)
				})
				.collect();
			let of_run = |date: CivilDate| {
				let run = each.iter().find(|(last, _)| date <= *last);
				run.map_or(Money::ZERO, |(_, escrow)| *escrow)
			};
			let escrow = self.on_dates(bill, |paid| paid.escrow, of_run, &OnDates::new());
			for (money, escrow) in on_each.iter_mut().zip(escrow) {
				for (money, escrow) in money.iter_mut().zip(escrow) {
					*money = less(*money, escrow);
				}
			}
		}
		on_each
	}

	/// Leaves out of each date's money what the row's other lines took.
	fn read_shares(&mut self) {
		let mixed =
			|paid: &Paid| paid.on_each.len() > 1 && paid.total != sum(paid.on_each.iter().copied());
		let bills: BTreeSet<ScheduleId> = self
			.payments
			.iter()
			.filter(|paid| mixed(paid))
			.filter_map(|paid| paid.bill.clone())
			.collect();
		for bill in bills {
			let each = self.bills.iter().find(|paying| paying.id == bill);
			let of_row = |paid: &Paid| {
				let row = sum(paid.on_each.iter().copied());
				let all = i128::from(row.minor()).max(1);
				let part =
					|on: &Money| i128::from(on.minor()) * i128::from(paid.total.minor()) / all;
				let parts = paid.on_each.iter().map(part);
				parts
					.map(|part| Money::from_minor(i64::try_from(part).unwrap_or(0)))
					.collect()
			};
			let shares: OnDates = match each {
				Some(paying) => {
					let of_date = |date| paying.own.get(&date).copied().unwrap_or(paying.each);
					self.on_dates(&bill, |paid| paid.total, of_date, &OnDates::new())
				}
				None => self.payments.iter().map(of_row).collect(),
			};
			for (paid, share) in self.payments.iter_mut().zip(shares) {
				if paid.bill.as_ref() == Some(&bill) && mixed(paid) {
					paid.on_each = share;
				}
			}
		}
	}

	fn usual_escrow(
		&self,
		budget: &BudgetData,
		linked: &LinkedRows,
		bill: &ScheduleId,
		date: CivilDate,
	) -> Money {
		let usual = usual_range(budget, bill);
		let top = self.takes_interest(bill, self.month_of(Some(bill), date));
		self.find_pattern(bill, &Ledger::new(budget, linked, bill), usual, top)
			.map_or(Money::ZERO, |found| found.usual.escrow)
	}

	fn toward_interest(&self, paid: &Paid, on_each: Vec<Money>) -> Result<LoanPayment, CoreError> {
		Ok(LoanPayment {
			on: paid.on,
			order: paid.order,
			bill: paid.bill.clone(),
			row: paid.row.clone(),
			total: paid.total,
			dates: match &self.tracked {
				Some(tracked) => self.bill_dates(paid.bill.as_ref(), &paid.dates, tracked.day)?,
				None => Vec::new(),
			},
			on_each,
			interest: paid.interest,
			principal: paid.principal,
		})
	}

	/// The dates a payment is for, before any weekend move, with how far each
	/// looks ahead (INT-4.2).
	fn bill_dates(
		&self,
		bill: Option<&ScheduleId>,
		dates: &[CivilDate],
		due_day: u8,
	) -> Result<Vec<BillDate>, CoreError> {
		let mut found = Vec::new();
		for date in dates {
			let Some((bill, every)) = bill.and_then(|bill| self.every.get_key_value(bill)) else {
				found.push(BillDate::last(*date));
				continue;
			};
			let date = before_weekend_move(every, *date);
			found.push(if !self.looks_ahead(bill, date, due_day)? {
				BillDate { date, ahead: None }
			} else {
				match first_after(every, date) {
					Some(next) => BillDate {
						date,
						ahead: Some(next),
					},
					None => BillDate::last(date),
				}
			});
		}
		found.sort_by_key(|of| of.date);
		Ok(found)
	}

	/// Of the bills that pay the loan the most, only the one that comes first
	/// after a due date pays the next one's interest ahead of it.
	fn looks_ahead(
		&self,
		bill: &ScheduleId,
		date: CivilDate,
		due_day: u8,
	) -> Result<bool, CoreError> {
		if !self.takes_interest(bill, date.year_month()) {
			return Ok(false);
		}
		let Some(own) = self.bills.iter().find(|paying| paying.id == *bill) else {
			return Ok(true);
		};
		let due = interest_day_from(day_after(date)?, due_day)?;
		let before = interest_day_until(day_before(due)?, due_day)?;
		let first = |paying: &PayingBill| {
			let date = first_after(self.every.get(&paying.id)?, before)?;
			(date < due).then_some((date, paying.id.clone()))
		};
		let equal = self
			.bills
			.iter()
			.filter(|other| other.repeats == own.repeats && other.yearly == own.yearly);
		Ok(equal
			.filter_map(first)
			.min()
			.is_none_or(|(_, first)| first == *bill))
	}

	/// Whether the person said nobody is paying it on that day.
	fn not_paying(&self, on: CivilDate) -> bool {
		self.tracked
			.as_ref()
			.is_some_and(|tracked| tracked.not_paying(on))
	}

	/// The month a bill's date belongs to, before it moves off the weekend.
	fn month_of(&self, bill: Option<&ScheduleId>, date: CivilDate) -> YearMonth {
		bill.and_then(|bill| self.every.get(bill))
			.map_or(date, |every| before_weekend_move(every, date))
			.year_month()
	}

	fn read_bills(
		&mut self,
		budget: &BudgetData,
		linked: &LinkedRows,
		through: CivilDate,
	) -> Result<(), CoreError> {
		for schedule in budget.schedules.values().filter(|s| !s.tombstone) {
			let id = &schedule.id;
			if !pays_out(budget, id) {
				continue;
			}
			let Some(lines) = paying_lines(budget, linked, id, self.today)? else {
				continue;
			};
			let terms = usual_terms(budget, id);
			let usual = terms.map_or(Money::ZERO, |terms| terms.amount);
			let to_loan =
				|line: &BillLine| transfer_to(budget, line.payee.as_ref()) == Some(&self.loan);
			if !lines.iter().any(to_loan) {
				continue;
			}
			let division = Division {
				lines: &lines,
				usual,
				loans: lines
					.iter()
					.map(|line| transfer_to(budget, line.payee.as_ref()).is_some())
					.collect(),
			};
			let of_date = |total: Money| {
				let whole = division.whole(total)?.into_iter().zip(&lines);
				Some(sum(whole
					.filter(|(_, line)| to_loan(line))
					.map(|(amount, _)| amount)))
			};
			let each = of_date(usual).unwrap_or(Money::ZERO);
			let least = terms.and_then(|terms| of_date(terms.paid_from));
			let (first, last) = (NaiveDate::MIN.into(), NaiveDate::MAX.into());
			let whole_bill = (id.clone(), first)..=(id.clone(), last);
			let own = budget
				.bill_occurrences
				.range(whole_bill)
				.filter_map(|((_, date), own)| {
					let total = Money::from_minor(own.amount.minor().saturating_abs());
					Some((*date, of_date(total)?))
				})
				.collect();
			let unpaid: BTreeSet<CivilDate> = due_dates(budget, linked, id, through, self.today)?
				.into_iter()
				.map(|due| due.date)
				.filter(|date| *date <= through)
				.collect();
			if schedule.completed && unpaid.is_empty() {
				continue;
			}
			let repeats = is_one_time(budget, id) != Some(true);
			let every = facts(schedule, budget).and_then(|facts| facts.date);
			let yearly = i128::from(each.minor()) * times_a_year(every.as_ref());
			self.bills.push(PayingBill {
				id: id.clone(),
				repeats,
				each,
				least: least.unwrap_or(each),
				own,
				yearly,
				runs: self.runs_of(budget, schedule, &unpaid),
				unpaid,
			});
		}
		Ok(())
	}

	fn runs_of(
		&self,
		budget: &BudgetData,
		schedule: &Schedule,
		unpaid: &BTreeSet<CivilDate>,
	) -> (Option<YearMonth>, Option<YearMonth>) {
		let Some(every) = facts(schedule, budget).and_then(|facts| facts.date) else {
			return (None, None);
		};
		let long_ago = NaiveDate::from_ymd_opt(1900, 1, 1).map(CivilDate::from);
		let Some(first) = long_ago.and_then(|day| next_date_after(&every, day).ok().flatten())
		else {
			return (None, None);
		};
		let month = |date: CivilDate| before_weekend_move(&every, date).year_month();
		let last = match &every {
			_ if schedule.completed => unpaid.last().copied().map(month),
			DateValue::Recur(recurrence) => recurrence
				.last()
				.ok()
				.flatten()
				.map(|last| CivilDate::from(last).year_month()),
			_ => Some(month(first)),
		};
		let known: Vec<YearMonth> = self
			.payments
			.iter()
			.filter(|paid| paid.bill.as_ref() == Some(&schedule.id))
			.flat_map(|paid| &paid.dates)
			.chain(unpaid)
			.copied()
			.map(month)
			.collect();
		let first = known.iter().copied().chain([month(first)]).min();
		let last = last.and_then(|last| known.into_iter().chain([last]).max());
		(first, last)
	}

	/// What is owed on a day, or when the loan was added for a day before that.
	pub(crate) fn owed(&self, on: CivilDate) -> Money {
		let on = self.opened.map_or(on, |opened| opened.max(on));
		let balance = self
			.rows
			.iter()
			.filter(|row| row.date <= on)
			.fold(0i64, |all, row| all.saturating_add(row.amount.minor()));
		Money::from_minor(balance.saturating_neg().max(0))
	}

	/// How far the balance on a day is past paid off.
	pub(crate) fn overpaid(&self, on: CivilDate) -> Money {
		let rows = self.rows.iter().filter(|row| row.date <= on);
		let balance = rows.fold(0i64, |all, row| all.saturating_add(row.amount.minor()));
		Money::from_minor(balance.max(0))
	}

	/// Added interest whose days ended before `on` with no row yet.
	fn to_add(&self, on: CivilDate) -> Result<Money, CoreError> {
		Ok(sum(self.waiting(on)?.into_iter().map(|(_, amount)| amount)))
	}

	/// What is owed on a day with the added interest that has no row yet, less
	/// what was already paid toward that interest.
	fn owed_with_added(&self, on: CivilDate) -> Result<Money, CoreError> {
		let owed = more(self.owed(on), self.to_add(on)?);
		Ok(less(owed, self.overpaid(on)))
	}

	fn waiting(&self, before: CivilDate) -> Result<Vec<(CivilDate, Money)>, CoreError> {
		let Some(tracked) = self.tracked.as_ref().filter(|of| !of.spans.is_empty()) else {
			return Ok(Vec::new());
		};
		let tiles = tracked.tiles(before)?.into_iter();
		Ok(tiles
			.filter(|tile| tile.state.open() && tile.interest > Money::ZERO)
			.map(|tile| (tile.end, tile.interest))
			.collect())
	}

	/// LN-3: only the bill paying the loan the most takes a month's interest. A
	/// one-time payment only does when nothing repeats. One that ended before
	/// the month is out of it, and so is one still to start, unless it starts
	/// soon and this bill will run beside it and never paid any interest.
	fn takes_interest(&self, bill: &ScheduleId, month: YearMonth) -> bool {
		let Some(own) = self.bills.iter().find(|paying| paying.id == *bill) else {
			return true;
		};
		let paid_interest = || {
			self.payments
				.iter()
				.any(|paid| paid.bill.as_ref() == Some(bill) && paid.interest > Money::ZERO)
		};
		!self.bills.iter().any(|other| {
			(other.repeats && !own.repeats)
				|| (other.repeats == own.repeats
					&& other.yearly > own.yearly
					&& (other.runs_in(month) || (other.joins(own, month) && !paid_interest())))
		})
	}

	/// The interest of one month before anything paid toward it.
	fn interest_of(&self, month: YearMonth, rate_e8: i64, as_of: CivilDate) -> Money {
		let start = month.first_day();
		let cutoff = if start <= as_of {
			start.naive().pred_opt().map_or(start, CivilDate::from)
		} else {
			as_of
		};
		let cutoff = self.opened.map_or(cutoff, |opened| opened.max(cutoff));
		let early = self
			.payments
			.iter()
			.filter(|paid| paid.on <= cutoff)
			.filter(|paid| {
				let of = |date: &CivilDate| self.month_of(paid.bill.as_ref(), *date);
				paid.dates.iter().any(|date| of(date) == month)
			})
			.map(|paid| paid.principal);
		one_month(more(self.owed(cutoff), sum(early)), rate_e8, self.unit)
	}

	/// What each of the bill's payments put on each of its dates, of an amount
	/// every date needs `each` of (LN-3). A row that paid several counts for
	/// them oldest first, each up to what earlier rows left of it and what of
	/// the row is on it after `first`.
	fn on_dates(
		&self,
		bill: &ScheduleId,
		amount: impl Fn(&Paid) -> Money,
		each: impl Fn(CivilDate) -> Money,
		first: &OnDates,
	) -> OnDates {
		let mut so_far: BTreeMap<CivilDate, Money> = BTreeMap::new();
		let mut on_dates = vec![Vec::new(); self.payments.len()];
		let mut rows: Vec<(usize, &Paid)> = self
			.payments
			.iter()
			.enumerate()
			.filter(|(_, paid)| paid.bill.as_ref() == Some(bill))
			.collect();
		rows.sort_by_key(|(_, paid)| (paid.dates.len() > 1, paid.several.map(|(_, last)| last)));
		for (row, paid) in rows {
			let mut left = amount(paid);
			for (at, date) in paid.dates.iter().enumerate() {
				let so_far = so_far.entry(*date).or_default();
				let share = if at + 1 == paid.dates.len() {
					left
				} else {
					let taken = first.get(row).and_then(|on| on.get(at));
					let money = less(paid.on(at), taken.copied().unwrap_or(Money::ZERO));
					left.min(money).min(less(each(*date), *so_far))
				};
				*so_far = more(*so_far, share);
				left = less(left, share);
				on_dates[row].push(share);
			}
		}
		on_dates
	}

	/// The same for interest at a rate: a date's share of its month, among the
	/// dates still waiting when the row was made, as [`charges`](Self::charges)
	/// divides it.
	fn interest_on_dates(&self, as_of: CivilDate) -> OnDates {
		let one_each = |paid: &Paid| vec![paid.interest; paid.dates.len()];
		if self.payments.iter().all(|paid| paid.dates.len() < 2) {
			return self.payments.iter().map(one_each).collect();
		}
		let mut last_paid: BTreeMap<YearMonth, BTreeMap<(CivilDate, &ScheduleId), usize>> =
			BTreeMap::new();
		for (row, paid) in self.payments.iter().enumerate() {
			for (bill, date) in paid.each_date() {
				let month = last_paid.entry(self.month_of(Some(bill), date));
				month.or_default().insert((date, bill), row);
			}
		}
		for bill in &self.bills {
			for date in &bill.unpaid {
				let month = last_paid.entry(self.month_of(Some(&bill.id), *date));
				month.or_default().insert((*date, &bill.id), usize::MAX);
			}
		}
		let mut of_date: BTreeMap<(&ScheduleId, CivilDate), Money> = BTreeMap::new();
		let mut of_month: BTreeMap<YearMonth, Money> = BTreeMap::new();
		let mut on_dates = Vec::new();
		for (row, paid) in self.payments.iter().enumerate() {
			let mut left = paid.interest;
			let mut on_row = Vec::new();
			if paid.dates.is_empty() {
				let month = of_month.entry(paid.on.year_month()).or_default();
				*month = more(*month, left);
			}
			for (at, (bill, date)) in paid.each_date().enumerate() {
				let month = self.month_of(Some(bill), date);
				let so_far = of_month.entry(month).or_default();
				let own = of_date.entry((bill, date)).or_default();
				let share = if at + 1 == paid.dates.len() {
					left
				} else {
					let waiting = last_paid[&month]
						.iter()
						.filter(|((on, of), last)| {
							**last >= row
								&& self.takes_interest(of, month)
								&& !(*of == bill && paid.dates[..at].contains(on))
						})
						.map(|(waiting, _)| *waiting)
						.chain([(date, bill)])
						.collect();
					let whole = self.interest_of(month, self.rate(date).unwrap_or(0), as_of);
					let share = one_share(
						less(whole, less(*so_far, *own)),
						&waiting,
						(date, bill),
						self.unit,
					);
					less(share, *own).min(paid.on(at)).min(left)
				};
				*so_far = more(*so_far, share);
				*own = more(*own, share);
				left = less(left, share);
				on_row.push(share);
			}
			on_dates.push(on_row);
		}
		on_dates
	}

	/// What the bill's payments put on one date in all.
	fn toward(&self, bill: &ScheduleId, date: CivilDate, on_dates: &OnDates) -> Money {
		sum(self
			.payments
			.iter()
			.zip(on_dates)
			.filter(|(paid, _)| paid.bill.as_ref() == Some(bill))
			.flat_map(|(paid, on)| paid.dates.iter().zip(on))
			.filter(|(of, _)| **of == date)
			.map(|(_, share)| *share))
	}

	/// Whether some row that paid the date paid others too, or did when it was
	/// made, so what the date's rows hold isn't one ordinary payment.
	fn shared(&self, bill: &ScheduleId, date: CivilDate) -> bool {
		self.payments.iter().any(|paid| {
			paid.bill.as_ref() == Some(bill)
				&& ((paid.dates.len() > 1 && paid.dates.contains(&date))
					|| paid
						.several
						.is_some_and(|(first, last)| (first..=last).contains(&date)))
		})
	}

	fn patterns(&self, bill: &ScheduleId, top: bool) -> Option<&Patterns> {
		self.patterns.get(&(bill.clone(), top))?.as_ref()
	}

	/// What a date still has to pay before any principal. `whole` is what the
	/// loan gets of the date's whole amount.
	fn charges(
		&self,
		bill: &ScheduleId,
		date: CivilDate,
		whole: Money,
		as_of: CivilDate,
	) -> Charges {
		let month = self.month_of(Some(bill), date);
		let top = self.takes_interest(bill, month);
		let pattern = self.patterns(bill, top).map(|found| found.of(whole));
		let usual = pattern.map_or(Money::ZERO, |pattern| pattern.interest);
		let rate = self.rate(date).filter(|_| self.tracked.is_none());
		let interest = match rate {
			_ if self.tracked.is_some() => OnDates::new(),
			Some(_) => self.interest_on_dates(as_of),
			None => self.on_dates(bill, |paid| paid.interest, |_| usual, &OnDates::new()),
		};
		let escrow = pattern.map_or(Money::ZERO, |pattern| pattern.escrow);
		let paid = self.on_dates(bill, |paid| paid.escrow, |_| escrow, &interest);
		let escrow = less(escrow, self.toward(bill, date, &paid));
		let own = self.toward(bill, date, &interest);
		let Some(rate_e8) = rate.filter(|_| top) else {
			let from_pattern = top && self.tracked.is_none();
			let interest = if from_pattern {
				less(usual, own)
			} else {
				Money::ZERO
			};
			return Charges { interest, escrow };
		};
		let undated = self
			.payments
			.iter()
			.filter(|paid| paid.dates.is_empty() && paid.on.year_month() == month)
			.map(|paid| paid.interest);
		let dated = self
			.payments
			.iter()
			.zip(&interest)
			.flat_map(|(paid, on)| paid.each_date().zip(on))
			.filter(|((bill, date), _)| self.month_of(Some(bill), *date) == month)
			.map(|(_, share)| *share);
		let of_month = sum(undated.chain(dated));
		let left = less(self.interest_of(month, rate_e8, as_of), less(of_month, own));
		let waiting = self
			.bills
			.iter()
			.filter(|paying| self.takes_interest(&paying.id, month))
			.flat_map(|paying| paying.unpaid.iter().map(move |date| (*date, &paying.id)))
			.filter(|(date, of)| self.month_of(Some(of), *date) == month)
			.chain([(date, bill)])
			.collect();
		Charges {
			interest: self.unit.round(less(
				one_share(left, &waiting, (date, bill), self.unit),
				own,
			)),
			escrow,
		}
	}

	/// LN-3's pattern: this bill's latest date paid in full, all its rows
	/// together, or else the loan's latest payment that isn't one of its short
	/// dates. A row that paid several dates is never one, nor is a date with a
	/// row left undivided, nor a whole transfer nobody checked, on a loan where
	/// that leaves its interest or escrow unknown.
	fn find_pattern(
		&self,
		bill: &ScheduleId,
		ledger: &Ledger,
		usual: Option<(Money, Money)>,
		top: bool,
	) -> Option<Patterns> {
		let usable = |paid: &&Paid| {
			paid.clear && (paid.split || !paid.dates.is_empty() || !(top && self.needs_split()))
		};
		let mut own: BTreeMap<CivilDate, (Vec<&Paid>, Money)> = BTreeMap::new();
		for paid in self
			.payments
			.iter()
			.filter(|paid| paid.row.is_some() && paid.bill.as_ref() == Some(bill))
		{
			match paid.dates.as_slice() {
				[] => {
					let entry = own.entry(paid.on).or_default();
					entry.0.push(paid);
					entry.1 = more(entry.1, paid.amount);
				}
				[date] if ledger.settled(*date) => {
					let entry = own.entry(*date).or_default();
					entry.0.push(paid);
					entry.1 = ledger.paid(*date);
				}
				_ => {}
			}
		}
		own.retain(|date, (rows, _)| {
			!self.shared(bill, *date)
				&& rows.iter().all(|paid| paid.clear)
				&& rows.iter().any(usable)
		});
		let read = |rows: &[&Paid]| Pattern {
			interest: sum(rows.iter().map(|paid| paid.interest)),
			escrow: sum(rows.iter().map(|paid| paid.escrow)),
			total: sum(rows.iter().map(|paid| paid.total)),
		};
		let in_full = |(_, paid): &(Vec<&Paid>, Money)| usual.is_none_or(|(from, _)| *paid >= from);
		// Interest owed from before can take a tracked loan's whole date, and then
		// its escrow says nothing about the next one's.
		let has_principal = |rows: &[&Paid]| rows.iter().any(|paid| paid.principal > Money::ZERO);
		let reaches = |rows: &[&Paid]| {
			self.tracked.is_none() || has_principal(rows) || self.within_a_month(rows)
		};
		let telling = own.values().any(|(rows, _)| reaches(rows));
		if telling {
			own.retain(|_, (rows, _)| reaches(rows));
		}
		let latest = own.values().next_back().map(|(rows, _)| read(rows));
		// The bill's amount may have been less then, but a payment that reached
		// principal had all of its interest and escrow.
		let full = own
			.values()
			.rev()
			.find(|date| in_full(date) || has_principal(&date.0));
		let as_usual = |date: &&(Vec<&Paid>, Money)| {
			let extra = usual.is_some_and(|(_, most)| date.1 > most);
			in_full(date) && !extra
		};
		let full = full
			.filter(|date| !in_full(date))
			.and_then(|_| own.values().rev().find(as_usual))
			.or(full)
			.map(|(rows, _)| read(rows));
		let of_bill = latest.map(|latest| Patterns {
			usual: full.unwrap_or(latest),
			latest,
			last_resort: false,
		});
		if !top || (telling && full.is_some()) {
			return of_bill;
		}
		let of_bill = of_bill.map(|found| Patterns {
			last_resort: true,
			..found
		});
		let short = |paid: &Paid| {
			paid.bill.as_ref() == Some(bill)
				&& usual.is_some_and(|(from, _)| {
					let mut dates = paid.dates.iter();
					dates.any(|date| {
						ledger.paid(*date) < from
							&& !self
								.payments
								.iter()
								.filter(|other| {
									other.bill == paid.bill && other.dates.contains(date)
								})
								.any(|other| other.principal > Money::ZERO)
					})
				})
		};
		let left_whole = |paid: &Paid| {
			self.payments.iter().any(|other| {
				other.undivided
					&& other.bill == paid.bill
					&& other.dates.iter().any(|date| paid.dates.contains(date))
			})
		};
		let whole =
			|paid: &&Paid| {
				paid.row.is_some()
					&& paid.settled && paid.dates.len() < 2
					&& !short(paid) && !left_whole(paid)
					&& !paid
						.bill
						.as_ref()
						.is_some_and(|bill| paid.dates.iter().any(|date| self.shared(bill, *date)))
			};
		let with = |any: &Paid| {
			let rows: Vec<&Paid> =
				self.payments
					.iter()
					.filter(whole)
					.filter(|paid| {
						paid.row == any.row
							|| (!any.dates.is_empty()
								&& paid.bill == any.bill && paid.dates == any.dates)
					})
					.collect();
			(read(&rows), reaches(&rows))
		};
		// Extra principal says nothing about what the main payment is made of.
		let zero = Money::ZERO;
		let mut every = self.payments.iter();
		let any_split = every.any(|paid| paid.interest > zero || paid.escrow > zero);
		let tells = |of: &Pattern| {
			(!self.mortgage || of.escrow > zero)
				&& (self.knows_rate() || of.interest > zero)
				&& (!any_split || of.interest > zero || of.escrow > zero)
		};
		let of_loan = |any: bool| {
			let payments = self.payments.iter().rev().filter(whole).filter(usable);
			let mut patterns = payments.map(with);
			let (usual, _) = patterns.find(|(of, reaches)| tells(of) && (any || *reaches))?;
			Some(Patterns {
				usual,
				latest: latest.filter(|_| telling).unwrap_or(usual),
				last_resort: any,
			})
		};
		of_loan(false).or(of_bill).or_else(|| of_loan(true))
	}

	/// Whether a payment's interest is no more than its longest month could
	/// have, as on a loan that pays interest only.
	fn within_a_month(&self, rows: &[&Paid]) -> bool {
		let Some(first) = rows.first() else {
			return true;
		};
		// A monthly payment is at the rate of the month before it.
		let before = first.on.naive().checked_sub_days(chrono::Days::new(31));
		let rates = [Some(first.on), before.map(CivilDate::from)];
		let rates = rates.into_iter().flatten().filter_map(|on| self.rate(on));
		let Some(rate_e8) = rates.max() else {
			return true;
		};
		let month = i128::from(one_month(self.owed(first.on), rate_e8, self.unit).minor());
		let interest = i128::from(sum(rows.iter().map(|paid| paid.interest)).minor());
		interest * 365 <= (month + i128::from(self.unit.minor())) * 31 * 12
	}

	/// Whether only an earlier payment can say what a payment is made of: its
	/// escrow on a mortgage, its interest with no rate.
	fn needs_split(&self) -> bool {
		self.mortgage || !self.knows_rate()
	}

	/// The rate a date's interest is worked out at.
	fn rate(&self, date: CivilDate) -> Option<i64> {
		self.rates.on(date).or(self.rates.on(self.today))
	}

	fn knows_rate(&self) -> bool {
		self.tracked.is_some() || self.rates.on(self.today).is_some()
	}

	fn waits(&self, bill: &ScheduleId, top: bool, whole: Money, charges: Charges) -> Option<Wait> {
		let patterns = self.patterns(bill, top);
		let pattern = patterns.map(|found| found.of(whole));
		let unknown = top && self.needs_split() && pattern.is_none();
		let no_envelope = (charges.interest > Money::ZERO && self.interest_category.is_none())
			|| (charges.escrow > Money::ZERO && self.escrow_category.is_none());
		if unknown || no_envelope {
			return Some(Wait::FirstPayment);
		}
		let pattern = pattern?;
		if pattern.escrow > Money::ZERO && pattern.total != whole {
			return Some(Wait::Amount {
				last: patterns.map_or(pattern.total, |found| found.latest.total),
				now: whole,
			});
		}
		let guesses = top && self.needs_split() && patterns.is_some_and(|found| found.last_resort);
		guesses.then_some(Wait::FirstPayment)
	}
}

/// The least and the most the bill's own amount comes to.
fn usual_range(budget: &BudgetData, bill: &ScheduleId) -> Option<(Money, Money)> {
	Some((
		usual_terms(budget, bill)?.paid_from,
		usual_most(budget, bill)?,
	))
}

fn pays_principal(budget: &BudgetData, category: &CategoryId) -> bool {
	let category = budget.resolve_category(category).unwrap_or(category);
	budget.category_kind(category) == CategoryKind::DebtPrincipal
}

fn turned(amount: Money) -> Money {
	Money::from_minor(amount.minor().saturating_neg())
}

/// The first of a bill's dates after `day`, before any weekend move.
fn first_after(every: &DateValue, day: CivilDate) -> Option<CivilDate> {
	let mut from = day.naive().checked_sub_days(chrono::Days::new(3))?.into();
	loop {
		let shown = next_date_after(every, from).ok().flatten()?;
		let date = before_weekend_move(every, shown);
		if date > day {
			return Some(date);
		}
		from = shown;
	}
}

/// The most days a date moves off a weekend.
fn past_weekend(date: CivilDate) -> CivilDate {
	date.naive()
		.checked_add_days(chrono::Days::new(2))
		.map_or(date, CivilDate::from)
}

fn month_end(date: CivilDate) -> CivilDate {
	date.year_month()
		.offset(1)
		.ok()
		.and_then(|next| next.first_day().naive().pred_opt())
		.map_or(date, CivilDate::from)
}

/// How many times a year a bill comes, whatever is left of it, so neither a new
/// bill nor one about to end looks smaller than it is.
fn times_a_year(every: Option<&DateValue>) -> i128 {
	let times = match every {
		Some(DateValue::Recur(recurrence)) => recurrence.a_year().unwrap_or(1),
		_ => 1,
	};
	i128::try_from(times.max(1)).unwrap_or(1)
}

/// The money one row puts toward a bill's dates.
pub(crate) struct Toward<'a> {
	pub(crate) id: &'a ScheduleId,
	pub(crate) ledger: &'a Ledger<'a>,
	pub(crate) lines: &'a [BillLine],
	pub(crate) usual: Option<Terms>,
	/// The dates it pays, each with a magnitude.
	pub(crate) shares: &'a [(CivilDate, Money)],
	/// The row's date.
	pub(crate) on: CivilDate,
	/// The person gave the amount, so a loan never makes it smaller.
	pub(crate) typed: bool,
	/// The money leaves the budget. What comes in never pays a loan.
	pub(crate) out: bool,
	/// What the person said about the loan's own rows. `None` never joins one.
	pub(crate) sides: Option<&'a Sides>,
}

/// A payment's lines, and why it waits for the person instead of posting.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Divided {
	/// As magnitudes, lines of 0 left out.
	pub(crate) lines: Vec<PaidLine>,
	/// What each date it pays takes of them.
	pub(crate) on_dates: Vec<Money>,
	pub(crate) wait: Option<Wait>,
	/// Interest and escrow each loan is due that the payment doesn't cover.
	pub(crate) uncovered: Vec<(AccountId, Money)>,
	pub(crate) joins: Joins,
}

/// One date's part of a payment.
struct DividedDate {
	/// Each with the bill's line it is part of.
	lines: Vec<(usize, PaidLine)>,
	/// What the date has no line for.
	above: Money,
	wait: Option<Wait>,
	/// What each loan is still due of its interest and escrow.
	owing: BTreeMap<AccountId, Charges>,
}

/// The loans the bills of one plan pay, each read once, with what the plan has
/// already posted to them.
pub(crate) struct Loans<'a, 'r> {
	budget: &'a BudgetData,
	linked: &'a LinkedRows<'r>,
	today: CivilDate,
	through: CivilDate,
	books: BTreeMap<AccountId, LoanBook>,
	/// What the plan has posted, for a book read after it.
	posted: Vec<Posted>,
	/// The loan rows the payment being divided joins.
	joined: BTreeSet<TransactionId>,
	/// Added interest counts from its day, though nothing has added it yet.
	projects: bool,
}

struct Posted {
	bill: Option<ScheduleId>,
	dates: Vec<CivilDate>,
	on: CivilDate,
	lines: Vec<PaidLine>,
	moves: Vec<(AccountId, Money)>,
	joined: BTreeSet<TransactionId>,
}

/// What a posted row does to the balance of each account it moves money to or
/// from without paying a loan, as a draw on one does.
pub(crate) fn moves(
	budget: &BudgetData,
	row: &RuleTransaction,
	lines: &[PaidLine],
) -> Vec<(AccountId, Money)> {
	let parts: Vec<(Option<&PayeeId>, Money)> = if !lines.is_empty() {
		let plain = lines.iter().filter(|line| line.loan.is_none());
		plain
			.map(|line| (line.payee.as_ref(), line.amount))
			.collect()
	} else if row.splits.is_empty() {
		vec![(row.payee.as_ref(), row.amount)]
	} else {
		let splits = row.splits.iter();
		splits
			.map(|line| (line.payee.as_ref(), line.amount))
			.collect()
	};
	parts
		.into_iter()
		.filter_map(|(payee, amount)| Some((transfer_to(budget, payee)?.clone(), turned(amount))))
		.chain([(row.account.clone(), row.amount)])
		.collect()
}

type NearbyRows = Vec<(TransactionId, Money)>;

impl<'a, 'r> Loans<'a, 'r> {
	pub(crate) fn new(
		budget: &'a BudgetData,
		linked: &'a LinkedRows<'r>,
		today: CivilDate,
	) -> Self {
		assert!(linked.are_of(budget), "an index of another budget");
		Loans {
			budget,
			linked,
			today,
			through: month_end(today),
			books: BTreeMap::new(),
			posted: Vec::new(),
			joined: BTreeSet::new(),
			projects: false,
		}
	}

	/// The book of `loan` with every bill's waiting dates through the month of
	/// `date`, and the few after it that a weekend moved.
	fn book(&mut self, loan: &AccountId, date: CivilDate) -> Result<&mut LoanBook, CoreError> {
		let through = past_weekend(month_end(past_weekend(date)));
		if through > self.through {
			self.through = through;
			self.books.clear();
		}
		if !self.books.contains_key(loan) {
			let mut book = LoanBook::new(
				self.budget,
				self.linked,
				loan,
				(self.today, self.through),
				None,
			)?;
			for post in &self.posted {
				book.count(post)?;
				post.joined.iter().for_each(|row| book.hide(row));
			}
			self.joined.iter().for_each(|row| book.hide(row));
			self.books.insert(loan.clone(), book);
		}
		self.books
			.get_mut(loan)
			.ok_or_else(|| CoreError::Internal("a loan was read and lost".to_owned()))
	}

	fn loan_line(&self, line: &BillLine) -> Result<Option<AccountId>, CoreError> {
		let Some(account) = transfer_to(self.budget, line.payee.as_ref()) else {
			return Ok(None);
		};
		let loan = self.is_loan(account, line.category.as_ref())?;
		Ok(loan.then(|| account.clone()))
	}

	/// The loan each line of a bill's payment pays.
	fn loans_of(&self, toward: &Toward) -> Result<Vec<Option<AccountId>>, CoreError> {
		toward
			.lines
			.iter()
			.map(|line| match toward.out {
				true => self.loan_line(line),
				false => Ok(None),
			})
			.collect()
	}

	pub(crate) fn pays_any(&self, lines: &[BillLine]) -> Result<bool, CoreError> {
		for line in lines {
			if self.loan_line(line)?.is_some() {
				return Ok(true);
			}
		}
		Ok(false)
	}

	/// Whether a bill pays a loan. One Veritas can't read doesn't.
	pub(crate) fn paid_by(&self, id: &ScheduleId) -> bool {
		pays_out(self.budget, id)
			&& paying_lines(self.budget, self.linked, id, self.today)
				.ok()
				.flatten()
				.is_some_and(|lines| self.pays_any(&lines).unwrap_or(false))
	}

	/// Which of the bills that pay on a day goes first: of those that pay one loan,
	/// the one that pays it the most, and otherwise the first given (INT-4.2).
	pub(crate) fn first_of<'b>(
		&mut self,
		bills: impl Iterator<Item = &'b ScheduleId>,
		date: CivilDate,
	) -> usize {
		// One that can't be read is left out here, and its own turn says why.
		let pays: Vec<BTreeMap<AccountId, Money>> = bills
			.map(|id| self.pays_each(id, date).unwrap_or_default())
			.collect();
		let more = |other: &BTreeMap<AccountId, Money>, than: &BTreeMap<AccountId, Money>| {
			let mut loans = other.iter();
			loans.any(|(loan, paid)| than.get(loan).is_some_and(|than| paid > than))
		};
		let mut at = 0;
		// Bills that each pay two loans can each pay one of them the most.
		for _ in &pays {
			match pays.iter().position(|other| more(other, &pays[at])) {
				Some(bigger) => at = bigger,
				None => break,
			}
		}
		at
	}

	/// What a bill's date pays each loan, its usual escrow left out.
	fn pays_each(
		&mut self,
		id: &ScheduleId,
		date: CivilDate,
	) -> Result<BTreeMap<AccountId, Money>, CoreError> {
		let (budget, linked) = (self.budget, self.linked);
		let lines = paying_lines(budget, linked, id, self.today)?;
		let mut loans = BTreeSet::new();
		for line in lines.iter().flatten() {
			loans.extend(self.loan_line(line)?);
		}
		let mut found = BTreeMap::new();
		for loan in loans {
			let book = self.book(&loan, date)?;
			if let Some(paying) = book.bills.iter().find(|paying| paying.id == *id) {
				let whole = *paying.own.get(&date).unwrap_or(&paying.each);
				let escrow = book.usual_escrow(budget, linked, id, date);
				found.insert(loan, less(whole, escrow));
			}
		}
		Ok(found)
	}

	/// How many posts the plan has counted, to go [`back_to`](Self::back_to).
	pub(crate) fn mark(&self) -> usize {
		self.posted.len()
	}

	/// Takes back the posts counted after `mark`.
	pub(crate) fn back_to(&mut self, mark: usize) {
		if self.posted.len() > mark {
			self.posted.truncate(mark);
			self.books.clear();
		}
	}

	/// Whether money filed under `category` pays a debt in `account`. A debt
	/// paydown envelope says so when nothing on the account does.
	pub(crate) fn is_loan(
		&self,
		account: &AccountId,
		category: Option<&CategoryId>,
	) -> Result<bool, CoreError> {
		let principal = category.is_some_and(|category| pays_principal(self.budget, category));
		let off_budget = self
			.budget
			.accounts
			.get(account)
			.is_some_and(|account| account.off_budget);
		let owed_by_envelope = principal
			&& off_budget
			&& !known_asset(self.budget, account)
			&& label(self.budget, account) != Some(AccountLabel::CreditCard);
		Ok(owed_by_envelope || splits_payments(self.budget, self.linked, account, self.today)?)
	}

	/// Whether a payment of `paid` lines leaves nothing more to pay on the dates
	/// it covers: every loan the bill pays is then at 0, and its other lines are
	/// paid in full. Asked before the payment is counted.
	pub(crate) fn clears(&mut self, toward: &Toward, paid: &[PaidLine]) -> Result<bool, CoreError> {
		let loans = self.loans_of(toward)?;
		let Some(first) = toward.shares.first() else {
			return Ok(false);
		};
		if !loans.iter().any(Option::is_some) {
			return Ok(false);
		}
		let size = |line: &PaidLine| Money::from_minor(line.amount.minor().saturating_abs());
		let mut owed_once = false;
		for loan in loans.iter().flatten() {
			let principal = sum(paid
				.iter()
				.filter(|line| line.loan.as_ref() == Some(loan) && line.part.is_none())
				.map(size));
			let as_of = toward.on.max(self.today);
			let book = self.book(loan, as_of)?;
			if principal < book.owed(toward.on).min(book.owed(as_of)) {
				return Ok(false);
			}
			owed_once |= book.opened.is_some();
		}
		if !owed_once {
			return Ok(false);
		}
		let division = toward.division(&loans, toward.total(first.0, first.1));
		let mut others = Money::ZERO;
		for (date, share) in toward.shares {
			let total = toward.total(*date, *share);
			let Some(whole) = division.whole(total) else {
				return Ok(false);
			};
			let filled = division.filled(self.budget, self.linked, toward.ledger, *date, total);
			for ((whole, filled), loan) in whole.iter().zip(&filled).zip(&loans) {
				if loan.is_none() {
					others = more(others, less(*whole, *filled));
				}
			}
		}
		Ok(sum(paid.iter().filter(|line| line.loan.is_none()).map(size)) >= others)
	}

	fn join(&mut self, row: &TransactionId) {
		if self.joined.insert(row.clone()) {
			self.books.values_mut().for_each(|book| book.hide(row));
		}
	}

	fn leave(&mut self, row: &TransactionId) {
		if self.joined.remove(row) {
			self.books.values_mut().for_each(|book| book.show(row));
		}
	}

	/// Counts every loan row a payment that wasn't posted had joined.
	pub(crate) fn leave_all(&mut self) {
		for row in self.joined.clone() {
			self.leave(&row);
		}
	}

	/// Each loan the row pays, with the rows near its date that could be the
	/// payment's other side.
	fn unjoined(&mut self, toward: &Toward) -> Result<Vec<(AccountId, NearbyRows)>, CoreError> {
		let loans: BTreeSet<AccountId> = self.loans_of(toward)?.into_iter().flatten().collect();
		let all = sum(toward.shares.iter().map(|(_, share)| *share));
		let last = toward.shares.iter().map(|(date, _)| *date).max();
		let latest = last.unwrap_or(self.today).max(self.today);
		let taken: BTreeSet<TransactionId> = self
			.posted
			.iter()
			.flat_map(|post| post.joined.clone())
			.collect();
		let mut found = Vec::new();
		for loan in loans {
			let mut near: Vec<_> = self
				.book(&loan, latest)?
				.unjoined
				.iter()
				.filter(|(id, row)| row.amount <= all && !taken.contains(*id))
				.filter_map(|(id, row)| Some((nearness(toward.on, row.date)?, id, row.amount)))
				.collect();
			near.sort();
			let near = near
				.into_iter()
				.map(|(_, id, amount)| (id.clone(), amount))
				.collect();
			found.push((loan, near));
		}
		Ok(found)
	}

	/// The loan rows a payment of `lines` joins.
	pub(crate) fn joins(
		&mut self,
		toward: &Toward,
		lines: &[PaidLine],
	) -> Result<Joins, CoreError> {
		self.leave_all();
		let mut joins = Joins::default();
		let Some(sides) = toward.sides else {
			return Ok(joins);
		};
		for (loan, near) in self.unjoined(toward)? {
			let principal = principal_line(lines, &loan);
			let fits = near
				.into_iter()
				.filter(|(_, amount)| Some(*amount) == principal)
				.map(|(id, _)| id)
				.collect();
			if let Some(row) = joins.choose(&loan, fits, sides.get(&loan)) {
				self.join(&row);
			}
		}
		Ok(joins)
	}

	/// Divides one row's money. `None` for a row that pays no date. A row
	/// already in the loan's account is this payment when the payment, divided
	/// as if that row weren't there, comes to the same principal.
	pub(crate) fn divide(&mut self, toward: &Toward) -> Result<Option<Divided>, CoreError> {
		self.leave_all();
		let mut joins = Joins::default();
		if let Some(sides) = toward.sides {
			for (loan, near) in self.unjoined(toward)? {
				let mut fits = Vec::new();
				for (id, amount) in near {
					self.join(&id);
					let divided = self.divided(toward)?;
					self.leave(&id);
					if divided.and_then(|to| principal_line(&to.lines, &loan)) == Some(amount) {
						fits.push(id);
					}
				}
				if let Some(row) = joins.choose(&loan, fits, sides.get(&loan)) {
					self.join(&row);
				}
			}
		}
		let divided = self.divided(toward)?;
		Ok(divided.map(|divided| Divided { joins, ..divided }))
	}

	/// Divides each date as a payment of its own, so paying several together
	/// comes to what paying them one at a time would (LN-3).
	fn divided(&mut self, toward: &Toward) -> Result<Option<Divided>, CoreError> {
		let loans = self.loans_of(toward)?;
		let Some((last, _)) = toward.shares.iter().max() else {
			return Ok(None);
		};
		let mut takes_nothing = BTreeSet::new();
		let mut resting = BTreeSet::new();
		for loan in loans.iter().flatten() {
			if self.owed(loan, toward.on, self.today.max(*last))? == Money::ZERO
				|| self.books[loan].closed
			{
				takes_nothing.insert(loan.clone());
			}
			if self.books[loan].not_paying(toward.on) {
				resting.insert(loan.clone());
			}
		}
		let rests =
			|loan: &Option<AccountId>| loan.as_ref().is_some_and(|loan| resting.contains(loan));
		if !loans.iter().all(rests) {
			takes_nothing.extend(resting);
		}
		let several = toward.shares.len() > 1 && loans.iter().any(Option::is_some);
		let before = several.then(|| self.books.clone());
		let mark = self.mark();
		let mut lines: Vec<(usize, PaidLine)> = Vec::new();
		let mut on_dates = Vec::new();
		let mut interest: BTreeMap<(AccountId, CivilDate), Money> = BTreeMap::new();
		let mut uncovered: BTreeMap<AccountId, Money> = BTreeMap::new();
		let mut wait = None;
		let mut above = Money::ZERO;
		for (at, (date, share)) in toward.shares.iter().enumerate() {
			let is_last = at + 1 == toward.shares.len();
			let extra = (toward.typed && is_last, above);
			let one = self.divide_date(toward, (&loans, &takes_nothing), (*date, *share), extra)?;
			on_dates.push(sum(one.lines.iter().map(|(_, line)| line.amount)));
			above = one.above;
			wait = wait.or(one.wait);
			for (loan, left) in one.owing {
				let book = &self.books[&loan];
				// What a month at a rate is still owed passes to its next date, and
				// what a tracked loan is owed to any.
				let month = match book.rate(*date) {
					_ if book.tracked.is_some() => toward.on,
					Some(_) => book.month_of(Some(toward.id), *date).first_day(),
					None => *date,
				};
				interest.insert((loan.clone(), month), left.interest);
				let all = uncovered.entry(loan).or_default();
				*all = more(*all, left.escrow);
			}
			if several && !is_last {
				self.count(Posted {
					bill: Some(toward.id.clone()),
					dates: vec![*date],
					on: toward.on,
					lines: one.lines.iter().map(|(_, line)| line.clone()).collect(),
					moves: Vec::new(),
					joined: BTreeSet::new(),
				})?;
			}
			for (of, line) in one.lines {
				let same = lines
					.iter_mut()
					.find(|(at, known)| *at == of && known.part == line.part);
				match same {
					Some((_, known)) => known.amount = more(known.amount, line.amount),
					None => lines.push((of, line)),
				}
			}
		}
		if let Some(before) = before {
			self.posted.truncate(mark);
			self.books = before;
		}
		lines.retain(|(_, line)| line.amount != Money::ZERO);
		lines.sort_by_key(|(at, line)| {
			let part = match line.part {
				Some(LoanPart::Interest) => 0,
				Some(LoanPart::Escrow) => 1,
				_ => 2,
			};
			(*at, part)
		});
		let lines: Vec<PaidLine> = lines.into_iter().map(|(_, line)| line).collect();
		if lines.is_empty() {
			wait = Some(Wait::PaidOff);
		}
		for ((loan, _), left) in interest {
			let all = uncovered.entry(loan).or_default();
			*all = more(*all, left);
		}
		uncovered.retain(|loan, left| {
			*left > Money::ZERO && lines.iter().any(|line| line.loan.as_ref() == Some(loan))
		});
		Ok(Some(Divided {
			lines,
			on_dates,
			wait,
			uncovered: uncovered.into_iter().collect(),
			joins: Joins::default(),
		}))
	}

	/// What a loan can take on a day, with the added interest that has no row yet
	/// when this plan counts it.
	fn owed(
		&mut self,
		loan: &AccountId,
		on: CivilDate,
		through: CivilDate,
	) -> Result<Money, CoreError> {
		let (as_of, projects) = (on.max(self.today), self.projects);
		let book = self.book(loan, through)?;
		Ok(if projects {
			book.owed_with_added(on)?.min(book.owed_with_added(as_of)?)
		} else {
			book.owed(on).min(book.owed(as_of))
		})
	}

	/// One date's part of a row, after the dates before it are counted. `above`
	/// is what they had no line for, and a loan takes what is still over when it
	/// `takes_extra`. A loan the row itself pays off still takes the date's
	/// interest and escrow.
	fn divide_date(
		&mut self,
		toward: &Toward,
		(loans, takes_nothing): (&[Option<AccountId>], &BTreeSet<AccountId>),
		(date, share): (CivilDate, Money),
		(takes_extra, above): (bool, Money),
	) -> Result<DividedDate, CoreError> {
		let total = toward.total(date, share);
		let division = toward.division(loans, total);
		let mut wait = None;
		let mut short = vec![Money::ZERO; toward.lines.len()];
		let (whole, mut amounts) = if division.one_way() {
			let filled = division.filled(self.budget, self.linked, toward.ledger, date, total);
			let whole = division.whole(total);
			let needs = whole.iter().flatten().zip(&filled);
			for (short, (whole, filled)) in short.iter_mut().zip(needs) {
				*short = less(*whole, *filled);
			}
			if whole.is_none() {
				wait = Some(Wait::Lines);
			}
			(
				whole.unwrap_or_default(),
				division.part(total, &filled, share),
			)
		} else {
			let first = !toward.ledger.has_payment(date);
			(
				division.both_ways(total, true),
				division.both_ways(share, first),
			)
		};
		let of_loan = |lines: &[Money], loan: &AccountId| {
			sum(lines
				.iter()
				.zip(loans)
				.filter(|(_, of)| of.as_ref() == Some(loan))
				.map(|(amount, _)| *amount))
		};
		let whole_of = |loan: &AccountId| of_loan(&whole, loan);
		let paid = more(toward.ledger.paid(date), share);
		let terms = toward.ledger.own_terms(date).or(toward.usual);
		let completes = terms.is_none_or(|terms| terms.left_after(paid) == Money::ZERO);
		let as_of = toward.on.max(self.today);
		let usual = usual_range(self.budget, toward.id);
		let mut owing: BTreeMap<AccountId, Charges> = BTreeMap::new();
		let mut room: BTreeMap<AccountId, Money> = BTreeMap::new();
		let mut tops: BTreeMap<AccountId, bool> = BTreeMap::new();
		let mut most: BTreeMap<AccountId, Money> = BTreeMap::new();
		let mut estimated = BTreeSet::new();
		for loan in loans.iter().flatten() {
			if owing.contains_key(loan) {
				continue;
			}
			let through = date.max(self.today);
			let (owed, projects) = (self.owed(loan, toward.on, through)?, self.projects);
			let book = self.book(loan, through)?;
			let top = book.takes_interest(toward.id, book.month_of(Some(toward.id), date));
			let key = (toward.id.clone(), top);
			if !book.patterns.contains_key(&key) {
				let pattern = book.find_pattern(toward.id, toward.ledger, usual, top);
				book.patterns.insert(key, pattern);
			}
			let mut charges = book.charges(toward.id, date, whole_of(loan), as_of);
			if let Some(tracked) = &book.tracked {
				let payment = LoanPayment {
					on: toward.on,
					order: f64::INFINITY,
					bill: Some(toward.id.clone()),
					dates: book.bill_dates(Some(toward.id), &[date], tracked.day)?,
					on_each: Vec::new(),
					row: None,
					total: Money::ZERO,
					interest: Money::ZERO,
					principal: Money::ZERO,
				};
				let due = if projects {
					tracked.due_despite_later(&payment)?
				} else {
					tracked.due_with(&payment)?
				};
				match due {
					Ok(due) => {
						charges.interest = due;
						estimated.insert(loan.clone());
					}
					Err(NoPrefill::Added) => {}
					Err(NoPrefill::LaterPayment(later)) => {
						wait = wait.or(Some(Wait::LaterPayment(later)));
					}
				}
				if completes {
					most.insert(loan.clone(), charges.escrow);
				}
			}
			let takes = if takes_nothing.contains(loan) {
				Money::ZERO
			} else {
				more(owed, more(charges.interest, charges.escrow))
			};
			owing.insert(loan.clone(), charges);
			tops.insert(loan.clone(), top);
			room.insert(loan.clone(), takes);
		}
		let held = hold_to_room(&mut amounts, loans, &mut room, division.rest());
		let mut above = more(above, held);
		for ((amount, short), loan) in amounts.iter_mut().zip(&short).zip(loans) {
			if loan.is_none() {
				let takes = above.min(less(*short, *amount));
				*amount = more(*amount, takes);
				above = less(above, takes);
			}
		}
		if takes_extra && above > Money::ZERO {
			let line = if loans[division.rest()].is_some() {
				division.rest()
			} else {
				loans.iter().position(Option::is_some).unwrap_or(0)
			};
			amounts[line] = more(amounts[line], above);
			above = Money::ZERO;
		}
		// A payment that finishes its date leaves room for its escrow.
		for (loan, most) in &mut most {
			*most = less(of_loan(&amounts, loan), *most);
		}
		let mut lines = Vec::new();
		for (at, ((line, loan), amount)) in toward.lines.iter().zip(loans).zip(&amounts).enumerate()
		{
			let mut push = |amount, category, loan, part| {
				lines.extend(paid_line(amount, line, category, loan, part).map(|line| (at, line)));
			};
			let Some(loan) = loan.as_ref().filter(|_| *amount >= Money::ZERO) else {
				push(*amount, line.category.clone(), None, None);
				continue;
			};
			if *amount == Money::ZERO {
				continue;
			}
			let book = &self.books[loan];
			let owes = owing.entry(loan.clone()).or_default();
			if wait.is_none() {
				wait = book.waits(toward.id, tops[loan], whole_of(loan), *owes);
			}
			let mut interest = owes.interest.min(*amount);
			if let Some(most) = most.get_mut(loan) {
				interest = interest.min(*most);
				*most = less(*most, interest);
			}
			let escrow = owes.escrow.min(less(*amount, interest));
			*owes = Charges {
				interest: less(owes.interest, interest),
				escrow: less(owes.escrow, escrow),
			};
			let (of_interest, of_escrow) = (&book.interest_category, &book.escrow_category);
			let part = Some(LoanPart::Interest);
			push(interest, of_interest.clone(), Some(loan), part);
			push(
				escrow,
				of_escrow.clone(),
				Some(loan),
				Some(LoanPart::Escrow),
			);
			let principal = less(*amount, more(interest, escrow));
			let envelope = line.category.clone().filter(|category| {
				pays_principal(self.budget, category) && self.budget.can_choose(category)
			});
			if principal > Money::ZERO && envelope.is_none() && wait.is_none() {
				wait = Some(Wait::Envelope);
			}
			push(principal, envelope, Some(loan), None);
		}
		for (_, line) in &mut lines {
			line.estimate = line.part == Some(LoanPart::Interest)
				&& line
					.loan
					.as_ref()
					.is_some_and(|loan| estimated.contains(loan));
		}
		Ok(DividedDate {
			lines,
			above,
			wait,
			owing,
		})
	}

	/// Counts a row the plan has posted, so the next date sees it.
	pub(crate) fn posted(
		&mut self,
		id: &ScheduleId,
		dates: &[CivilDate],
		on: CivilDate,
		lines: &[PaidLine],
		moves: Vec<(AccountId, Money)>,
	) -> Result<(), CoreError> {
		let joined = std::mem::take(&mut self.joined);
		self.count(Posted {
			joined,
			bill: Some(id.clone()),
			dates: dates.to_vec(),
			on,
			lines: lines.to_vec(),
			moves,
		})
	}

	fn count(&mut self, post: Posted) -> Result<(), CoreError> {
		for book in self.books.values_mut() {
			book.count(&post)?;
		}
		self.posted.push(post);
		Ok(())
	}
}

impl LoanBook {
	fn count(&mut self, post: &Posted) -> Result<(), CoreError> {
		let of = |part: Option<LoanPart>| {
			sum(post
				.lines
				.iter()
				.filter(|line| line.loan.as_ref() == Some(&self.loan) && line.part == part)
				.map(|line| Money::from_minor(line.amount.minor().saturating_abs())))
		};
		let interest = of(Some(LoanPart::Interest));
		let escrow = of(Some(LoanPart::Escrow));
		let fees = of(Some(LoanPart::Fees));
		let principal = of(None);
		let own = |of: &&mut PayingBill| Some(&of.id) == post.bill.as_ref();
		for paying in self.bills.iter_mut().filter(own) {
			paying.unpaid.retain(|date| !post.dates.contains(date));
		}
		let moved = post.moves.iter().filter(|(to, _)| *to == self.loan);
		let moved: Vec<LoanRow> = moved.map(|(_, amount)| of_post(post.on, *amount)).collect();
		self.all_rows()
			.for_each(|rows| rows.extend(moved.iter().cloned()));
		let total = sum([interest, escrow, fees, principal].into_iter());
		if total == Money::ZERO {
			return Ok(());
		}
		self.all_rows()
			.for_each(|rows| rows.push(of_post(post.on, principal)));
		self.pay(Paid {
			row: None,
			amount: total,
			on: post.on,
			order: f64::INFINITY,
			bill: post.bill.clone(),
			dates: post.dates.clone(),
			on_each: Vec::new(),
			several: None,
			settled: true,
			interest,
			escrow,
			principal,
			total,
			clear: true,
			split: true,
			undivided: false,
			whole: false,
		})
	}
}

/// A tracked loan with its rows and payments, leaving out the payment
/// `without` when it is being edited.
pub(crate) fn loan_interest(
	budget: &BudgetData,
	linked: &LinkedRows,
	loan: &AccountId,
	today: CivilDate,
	without: Option<&TransactionId>,
) -> Result<Option<LoanInterest>, CoreError> {
	LoanBook::new(budget, linked, loan, (today, month_end(today)), without).map(|book| book.tracked)
}

fn of_post(date: CivilDate, amount: Money) -> LoanRow {
	LoanRow {
		id: None,
		date,
		amount,
		adds: None,
		paid: amount > Money::ZERO,
		waits: false,
	}
}

impl Toward<'_> {
	/// A date's whole amount.
	fn total(&self, date: CivilDate, share: Money) -> Money {
		self.ledger
			.own_terms(date)
			.or(self.usual)
			.map_or(share, |terms| terms.amount)
	}

	fn division(&self, loans: &[Option<AccountId>], total: Money) -> Division<'_> {
		Division {
			lines: self.lines,
			usual: self.usual.map_or(total, |terms| terms.amount),
			loans: loans.iter().map(Option::is_some).collect(),
		}
	}
}

/// The payments still to come, divided the way each would be posted
/// (forecasting.md FC-2). Later dates see what earlier ones paid.
pub struct ComingPayments<'a, 'r> {
	loans: Loans<'a, 'r>,
}

/// One date of a bill, as magnitudes.
#[derive(Clone, Copy, Debug)]
pub struct Coming {
	pub date: CivilDate,
	/// What it still needs.
	pub left: Money,
	/// Its whole amount.
	pub whole: Money,
}

/// A loan with tracked interest on the day of a payment, as magnitudes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Owing {
	pub owed: Money,
	/// What the payment covers. Zero while it is added to the balance.
	pub interest: Money,
	pub not_paying: bool,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ComingSplit {
	/// As magnitudes.
	pub lines: Vec<PaidLine>,
	pub uncovered: Vec<(AccountId, Money)>,
}

impl<'a, 'r> ComingPayments<'a, 'r> {
	pub fn new(
		budget: &'a BudgetData,
		linked: &'a LinkedRows<'r>,
		today: CivilDate,
		through: CivilDate,
	) -> Self {
		let mut loans = Loans::new(budget, linked, today);
		loans.through = month_end(through).max(loans.through);
		loans.projects = true;
		ComingPayments { loans }
	}

	/// Which of the bills that pay on a day is posted first.
	pub fn first_of<'b>(
		&mut self,
		bills: impl Iterator<Item = &'b ScheduleId>,
		date: CivilDate,
	) -> usize {
		self.loans.first_of(bills, date)
	}

	/// What a loan with tracked interest is due on a day it gets a payment.
	/// `None` for any other loan.
	pub fn owing(
		&mut self,
		loan: &AccountId,
		bill: Option<&ScheduleId>,
		date: CivilDate,
	) -> Result<Option<Owing>, CoreError> {
		if self.loans.budget.tracked_interest(loan).is_none() {
			return Ok(None);
		}
		let on = date.max(self.loans.today);
		let book = self.loans.book(loan, on)?;
		let Some(tracked) = &book.tracked else {
			return Ok(None);
		};
		let due = tracked.due_despite_later(&LoanPayment {
			on,
			order: f64::INFINITY,
			bill: bill.cloned(),
			dates: match bill {
				Some(_) => book.bill_dates(bill, &[date], tracked.day)?,
				None => Vec::new(),
			},
			on_each: Vec::new(),
			row: None,
			total: Money::ZERO,
			interest: Money::ZERO,
			principal: Money::ZERO,
		})?;
		Ok(Some(Owing {
			owed: book.owed_with_added(on)?,
			interest: due.unwrap_or(Money::ZERO),
			not_paying: tracked.not_paying(on),
		}))
	}

	/// LN-3 (Several bills, one loan): whether a date of this bill takes the
	/// loan's interest and escrow.
	pub fn takes_interest(
		&mut self,
		loan: &AccountId,
		bill: &ScheduleId,
		date: CivilDate,
	) -> Result<bool, CoreError> {
		let through = date.max(self.loans.today);
		let book = self.loans.book(loan, through)?;
		Ok(book.takes_interest(bill, book.month_of(Some(bill), date)))
	}

	/// What a loan still owes after everything entered ahead or counted so far.
	pub fn owed_at_end(&mut self, loan: &AccountId) -> Result<Money, CoreError> {
		let end = self.loans.through;
		self.loans
			.book(loan, self.loans.today)?
			.owed_with_added(end)
	}

	/// Counts a payment [`Self::owing`] was asked about.
	pub fn paid(
		&mut self,
		loan: &AccountId,
		bill: Option<&ScheduleId>,
		date: CivilDate,
		parts: &[(Option<LoanPart>, Money)],
	) -> Result<(), CoreError> {
		let lines = parts.iter().map(|(part, amount)| PaidLine {
			amount: *amount,
			payee: None,
			category: None,
			notes: None,
			loan: Some(loan.clone()),
			part: *part,
			estimate: false,
		});
		self.loans.count(Posted {
			bill: bill.cloned(),
			dates: bill.map(|_| date).into_iter().collect(),
			on: date.max(self.loans.today),
			lines: lines.collect(),
			moves: Vec::new(),
			joined: BTreeSet::new(),
		})
	}

	/// Counts the principal of a payment whose month another payment settles.
	pub fn principal_paid(
		&mut self,
		loan: &AccountId,
		date: CivilDate,
		principal: Money,
	) -> Result<(), CoreError> {
		self.loans.count(Posted {
			bill: None,
			dates: Vec::new(),
			on: date.max(self.loans.today),
			lines: Vec::new(),
			moves: vec![(loan.clone(), principal)],
			joined: BTreeSet::new(),
		})
	}

	/// Interest every loan's balance takes through a day with no row for it
	/// yet, once all the payments through it are counted.
	pub fn added(
		&mut self,
		through: CivilDate,
	) -> Result<Vec<(AccountId, CivilDate, Money)>, CoreError> {
		let budget = self.loans.budget;
		let mut found = Vec::new();
		for loan in budget.account_interest.keys() {
			if budget.tracked_interest(loan).is_none() || budget.spans_of(loan).next().is_none() {
				continue;
			}
			let book = self.loans.book(loan, through)?;
			if !book.closed {
				let waiting = book.waiting(day_after(through)?)?.into_iter();
				found.extend(waiting.map(|(end, amount)| (loan.clone(), end, amount)));
			}
		}
		Ok(found)
	}

	/// Counts a move between accounts that pays no loan, such as a draw on one.
	/// `amount` is what it adds to the balance of `account`.
	pub fn moved(
		&mut self,
		id: &ScheduleId,
		account: &AccountId,
		date: CivilDate,
		amount: Money,
	) -> Result<(), CoreError> {
		let moves = vec![(account.clone(), amount)];
		self.loans.posted(id, &[date], date, &[], moves)
	}

	/// The loans among `lines` with no earlier payment that says how this
	/// bill's money is split.
	pub fn unknown(
		&mut self,
		id: &ScheduleId,
		ledger: &Ledger,
		lines: &[BillLine],
	) -> Result<Vec<AccountId>, CoreError> {
		let usual = usual_range(self.loans.budget, id);
		let mut unknown = Vec::new();
		if !pays_out(self.loans.budget, id) {
			return Ok(unknown);
		}
		for line in lines {
			let Some(loan) = self.loans.loan_line(line)? else {
				continue;
			};
			let today = self.loans.today;
			let book = self.loans.book(&loan, today)?;
			let mut months: Vec<YearMonth> = book
				.bills
				.iter()
				.filter(|paying| paying.id == *id)
				.flat_map(|paying| &paying.unpaid)
				.map(|date| book.month_of(Some(id), *date))
				.collect();
			if months.is_empty() {
				months.push(today.year_month());
			}
			let top = months.iter().any(|month| book.takes_interest(id, *month));
			if top && book.find_pattern(id, ledger, usual, true).is_none() {
				unknown.push(loan);
			}
		}
		Ok(unknown)
	}

	/// The lines of one date. Call it in the order the dates come.
	pub fn next(
		&mut self,
		id: &ScheduleId,
		ledger: &Ledger,
		lines: &[BillLine],
		coming: Coming,
	) -> Result<ComingSplit, CoreError> {
		let on = coming.date.max(self.loans.today);
		let divided = self.loans.divide(&Toward {
			id,
			ledger,
			lines,
			usual: Some(Terms {
				amount: coming.whole,
				paid_from: coming.whole,
			}),
			shares: &[(coming.date, coming.left)],
			on,
			typed: false,
			out: pays_out(self.loans.budget, id),
			sides: None,
		})?;
		let Some(divided) = divided else {
			return Ok(ComingSplit::default());
		};
		let sign = schedule_parts(self.loans.budget, id)
			.and_then(|(.., amount)| amount)
			.unwrap_or(0)
			.signum();
		let plain = divided.lines.iter().filter(|line| line.loan.is_none());
		let moves = plain
			.filter_map(|line| {
				let to = transfer_to(self.loans.budget, line.payee.as_ref())?;
				let amount = Money::from_minor(line.amount.minor().saturating_mul(-sign));
				Some((to.clone(), amount))
			})
			.collect();
		self.loans
			.posted(id, &[coming.date], on, &divided.lines, moves)?;
		Ok(ComingSplit {
			lines: divided.lines,
			uncovered: divided.uncovered,
		})
	}
}

fn paid_line(
	amount: Money,
	line: &BillLine,
	category: Option<CategoryId>,
	loan: Option<&AccountId>,
	part: Option<LoanPart>,
) -> Option<PaidLine> {
	(amount != Money::ZERO).then(|| PaidLine {
		amount,
		payee: line.payee.clone().filter(|_| part.is_none()),
		category,
		notes: line.notes.clone(),
		loan: loan.cloned(),
		part,
		estimate: false,
	})
}

/// The payee a line is written with. A loan's interest, escrow and fees go to
/// its Lender, or to the first payee `carried` by its row, then by its bill
/// (DEBT-6 A.8). They never go to an account, which would make the line a
/// transfer.
pub fn line_payee(
	budget: &BudgetData,
	line: &PaidLine,
	carried: [Option<&PayeeId>; 2],
	payees: &mut dyn PayeeDirectory,
) -> Option<PayeeId> {
	if line.part.is_none() {
		return line.payee.clone();
	}
	let meta = line
		.loan
		.as_ref()
		.and_then(|loan| budget.account_meta.get(loan));
	let lender = meta.and_then(|meta| meta.lender.as_deref()).map(str::trim);
	let is_ordinary = |payee: &PayeeId| transfer_to(budget, Some(payee)).is_none();
	let Some(name) = lender.filter(|name| !name.is_empty()) else {
		let mut carried = carried.into_iter().flatten();
		return carried.find(|payee| is_ordinary(payee)).cloned();
	};
	payee_called(budget, name)
		.cloned()
		.or_else(|| payees.find_or_create(name))
		.filter(is_ordinary)
}

/// The first live payee with this name that isn't an account's.
pub fn payee_called<'a>(budget: &'a BudgetData, name: &str) -> Option<&'a PayeeId> {
	let name = name.to_lowercase();
	let mut payees = budget.payees.values();
	let is_it = |payee: &&Payee| {
		!payee.tombstone && payee.transfer_account.is_none() && payee.name.to_lowercase() == name
	};
	payees.find(is_it).map(|payee| &payee.id)
}

/// LN-16: a loan line is never more than that loan can take. What is above it
/// goes to the line that takes the rest, when that is a loan, then to the other
/// loan lines in order. Returns what no loan can take.
fn hold_to_room(
	amounts: &mut [Money],
	loans: &[Option<AccountId>],
	room: &mut BTreeMap<AccountId, Money>,
	rest: usize,
) -> Money {
	let mut above = Money::ZERO;
	for (amount, loan) in amounts.iter_mut().zip(loans) {
		let Some(room) = loan.as_ref().and_then(|loan| room.get_mut(loan)) else {
			continue;
		};
		let takes = (*amount).min(*room);
		above = more(above, less(*amount, takes));
		*room = less(*room, takes);
		*amount = takes;
	}
	let order = std::iter::once(rest).chain((0..amounts.len()).filter(|at| *at != rest));
	for at in order {
		let Some(room) = loans[at].as_ref().and_then(|loan| room.get_mut(loan)) else {
			continue;
		};
		let takes = above.min(*room);
		amounts[at] = more(amounts[at], takes);
		*room = less(*room, takes);
		above = less(above, takes);
	}
	above
}

/// BL-9 rule 10: the loan payment kept on the loan's own side that can be
/// turned around, so each payment is split.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SplitOffer {
	/// The account that pays.
	pub from: AccountId,
	pub loan: AccountId,
	pub loan_payee: PayeeId,
}

pub fn split_offer(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Option<SplitOffer>, CoreError> {
	let open = |account: &AccountId, off_budget: bool| {
		budget
			.accounts
			.get(account)
			.is_some_and(|row| !row.closed && !row.tombstone && row.off_budget == off_budget)
	};
	let Some(schedule) = budget
		.schedules
		.get(id)
		.filter(|row| !row.tombstone && !row.completed)
	else {
		return Ok(None);
	};
	let Ok(view) = crate::bill::read_bill(schedule, budget.rules.get(&schedule.rule), budget)
	else {
		return Ok(None);
	};
	let bill = &view.bill;
	let (Some(loan), Some(from)) = (&bill.account, transfer_to(budget, bill.payee.as_ref())) else {
		return Ok(None);
	};
	let last = !matches!(bill.date, crate::bill::BillDate::Repeat(_))
		|| crate::posting::has_run_out(budget, id) == Some(true);
	let ended = last
		&& crate::posting::bill_status(budget, linked, id, 0, today)?
			== crate::ScheduleStatus::Paid;
	if ended
		|| view.custom_rule
		|| bill.amount.posted() <= Money::ZERO
		|| !open(loan, true)
		|| !open(from, false)
		|| !splits_payments(budget, linked, loan, today)?
		|| linked.balance_on(loan, today)? >= Money::ZERO
		|| (budget.rate_on(loan, today) == Some(0) && !takes_escrow(budget, loan))
	{
		return Ok(None);
	}
	let payee = budget
		.payees
		.values()
		.find(|row| !row.tombstone && row.transfer_account.as_ref() == Some(loan));
	Ok(payee.map(|payee| SplitOffer {
		from: from.clone(),
		loan: loan.clone(),
		loan_payee: payee.id.clone(),
	}))
}

/// The bill's next payment as it would be divided, as magnitudes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct NextSplit {
	/// Interest, escrow and principal. `None` when nothing says what they are.
	pub parts: Option<(Money, Money, Money)>,
	/// It waits for the person instead of adding itself.
	pub asks: bool,
}

impl Loans<'_, '_> {
	/// Something says what part of the date's payment is interest and escrow.
	fn knows_split(
		&mut self,
		id: &ScheduleId,
		ledger: &Ledger,
		lines: &[BillLine],
		date: CivilDate,
	) -> Result<bool, CoreError> {
		let usual = usual_range(self.budget, id);
		for line in lines {
			let Some(loan) = self.loan_line(line)? else {
				continue;
			};
			let today = self.today;
			let book = self.book(&loan, today)?;
			let top = book.takes_interest(id, book.month_of(Some(id), date));
			if top && book.needs_split() && book.find_pattern(id, ledger, usual, true).is_none() {
				return Ok(false);
			}
		}
		Ok(true)
	}
}

/// What the bill's first waiting date would write. `None` when it pays no
/// loan or nothing waits.
pub fn next_split(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Option<NextSplit>, CoreError> {
	let Some(first) = due_dates(budget, linked, id, today, today)?
		.into_iter()
		.next()
	else {
		return Ok(None);
	};
	let Some(lines) = paying_lines(budget, linked, id, today)? else {
		return Ok(None);
	};
	let ledger = Ledger::new(budget, linked, id);
	let usual = usual_terms(budget, id);
	let Some(terms) = ledger.own_terms(first.date).or(usual) else {
		return Ok(None);
	};
	let mut loans = Loans::new(budget, linked, today);
	let divided = loans.divide(&Toward {
		id,
		ledger: &ledger,
		lines: &lines,
		usual,
		shares: &[(first.date, terms.left_after(first.paid))],
		on: first.date,
		typed: false,
		out: true,
		sides: None,
	})?;
	let Some(divided) = divided else {
		return Ok(None);
	};
	let of = |part: Option<LoanPart>| {
		let lines = divided.lines.iter().filter(|line| line.part == part);
		sum(lines.map(|line| line.amount))
	};
	let known = loans.knows_split(id, &ledger, &lines, first.date)?;
	Ok(Some(NextSplit {
		parts: known.then(|| {
			(
				of(Some(LoanPart::Interest)),
				of(Some(LoanPart::Escrow)),
				of(None),
			)
		}),
		asks: divided.wait.is_some_and(|wait| wait != Wait::PaidOff),
	}))
}
