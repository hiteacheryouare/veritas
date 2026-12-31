//! Bank rows an import can put toward a bill's date (docs/finance/loans.md
//! LN-5.8). The review offers and the person chooses: nothing is paid down
//! without them.

use std::collections::{BTreeMap, BTreeSet};

use chrono::Days;
use veritas_domain::{
	AccountId, BillPayment, BudgetData, CivilDate, CoreError, Money, PayeeId, Row, ScheduleId,
	SplitRole, Transaction, TransactionId, payee_key,
};
use veritas_providers::{Review, RowAction, RowStatus, StagedTransactions};
use veritas_rules::{
	BudgetPayees, DueDate, Joins, LinkedRows, OtherSide, PaidLine, PayeeDirectory, Receipt,
	Received, Rest, RuleBook, Sides, paid_window_start,
};

use crate::import::{CHANGED, Choice, Writer, apply_rows};
use crate::transactions::Planned;

/// How far from a bill's date Actual still matches a payment to it.
const WINDOW_DAYS: u64 = 2;

/// The date a row goes toward, and what becomes of the rest of it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TowardBill {
	pub bill: ScheduleId,
	pub date: CivilDate,
	pub rest: Rest,
	/// Which of the loan's own transactions it is, when the offer asked.
	pub sides: Sides,
}

/// One row the review could put toward a bill.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BillOffer {
	/// The row's index in the plan, as a [`Choice`] names it.
	pub row: usize,
	pub bill: ScheduleId,
	pub date: CivilDate,
	/// What the date still needs before the row.
	pub left: Money,
	/// What it needs after it, `None` when the row pays all of it.
	pub short: Option<Money>,
	/// The answer the review starts on when the row leaves some due.
	pub rest: Rest,
	/// The loans with more than one transaction the row could be. A row still
	/// in the file is named by [`file_row`].
	pub asks: Vec<OtherSide>,
}

struct Waiting<'a> {
	bill: ScheduleId,
	payee: Option<PayeeId>,
	/// Who the bank names on a loan's payment.
	lender: Option<&'a str>,
	/// The first date of the paid window.
	from: CivilDate,
	due: DueDate,
	left: Money,
	/// The least that pays what is left in full.
	enough: Money,
	out: bool,
}

fn waiting<'a>(
	data: &'a BudgetData,
	linked: &LinkedRows,
	account: &AccountId,
	through: CivilDate,
	today: CivilDate,
) -> Result<Vec<Waiting<'a>>, CoreError> {
	let mut out = Vec::new();
	for schedule in data.schedules.values().filter(|bill| !bill.tombstone) {
		let id = &schedule.id;
		let Some((payee, Some(on), Some(amount))) = veritas_rules::schedule_parts(data, id) else {
			continue;
		};
		let on = data.accounts.get(&on).map_or(&on, |found| &found.id);
		if on != account {
			continue;
		}
		let Some(usual) = veritas_rules::usual_terms(data, id) else {
			continue;
		};
		let lender = crate::transactions::transfer_account(data, payee.as_ref())
			.and_then(|loan| data.account_meta.get(&loan)?.lender.as_deref());
		let ledger = veritas_rules::Ledger::new(data, linked, id);
		for due in veritas_rules::due_dates(data, linked, id, through, today)? {
			let terms = ledger.own_terms(due.date).unwrap_or(usual);
			let left = terms.left_after(due.paid);
			out.push(Waiting {
				bill: id.clone(),
				payee: payee.clone(),
				lender,
				from: paid_window_start(false, false, due.date),
				due,
				left,
				enough: terms.paid_from.checked_sub(due.paid)?,
				out: amount < 0,
			});
		}
	}
	Ok(out)
}

/// What the row would do for the date, or `None` when it can't go there. A loan
/// bill's lines need an envelope each, and its first payment a look at its
/// interest and escrow, which only Mark Paid can ask for. No money goes to a
/// closed account (BL-6 rule 11).
fn fillable(
	data: &BudgetData,
	linked: &LinkedRows,
	due: &Waiting,
	amount: Money,
	date: CivilDate,
	today: CivilDate,
) -> Result<Option<Received>, CoreError> {
	let (bill, on) = (&due.bill, due.due.date);
	let receipt = Receipt {
		amount,
		date,
		rest: Rest::StillDue,
		sides: &Sides::new(),
	};
	let received = veritas_rules::put_toward(data, linked, bill, on, receipt, today)?;
	let payees = received.lines.iter().map(|line| line.payee.as_ref());
	let open = payees
		.chain([due.payee.as_ref()])
		.all(|payee| veritas_rules::other_account_problem(payee, data).is_none());
	let fills = open
		&& !received.split_unknown
		&& crate::loans::check_lines(data, amount, &received.lines).is_ok();
	Ok(fills.then_some(received))
}

/// What an offer calls a row that is still in the file.
pub fn file_row(index: usize) -> TransactionId {
	TransactionId::new(format!("file-row-{index}"))
}

/// The index `id` came from, when [`file_row`] made it.
pub fn file_row_index(id: &TransactionId) -> Option<usize> {
	id.as_str().strip_prefix("file-row-")?.parse().ok()
}

/// `data` with the money the file brings into accounts that bills pay, so an
/// offer can ask which of it a payment is.
pub(crate) fn with_file_rows(
	data: &BudgetData,
	staged: &StagedTransactions,
	reviews: &[(&AccountId, &Review)],
) -> Result<BudgetData, CoreError> {
	let mut paid: BTreeSet<AccountId> = BTreeSet::new();
	for id in data.schedules.keys() {
		let own = veritas_rules::schedule_parts(data, id).and_then(|(payee, ..)| payee);
		let lines = veritas_rules::bill_lines(data, id).unwrap_or_default();
		let payees = lines.into_iter().map(|line| line.payee).chain([own]);
		paid.extend(
			payees.filter_map(|payee| crate::transactions::transfer_account(data, payee.as_ref())),
		);
	}
	let writer = Writer {
		mark_cleared: false,
		now_ms: 0.0,
	};
	let book = RuleBook::new(data);
	let mut work = data.clone();
	for (account, review) in reviews
		.iter()
		.filter(|(account, _)| paid.contains(*account))
	{
		for reviewed in &review.rows {
			let Some(row) = staged.transactions.get(reviewed.index).filter(|row| {
				row.amount > Money::ZERO && reviewed.status.default_action() == RowAction::Add
			}) else {
				continue;
			};
			let ruled = writer.after_rules(&mut work, &book, account, row)?;
			if let Some(ruled) = ruled.filter(|row| row.transfer.is_none()) {
				let row = Row::Transaction(Transaction {
					id: file_row(reviewed.index),
					..ruled
				});
				apply_rows(&mut work, &[row]);
			}
		}
	}
	Ok(work)
}

/// The rows of `review` that could pay a date some bill is waiting on: one
/// equal to what is left of a date, or a smaller one with the bill's payee. A
/// row left out because it matches one already here isn't new money, and one the bill's own
/// rule links and pays whole needs no offer.
pub(crate) fn offers(
	linked_rows: &LinkedRows,
	staged: &StagedTransactions,
	review: &Review,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<BillOffer>, CoreError> {
	let mut rows: Vec<_> = review
		.rows
		.iter()
		.filter(|row| {
			row.status.is_new()
				|| (row.status.allows(RowAction::Add)
					&& !matches!(
						row.status,
						RowStatus::Matched { .. } | RowStatus::Interest(_)
					))
		})
		.filter_map(|row| Some((row.index, staged.transactions.get(row.index)?)))
		.filter(|(_, row)| row.splits.is_empty() && row.amount != Money::ZERO)
		.collect();
	let Some(last) = rows.iter().map(|(_, row)| row.date).max() else {
		return Ok(Vec::new());
	};
	let after = |date: CivilDate| -> Result<CivilDate, CoreError> {
		date.naive()
			.checked_add_days(Days::new(WINDOW_DAYS))
			.map(CivilDate::from)
			.ok_or(CoreError::Overflow)
	};
	// One row with a mistyped year doesn't make every bill list its dates to it.
	let through = after(last)?.min(
		today
			.naive()
			.checked_add_days(Days::new(366))
			.map_or(today, CivilDate::from),
	);
	let data = linked_rows.budget();
	let waiting = waiting(data, linked_rows, account, through, today)?;
	if waiting.is_empty() {
		return Ok(Vec::new());
	}
	rows.sort_by_key(|(index, row)| (row.date, *index));
	let book = RuleBook::new(data);
	let mut with_payees: Option<BudgetData> = None;
	let mut taken: BTreeSet<(&ScheduleId, CivilDate)> = BTreeSet::new();
	let mut out = Vec::new();
	for (index, row) in rows {
		let amount = Money::from_minor(row.amount.minor().saturating_abs());
		let (mut whole, mut part) = (Vec::new(), Vec::new());
		for due in &waiting {
			if due.out != row.amount.is_negative() || row.date < due.from || amount > due.left {
				continue;
			}
			if amount == due.left {
				whole.push(due);
			} else if due.due.own.is_some() || row.date <= after(due.due.date)? {
				part.push(due);
			}
		}
		if whole.is_empty() && part.is_empty() {
			continue;
		}
		let writer = Writer {
			mark_cleared: false,
			now_ms: 0.0,
		};
		let work = with_payees.get_or_insert_with(|| data.clone());
		let ruled = writer.after_rules(work, &book, account, row)?;
		let linked = ruled.as_ref().is_some_and(|row| row.schedule.is_some());
		let moves =
			|payee: Option<&PayeeId>| crate::transactions::transfer_account(data, payee).is_some();
		let payee = ruled.and_then(|row| row.payee);
		let name = payee
			.as_ref()
			.and_then(|id| work.payees.get(id))
			.map(|payee| payee_key(&payee.name));
		let named = |due: &Waiting| {
			let lender = due.lender.map(payee_key);
			(payee.is_some() && due.payee == payee) || (name.is_some() && lender == name)
		};
		// A link that keeps the bank's payee moves nothing to the bill's account.
		let links = |due: &Waiting| linked && (moves(payee.as_ref()) || !moves(due.payee.as_ref()));
		let mut could = whole;
		if could.is_empty() {
			could = part;
			could.retain(|due| named(due));
		}
		could.retain(|due| due.due.own.is_some() || amount < due.enough || !links(due));
		could.sort_by_key(|due| {
			let taken = taken.contains(&(&due.bill, due.due.date));
			(!named(due), taken && amount == due.left, due.due.date)
		});
		for due in could {
			let Some(received) = fillable(data, linked_rows, due, row.amount, row.date, today)?
			else {
				continue;
			};
			let left_over = due.left.checked_sub(amount)?;
			let short = (amount < due.enough && !received.clears).then_some(left_over);
			taken.insert((&due.bill, due.due.date));
			out.push(BillOffer {
				row: index,
				bill: due.bill.clone(),
				date: due.due.date,
				left: due.left,
				short,
				rest: Rest::preselected(row.amount),
				asks: received.joins.asks,
			});
			break;
		}
	}
	out.sort_by_key(|offer| offer.row);
	Ok(out)
}

/// The rows the person put toward a bill, by index. Each must be one the
/// review offers.
pub(crate) fn chosen<'a>(
	offers: &[BillOffer],
	choices: &'a [Choice],
) -> Result<BTreeMap<usize, &'a TowardBill>, CoreError> {
	let mut out = BTreeMap::new();
	for choice in choices {
		let Some(toward) = &choice.toward else {
			continue;
		};
		let offered = offers.iter().any(|offer| {
			offer.row == choice.row && offer.bill == toward.bill && offer.date == toward.date
		});
		if !offered || choice.action != RowAction::Add {
			return Err(CoreError::Invalid(CHANGED.to_owned()));
		}
		out.insert(choice.row, toward);
	}
	Ok(out)
}

/// What becomes of each date once every row put toward it is in: only the last
/// of them can close it.
pub(crate) struct Closing(BTreeMap<(ScheduleId, CivilDate), (usize, Rest)>);

impl Closing {
	pub(crate) fn new(chosen: &BTreeMap<usize, &TowardBill>) -> Self {
		let mut dates = BTreeMap::new();
		for toward in chosen.values() {
			let date = dates.entry((toward.bill.clone(), toward.date));
			let (rows, rest) = date.or_insert((0, Rest::StillDue));
			*rows += 1;
			if toward.rest == Rest::ThatsAll {
				*rest = Rest::ThatsAll;
			}
		}
		Closing(dates)
	}

	/// The next row to be written, with its own answer or, while more are to
	/// come, none yet.
	pub(crate) fn next(&mut self, toward: &TowardBill) -> TowardBill {
		let mut next = toward.clone();
		if let Some((rows, rest)) = self.0.get_mut(&(toward.bill.clone(), toward.date)) {
			*rows = rows.saturating_sub(1);
			next.rest = if *rows == 0 { *rest } else { Rest::StillDue };
		}
		next
	}
}

/// The one line of a bill that moves money to another account whole.
fn whole_transfer(data: &BudgetData, bill: &ScheduleId, amount: Money) -> Option<PaidLine> {
	let (payee, ..) = veritas_rules::schedule_parts(data, bill)?;
	crate::transactions::transfer_account(data, payee.as_ref())?;
	Some(PaidLine {
		amount,
		payee,
		category: crate::bills::envelope(data, bill),
		notes: None,
		loan: None,
		part: None,
		estimate: false,
	})
}

/// The row the other account's own file already brought in for this move, the
/// nearest by date. One filed or linked to a bill is something else.
fn far_side<'a>(
	data: &'a BudgetData,
	row: &Transaction,
	lines: &[PaidLine],
) -> Option<&'a Transaction> {
	let [line] = lines else { return None };
	let to = crate::transactions::transfer_account(data, line.payee.as_ref())
		.filter(|_| line.loan.is_none())?;
	let apart = |other: &Transaction| (other.date.naive() - row.date.naive()).num_days().abs();
	data.transactions
		.values()
		.filter(|other| {
			other.account == to
				&& other.amount.checked_add(row.amount).ok() == Some(Money::ZERO)
				&& other.transfer.is_none()
				&& other.split == SplitRole::None
				&& !other.starting_balance
				&& other.category.is_none()
				&& other.schedule.is_none()
				&& !data.bill_payments.contains_key(&other.id)
				&& !other.tombstone
				&& apart(other) <= veritas_domain::MATCH_WINDOW_DAYS
		})
		.min_by_key(|other| (apart(other), other.date, &other.id))
}

/// A loan's payment carries the lender's name. Its lines go to the loan.
fn lender_payee(data: &BudgetData, payee: Option<&PayeeId>) -> (Vec<Row>, Option<PayeeId>) {
	let Some(loan) = crate::transactions::transfer_account(data, payee) else {
		return (Vec::new(), payee.cloned());
	};
	let lender = data
		.account_meta
		.get(&loan)
		.and_then(|meta| meta.lender.as_deref());
	let mut payees = BudgetPayees::new(data, || PayeeId::new(veritas_actual::new_id()));
	let found = lender.and_then(|name| payees.find_or_create(name));
	(crate::transactions::made_payees(&payees), found)
}

fn split_rows(
	data: &BudgetData,
	bill: &ScheduleId,
	row: &Transaction,
	own: Option<&PayeeId>,
	lines: &[PaidLine],
	joins: &Joins,
) -> Result<Vec<Row>, CoreError> {
	let book = RuleBook::new(data);
	let of_bill = veritas_rules::schedule_parts(data, bill).and_then(|(payee, ..)| payee);
	let carried = [own, of_bill.as_ref()];
	let mut split = crate::transactions::with_paid_lines(data, row, carried, lines, &book)?;
	crate::loans::join_rows(data, &mut split.rows, joins);
	let mut rows = crate::loans::posted_parts(&split, lines);
	rows.extend(split.rows);
	Ok(rows)
}

/// A row that pays a loan, split into its lines and named for the lender.
pub(crate) fn divided(
	data: &BudgetData,
	bill: &ScheduleId,
	row: &Transaction,
	lines: &[PaidLine],
	joins: &Joins,
) -> Result<Vec<Row>, CoreError> {
	let own = row.payee.as_ref();
	let (mut rows, payee) = lender_payee(data, own);
	let row = Transaction {
		payee,
		..row.clone()
	};
	let with_payees = crate::writes::applied(data, &rows);
	rows.extend(split_rows(&with_payees, bill, &row, own, lines, joins)?);
	Ok(rows)
}

/// Whether the date's payments come to its whole amount.
fn has_nothing_left(
	data: &BudgetData,
	linked: &LinkedRows,
	bill: &ScheduleId,
	date: CivilDate,
) -> bool {
	let ledger = veritas_rules::Ledger::new(data, linked, bill);
	let terms = ledger
		.own_terms(date)
		.or_else(|| veritas_rules::usual_terms(data, bill));
	terms.map_or(!ledger.unpaid(date), |terms| {
		ledger.paid(date) >= terms.amount
	})
}

/// Links a row `data` doesn't hold yet to the bill's date, as Mark Paid
/// would have written it.
pub(crate) fn put_toward(
	data: &BudgetData,
	toward: &TowardBill,
	planned: &mut Planned,
	today: CivilDate,
) -> Result<(), CoreError> {
	let Some(row) = planned.rows.iter_mut().find_map(|row| match row {
		Row::Transaction(row) if row.id == planned.id => Some(row),
		_ => None,
	}) else {
		return Err(CoreError::Internal("the row wasn't planned".to_owned()));
	};
	// Other rows in this import may have paid it.
	let linked = LinkedRows::new(data);
	if has_nothing_left(data, &linked, &toward.bill, toward.date) {
		return Err(CoreError::Invalid(CHANGED.to_owned()));
	}
	let received = veritas_rules::put_toward(
		data,
		&linked,
		&toward.bill,
		toward.date,
		Receipt {
			amount: row.amount,
			date: row.date,
			rest: toward.rest,
			sides: &toward.sides,
		},
		today,
	)?;
	received.joins.check(data)?;
	row.schedule = received.keeps_id.then(|| toward.bill.clone());
	let mut lines = received.lines;
	if lines.is_empty() && row.transfer.is_none() {
		lines.extend(whole_transfer(data, &toward.bill, row.amount));
	}
	if row.split == SplitRole::None && !lines.is_empty() {
		let whole = matches!(&lines[..], [line] if line.part.is_none());
		let own = row.payee.clone();
		let (made, payee) = if whole {
			let is_ordinary =
				|own: &PayeeId| crate::transactions::transfer_account(data, Some(own)).is_none();
			(Vec::new(), own.clone().filter(is_ordinary))
		} else {
			lender_payee(data, own.as_ref())
		};
		let row = Transaction {
			transfer: None,
			payee,
			..row.clone()
		};
		planned.rows.retain(|kept| {
			!matches!(kept, Row::Transaction(kept)
				if kept.id == row.id || kept.transfer.as_ref() == Some(&row.id))
		});
		planned.rows.extend(made);
		if let Some(other) = far_side(data, &row, &lines) {
			let ids = [row.id.clone(), other.id.clone()];
			let row = Row::Transaction(Transaction {
				category: lines[0].category.clone(),
				..row
			});
			let mut rows = planned.rows.clone();
			rows.push(row);
			let with_row = crate::writes::applied(data, &rows);
			let linked = crate::make_transfer::make_transfer(&with_row, &ids, None, today)?;
			planned.rows.extend(linked);
		} else {
			let with_payees = crate::writes::applied(data, &planned.rows);
			let split = split_rows(
				&with_payees,
				&toward.bill,
				&row,
				own.as_ref(),
				&lines,
				&received.joins,
			)?;
			planned.rows.extend(split);
		}
	} else if row.category.is_none() && row.split == SplitRole::None && row.transfer.is_none() {
		row.category = crate::bills::envelope(data, &toward.bill)
			.filter(|_| !crate::transactions::off_budget(data, &row.account));
	}
	planned.rows.push(Row::BillPayment(
		BillPayment {
			transaction: planned.id.clone(),
			bill: toward.bill.clone(),
			date: toward.date,
			through: None,
			undivided: false,
		}
		.into(),
	));
	let book = RuleBook::new(data);
	let settled = crate::bills::plan_rows(data, received.plan, &[], &book, 0.0)?;
	planned.rows.extend(settled.rows);
	Ok(())
}
