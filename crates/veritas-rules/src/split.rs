//! What a bill payment is made of (docs/finance/loans.md LN-3, LN-16): the
//! bill's lines, and for each one that pays a loan its interest, escrow and
//! principal. Posting, Mark Paid and the forecast all divide money here.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, AccountKind, AccountLabel, BudgetData, CategoryId, CategoryKind, CivilDate,
	CoreError, LoanPart, LoanPaymentPart, Money, PayeeId, ScheduleId, SplitRole, Transaction,
	TransactionId, YearMonth, placement,
};

use crate::bill::read_bill;
use crate::bills_page::{live, on_budget, owner};
use crate::ledger::{Ledger, Terms, due_dates, usual_terms};
use crate::lines::{BillLine, Division, bill_lines};
use crate::linked::LinkedRows;
use crate::posting::{bill_dates, schedule_parts};

/// `round_half_up(base x rate_e8 / 1200000000)` (interest.md INT-4.2), as
/// magnitudes. `rate_e8` is the yearly rate times 100,000,000.
pub fn month_interest(owed: Money, rate_e8: i64) -> Money {
	let product = i128::from(owed.minor().max(0)) * i128::from(rate_e8.max(0));
	let rounded = (product + 600_000_000) / 1_200_000_000;
	Money::from_minor(i64::try_from(rounded).unwrap_or(i64::MAX))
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

pub(crate) fn children<'a>(budget: &'a BudgetData, row: &Transaction) -> Vec<&'a Transaction> {
	if row.split != SplitRole::Parent {
		return Vec::new();
	}
	let mut found: Vec<&Transaction> = budget
		.transactions
		.values()
		.filter(|child| {
			!child.tombstone
				&& matches!(&child.split, SplitRole::Child { parent } if *parent == row.id)
		})
		.collect();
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
	let meta = budget.account_meta.get(account);
	let pinned = meta.and_then(|meta| meta.kind);
	let labelled = meta
		.and_then(|meta| meta.label.as_deref())
		.and_then(AccountLabel::from_code)
		.map(AccountLabel::kind);
	if pinned.or(labelled) == Some(AccountKind::Asset) {
		return Ok(false);
	}
	let paid = || {
		budget
			.loan_payment_parts
			.values()
			.any(|part| !part.tombstone && part.loan.as_ref() == Some(account))
	};
	Ok(labelled == Some(AccountKind::Liability)
		|| placement(budget, account, linked.balance_on(&found.id, today)?).liability
		|| paid())
}

/// The lines a bill's money goes to. A bill without lines has one when it pays
/// a loan. `None` for any other bill.
pub fn paying_lines(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Option<Vec<BillLine>>, CoreError> {
	let Some((payee, account, amount)) = schedule_parts(budget, id) else {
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
	let pays = amount.unwrap_or(0) < 0
		&& on_budget(budget, account.as_ref())
		&& is_loan(budget, linked, loan, today)?;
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
		}
	}
}

/// One payment out of the budget toward a loan, as magnitudes.
#[derive(Clone, Debug)]
struct Paid {
	row: Option<TransactionId>,
	on: CivilDate,
	order: f64,
	bill: Option<ScheduleId>,
	/// The bill's dates its row pays, oldest first. Empty without a record.
	dates: Vec<CivilDate>,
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
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Pattern {
	interest: Money,
	escrow: Money,
	total: Money,
	/// What the bill was last paid with, which a payment closed short leaves
	/// apart from the pattern.
	last: Money,
}

#[derive(Clone, Debug)]
struct PayingBill {
	id: ScheduleId,
	takes_interest: bool,
	unpaid: BTreeSet<CivilDate>,
}

/// One loan's balance and payments, and the bills that pay it.
#[derive(Clone, Debug)]
pub(crate) struct LoanBook {
	pub(crate) loan: AccountId,
	rate_e8: Option<i64>,
	mortgage: bool,
	/// Closed, or marked as not being paid.
	takes_nothing: bool,
	rows: Vec<(CivilDate, Money)>,
	payments: Vec<Paid>,
	bills: Vec<PayingBill>,
	interest_category: Option<CategoryId>,
	escrow_category: Option<CategoryId>,
	patterns: BTreeMap<ScheduleId, Option<Pattern>>,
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
		today: CivilDate,
		through: CivilDate,
	) -> Result<LoanBook, CoreError> {
		let meta = budget.account_meta.get(loan);
		let label = meta
			.and_then(|meta| meta.label.as_deref())
			.and_then(AccountLabel::from_code);
		let mut book = LoanBook {
			loan: loan.clone(),
			rate_e8: meta
				.and_then(|meta| meta.loan_rate_bps)
				.map(|rate| rate.saturating_mul(10_000)),
			mortgage: !matches!(
				label,
				Some(
					AccountLabel::StudentLoan
						| AccountLabel::AutoLoan
						| AccountLabel::PersonalLoan
						| AccountLabel::OtherLoan
				)
			),
			takes_nothing: budget
				.accounts
				.get(loan)
				.is_none_or(|account| account.closed || account.tombstone),
			rows: Vec::new(),
			payments: Vec::new(),
			bills: Vec::new(),
			interest_category: None,
			escrow_category: None,
			patterns: BTreeMap::new(),
			today,
		};
		book.read_payments(budget, linked)?;
		book.read_bills(budget, linked, through)?;
		Ok(book)
	}

	fn read_payments(&mut self, budget: &BudgetData, linked: &LinkedRows) -> Result<(), CoreError> {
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
		for row in budget.transactions.values() {
			if row.account != self.loan || row.split == SplitRole::Parent || !live(budget, row) {
				continue;
			}
			self.rows.push((row.date, row.amount));
			let Some(other) = row
				.transfer
				.as_ref()
				.and_then(|id| budget.transactions.get(id))
				.filter(|_| row.amount > Money::ZERO)
			else {
				continue;
			};
			match &other.split {
				SplitRole::Child { parent } => paying.insert(parent),
				_ => paying.insert(&other.id),
			};
		}
		let mut lines: BTreeMap<&TransactionId, Vec<&Transaction>> = BTreeMap::new();
		for row in budget.transactions.values().filter(|row| !row.tombstone) {
			if let SplitRole::Child { parent } = &row.split
				&& paying.contains(parent)
			{
				lines.entry(parent).or_default().push(row);
			}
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
			let own = std::slice::from_ref(&row);
			let children = lines.get(id).map_or(own, Vec::as_slice);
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
			let mut settled = true;
			if let Some(payment) = budget.bill_payments.get(id) {
				let ledger = ledgers
					.entry(&payment.bill)
					.or_insert_with(|| Ledger::new(budget, linked, &payment.bill));
				dates = ledger
					.shares()
					.iter()
					.filter(|share| share.row.id == *id)
					.map(|share| share.date)
					.collect();
				dates.sort();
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
			self.payments.push(Paid {
				row: Some(id.clone()),
				on: row.date,
				order: row.sort_order,
				bill,
				dates,
				settled,
				interest: of(Some(LoanPart::Interest)),
				escrow: of(Some(LoanPart::Escrow)),
				principal,
				total,
				clear: !parts.is_empty() || !unnamed || has_lines,
				split: !parts.is_empty(),
			});
		}
		let [interest, escrow] = latest;
		self.interest_category = interest.map(|(.., category)| category);
		self.escrow_category = escrow.map(|(.., category)| category);
		self.payments
			.sort_by(|a, b| a.on.cmp(&b.on).then(a.order.total_cmp(&b.order)));
		Ok(())
	}

	/// LN-3: of several bills on one loan, only the one paying it the most a
	/// month takes interest.
	fn read_bills(
		&mut self,
		budget: &BudgetData,
		linked: &LinkedRows,
		through: CivilDate,
	) -> Result<(), CoreError> {
		let mut found = Vec::new();
		for schedule in budget.schedules.values().filter(|s| !s.tombstone) {
			let id = &schedule.id;
			let Some(lines) = paying_lines(budget, linked, id, self.today)? else {
				continue;
			};
			let usual = usual_terms(budget, id).map_or(Money::ZERO, |terms| terms.amount);
			let to_loan =
				|line: &BillLine| transfer_to(budget, line.payee.as_ref()) == Some(&self.loan);
			if !lines.iter().any(to_loan) {
				continue;
			}
			let division = Division {
				lines: &lines,
				usual,
				loans: vec![false; lines.len()],
			};
			let each = sum(division
				.whole(usual)
				.unwrap_or_default()
				.into_iter()
				.zip(&lines)
				.filter(|(_, line)| to_loan(line))
				.map(|(amount, _)| amount));
			let unpaid: BTreeSet<CivilDate> = due_dates(budget, linked, id, through, self.today)?
				.into_iter()
				.map(|due| due.date)
				.filter(|date| *date <= through)
				.collect();
			if schedule.completed && unpaid.is_empty() {
				continue;
			}
			let yearly = i128::from(each.minor()) * most_a_year(budget, id, self.today)?;
			found.push((id.clone(), yearly, unpaid));
		}
		let most = found.iter().map(|(_, yearly, _)| *yearly).max();
		self.bills = found
			.into_iter()
			.map(|(id, yearly, unpaid)| PayingBill {
				id,
				takes_interest: Some(yearly) == most,
				unpaid,
			})
			.collect();
		Ok(())
	}

	pub(crate) fn owed(&self, on: CivilDate) -> Money {
		let balance = self
			.rows
			.iter()
			.filter(|(date, _)| *date <= on)
			.fold(0i64, |all, (_, amount)| all.saturating_add(amount.minor()));
		Money::from_minor(balance.saturating_neg().max(0))
	}

	fn takes_interest(&self, bill: &ScheduleId) -> bool {
		self.bills
			.iter()
			.find(|paying| paying.id == *bill)
			.is_none_or(|paying| paying.takes_interest)
	}

	/// The interest of one month before anything paid toward it.
	fn interest_of(&self, month: YearMonth, rate_e8: i64, as_of: CivilDate) -> Money {
		let start = month.first_day();
		let cutoff = if start <= as_of {
			start.naive().pred_opt().map_or(start, CivilDate::from)
		} else {
			as_of
		};
		let early = self
			.payments
			.iter()
			.filter(|paid| paid.on <= cutoff)
			.filter(|paid| paid.dates.iter().any(|date| date.year_month() == month))
			.map(|paid| paid.principal);
		month_interest(more(self.owed(cutoff), sum(early)), rate_e8)
	}

	/// A payment's interest or escrow, counted for its dates oldest first.
	fn spread(
		paid: &Paid,
		amount: Money,
		each: impl Fn(CivilDate) -> Money,
	) -> Vec<(CivilDate, Money)> {
		let mut left = amount;
		let last = paid.dates.len().saturating_sub(1);
		paid.dates
			.iter()
			.enumerate()
			.map(|(at, date)| {
				let share = if at == last {
					left
				} else {
					left.min(each(*date))
				};
				left = less(left, share);
				(*date, share)
			})
			.collect()
	}

	fn paid_toward(
		&self,
		bill: &ScheduleId,
		date: CivilDate,
		amount: impl Fn(&Paid) -> Money,
		each: impl Fn(CivilDate) -> Money,
	) -> Money {
		sum(self
			.payments
			.iter()
			.filter(|paid| paid.bill.as_ref() == Some(bill) && paid.dates.contains(&date))
			.flat_map(|paid| Self::spread(paid, amount(paid), &each))
			.filter(|(of, _)| *of == date)
			.map(|(_, share)| share))
	}

	/// What `date` still has to pay before any principal.
	fn charges(&self, bill: &ScheduleId, date: CivilDate, as_of: CivilDate) -> Charges {
		let pattern = self.patterns.get(bill).copied().flatten();
		let escrow = pattern.map_or(Money::ZERO, |pattern| pattern.escrow);
		let escrow = less(
			escrow,
			self.paid_toward(bill, date, |paid| paid.escrow, |_| escrow),
		);
		if !self.takes_interest(bill) {
			return Charges {
				interest: Money::ZERO,
				escrow,
			};
		}
		let Some(rate_e8) = self.rate_e8 else {
			let interest = pattern.map_or(Money::ZERO, |pattern| pattern.interest);
			return Charges {
				interest: less(
					interest,
					self.paid_toward(bill, date, |paid| paid.interest, |_| interest),
				),
				escrow,
			};
		};
		let month = date.year_month();
		let whole = |date: CivilDate| self.interest_of(date.year_month(), rate_e8, as_of);
		let own = self.paid_toward(bill, date, |paid| paid.interest, whole);
		let of_month = sum(self.payments.iter().flat_map(|paid| {
			if paid.dates.is_empty() {
				return if paid.on.year_month() == month {
					vec![paid.interest]
				} else {
					Vec::new()
				};
			}
			Self::spread(paid, paid.interest, whole)
				.into_iter()
				.filter(|(date, _)| date.year_month() == month)
				.map(|(_, share)| share)
				.collect()
		}));
		let left = less(whole(date), less(of_month, own));
		let mut waiting: BTreeSet<(CivilDate, &ScheduleId)> = self
			.bills
			.iter()
			.filter(|paying| paying.takes_interest)
			.flat_map(|paying| paying.unpaid.iter().map(move |date| (*date, &paying.id)))
			.filter(|(date, _)| date.year_month() == month)
			.collect();
		waiting.insert((date, bill));
		let count = i64::try_from(waiting.len()).unwrap_or(1);
		let at = waiting
			.iter()
			.position(|one| *one == (date, bill))
			.and_then(|at| i64::try_from(at).ok())
			.unwrap_or(0);
		let share = left.minor() / count + i64::from(at < left.minor() % count);
		Charges {
			interest: less(Money::from_minor(share), own),
			escrow,
		}
	}

	/// LN-3's pattern: this bill's latest date paid in full, all its rows
	/// together, or else the loan's latest payment. A row that paid several
	/// dates is never one.
	fn find_pattern(
		&self,
		bill: &ScheduleId,
		ledger: &Ledger,
		usual: Option<Terms>,
	) -> Option<Pattern> {
		let top = self.takes_interest(bill);
		let usable = |paid: &&Paid| paid.clear && (paid.split || !self.mortgage || !top);
		let mut own: BTreeMap<CivilDate, (Vec<&Paid>, Option<Money>)> = BTreeMap::new();
		for paid in self
			.payments
			.iter()
			.filter(|paid| paid.row.is_some() && paid.bill.as_ref() == Some(bill))
		{
			match paid.dates.as_slice() {
				[] => own.entry(paid.on).or_default().0.push(paid),
				[date] if ledger.settled(*date) => {
					let entry = own.entry(*date).or_default();
					entry.0.push(paid);
					entry.1 = Some(ledger.paid(*date));
				}
				_ => {}
			}
		}
		own.retain(|date, (rows, _)| {
			!self.payments.iter().any(|paid| {
				paid.bill.as_ref() == Some(bill)
					&& paid.dates.len() > 1
					&& paid.dates.contains(date)
			}) && rows.iter().all(|paid| paid.clear)
				&& rows.iter().any(|paid| usable(paid))
		});
		let total = |rows: &[&Paid]| sum(rows.iter().map(|paid| paid.total));
		let last = own.values().next_back().map(|(rows, _)| total(rows));
		let in_full = |(_, paid): &&(Vec<&Paid>, Option<Money>)| {
			usual.is_none_or(|usual| paid.is_none_or(|paid| paid >= usual.paid_from))
		};
		let chosen =
			own.values()
				.rev()
				.find(in_full)
				.or_else(|| own.values().next_back())
				.map(|(rows, _)| rows.clone())
				.or_else(|| {
					let whole =
						|paid: &&Paid| paid.row.is_some() && paid.settled && paid.dates.len() < 2;
					let any = self.payments.iter().rev().filter(whole).find(usable)?;
					let with_it = self.payments.iter().filter(whole).filter(|paid| {
						paid.row == any.row
							|| (!any.dates.is_empty()
								&& paid.bill == any.bill && paid.dates == any.dates)
					});
					top.then(|| with_it.collect())
				})?;
		Some(Pattern {
			interest: sum(chosen.iter().map(|paid| paid.interest)),
			escrow: sum(chosen.iter().map(|paid| paid.escrow)),
			total: total(&chosen),
			last: last.unwrap_or_else(|| total(&chosen)),
		})
	}

	fn waits(&self, bill: &ScheduleId, whole: Money, charges: Charges) -> Option<Wait> {
		let pattern = self.patterns.get(bill).copied().flatten();
		let ever = || self.payments.iter().any(|paid| paid.interest > Money::ZERO);
		let top = self.takes_interest(bill);
		let unknown = top && self.rate_e8.is_none() && !ever();
		let no_split = top && self.mortgage && pattern.is_none();
		let no_envelope = (charges.interest > Money::ZERO && self.interest_category.is_none())
			|| (charges.escrow > Money::ZERO && self.escrow_category.is_none());
		if unknown || no_split || no_envelope {
			return Some(Wait::FirstPayment);
		}
		let pattern = pattern.filter(|pattern| pattern.escrow > Money::ZERO)?;
		(pattern.total != whole).then_some(Wait::Amount {
			last: pattern.last,
			now: whole,
		})
	}
}

fn pays_principal(budget: &BudgetData, category: &CategoryId) -> bool {
	let category = budget.resolve_category(category).unwrap_or(category);
	budget.category_kind(category) == CategoryKind::DebtPrincipal
}

fn turned(amount: Money) -> Money {
	Money::from_minor(amount.minor().saturating_neg())
}

fn month_end(date: CivilDate) -> CivilDate {
	date.year_month()
		.offset(1)
		.ok()
		.and_then(|next| next.first_day().naive().pred_opt())
		.map_or(date, CivilDate::from)
}

/// The more of a bill's dates in the year before `today` and in the year
/// after, so neither a new bill nor one about to end looks smaller than it is.
fn most_a_year(budget: &BudgetData, id: &ScheduleId, today: CivilDate) -> Result<i128, CoreError> {
	let days = |days: i64| {
		today
			.naive()
			.checked_add_signed(chrono::Duration::days(days))
			.map(CivilDate::from)
			.ok_or(CoreError::Overflow)
	};
	let within = |from: CivilDate, to: CivilDate| {
		bill_dates(budget, id, from, to)
			.unwrap_or_default()
			.into_iter()
			.filter(|date| (from..=to).contains(date))
			.count()
	};
	let most = within(days(-365)?, days(-1)?).max(within(today, days(364)?));
	Ok(i128::try_from(most.max(1)).unwrap_or(1))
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
}

/// A payment's lines, and why it waits for the person instead of posting.
#[derive(Clone, Debug, PartialEq, Eq)]
pub(crate) struct Divided {
	/// As magnitudes, lines of 0 left out.
	pub(crate) lines: Vec<PaidLine>,
	pub(crate) wait: Option<Wait>,
	/// Interest and escrow each loan is due that the payment doesn't cover.
	pub(crate) uncovered: Vec<(AccountId, Money)>,
}

/// The loans the bills of one plan pay, each read once, with what the plan has
/// already posted to them.
pub(crate) struct Loans<'a, 'r> {
	budget: &'a BudgetData,
	linked: &'a LinkedRows<'r>,
	today: CivilDate,
	through: CivilDate,
	books: BTreeMap<AccountId, LoanBook>,
}

impl<'a, 'r> Loans<'a, 'r> {
	pub(crate) fn new(
		budget: &'a BudgetData,
		linked: &'a LinkedRows<'r>,
		today: CivilDate,
	) -> Self {
		Loans {
			budget,
			linked,
			today,
			through: month_end(today),
			books: BTreeMap::new(),
		}
	}

	/// The book of `loan` with every bill's waiting dates through the month of
	/// `date`.
	fn book(&mut self, loan: &AccountId, date: CivilDate) -> Result<&mut LoanBook, CoreError> {
		let through = month_end(date);
		if through > self.through {
			self.through = through;
			self.books.clear();
		}
		if !self.books.contains_key(loan) {
			let book = LoanBook::new(self.budget, self.linked, loan, self.today, self.through)?;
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
		paying_lines(self.budget, self.linked, id, self.today)
			.ok()
			.flatten()
			.is_some_and(|lines| self.pays_any(&lines).unwrap_or(false))
	}

	/// Drops what the plan has posted so far.
	pub(crate) fn forget(&mut self) {
		self.books.clear();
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
		Ok((principal && off_budget) || is_loan(self.budget, self.linked, account, self.today)?)
	}

	/// Divides one row's money. `None` leaves the row's lines as the rules
	/// wrote them.
	pub(crate) fn divide(&mut self, toward: &Toward) -> Result<Option<Divided>, CoreError> {
		let loans: Vec<Option<AccountId>> = toward
			.lines
			.iter()
			.map(|line| self.loan_line(line))
			.collect::<Result<_, _>>()?;
		let total = |date: CivilDate, share: Money| {
			toward
				.ledger
				.own_terms(date)
				.or(toward.usual)
				.map_or(share, |terms| terms.amount)
		};
		let Some(first) = toward.shares.first() else {
			return Ok(None);
		};
		let division = Division {
			lines: toward.lines,
			usual: toward
				.usual
				.map_or_else(|| total(first.0, first.1), |terms| terms.amount),
			loans: loans.iter().map(Option::is_some).collect(),
		};
		if !division.one_way() {
			return Ok(None);
		}
		let mut wait = None;
		let mut amounts = vec![Money::ZERO; toward.lines.len()];
		let mut whole = amounts.clone();
		for (date, share) in toward.shares {
			let total = total(*date, *share);
			let on_date = division.whole(total);
			if on_date.is_none() {
				wait = Some(Wait::Lines);
			}
			let filled = division.filled(self.budget, toward.ledger, *date, total);
			for (amount, part) in amounts
				.iter_mut()
				.zip(division.part(total, &filled, *share))
			{
				*amount = more(*amount, part);
			}
			for (sum, one) in whole.iter_mut().zip(on_date.unwrap_or_default()) {
				*sum = more(*sum, one);
			}
		}
		let as_of = toward.on.max(self.today);
		let latest = toward
			.shares
			.iter()
			.map(|(date, _)| *date)
			.max()
			.unwrap_or(first.0)
			.max(self.today);
		let mut charges: BTreeMap<AccountId, Charges> = BTreeMap::new();
		let mut room: BTreeMap<AccountId, Money> = BTreeMap::new();
		for loan in loans.iter().flatten() {
			if charges.contains_key(loan) {
				continue;
			}
			let (ledger, usual) = (toward.ledger, toward.usual);
			let book = self.book(loan, latest)?;
			if !book.patterns.contains_key(toward.id) {
				let pattern = book.find_pattern(toward.id, ledger, usual);
				book.patterns.insert(toward.id.clone(), pattern);
			}
			let mut all = Charges::default();
			for (date, _) in toward.shares {
				let one = book.charges(toward.id, *date, as_of);
				all.interest = more(all.interest, one.interest);
				all.escrow = more(all.escrow, one.escrow);
			}
			let owed = book.owed(toward.on).min(book.owed(as_of));
			let takes = if owed == Money::ZERO || book.takes_nothing {
				Money::ZERO
			} else {
				more(owed, more(all.interest, all.escrow))
			};
			charges.insert(loan.clone(), all);
			room.insert(loan.clone(), takes);
		}
		let left_over = hold_to_room(&mut amounts, &loans, &mut room, division.rest());
		if toward.typed && left_over > Money::ZERO {
			let line = if loans[division.rest()].is_some() {
				division.rest()
			} else {
				loans.iter().position(Option::is_some).unwrap_or(0)
			};
			amounts[line] = more(amounts[line], left_over);
		}
		let mut lines = Vec::new();
		for ((line, loan), (amount, whole)) in toward
			.lines
			.iter()
			.zip(&loans)
			.zip(amounts.iter().zip(&whole))
		{
			let Some(loan) = loan else {
				push(&mut lines, *amount, line, line.category.clone(), None, None);
				continue;
			};
			if *amount == Money::ZERO {
				continue;
			}
			let book = &self.books[loan];
			let owes = charges.entry(loan.clone()).or_default();
			if wait.is_none() {
				wait = book.waits(toward.id, *whole, *owes);
			}
			let interest = owes.interest.min(*amount);
			let escrow = owes.escrow.min(less(*amount, interest));
			*owes = Charges {
				interest: less(owes.interest, interest),
				escrow: less(owes.escrow, escrow),
			};
			for (amount, part, category) in [
				(interest, LoanPart::Interest, &book.interest_category),
				(escrow, LoanPart::Escrow, &book.escrow_category),
			] {
				push(
					&mut lines,
					amount,
					line,
					category.clone(),
					Some(loan),
					Some(part),
				);
			}
			let principal = less(*amount, more(interest, escrow));
			let envelope = line
				.category
				.clone()
				.filter(|category| pays_principal(self.budget, category));
			if principal > Money::ZERO && envelope.is_none() && wait.is_none() {
				wait = Some(Wait::Envelope);
			}
			push(&mut lines, principal, line, envelope, Some(loan), None);
		}
		if lines.is_empty() {
			wait = Some(Wait::PaidOff);
		}
		let uncovered = charges
			.into_iter()
			.map(|(loan, left)| (loan, more(left.interest, left.escrow)))
			.filter(|(loan, left)| {
				*left > Money::ZERO && lines.iter().any(|line| line.loan.as_ref() == Some(loan))
			})
			.collect();
		Ok(Some(Divided {
			lines,
			wait,
			uncovered,
		}))
	}

	/// Counts a row the plan has posted, so the next date sees it.
	pub(crate) fn posted(
		&mut self,
		id: &ScheduleId,
		dates: &[CivilDate],
		on: CivilDate,
		lines: &[PaidLine],
	) {
		for book in self.books.values_mut() {
			let of = |part: Option<LoanPart>| {
				sum(lines
					.iter()
					.filter(|line| line.loan.as_ref() == Some(&book.loan) && line.part == part)
					.map(|line| Money::from_minor(line.amount.minor().saturating_abs())))
			};
			let interest = of(Some(LoanPart::Interest));
			let escrow = of(Some(LoanPart::Escrow));
			let fees = of(Some(LoanPart::Fees));
			let principal = of(None);
			for paying in book.bills.iter_mut().filter(|paying| paying.id == *id) {
				paying.unpaid.retain(|date| !dates.contains(date));
			}
			let total = sum([interest, escrow, fees, principal].into_iter());
			if total == Money::ZERO {
				continue;
			}
			book.rows.push((on, principal));
			book.payments.push(Paid {
				row: None,
				on,
				order: f64::INFINITY,
				bill: Some(id.clone()),
				dates: dates.to_vec(),
				settled: true,
				interest,
				escrow,
				principal,
				total,
				clear: true,
				split: true,
			});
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
		ComingPayments { loans }
	}

	/// The loans among `lines` with no earlier payment that says how this
	/// bill's money is split.
	pub fn unknown(
		&mut self,
		id: &ScheduleId,
		ledger: &Ledger,
		lines: &[BillLine],
	) -> Result<Vec<AccountId>, CoreError> {
		let usual = usual_terms(self.loans.budget, id);
		let mut unknown = Vec::new();
		for line in lines {
			let Some(loan) = self.loans.loan_line(line)? else {
				continue;
			};
			let today = self.loans.today;
			let book = self.loans.book(&loan, today)?;
			if book.takes_interest(id) && book.find_pattern(id, ledger, usual).is_none() {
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
		})?;
		let Some(divided) = divided else {
			let fixed = lines.iter().filter_map(|line| line.amount);
			let rest = coming.left.checked_sub(Money::checked_sum(fixed)?)?;
			let mut all = Vec::new();
			for line in lines {
				let amount = line.amount.unwrap_or(rest);
				push(&mut all, amount, line, line.category.clone(), None, None);
			}
			return Ok(ComingSplit {
				lines: all,
				uncovered: Vec::new(),
			});
		};
		self.loans.posted(id, &[coming.date], on, &divided.lines);
		Ok(ComingSplit {
			lines: divided.lines,
			uncovered: divided.uncovered,
		})
	}
}

fn push(
	lines: &mut Vec<PaidLine>,
	amount: Money,
	line: &BillLine,
	category: Option<CategoryId>,
	loan: Option<&AccountId>,
	part: Option<LoanPart>,
) {
	if amount == Money::ZERO {
		return;
	}
	lines.push(PaidLine {
		amount,
		payee: line.payee.clone().filter(|_| part.is_none()),
		category,
		notes: line.notes.clone(),
		loan: loan.cloned(),
		part,
	});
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
