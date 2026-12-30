//! Posting bills and moving them forward, as Actual's schedule service does
//! (reference/actual/packages/loot-core/src/server/schedules/app.ts:589-825).
//! Everything here is a plan: the transactions to add and the schedule
//! writes, in order. The session applies a plan in one command.

use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};

use chrono::Days;

use veritas_domain::{
	Account, AccountId, BillOccurrence, BillOccurrenceRow, BudgetData, CivilDate, CoreError,
	LoanPart, Money, PayeeId, RuleId, Schedule, ScheduleId, Transaction, TransactionId,
};

use crate::action::{RuleTransaction, SplitLine};
use crate::bill::{schedule_slots, scheduled_amount};
use crate::bills_page::{
	AccountProblem, AmountRange, on_budget, other_account_problem, own_account_problem,
};
use crate::condition::{DateValue, Op, parse_date_value};
use crate::ledger::{
	DueDate, Ledger, Paying, Payment, Reach, Rest, Takes, Terms, due_dates, payment, usual_most,
	usual_terms,
};
use crate::lines::{BillLine, bill_lines};
use crate::linked::LinkedRows;
use crate::run::{PayeeDirectory, RuleBook};
use crate::schedule::{ScheduleStatus, next_date_after, next_date_from, paid_window_start, status};
use crate::sides::{Joins, OtherSide, Sides};
use crate::split::{Divided, Loans, PaidLine, Toward, Wait, transfer_to};
use crate::trigger::{added_transaction, transfers};

/// How a new next date is stored in `schedules_next_date`
/// (`setNextDate`, `app.ts:226-283`).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum NextDateWrite {
	/// `local_next_date = date`, `local_next_date_ts = base_next_date_ts`,
	/// so `v_schedules` reads the local date.
	Local(CivilDate),
	/// `base_next_date = date`, `base_next_date_ts = now`, so the base wins.
	Reset(CivilDate),
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ScheduleWrite {
	NextDate {
		schedule: ScheduleId,
		write: NextDateWrite,
	},
	/// `completed = 1`.
	Complete(ScheduleId),
	/// `completed = 0`, always followed by a reset next date when it changes.
	Restart(ScheduleId),
	/// `metadata.json` `lastScheduleRun = today`: today's run is done
	/// (`app.ts:860-881`). A plan leaves it out when it leaves a bill to
	/// Actual, so Actual runs the service again on its next open.
	ScheduleRunDone(CivilDate),
	/// Clears `lastScheduleRun`, as `allowAutoPostingToRunAgainToday` does
	/// when an auto-post bill is completed or restarted (`app.ts:318-333`),
	/// so the service runs again today.
	ClearScheduleRun,
}

/// A transaction to add for a schedule, after every one of its rules ran.
/// When the payee is a transfer payee the session also creates the other
/// leg, as `addTransactions` does with `runTransfers` (see `trigger::counterpart`).
#[derive(Clone, Debug, PartialEq)]
pub struct Posting {
	pub schedule: ScheduleId,
	pub transaction: RuleTransaction,
	pub applied: Vec<RuleId>,
	/// The bill's date it pays first (LN-5).
	pub pays: CivilDate,
	/// The last one, for a post that pays several.
	pub through: Option<CivilDate>,
	/// Its split lines with the loan parts they are, or none.
	pub lines: Vec<PaidLine>,
	/// Nothing more is due on its dates: it takes every loan the bill pays to 0.
	pub clears: bool,
	/// The loan rows already in the budget that are its other side.
	pub joins: Joins,
}

/// The money a post puts on its bill.
enum Ask<'a> {
	/// What the bill's rules make it, or what is left of a date with an
	/// amount of its own.
	Usual(Option<Money>),
	/// What the person paid, on the dates it pays.
	Typed {
		amount: Money,
		shares: &'a [(CivilDate, Money)],
		lines: Option<&'a [PaidLine]>,
		sides: &'a Sides,
	},
}

/// Why a bill wasn't posted.
enum Stop {
	Left(Box<LeftBill>),
	Shut(AccountProblem),
	Wait(Wait),
	Failed(CoreError),
}

/// What asked for the posting a bill was left over.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum LeftBy {
	/// The daily service, on an auto-post bill that is due or missed.
	/// Actual's own service posts it on its next open, which is why the plan
	/// then leaves out `ScheduleRunDone`.
	Service,
	/// Ryan marking the bill Paid.
	Paid,
	/// Ryan marking an auto-post bill Paid when it is due or missed. Nothing
	/// was written, so Actual's service posts this occurrence at the
	/// scheduled amount on its next open; entering it there too would pay it
	/// twice.
	PaidWhileDue,
	/// "Post transaction" or "Post transaction today".
	PostNow,
}

/// A bill Veritas leaves to Actual (D60): one of its occurrences met a rule
/// Veritas can't run, so the plan holds none of this bill's posts, writes or
/// new payees from this turn.
#[derive(Clone, Debug, PartialEq)]
pub struct LeftBill {
	pub schedule: ScheduleId,
	pub by: LeftBy,
	/// The occurrence as far as Veritas's rules got, for showing only.
	pub partial: RuleTransaction,
	pub undetermined: Vec<RuleId>,
	/// Why each undetermined rule couldn't run, as noun phrases.
	pub reasons: BTreeMap<RuleId, String>,
}

impl LeftBill {
	/// What the bill screen says about it.
	pub fn note(&self) -> String {
		let reasons: Vec<&str> = self
			.undetermined
			.iter()
			.filter_map(|rule| self.reasons.get(rule).map(String::as_str))
			.collect();
		let why = if reasons.is_empty() {
			String::new()
		} else {
			format!(" ({})", reasons.join("; "))
		};
		// Only the service's own case gets posted by Actual without a hand:
		// a Paid or a Post now on any bill, or on an auto-post bill that isn't
		// due yet, waits for Ryan in Actual.
		match self.by {
			LeftBy::Service => format!(
				"Veritas left this bill for Actual: it has settings only Actual can apply{why}. Actual posts it the next time it opens this budget."
			),
			LeftBy::Paid => format!(
				"Veritas didn't record this payment: this bill has settings only Actual can apply{why}. Enter the payment in Actual instead."
			),
			LeftBy::PaidWhileDue => format!(
				"Veritas didn't record this payment: this bill has settings only Actual can apply{why}. Actual posts this bill at its scheduled amount the next time it opens this budget, so don't enter it there as well. Change the amount on that transaction if you paid a different amount."
			),
			LeftBy::PostNow => format!(
				"Veritas didn't post this bill: it has settings only Actual can apply{why}. Use Post transaction on it in Actual instead."
			),
		}
	}
}

/// What to apply, in order. Everything in `posts` and `writes` is safe to
/// apply as it is; `left` only says which bills Actual will post instead.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct SchedulePlan {
	pub posts: Vec<Posting>,
	pub writes: Vec<ScheduleWrite>,
	/// What the plan records about single dates (LN-5).
	pub occurrences: Vec<BillOccurrenceRow>,
	pub left: Vec<LeftBill>,
}

/// What the service reads about one schedule, from its rule the way
/// `v_schedules` and `schedules_json_paths` expose it.
pub(crate) struct Facts<'a> {
	pub(crate) schedule: &'a Schedule,
	pub(crate) payee: Option<PayeeId>,
	pub(crate) account: Option<AccountId>,
	/// `None` when the amount isn't whole cents.
	/// Why Veritas can't hold it when it isn't whole cents or can't be read.
	pub(crate) amount: Result<i64, &'static str>,
	raw_date: Option<Value>,
	/// The rule has a date condition (`is` or `isapprox`), read or not.
	has_date: bool,
	pub(crate) date: Option<DateValue>,
	pub(crate) date_op_is: bool,
}

impl<'a> Facts<'a> {
	pub(crate) fn recurring(&self) -> bool {
		self.raw_date
			.as_ref()
			.and_then(Value::as_object)
			.is_some_and(|config| config.contains_key("frequency"))
	}

	/// `_account` as Actual's service and Post transaction read it, through
	/// AQL: a reference to a deleted or missing account is null
	/// (`aql/compiler.ts:166-187`), so it is cleared here. Returns the live
	/// account, which may be closed: AQL doesn't filter on `closed`.
	fn live_account(&mut self, budget: &'a BudgetData) -> Option<&'a Account> {
		let live = self
			.account
			.as_ref()
			.and_then(|account| budget.accounts.get(account))
			.filter(|account| !account.tombstone);
		if live.is_none() {
			self.account = None;
		}
		live
	}

	/// Whether a row dated `date` pays `occurrence` where it stands
	/// (`getHasTransactionsQuery`).
	fn covers(&self, date: CivilDate, occurrence: CivilDate) -> bool {
		date >= paid_window_start(self.date_op_is, self.schedule.posts_transaction, occurrence)
	}
}

pub(crate) fn facts<'a>(schedule: &'a Schedule, budget: &BudgetData) -> Option<Facts<'a>> {
	let rule = budget.rules.get(&schedule.rule)?;
	let conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).ok()?;
	let slots = schedule_slots(&conditions);
	let value = |slot: Option<usize>| slot.map(|index| conditions[index]["value"].clone());
	let payee = value(slots.payee)
		.and_then(|v| v.as_str().map(PayeeId::new))
		// `v_schedules._payee` is `payee_mapping.targetId`: no row, no payee.
		.and_then(|id| budget.payee_mapping.get(&id).cloned());
	let account = value(slots.account).and_then(|v| v.as_str().map(AccountId::new));
	let raw_date = value(slots.date).filter(|v| !v.is_null());
	let date = slots.date.and_then(|index| {
		let op = conditions[index]["op"].as_str().and_then(Op::from_stored)?;
		parse_date_value(op, conditions[index].get("value")).ok()
	});
	let date_op_is = conditions
		.iter()
		.find(|condition| condition["field"] == "date")
		.is_some_and(|condition| condition["op"] == "is");
	Some(Facts {
		schedule,
		payee,
		account,
		amount: {
			let raw = value(slots.amount);
			scheduled_amount(raw.as_ref()).ok_or(match raw {
				Some(Value::Number(_)) => "a bill amount that isn't whole cents",
				_ => "a bill amount Veritas can't read",
			})
		},
		raw_date,
		has_date: slots.date.is_some(),
		date,
		date_op_is,
	})
}

/// A row this run planned, dated on or after the paid window's start
/// (`getHasTransactionsQuery`; there is no upper bound).
fn has_posted(facts: &Facts, next: Option<CivilDate>, posted: &[Posting]) -> bool {
	next.is_some_and(|next| {
		posted.iter().any(|post| {
			!post.transaction.deleted
				&& post.transaction.schedule.as_ref() == Some(&facts.schedule.id)
				&& facts.covers(post.transaction.date, next)
		})
	})
}

/// Whether the date needs nothing more from the daily run. A date with part
/// paid never posts on its own (LN-5.3).
fn settled(ledger: &Ledger, next: Option<CivilDate>) -> bool {
	next.is_some_and(|next| ledger.touched(next) && ledger.own_terms(next).is_some())
		|| next.is_some_and(|next| !ledger.unpaid(next))
}

fn current_status(
	facts: &Facts,
	next: Option<CivilDate>,
	today: CivilDate,
	ledger: &Ledger,
	posted: &[Posting],
) -> ScheduleStatus {
	// Only paid, due and missed matter to the service, so the upcoming window is moot.
	status(
		next,
		false,
		settled(ledger, next) || has_posted(facts, next, posted),
		7,
		today,
	)
}

/// `setNextDate({advance: true})` through `advanceRecurringScheduleFromNextDate`:
/// the next date after the current one, when it moves.
fn advanced(facts: &Facts, next: Option<CivilDate>) -> Option<CivilDate> {
	let moved = next_date_after(facts.date.as_ref()?, next?).ok()??;
	(Some(moved) != next).then_some(moved)
}

/// How far a plan had come.
struct Mark {
	made: usize,
	posts: usize,
	writes: usize,
	occurrences: usize,
	loans: usize,
}

/// Where the daily run is on one auto-post bill.
struct Turn {
	next: Option<CivilDate>,
	state: ScheduleStatus,
}

struct Planner<'a, 'r> {
	book: &'a RuleBook,
	budget: &'a BudgetData,
	payees: &'a mut dyn PayeeDirectory,
	loans: Loans<'a, 'r>,
	plan: SchedulePlan,
	by: LeftBy,
}

impl Planner<'_, '_> {
	/// `postTransactionForSchedule` through `addTransactions`.
	fn post(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		pays: CivilDate,
		date: CivilDate,
		ask: &Ask,
	) -> Result<(), Stop> {
		let amount = match ask {
			Ask::Usual(left) => *left,
			Ask::Typed { amount, .. } => Some(*amount),
		};
		let Some(account) = facts.account.clone() else {
			return Ok(());
		};
		let scheduled = facts.amount.map(Money::from_minor);
		let draft = RuleTransaction {
			account: account.clone(),
			date,
			amount: amount.or(scheduled.ok()).unwrap_or(Money::ZERO),
			payee: facts.payee.clone(),
			category: None,
			notes: None,
			imported_payee: None,
			cleared: Some(false),
			reconciled: None,
			schedule: Some(facts.schedule.id.clone()),
			deleted: false,
			splits: Vec::new(),
			is_child: false,
		};
		if let (None, Err(problem)) = (amount, scheduled) {
			let rule = facts.schedule.rule.clone();
			return Err(Stop::Left(Box::new(LeftBill {
				schedule: facts.schedule.id.clone(),
				by: self.by,
				partial: draft,
				undetermined: vec![rule.clone()],
				reasons: BTreeMap::from([(rule, problem.to_owned())]),
			})));
		}
		let outcome = self.book.run(&draft, self.budget, self.payees);
		let mut ruled = match outcome.transaction {
			Some(ruled) => added_transaction(ruled, &account),
			None => {
				let mut partial = added_transaction(outcome.partial, &account);
				if let Some(amount) = amount {
					partial.amount = amount;
					partial.date = date;
				}
				return Err(Stop::Left(Box::new(LeftBill {
					schedule: facts.schedule.id.clone(),
					by: self.by,
					partial,
					undetermined: outcome.undetermined,
					reasons: outcome.reasons,
				})));
			}
		};
		// Paid: Ryan's amount and date win over any rule action.
		if let Some(amount) = amount {
			ruled.amount = amount;
			ruled.date = date;
		}
		let (lines, clears, joins) = self.write_lines(facts, ledger, pays, ask, &mut ruled)?;
		// D60: a post Veritas makes is left to Actual whole when its transfer
		// leg's own run can't finish. The leg's payees are never kept.
		for leg in transfers(&ruled, self.budget).legs {
			let made = self.payees.made();
			let outcome = self.book.run(&leg.mirror, self.budget, self.payees);
			self.payees.forget_made_after(made);
			if outcome.transaction.is_none() {
				return Err(Stop::Left(Box::new(LeftBill {
					schedule: facts.schedule.id.clone(),
					by: self.by,
					partial: ruled,
					undetermined: outcome.undetermined,
					reasons: outcome.reasons,
				})));
			}
		}
		self.plan.posts.push(Posting {
			schedule: facts.schedule.id.clone(),
			transaction: ruled,
			applied: outcome.applied,
			pays,
			through: None,
			lines,
			clears,
			joins,
		});
		Ok(())
	}

	/// Divides the money over the bill's lines and the parts of any loan it
	/// pays (LN-3, LN-16), and writes them on the row. Also whether they leave
	/// nothing more to pay.
	fn write_lines(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		pays: CivilDate,
		ask: &Ask,
		row: &mut RuleTransaction,
	) -> Result<(Vec<PaidLine>, bool, Joins), Stop> {
		self.loans.leave_all();
		let given = match ask {
			Ask::Typed { lines, .. } => *lines,
			Ask::Usual(_) => None,
		};
		let id = &facts.schedule.id;
		let Some(lines) = self.lines_of(id, row)? else {
			let given = given.unwrap_or_default();
			if !given.is_empty() {
				self.put_lines(row, given);
			}
			return Ok((given.to_vec(), false, Joins::default()));
		};
		let out = row.amount.is_negative() && on_budget(self.budget, Some(&row.account));
		// The rules divide a bill's usual amount over ordinary lines themselves.
		if matches!(ask, Ask::Usual(None))
			&& !(out && self.loans.pays_any(&lines).map_err(Stop::Failed)?)
		{
			return Ok((Vec::new(), false, Joins::default()));
		}
		let magnitude = Money::from_minor(row.amount.minor().saturating_abs());
		let usual = match ask {
			Ask::Usual(None) => Some(Terms {
				amount: magnitude,
				paid_from: magnitude,
			}),
			_ => usual_terms(self.budget, id),
		};
		let own = [(pays, magnitude)];
		let none = Sides::new();
		let toward = Toward {
			id,
			ledger,
			lines: &lines,
			usual,
			shares: match ask {
				Ask::Typed { shares, .. } => shares,
				Ask::Usual(_) => &own,
			},
			on: row.date,
			typed: matches!(ask, Ask::Typed { .. }),
			out,
			sides: Some(match ask {
				Ask::Typed { sides, .. } => sides,
				Ask::Usual(_) => &none,
			}),
		};
		if let Some(given) = given {
			let joins = self.loans.joins(&toward, given).map_err(Stop::Failed)?;
			let clears = self.loans.clears(&toward, given).map_err(Stop::Failed)?;
			self.put_lines(row, given);
			let given = self.estimated(&toward, given).map_err(Stop::Failed)?;
			return Ok((given, clears, joins));
		}
		let divided = self.loans.divide(&toward).map_err(Stop::Failed)?;
		let Some(Divided {
			mut lines,
			wait,
			joins,
			..
		}) = divided
		else {
			return Ok((Vec::new(), false, Joins::default()));
		};
		let clears = matches!(ask, Ask::Typed { .. })
			&& self.loans.clears(&toward, &lines).map_err(Stop::Failed)?;
		let wait = wait.or((!joins.asks.is_empty()).then_some(Wait::OtherSide));
		if let (Ask::Usual(_), Some(wait)) = (ask, wait) {
			return Err(Stop::Wait(wait));
		}
		let like = row.amount.minor();
		for line in &mut lines {
			line.amount = signed(line.amount, like);
		}
		if let Ask::Usual(_) = ask {
			let total = lines.iter().map(|line| line.amount.minor()).sum();
			row.amount = Money::from_minor(total);
		}
		self.put_lines(row, &lines);
		Ok((lines, clears, joins))
	}

	/// The lines the person left, each tracked loan's interest marked when it
	/// is still what we would have filled in.
	fn estimated(
		&mut self,
		toward: &Toward,
		given: &[PaidLine],
	) -> Result<Vec<PaidLine>, CoreError> {
		let mut given = given.to_vec();
		let tracked = |line: &&mut PaidLine| {
			let loan = line.loan.as_ref();
			line.part == Some(LoanPart::Interest)
				&& loan.is_some_and(|loan| self.budget.tracked_interest(loan).is_some())
		};
		let mut interest: Vec<&mut PaidLine> = given.iter_mut().filter(tracked).collect();
		if interest.is_empty() {
			return Ok(given);
		}
		let ours = self
			.loans
			.divide(toward)?
			.map_or_else(Vec::new, |ours| ours.lines);
		for line in &mut interest {
			line.estimate = ours.iter().any(|own| {
				own.estimate
					&& own.loan == line.loan
					&& own.amount.minor() == line.amount.minor().saturating_abs()
			});
		}
		Ok(given)
	}

	/// The lines a row's money is divided over: the bill's own, with whatever
	/// the person's rules set on them, or one for a bill that pays a loan.
	fn lines_of(
		&self,
		id: &ScheduleId,
		row: &RuleTransaction,
	) -> Result<Option<Vec<BillLine>>, Stop> {
		if let Some(lines) = bill_lines(self.budget, id) {
			let ruled = lines.len() == row.splits.len();
			return Ok(ruled.then(|| {
				lines
					.into_iter()
					.zip(&row.splits)
					.map(|(line, ruled)| BillLine {
						amount: line.amount,
						payee: ruled.payee.clone(),
						category: ruled.category.clone(),
						notes: ruled.notes.clone(),
					})
					.collect()
			}));
		}
		let Some(loan) = transfer_to(self.budget, row.payee.as_ref()) else {
			return Ok(None);
		};
		if !row.splits.is_empty()
			|| row.amount.minor() >= 0
			|| !on_budget(self.budget, Some(&row.account))
			|| !self
				.loans
				.is_loan(loan, row.category.as_ref())
				.map_err(Stop::Failed)?
		{
			return Ok(None);
		}
		if let Some(problem) = other_account_problem(row.payee.as_ref(), self.budget) {
			return Err(Stop::Shut(problem));
		}
		Ok(Some(vec![BillLine {
			amount: None,
			payee: row.payee.clone(),
			category: row.category.clone(),
			notes: None,
		}]))
	}

	/// Actual's split takes the payee off its parent. A loan's payment carries
	/// the lender's name instead (DEBT-6). One line for all of it isn't a split.
	fn put_lines(&mut self, row: &mut RuleTransaction, lines: &[PaidLine]) {
		if let [line] = lines
			&& line.part.is_none()
			&& row.splits.is_empty()
		{
			row.payee = line.payee.clone().or_else(|| row.payee.take());
			row.category.clone_from(&line.category);
			return;
		}
		let lender = transfer_to(self.budget, row.payee.as_ref())
			.and_then(|loan| self.budget.account_meta.get(loan))
			.and_then(|meta| meta.lender.clone());
		row.payee = lender.and_then(|name| self.payees.find_or_create(&name));
		row.category = None;
		row.splits = lines
			.iter()
			.map(|line| SplitLine {
				amount: line.amount,
				payee: line.payee.clone(),
				category: line.category.clone(),
				notes: line.notes.clone(),
				schedule: None,
			})
			.collect();
	}

	fn write_next(&mut self, schedule: &ScheduleId, write: NextDateWrite) {
		self.plan.writes.push(ScheduleWrite::NextDate {
			schedule: schedule.clone(),
			write,
		});
	}

	/// One schedule's turn, all or nothing: a bill left to Actual takes back
	/// its posts, writes and new payees from this turn (D60).
	fn advance(&mut self, facts: &Facts, ledger: &Ledger, today: CivilDate) {
		let before = self.mark();
		if let Err(left) = self.advance_turn(facts, ledger, today) {
			self.back_to(before);
			self.plan.left.push(*left);
		}
	}

	fn mark(&self) -> Mark {
		Mark {
			made: self.payees.made(),
			posts: self.plan.posts.len(),
			writes: self.plan.writes.len(),
			occurrences: self.plan.occurrences.len(),
			loans: self.loans.mark(),
		}
	}

	fn back_to(&mut self, mark: Mark) {
		self.payees.forget_made_after(mark.made);
		self.plan.posts.truncate(mark.posts);
		self.plan.writes.truncate(mark.writes);
		self.plan.occurrences.truncate(mark.occurrences);
		self.loans.back_to(mark.loans);
	}

	/// One date of an auto-post bill: posts it, or passes one already paid.
	/// Whether the bill has another date to look at.
	fn step(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		today: CivilDate,
		turn: &mut Turn,
	) -> Result<bool, Box<LeftBill>> {
		if turn.state == ScheduleStatus::Paid {
			if turn.next == Some(today) {
				return Ok(false);
			}
		} else {
			let Some(date) = turn.next else {
				return Ok(false);
			};
			let own = own_amount(self.budget, facts, ledger, date);
			match self.post_to_open(facts, ledger, date, date, &Ask::Usual(own)) {
				Ok(()) => self.close_smaller(facts, ledger, date, own),
				Err(Stop::Left(left)) => return Err(left),
				Err(_) => return Ok(false),
			}
			if turn.state == ScheduleStatus::Due || !facts.recurring() {
				return Ok(false);
			}
		}
		let Some(moved) = advanced(facts, turn.next) else {
			return Ok(false);
		};
		self.write_next(&facts.schedule.id, NextDateWrite::Local(moved));
		turn.next = Some(moved);
		turn.state = current_status(facts, turn.next, today, ledger, &self.plan.posts);
		Ok(matches!(
			turn.state,
			ScheduleStatus::Paid | ScheduleStatus::Due | ScheduleStatus::Missed
		))
	}

	/// Bills that pay loans take their dates in turn, oldest first, so each
	/// post sees every payment before it (LN-2). `false`, with nothing
	/// planned, when one of them has to be left to Actual.
	fn advance_together(&mut self, bills: &[(Facts, Ledger)], today: CivilDate) -> bool {
		let before = self.mark();
		let mut turns: Vec<Option<Turn>> = bills
			.iter()
			.map(|(facts, ledger)| {
				let next = facts.schedule.next_date;
				Some(Turn {
					next,
					state: current_status(facts, next, today, ledger, &[]),
				})
			})
			.collect();
		while let Some(at) = self.first_turn(bills, &turns) {
			let (facts, ledger) = &bills[at];
			let Some(mut turn) = turns[at].take() else {
				break;
			};
			match self.step(facts, ledger, today, &mut turn) {
				Ok(true) => turns[at] = Some(turn),
				Ok(false) => {}
				Err(_) => {
					self.back_to(before);
					return false;
				}
			}
		}
		true
	}

	/// The turn with the oldest date. Of bills that pay one loan that day, the one
	/// that pays it the most goes first (INT-4.2).
	fn first_turn(&mut self, bills: &[(Facts, Ledger)], turns: &[Option<Turn>]) -> Option<usize> {
		let next = |at: &usize| turns[*at].as_ref().and_then(|turn| turn.next);
		let waiting = || (0..bills.len()).filter(|at| turns[*at].is_some());
		let first = waiting().min_by_key(next)?;
		let same_day: Vec<usize> = waiting().filter(|at| next(at) == next(&first)).collect();
		let Some(date) = next(&first).filter(|_| same_day.len() > 1) else {
			return Some(first);
		};
		// One that can't be read is left out here, and its own turn says why.
		let pays: Vec<BTreeMap<AccountId, Money>> = same_day
			.iter()
			.map(|at| self.loans.pays_each(&bills[*at].0.schedule.id, date))
			.map(Result::unwrap_or_default)
			.collect();
		let more = |other: &BTreeMap<AccountId, Money>, than: &BTreeMap<AccountId, Money>| {
			let mut loans = other.iter();
			loans.any(|(loan, paid)| than.get(loan).is_some_and(|than| paid > than))
		};
		let mut at = 0;
		// Bills that each pay two loans can each pay one of them the most.
		for _ in &same_day {
			match pays.iter().position(|other| more(other, &pays[at])) {
				Some(bigger) => at = bigger,
				None => break,
			}
		}
		Some(same_day[at])
	}

	/// Whether the daily run may post this bill, and to a loan.
	fn posts_to_loan(&self, facts: &Facts, ledger: &Ledger, today: CivilDate) -> bool {
		facts.schedule.posts_transaction
			&& facts.account.is_some()
			&& facts.recurring()
			&& matches!(
				current_status(facts, facts.schedule.next_date, today, ledger, &[]),
				ScheduleStatus::Paid | ScheduleStatus::Due | ScheduleStatus::Missed
			) && self.loans.paid_by(&facts.schedule.id)
	}

	/// One schedule's turn in `advanceSchedulesService`.
	fn advance_turn(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		today: CivilDate,
	) -> Result<(), Box<LeftBill>> {
		let schedule = facts.schedule;
		let first = current_status(facts, schedule.next_date, today, ledger, &[]);
		let posts = schedule.posts_transaction && facts.account.is_some();
		let actionable = matches!(
			first,
			ScheduleStatus::Paid | ScheduleStatus::Due | ScheduleStatus::Missed
		);
		if posts && actionable && (first != ScheduleStatus::Paid || facts.recurring()) {
			let mut turn = Turn {
				next: schedule.next_date,
				state: first,
			};
			while self.step(facts, ledger, today, &mut turn)? {}
		} else if first == ScheduleStatus::Paid && facts.raw_date.is_some() {
			if facts.recurring() {
				let moved = facts
					.date
					.as_ref()
					.and_then(|date| next_date_from(date, today).ok().flatten());
				if let Some(moved) = moved.filter(|moved| Some(*moved) != schedule.next_date) {
					self.write_next(&schedule.id, NextDateWrite::Local(moved));
				}
			} else if facts
				.raw_date
				.as_ref()
				.and_then(Value::as_str)
				.is_some_and(|date| date < today.to_string().as_str())
			{
				self.plan
					.writes
					.push(ScheduleWrite::Complete(schedule.id.clone()));
			}
		}
		Ok(())
	}
}

impl Planner<'_, '_> {
	/// A loan's last payment can be less than the amount its date was given.
	/// Nothing more is due on it.
	fn close_smaller(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		date: CivilDate,
		own: Option<Money>,
	) {
		let Some((own, post)) = own.zip(self.plan.posts.last()) else {
			return;
		};
		let posted = post.transaction.amount.minor().saturating_abs();
		if posted < own.minor().saturating_abs() {
			let paid = Money::from_minor(ledger.paid(date).minor().saturating_add(posted));
			let terms = Terms {
				amount: paid,
				paid_from: paid,
			};
			self.plan
				.occurrences
				.push(record(self.budget, &facts.schedule.id, date, terms));
		}
	}
}

/// `advanceSchedulesService(syncSuccess = true)`, which Actual runs once a day
/// on open (`lastScheduleRun`): post due and missed auto-post bills, catching
/// up missed occurrences one by one, move paid recurring bills forward and
/// complete paid one-time ones. A bill without an account is never posted,
/// but moves on or completes once paid. Nor is a transfer whose other account
/// is closed or deleted, which Actual posts (BL-6 rule 11).
pub fn advance_schedules(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	payees: &mut dyn PayeeDirectory,
	today: CivilDate,
) -> SchedulePlan {
	let mut planner = Planner {
		book,
		budget,
		payees,
		loans: Loans::new(budget, linked, today),
		plan: SchedulePlan::default(),
		by: LeftBy::Service,
	};
	let mut to_loans = Vec::new();
	for schedule in budget
		.schedules
		.values()
		.filter(|s| !s.tombstone && !s.completed)
	{
		let Some(mut facts) = facts(schedule, budget) else {
			continue;
		};
		// Since 26.12 a schedule without an account takes its turn too
		// (`_account: null`, `lc/server/schedules/app.ts:688-694`).
		if facts
			.live_account(budget)
			.is_some_and(|account| account.closed)
		{
			continue;
		}
		let ledger = Ledger::new(budget, linked, &schedule.id);
		if planner.posts_to_loan(&facts, &ledger, today) {
			to_loans.push((facts, ledger));
		} else {
			planner.advance(&facts, &ledger, today);
		}
	}
	if !planner.advance_together(&to_loans, today) {
		for (facts, ledger) in &to_loans {
			planner.advance(facts, ledger, today);
		}
	}
	if planner.plan.left.is_empty() {
		planner
			.plan
			.writes
			.push(ScheduleWrite::ScheduleRunDone(today));
	}
	planner.plan
}

fn schedule_facts<'a>(budget: &'a BudgetData, id: &ScheduleId) -> Result<Facts<'a>, CoreError> {
	let not_found = || CoreError::NotFound {
		entity: "bill",
		id: id.to_string(),
	};
	let schedule = budget
		.schedules
		.get(id)
		.filter(|s| !s.tombstone)
		.ok_or_else(not_found)?;
	facts(schedule, budget).ok_or_else(|| {
		CoreError::Invalid(
			"This came from Actual with a rule we can't read, so you'll need to do that in Actual."
				.into(),
		)
	})
}

/// The date a skip moves the bill to.
fn date_after_next(facts: &Facts) -> Option<CivilDate> {
	let next = facts.schedule.next_date?;
	let moved = next_date_after(facts.date.as_ref()?, next).ok().flatten()?;
	(moved != next).then_some(moved)
}

/// Skip one occurrence: `setNextDate({advance: true})`. A one-time bill has
/// nothing after it, so nothing changes, as in Actual. The amount the skipped
/// date had of its own goes with it.
pub fn skip(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
) -> Result<SchedulePlan, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let mut plan = SchedulePlan::default();
	if let Some(moved) = date_after_next(&facts) {
		plan.writes.push(ScheduleWrite::NextDate {
			schedule: id.clone(),
			write: NextDateWrite::Local(moved),
		});
		let ledger = Ledger::new(budget, linked, id);
		let unpaid = |date: &CivilDate| {
			ledger.own_terms(*date).is_some() && ledger.paid(*date) == Money::ZERO
		};
		if let Some(date) = facts.schedule.next_date.filter(unpaid) {
			plan.occurrences.push(BillOccurrenceRow {
				bill: id.clone(),
				date,
				value: None,
			});
		}
	}
	Ok(plan)
}

/// The oldest date with only part of it paid, which Skip lets go (LN-5.2).
pub fn first_rest(budget: &BudgetData, linked: &LinkedRows, id: &ScheduleId) -> Option<CivilDate> {
	rest_dates(budget, linked, id).first().copied()
}

/// The bill's dates that are still owed a rest, in order.
pub(crate) fn rest_dates(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
) -> Vec<CivilDate> {
	let Some(schedule) = budget.schedules.get(id).filter(|s| !s.tombstone) else {
		return Vec::new();
	};
	let ledger = Ledger::new(budget, linked, id);
	let mut rests = ledger.rests(schedule.next_date);
	rests.retain(|date| is_rest(&ledger, schedule, *date));
	rests
}

fn is_rest(ledger: &Ledger, schedule: &Schedule, date: CivilDate) -> bool {
	schedule.completed
		|| schedule.next_date.is_none_or(|next| date < next)
		|| ledger.paid(date) > Money::ZERO
}

/// LN-5.2: nothing more is due on `date`. The bill's next date stays.
pub fn let_rest_go(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	date: CivilDate,
) -> Result<SchedulePlan, CoreError> {
	schedule_facts(budget, id)?;
	if first_rest(budget, linked, id) != Some(date) {
		return Err(no_longer_waiting());
	}
	let paid = Ledger::new(budget, linked, id).paid(date);
	let value = budget
		.bill_occurrences
		.get(&(id.clone(), date))
		.filter(|_| paid > Money::ZERO)
		.map(|occurrence| {
			let paid = signed(paid, occurrence.amount.minor());
			BillOccurrence {
				amount: paid,
				paid_from: paid,
				..occurrence.clone()
			}
		});
	Ok(SchedulePlan {
		occurrences: vec![BillOccurrenceRow {
			bill: id.clone(),
			date,
			value,
		}],
		..SchedulePlan::default()
	})
}

/// Removes the amounts given to dates from `from` through `to` that nothing
/// was ever paid toward.
fn forgotten(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	from: CivilDate,
	to: CivilDate,
) -> Vec<BillOccurrenceRow> {
	Ledger::new(budget, linked, id)
		.untouched()
		.filter(|date| (from..=to).contains(date))
		.map(|date| BillOccurrenceRow {
			bill: id.clone(),
			date,
			value: None,
		})
		.collect()
}

fn signed(magnitude: Money, like: i64) -> Money {
	Money::from_minor(if like < 0 {
		-magnitude.minor()
	} else {
		magnitude.minor()
	})
}

pub(crate) fn record(
	budget: &BudgetData,
	id: &ScheduleId,
	date: CivilDate,
	terms: Terms,
) -> BillOccurrenceRow {
	let like = budget
		.bill_occurrences
		.get(&(id.clone(), date))
		.map(|occurrence| occurrence.amount.minor())
		.or_else(|| schedule_parts(budget, id).and_then(|(.., amount)| amount))
		.filter(|like| *like != 0)
		.unwrap_or(-1);
	BillOccurrence {
		bill: id.clone(),
		date,
		amount: signed(terms.amount, like),
		paid_from: signed(terms.paid_from, like),
	}
	.into()
}

/// The amount a date was given, when it isn't the bill's usual one.
fn own_amount(
	budget: &BudgetData,
	facts: &Facts,
	ledger: &Ledger,
	date: CivilDate,
) -> Option<Money> {
	let own = ledger.own_terms(date)?;
	let id = &facts.schedule.id;
	let like = budget.bill_occurrences.get(&(id.clone(), date))?.amount;
	Some(signed(own.left_after(ledger.paid(date)), like.minor()))
}

/// LN-5.9: one coming date's own amount, as a magnitude. The bill's amount
/// gives it its sign. `None` goes back to the bill's amount.
pub fn set_date_amount(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	date: CivilDate,
	amount: Option<Money>,
	today: CivilDate,
) -> Result<SchedulePlan, CoreError> {
	schedule_facts(budget, id)?;
	let ledger = Ledger::new(budget, linked, id);
	let waiting = due_dates(budget, linked, id, date, today)?
		.iter()
		.any(|due| due.date == date);
	if !waiting || ledger.touched(date) {
		return Err(no_longer_waiting());
	}
	let value = match amount {
		Some(amount) if amount.minor() <= 0 => {
			return Err(CoreError::Invalid("Enter an amount above 0.".into()));
		}
		Some(amount) => record(
			budget,
			id,
			date,
			Terms {
				amount,
				paid_from: amount,
			},
		),
		None => BillOccurrenceRow {
			bill: id.clone(),
			date,
			value: None,
		},
	};
	Ok(SchedulePlan {
		occurrences: vec![value],
		..SchedulePlan::default()
	})
}

/// Whether Skip would move this bill. Actual's schedules page offers
/// "Skip next scheduled date" on any schedule that isn't completed
/// (`dc/components/schedules/SchedulesTable.tsx:189-194`), but
/// `skipNextDate` (`lc/server/schedules/app.ts:505-507`) writes only when
/// `getNextDateAfter` (`lc/shared/schedules.ts:320-338`) finds a different
/// date (`app.ts:253-281`): never for a one-time date, a schedule without a
/// next date, or the last occurrence of one that ends.
pub fn can_skip(budget: &BudgetData, id: &ScheduleId) -> Result<bool, CoreError> {
	let facts = schedule_facts(budget, id)?;
	Ok(!facts.schedule.completed && date_after_next(&facts).is_some())
}

/// The date and amount of the most recent live transaction linked to the
/// bill, in Actual's default transaction order (date newest first, then
/// starting balances last, then `sort_order` newest first, then id;
/// `lc/server/aql/schema/index.ts:278-285`). Split lines are left out, so a
/// split payment counts whole. When the bill has an account, only rows in
/// it count: a transfer bill's other leg links the bill too, with the
/// opposite sign.
pub fn last_paid(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
) -> Result<Option<(CivilDate, Money)>, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let latest = linked
		.of(id)
		.iter()
		.filter(|t| {
			!matches!(t.split, veritas_domain::SplitRole::Child { .. })
				&& facts
					.account
					.as_ref()
					.is_none_or(|account| &t.account == account)
		})
		.min_by(|a, b| {
			b.date
				.cmp(&a.date)
				.then(a.starting_balance.cmp(&b.starting_balance))
				.then(b.sort_order.total_cmp(&a.sort_order))
				.then(a.id.cmp(&b.id))
		});
	Ok(latest.map(|t| (t.date, t.amount)))
}

/// End a bill: Actual's Complete only sets `completed`.
pub fn complete(budget: &BudgetData, id: &ScheduleId) -> Result<SchedulePlan, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let mut writes = vec![ScheduleWrite::Complete(id.clone())];
	if facts.schedule.posts_transaction {
		writes.push(ScheduleWrite::ClearScheduleRun);
	}
	Ok(SchedulePlan {
		writes,
		..SchedulePlan::default()
	})
}

/// Resume an ended bill: `completed: false` and a reset next date from today.
pub fn restart(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<SchedulePlan, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let mut writes = vec![ScheduleWrite::Restart(id.clone())];
	let next = facts
		.date
		.as_ref()
		.and_then(|date| next_date_from(date, today).ok().flatten());
	let mut occurrences = Vec::new();
	if let Some(next) = next.filter(|next| Some(*next) != facts.schedule.next_date) {
		writes.push(ScheduleWrite::NextDate {
			schedule: id.clone(),
			write: NextDateWrite::Reset(next),
		});
		if let Some((from, to)) = facts.schedule.next_date.zip(next.naive().pred_opt()) {
			occurrences = forgotten(budget, linked, id, from, to.into());
		}
	}
	if facts.schedule.posts_transaction {
		writes.push(ScheduleWrite::ClearScheduleRun);
	}
	Ok(SchedulePlan {
		writes,
		occurrences,
		..SchedulePlan::default()
	})
}

/// BL-6 rule 10: a post pays the date the person was looking at, once. The
/// date stops being the first unpaid one as soon as it is paid, skipped or
/// edited away. After a part it is still first, so a request made before that
/// part is told apart by what the date still `showed` as needing.
fn still_waiting(
	dates: &[DueDate],
	occurrence: CivilDate,
	showed: Option<AmountRange>,
) -> Result<(), CoreError> {
	let as_shown = |due: &&DueDate| {
		due.date == occurrence
			&& showed.is_none_or(|showed| {
				due.left
					.is_some_and(|left| (left.low, left.high) == (showed.low, showed.high))
			})
	};
	dates
		.first()
		.filter(as_shown)
		.map(|_| ())
		.ok_or_else(no_longer_waiting)
}

fn no_longer_waiting() -> CoreError {
	CoreError::Invalid(
		"We didn't add anything, because that date was no longer waiting when you asked.".into(),
	)
}

fn refuse<T>(problem: AccountProblem) -> Result<T, CoreError> {
	Err(CoreError::Invalid(problem.refusal().into()))
}

/// Actual's "Post transaction" (dated `occurrence`) and "Post transaction
/// today" (`dc/components/schedules/index.tsx:48-75`). Since 26.12, posting
/// before the next date pays that occurrence, so the bill moves to the date
/// after it, or completes when no date follows (`postTransactionForSchedule`,
/// `lc/server/schedules/app.ts:596-636`). Actual posts a date again when
/// asked again; BL-6 rule 10 refuses that.
pub fn post_now(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	payees: &mut dyn PayeeDirectory,
	id: &ScheduleId,
	request: &PostRequest,
	today: CivilDate,
) -> Result<SchedulePlan, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let occurrence = request.occurrence;
	let ledger = Ledger::new(budget, linked, id);
	let date = if request.dated_today {
		today
	} else {
		occurrence
	};
	let dates = waiting(budget, linked, id, date, today)?;
	still_waiting(&dates, occurrence, request.showed)?;
	own_account_problem(&facts, budget).map_or(Ok(()), refuse)?;
	let mut planner = Planner {
		book,
		budget,
		payees,
		loans: Loans::new(budget, linked, today),
		plan: SchedulePlan::default(),
		by: LeftBy::PostNow,
	};
	let made = planner.payees.made();
	let left = own_amount(budget, &facts, &ledger, occurrence);
	if let Err(stop) = planner.post_to_open(&facts, &ledger, occurrence, date, &Ask::Usual(left)) {
		planner.plan.left.push(stopped(stop)?);
		return Ok(planner.plan);
	}
	let Some(posted) = planner.plan.posts.last() else {
		return Ok(planner.plan);
	};
	let (amount, date) = (posted.transaction.amount, posted.transaction.date);
	let payment = payment(
		&ledger,
		&dates,
		usual_terms(budget, id),
		&Takes::new(),
		Paying {
			own: occurrence,
			amount,
			on: date,
			rest: Rest::ThatsAll,
			reach: Reach::Own,
		},
	);
	planner.settle(&facts, &ledger, &dates, &payment, occurrence, today, made);
	Ok(planner.plan)
}

/// The bill's waiting dates a row dated `date` could pay or seem to pay:
/// through the last date whose paid window holds it.
fn waiting(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	date: CivilDate,
	today: CivilDate,
) -> Result<Vec<DueDate>, CoreError> {
	let through = date
		.max(today)
		.naive()
		.checked_add_days(Days::new(2))
		.ok_or(CoreError::Overflow)?;
	due_dates(budget, linked, id, through.into(), today)
}

impl Planner<'_, '_> {
	/// `post`, unless the other side of a transfer it would write is closed,
	/// deleted or missing (BL-6 rule 11). `Err` leaves nothing planned. Actual
	/// posts those: both rows for a closed account, and a row that goes nowhere
	/// for a deleted one.
	fn post_to_open(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		pays: CivilDate,
		date: CivilDate,
		ask: &Ask,
	) -> Result<(), Stop> {
		let (made, posts) = (self.payees.made(), self.plan.posts.len());
		let planned = self.post(facts, ledger, pays, date, ask);
		let row = match &planned {
			Ok(()) => self.plan.posts.last().map(|post| &post.transaction),
			Err(Stop::Left(left)) => Some(&left.partial),
			Err(_) => None,
		};
		if let Some(problem) = row.and_then(|row| self.shut_transfer(row)) {
			self.payees.forget_made_after(made);
			self.plan.posts.truncate(posts);
			return Err(Stop::Shut(problem));
		}
		if planned.is_ok()
			&& let Some(post) = self.plan.posts.get(posts)
		{
			let dates: Vec<CivilDate> = match ask {
				Ask::Typed { shares, .. } => shares.iter().map(|(date, _)| *date).collect(),
				Ask::Usual(_) => vec![pays],
			};
			let row = &post.transaction;
			let moves = crate::split::moves(self.budget, row, &post.lines);
			self.loans
				.posted(&post.schedule, &dates, row.date, &post.lines, moves)
				.map_err(Stop::Failed)?;
		}
		planned
	}

	/// A split parent's own payee makes no transfer; its lines' do.
	fn shut_transfer(&self, row: &RuleTransaction) -> Option<AccountProblem> {
		if row.splits.is_empty() {
			return other_account_problem(row.payee.as_ref(), self.budget);
		}
		row.splits
			.iter()
			.find_map(|line| other_account_problem(line.payee.as_ref(), self.budget))
	}

	/// Applies what the row just planned does to the bill's dates. One of the
	/// person's rules may have moved its date.
	#[expect(clippy::too_many_arguments)]
	fn settle(
		&mut self,
		facts: &Facts,
		ledger: &Ledger,
		dates: &[DueDate],
		payment: &Payment,
		occurrence: CivilDate,
		today: CivilDate,
		made: usize,
	) {
		let Some(row_date) = self.plan.posts.last().map(|post| post.transaction.date) else {
			return;
		};
		let settled = settlement(
			self.budget,
			facts,
			ledger,
			dates,
			payment,
			occurrence,
			row_date,
			today,
		);
		if let Some(post) = self.plan.posts.last_mut() {
			post.through = payment.through();
			if !settled.keeps_id {
				post.transaction.schedule = None;
			}
		}
		self.plan.occurrences.extend(settled.records);
		if let Some(last) = settled.moves_past {
			self.move_past(facts, last, made);
		}
	}

	/// After a post that doesn't cover `occurrence` where it stands: the bill
	/// moves past it, or completes when no date follows. One whose date
	/// Veritas can't step through is left to Actual whole, its post and new
	/// payees taken back.
	fn move_past(&mut self, facts: &Facts, occurrence: CivilDate, made: usize) {
		let id = &facts.schedule.id;
		match after(facts, occurrence) {
			After::Moves(moved) => self.write_next(id, NextDateWrite::Local(moved)),
			After::Ends => {
				self.plan.writes.extend(ends(facts, occurrence));
				if facts.schedule.posts_transaction {
					self.plan.writes.push(ScheduleWrite::ClearScheduleRun);
				}
			}
			After::Unreadable => {
				self.payees.forget_made_after(made);
				let rule = facts.schedule.rule.clone();
				let posts = std::mem::take(&mut self.plan.posts);
				self.plan.writes.clear();
				self.plan.occurrences.clear();
				if let Some(posting) = posts.into_iter().last() {
					self.plan.left.push(LeftBill {
						schedule: id.clone(),
						by: self.by,
						partial: posting.transaction,
						undetermined: vec![rule.clone()],
						reasons: BTreeMap::from([(
							rule,
							"a bill date Veritas can't read".to_owned(),
						)]),
					});
				}
			}
		}
	}
}

/// What a payment does to a bill beside its row (LN-5.3 to LN-5.5).
struct Settlement {
	/// Whether the row can carry the schedule id without a date still waiting
	/// looking paid.
	keeps_id: bool,
	records: Vec<BillOccurrenceRow>,
	/// The bill's next date becomes the one after this.
	moves_past: Option<CivilDate>,
}

#[expect(clippy::too_many_arguments)]
fn settlement(
	budget: &BudgetData,
	facts: &Facts,
	ledger: &Ledger,
	dates: &[DueDate],
	payment: &Payment,
	occurrence: CivilDate,
	row_date: CivilDate,
	today: CivilDate,
) -> Settlement {
	let id = &facts.schedule.id;
	let next = facts.schedule.next_date;
	let ahead = |date: CivilDate| next.is_none_or(|next| date >= next);
	let last = payment.last(occurrence);
	let still_waiting = |due: &&DueDate| ahead(due.date) && !payment.pays(due.date);
	let mistaken = dates
		.iter()
		.filter(still_waiting)
		.any(|due| due.date > last && facts.covers(row_date, due.date));
	let mut records: Vec<BillOccurrenceRow> = payment
		.records
		.iter()
		.map(|(date, terms)| record(budget, id, *date, *terms))
		.collect();
	let moves = last > today
		|| mistaken
		|| payment.keeps_rest
		|| payment.dates.len() > 1
		|| !facts.covers(row_date, last)
		|| dates
			.iter()
			.filter(still_waiting)
			.any(|due| due.date <= today);
	let moves = ahead(last) && moves;
	if moves {
		let passed = dates
			.iter()
			.filter(still_waiting)
			.filter(|due| due.date < last);
		records.extend(passed.filter_map(|due| {
			let terms = ledger
				.own_terms(due.date)
				.or_else(|| usual_terms(budget, id))?;
			Some(record(budget, id, due.date, terms))
		}));
	}
	Settlement {
		keeps_id: !mistaken,
		records,
		moves_past: moves.then_some(last),
	}
}

/// What an edit to a bill's paying rows, or to its dates, changes on the bill.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Realigned {
	/// The next date it moves on to, or that the bill is done.
	pub writes: Vec<ScheduleWrite>,
	/// The edited rows that can't carry the schedule id where they are now.
	pub unlinked: Vec<TransactionId>,
}

/// LN-5.5 and LN-5.7 after an edit. Our records say which date a row pays, but
/// Actual looks for any row with the schedule id from the next date's paid
/// window on. So a next date our records paid is moved past once no such row
/// is left, and a row moved into the window of a later unpaid date loses its
/// id. `reopened` holds the dates this edit made due again.
pub fn realign(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	edited: &BTreeSet<TransactionId>,
	reopened: &BTreeSet<CivilDate>,
) -> Realigned {
	let mut out = Realigned::default();
	let Some(facts) = budget
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone && !schedule.completed)
		.and_then(|schedule| facts(schedule, budget))
	else {
		return out;
	};
	let Some(next) = facts.schedule.next_date else {
		return out;
	};
	let ledger = Ledger::new(budget, linked, id);
	let paid = |date: CivilDate| {
		ledger.paid(date) > Money::ZERO || (ledger.settled(date) && !reopened.contains(&date))
	};
	let mut waits = Some(next);
	while let Some(date) = waits.filter(|date| paid(*date)) {
		waits = match after(&facts, date) {
			After::Moves(moved) => Some(moved),
			After::Ends | After::Unreadable => None,
		};
	}
	for payment in linked.payments(id) {
		let last = payment.through.unwrap_or(payment.date);
		let mistaken = |row: &&Transaction| {
			row.schedule.as_ref() == Some(id)
				&& waits.is_some_and(|waits| last < waits && facts.covers(row.date, waits))
		};
		if edited.contains(&payment.transaction)
			&& let Some(row) = budget.paying_row(payment).filter(mistaken)
		{
			out.unlinked.push(row.id.clone());
		}
	}
	let latest = linked
		.of(id)
		.iter()
		.filter(|row| {
			let other = row.transfer.as_ref();
			row.schedule.as_ref() == Some(id)
				&& !out.unlinked.contains(&row.id)
				&& !other.is_some_and(|other| out.unlinked.contains(other))
				&& crate::bills_page::live(budget, row)
		})
		.map(|row| row.date)
		.max();
	let mut moved = None;
	let mut at = next;
	while paid(at) && !latest.is_some_and(|latest| facts.covers(latest, at)) {
		match after(&facts, at) {
			After::Moves(date) => {
				at = date;
				moved = Some(date);
			}
			After::Ends => {
				out.writes = ends(&facts, at);
				return out;
			}
			After::Unreadable => break,
		}
	}
	out.writes.extend(moved.map(|date| ScheduleWrite::NextDate {
		schedule: id.clone(),
		write: NextDateWrite::Local(date),
	}));
	out
}

/// A row already in the budget, or about to be, put toward one of a bill's
/// dates (LN-5.8).
#[derive(Clone, Debug)]
pub struct Received {
	/// The records and the next date it changes. It posts nothing.
	pub plan: SchedulePlan,
	/// Whether the row can carry the bill's schedule id.
	pub keeps_id: bool,
	/// The row's lines, or none for a plain row.
	pub lines: Vec<PaidLine>,
	/// Nothing says yet what part of it is interest or escrow.
	pub split_unknown: bool,
	/// It pays off every loan the bill pays, so nothing more is due.
	pub clears: bool,
	/// The loan rows already in the budget that are its other side.
	pub joins: Joins,
}

/// The money a bank row puts toward a date.
#[derive(Clone, Copy, Debug)]
pub struct Receipt<'a> {
	pub amount: Money,
	pub date: CivilDate,
	pub rest: Rest,
	pub sides: &'a Sides,
}

/// Puts a bank row toward `occurrence` and no other date. The
/// budget mustn't count the row yet.
pub fn put_toward(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	occurrence: CivilDate,
	receipt: Receipt,
	today: CivilDate,
) -> Result<Received, CoreError> {
	let dates = waiting(budget, linked, id, receipt.date.max(occurrence), today)?;
	let paying = Paying {
		own: occurrence,
		amount: receipt.amount,
		on: receipt.date,
		rest: receipt.rest,
		reach: Reach::Own,
	};
	received(
		budget,
		linked,
		id,
		&dates,
		&[],
		paying,
		receipt.sides,
		today,
	)
	.map(|(it, _)| it)
}

/// A row the bill's own rule linked, counted by its amount (LN-5.10).
#[derive(Clone, Debug)]
pub struct Counted {
	/// The first date it pays.
	pub pays: CivilDate,
	/// The last one, when it pays several.
	pub through: Option<CivilDate>,
	pub received: Received,
}

/// LN-5.10: the dates a row that just gained the bill's schedule id pays, the
/// oldest first. `None` while fewer than two are waiting, or for a row that
/// can't pay the oldest of them. The budget mustn't hold the row.
pub fn count_linked(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	amount: Money,
	date: CivilDate,
	today: CivilDate,
) -> Result<Option<Counted>, CoreError> {
	let facts = budget
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
		.and_then(|schedule| facts(schedule, budget));
	let Some(facts) = facts else {
		return Ok(None);
	};
	if usual_terms(budget, id).is_none() {
		return Ok(None);
	}
	let dates = waiting(budget, linked, id, date, today)?;
	let started = |by: CivilDate| {
		let facts = &facts;
		move |due: &&DueDate| facts.covers(by, due.date)
	};
	let payable: Vec<DueDate> = dates.iter().filter(started(date)).copied().collect();
	let Some(oldest) = payable
		.first()
		.filter(|first| Some(*first) == dates.first())
	else {
		return Ok(None);
	};
	let steps = |due: &DueDate| !matches!(after(&facts, due.date), After::Unreadable);
	let several = dates.iter().filter(started(date.max(today))).count() > 1;
	if !several || !payable.iter().all(steps) {
		return Ok(None);
	}
	let paying = Paying {
		own: oldest.date,
		amount,
		on: date,
		rest: Rest::preselected(amount),
		reach: Reach::Linked {
			most: usual_most(budget, id),
		},
	};
	let sides = Sides::new();
	let counted = received(budget, linked, id, &dates, &payable, paying, &sides, today);
	Ok(Some(counted.map(|(received, through)| Counted {
		pays: oldest.date,
		through,
		received,
	})?))
}

/// What a row does for the bill, and the last of several dates it pays.
/// `others` are the ones it may pay beside its own.
#[expect(clippy::too_many_arguments)]
fn received(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	dates: &[DueDate],
	others: &[DueDate],
	paying: Paying,
	sides: &Sides,
	today: CivilDate,
) -> Result<(Received, Option<CivilDate>), CoreError> {
	let Paying {
		own: occurrence,
		amount,
		on: date,
		rest,
		..
	} = paying;
	let facts = schedule_facts(budget, id)?;
	let ledger = Ledger::new(budget, linked, id);
	let usual = usual_terms(budget, id);
	let payable: Vec<DueDate> = others
		.iter()
		.copied()
		.filter(|due| paying.reach != Reach::Due || due.date <= date)
		.collect();
	let takes = takes(budget, linked, &ledger, id, &payable, (date, today))?;
	let toward = |rest: Rest| payment(&ledger, others, usual, &takes, Paying { rest, ..paying });
	let mut paid = toward(rest);
	let mut lines = Vec::new();
	let (mut split_unknown, mut clears) = (false, false);
	let mut joins = Joins::default();
	if let Some(of) = crate::split::paying_lines(budget, linked, id, today)? {
		let mut loans = Loans::new(budget, linked, today);
		let divides = Toward {
			id,
			ledger: &ledger,
			lines: &of,
			usual,
			shares: &paid.dates,
			on: date,
			typed: true,
			out: crate::split::pays_out(budget, id),
			sides: Some(sides),
		};
		if let Some(divided) = loans.divide(&divides)? {
			lines = divided.lines;
			joins = divided.joins;
			split_unknown = divided.wait.is_some_and(Wait::split_unknown);
			clears = loans.clears(&divides, &lines)?;
		}
		for line in &mut lines {
			line.amount = signed(line.amount, amount.minor());
		}
	}
	if clears {
		paid = toward(Rest::ThatsAll);
	}
	let settled = settlement(
		budget, &facts, &ledger, dates, &paid, occurrence, date, today,
	);
	let mut plan = SchedulePlan {
		occurrences: settled.records,
		..SchedulePlan::default()
	};
	if let Some(last) = settled.moves_past {
		match after(&facts, last) {
			After::Moves(moved) => plan.writes.push(ScheduleWrite::NextDate {
				schedule: id.clone(),
				write: NextDateWrite::Local(moved),
			}),
			After::Ends => plan.writes.extend(ends(&facts, last)),
			After::Unreadable => return Err(no_longer_waiting()),
		}
	}
	let received = Received {
		plan,
		keeps_id: settled.keeps_id,
		lines,
		split_unknown,
		clears,
		joins,
	};
	Ok((received, paid.through()))
}

/// Completes a bill whose last date was paid. Its next date moves up to that
/// one, so an earlier date still missed stays behind it and keeps showing.
fn ends(facts: &Facts, last: CivilDate) -> Vec<ScheduleWrite> {
	let schedule = &facts.schedule.id;
	let behind = facts.schedule.next_date.is_some_and(|next| next < last);
	behind
		.then(|| ScheduleWrite::NextDate {
			schedule: schedule.clone(),
			write: NextDateWrite::Local(last),
		})
		.into_iter()
		.chain([ScheduleWrite::Complete(schedule.clone())])
		.collect()
}

/// Where paying `occurrence` leaves the next date.
enum After {
	/// `skipNextDate`.
	Moves(CivilDate),
	/// `updateSchedule({completed: true})`: no date follows it.
	Ends,
	/// Veritas can't step through the bill's date.
	Unreadable,
}

fn after(facts: &Facts, occurrence: CivilDate) -> After {
	match facts
		.date
		.as_ref()
		.map(|date| next_date_after(date, occurrence))
	{
		Some(Ok(Some(moved))) => After::Moves(moved),
		Some(Ok(None)) => After::Ends,
		_ => After::Unreadable,
	}
}

/// R-BILL-3 **Paid**: post the bill with the amount and date Ryan confirmed.
/// His amount and date win over any rule action. Paid before `occurrence`
/// moves the bill on at once, as Actual 26.12's Post transaction does (Ryan,
/// #160). Paid on or after it, a payment dated before the window in which
/// Actual counts the occurrence paid (it would show as due again, and an
/// auto-post bill would post twice) moves the bill on too, with a local
/// write, or completes it when no date follows.
/// It pays `occurrence` first and then other dates already due, by amount,
/// and `rest` says what becomes of a date it leaves short (LN-5.4).
pub fn pay(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	payees: &mut dyn PayeeDirectory,
	id: &ScheduleId,
	request: &PayRequest,
	today: CivilDate,
) -> Result<SchedulePlan, CoreError> {
	let (plan, _) = paid(book, budget, linked, payees, id, request, today)?;
	for post in &plan.posts {
		post.joins.check(budget)?;
	}
	Ok(plan)
}

fn paid(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	payees: &mut dyn PayeeDirectory,
	id: &ScheduleId,
	request: &PayRequest,
	today: CivilDate,
) -> Result<(SchedulePlan, Payment), CoreError> {
	let facts = schedule_facts(budget, id)?;
	let goes = facts.amount.unwrap_or(0).signum();
	let typed = request.amount.minor().signum();
	if typed == 0 || (goes != 0 && typed != goes) {
		return Err(CoreError::Invalid("Enter an amount above 0.".into()));
	}
	let ledger = Ledger::new(budget, linked, id);
	let dates = waiting(budget, linked, id, request.date, today)?;
	still_waiting(&dates, request.occurrence, request.showed)?;
	own_account_problem(&facts, budget).map_or(Ok(()), refuse)?;
	let mut planner = Planner {
		book,
		budget,
		payees,
		loans: Loans::new(budget, linked, today),
		plan: SchedulePlan::default(),
		by: if service_posts(facts.schedule, today) {
			LeftBy::PaidWhileDue
		} else {
			LeftBy::Paid
		},
	};
	let made = planner.payees.made();
	let usual = usual_terms(budget, id);
	let due = due_by(&dates, request.date);
	let takes = takes(budget, linked, &ledger, id, &due, (request.date, today))?;
	let mut payment = request.payment(&ledger, &dates, usual, &takes, request.rest);
	let ask = Ask::Typed {
		amount: request.amount,
		shares: &payment.dates,
		lines: request.lines.as_deref().filter(|lines| !lines.is_empty()),
		sides: &request.sides,
	};
	if let Err(stop) = planner.post_to_open(&facts, &ledger, request.occurrence, request.date, &ask)
	{
		planner.plan.left.push(stopped(stop)?);
		return Ok((planner.plan, payment));
	}
	if payment.short.is_some() && planner.plan.posts.last().is_some_and(|post| post.clears) {
		payment = Payment {
			short: None,
			..request.payment(&ledger, &dates, usual, &takes, Rest::ThatsAll)
		};
	}
	planner.settle(
		&facts,
		&ledger,
		&dates,
		&payment,
		request.occurrence,
		today,
		made,
	);
	Ok((planner.plan, payment))
}

/// What a person who asked for the post is told, or the bill left to Actual.
fn stopped(stop: Stop) -> Result<LeftBill, CoreError> {
	match stop {
		Stop::Left(left) => Ok(*left),
		Stop::Shut(problem) => refuse(problem),
		Stop::Wait(wait) => Err(CoreError::Invalid(wait.refusal().into())),
		Stop::Failed(error) => Err(error),
	}
}

/// What Post Today and Post for send.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PostRequest {
	/// The bill's first unpaid date, as the card showed it.
	pub occurrence: CivilDate,
	/// What the card showed that date still needs. `None` skips the check.
	pub showed: Option<AmountRange>,
	pub dated_today: bool,
}

/// What Mark Paid sends.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayRequest {
	/// The bill's first unpaid date, as the card showed it.
	pub occurrence: CivilDate,
	/// What the card showed that date still needs. `None` skips the check.
	pub showed: Option<AmountRange>,
	/// Signed as the bill's own amount is.
	pub amount: Money,
	pub date: CivilDate,
	pub rest: Rest,
	/// The lines as the person left them, adding up to `amount`. `None` or an
	/// empty list divides it the way the preview does.
	pub lines: Option<Vec<PaidLine>>,
	/// Which of the loan's own transactions it is, when the preview asked.
	pub sides: Sides,
}

impl PayRequest {
	/// A payment after which nothing more is due on the date it leaves short.
	pub fn in_full(occurrence: CivilDate, amount: Money, date: CivilDate) -> Self {
		PayRequest {
			occurrence,
			showed: None,
			amount,
			date,
			rest: Rest::ThatsAll,
			lines: None,
			sides: Sides::new(),
		}
	}

	fn payment(
		&self,
		ledger: &Ledger,
		dates: &[DueDate],
		usual: Option<Terms>,
		takes: &Takes,
		rest: Rest,
	) -> Payment {
		let paying = Paying {
			own: self.occurrence,
			amount: self.amount,
			on: self.date,
			rest,
			reach: Reach::Due,
		};
		payment(ledger, dates, usual, takes, paying)
	}
}

/// What Mark Paid would do with an amount and a date before it is pressed.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayPreview {
	pub payment: Payment,
	/// The row's lines, or none for a plain row.
	pub lines: Vec<PaidLine>,
	/// The loans with more than one transaction this could be.
	pub asks: Vec<OtherSide>,
	/// The ones the request already answers.
	pub answered: Vec<OtherSide>,
}

pub fn pay_preview(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	payees: &mut dyn PayeeDirectory,
	id: &ScheduleId,
	request: &PayRequest,
	today: CivilDate,
) -> Result<PayPreview, CoreError> {
	let (plan, payment) = paid(book, budget, linked, payees, id, request, today)?;
	let post = plan.posts.into_iter().next_back();
	let (lines, joins) = post.map_or_else(Default::default, |post| (post.lines, post.joins));
	Ok(PayPreview {
		payment,
		lines,
		asks: joins.asks,
		answered: joins.answered,
	})
}

/// The dates a payment made on `date` may pay: the first waiting, and the
/// others due by then (LN-5.4).
fn due_by(dates: &[DueDate], date: CivilDate) -> Vec<DueDate> {
	dates
		.iter()
		.enumerate()
		.filter(|(at, due)| *at == 0 || due.date <= date)
		.map(|(_, due)| *due)
		.collect()
}

/// What each date still needs, by the bill's amount.
fn needs(ledger: &Ledger, usual: Option<Terms>, dates: &[DueDate]) -> Vec<(CivilDate, Money)> {
	dates
		.iter()
		.filter_map(|due| {
			let terms = ledger.own_terms(due.date).or(usual)?;
			Some((due.date, terms.left_after(due.paid)))
		})
		.collect()
}

/// What each of `needs` comes to, less when a loan the bill pays owes less.
fn comes_to(
	budget: &BudgetData,
	linked: &LinkedRows,
	ledger: &Ledger,
	id: &ScheduleId,
	needs: &[(CivilDate, Money)],
	(on, today): (CivilDate, CivilDate),
) -> Result<Vec<Money>, CoreError> {
	let divided = match crate::split::paying_lines(budget, linked, id, today)? {
		Some(lines) => Loans::new(budget, linked, today).divide(&Toward {
			id,
			ledger,
			lines: &lines,
			usual: usual_terms(budget, id),
			shares: needs,
			on,
			typed: false,
			out: crate::split::pays_out(budget, id),
			sides: Some(&Sides::new()),
		})?,
		None => None,
	};
	Ok(match divided {
		Some(divided) => divided.on_dates,
		None => needs.iter().map(|(_, need)| *need).collect(),
	})
}

/// What each date takes when paying them all clears the loans for less than
/// the bill. Empty otherwise.
fn takes(
	budget: &BudgetData,
	linked: &LinkedRows,
	ledger: &Ledger,
	id: &ScheduleId,
	dates: &[DueDate],
	on: (CivilDate, CivilDate),
) -> Result<Takes, CoreError> {
	if dates.len() < 2 {
		return Ok(Takes::new());
	}
	let needs = needs(ledger, usual_terms(budget, id), dates);
	let comes_to = comes_to(budget, linked, ledger, id, &needs, on)?;
	let less = needs.iter().zip(comes_to);
	Ok(less
		.filter(|((_, need), own)| own < need)
		.map(|((date, _), own)| (*date, own))
		.collect())
}

/// The amount Mark Paid opens on, as a magnitude: what is left of every date
/// due by `date`, or less when a loan the bill pays owes less (LN-5.4, DEBT-3).
pub fn opening_amount(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	date: CivilDate,
	today: CivilDate,
) -> Result<Money, CoreError> {
	schedule_facts(budget, id)?;
	let ledger = Ledger::new(budget, linked, id);
	let due = due_by(&waiting(budget, linked, id, date, today)?, date);
	let needs = needs(&ledger, usual_terms(budget, id), &due);
	Money::checked_sum(comes_to(
		budget,
		linked,
		&ledger,
		id,
		&needs,
		(date, today),
	)?)
}

/// Why the bill's first waiting date isn't posted on its own (LN-3, LN-16).
/// `None` when it can be, and for a bill with nothing waiting.
pub fn waits_for(
	book: &RuleBook,
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Option<Wait>, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let Some(first) = due_dates(budget, linked, id, today, today)?
		.into_iter()
		.next()
	else {
		return Ok(None);
	};
	let ledger = Ledger::new(budget, linked, id);
	let mut payees = crate::run::BudgetPayees::new(budget, || PayeeId::new("new"));
	let mut planner = Planner {
		book,
		budget,
		payees: &mut payees,
		loans: Loans::new(budget, linked, today),
		plan: SchedulePlan::default(),
		by: LeftBy::Service,
	};
	let own = own_amount(budget, &facts, &ledger, first.date);
	match planner.post_to_open(&facts, &ledger, first.date, first.date, &Ask::Usual(own)) {
		Err(Stop::Wait(wait)) => Ok(Some(wait)),
		Err(Stop::Failed(error)) => Err(error),
		_ => Ok(None),
	}
}

/// Whether Actual's daily service would post this bill's next occurrence on
/// `today` (`app.ts:680-825`).
fn service_posts(schedule: &Schedule, today: CivilDate) -> bool {
	schedule.posts_transaction
		&& !schedule.completed
		&& schedule.next_date.is_some_and(|next| next <= today)
}

/// Whether a payment on `date` counts as paying the bill's next occurrence
/// in Actual, so the bill screen can say what Paid will do.
pub fn counts_as_paid(
	budget: &BudgetData,
	id: &ScheduleId,
	date: CivilDate,
) -> Result<bool, CoreError> {
	let facts = schedule_facts(budget, id)?;
	Ok(facts
		.schedule
		.next_date
		.is_some_and(|next| facts.covers(date, next)))
}

/// A bill's status as the schedules page shows it (`getStatus` with
/// `getHasTransactionsQuery`), counting `upcoming_days` ahead as upcoming.
pub fn bill_status(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	upcoming_days: i64,
	today: CivilDate,
) -> Result<ScheduleStatus, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let next = facts.schedule.next_date;
	Ok(status(
		next,
		facts.schedule.completed,
		next.is_some_and(|next| !Ledger::new(budget, linked, id).unpaid(next)),
		upcoming_days,
		today,
	))
}

/// The payee, account and scheduled amount the way `v_schedules` reads them,
/// for any live schedule, even one the bill screen can't show.
pub fn schedule_parts(
	budget: &BudgetData,
	id: &ScheduleId,
) -> Option<(Option<PayeeId>, Option<AccountId>, Option<i64>)> {
	let facts = schedule_facts(budget, id).ok()?;
	Some((facts.payee, facts.account, facts.amount.ok()))
}

/// Whether the bill has one date and no repeat. `None` when its rule has no
/// date condition to read, so the bill can't be called either.
pub fn is_one_time(budget: &BudgetData, id: &ScheduleId) -> Option<bool> {
	let facts = schedule_facts(budget, id).ok()?;
	facts.has_date.then(|| !facts.recurring())
}

/// Whether a repeating bill has used up its end date or its count: nothing
/// falls after the date it is stored at. Actual leaves such a schedule active
/// at its last date. `None` when the bill doesn't repeat or has no stored date.
pub fn has_run_out(budget: &BudgetData, id: &ScheduleId) -> Option<bool> {
	let facts = schedule_facts(budget, id).ok()?;
	if !facts.recurring() {
		return None;
	}
	let next = facts.schedule.next_date?;
	let date = facts.date.as_ref()?;
	Some(next_date_after(date, next).ok()?.is_none())
}

/// The bill's occurrences from `start` through `end`, weekend moves applied.
pub fn bill_dates(
	budget: &BudgetData,
	id: &ScheduleId,
	start: CivilDate,
	end: CivilDate,
) -> Result<Vec<CivilDate>, CoreError> {
	let facts = schedule_facts(budget, id)?;
	let Some(date) = facts.date.as_ref() else {
		return Ok(Vec::new());
	};
	crate::schedule::schedule_dates(date, start, Some(end), None)
		.map_err(|error| CoreError::Invalid(error.to_string()))
}

#[cfg(test)]
mod tests {
	use veritas_domain::{
		Account, BudgetType, ConditionsOp, Rule, RuleStage, Transaction, TransactionId,
	};

	use super::*;
	use crate::bill::{Bill, BillAmount, BillDate, Repeat, RepeatEnd};
	use crate::recur::Frequency;
	use crate::run::BudgetPayees;
	use crate::unpaid_dates;

	fn day(text: &str) -> CivilDate {
		CivilDate::from(crate::js::strict_date(text).unwrap())
	}

	fn bill(date: BillDate, posts: bool) -> Bill {
		Bill {
			name: Some("Rent".into()),
			payee: None,
			account: Some(AccountId::new("checking")),
			amount: BillAmount::About(Money::from_minor(-150_000)),
			date,
			category: None,
			posts_transaction: posts,
		}
	}

	fn monthly() -> BillDate {
		BillDate::Repeat(Repeat {
			start: day("2026-08-15"),
			interval: 1,
			frequency: Frequency::Monthly,
			patterns: Vec::new(),
			weekend: None,
			end: RepeatEnd::Never,
		})
	}

	fn budget_with(bill: &Bill, next: &str) -> BudgetData {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		budget.accounts.insert(
			AccountId::new("checking"),
			Account {
				last_reconciled: None,
				id: AccountId::new("checking"),
				name: "Checking".into(),
				off_budget: false,
				closed: false,
				group: None,
				sort_order: 0.0,
				tombstone: false,
			},
		);
		let id = ScheduleId::new("rent");
		let text = bill.new_rule(&id);
		budget.rules.insert(
			RuleId::new("rule"),
			Rule {
				id: RuleId::new("rule"),
				stage: RuleStage::Default,
				conditions_op: ConditionsOp::And,
				conditions_json: text.conditions_json,
				actions_json: text.actions_json,
				tombstone: false,
			},
		);
		budget.schedules.insert(
			id.clone(),
			Schedule {
				id,
				name: bill.name.clone(),
				rule: RuleId::new("rule"),
				posts_transaction: bill.posts_transaction,
				completed: false,
				next_date: Some(day(next)),
				tombstone: false,
			},
		);
		budget
	}

	/// The date the card shows, which every post is asked for.
	fn waiting(budget: &BudgetData, today: &str) -> CivilDate {
		unpaid_dates(
			budget,
			&LinkedRows::new(budget),
			&ScheduleId::new("rent"),
			day(today),
			day(today),
		)
		.unwrap()[0]
	}

	fn paid(budget: &BudgetData, amount: i64, date: &str) -> SchedulePlan {
		paid_on(budget, amount, date, date)
	}

	fn paid_on(budget: &BudgetData, amount: i64, date: &str, today: &str) -> SchedulePlan {
		let book = RuleBook::new(budget);
		let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
		pay(
			&book,
			budget,
			&LinkedRows::new(budget),
			&mut payees,
			&ScheduleId::new("rent"),
			&PayRequest::in_full(waiting(budget, today), Money::from_minor(amount), day(date)),
			day(today),
		)
		.unwrap()
	}

	#[test]
	fn paid_on_or_after_the_date_leaves_the_bill_for_the_daily_service() {
		let budget = budget_with(&bill(monthly(), false), "2026-12-15");
		for today in ["2026-12-15", "2026-12-17"] {
			let plan = paid_on(&budget, -149_000, "2026-12-15", today);
			assert_eq!(plan.posts.len(), 1);
			assert!(plan.left.is_empty());
			assert_eq!(
				plan.posts[0].transaction.amount,
				Money::from_minor(-149_000)
			);
			assert_eq!(
				plan.posts[0].transaction.schedule,
				Some(ScheduleId::new("rent"))
			);
			assert_eq!(plan.posts[0].transaction.cleared, Some(false));
			assert!(plan.writes.is_empty(), "{today}");
		}
	}

	// Ryan's ruling for #160: Paid before the next date moves the bill on at
	// once, as Actual 26.12's Post transaction does (schedules/app.ts:624-635),
	// even inside the window where the payment would count anyway.
	#[test]
	fn paid_before_the_date_moves_the_bill_on_at_once() {
		let id = ScheduleId::new("rent");
		let moved = [ScheduleWrite::NextDate {
			schedule: id.clone(),
			write: NextDateWrite::Local(day("2027-01-15")),
		}];
		for posts in [false, true] {
			let budget = budget_with(&bill(monthly(), posts), "2026-12-15");
			assert_eq!(paid(&budget, -150_000, "2026-12-13").writes, moved);
			assert_eq!(paid(&budget, -150_000, "2026-12-01").writes, moved);
		}
		let once = budget_with(
			&bill(BillDate::Once(day("2026-12-15")), false),
			"2026-12-15",
		);
		assert_eq!(
			paid(&once, -150_000, "2026-12-01").writes,
			[ScheduleWrite::Complete(id.clone())]
		);
		let auto_once = budget_with(&bill(BillDate::Once(day("2026-12-15")), true), "2026-12-15");
		assert_eq!(
			paid(&auto_once, -150_000, "2026-12-01").writes,
			[
				ScheduleWrite::Complete(id.clone()),
				ScheduleWrite::ClearScheduleRun
			]
		);
	}

	#[test]
	fn paid_late_but_dated_before_the_window_still_moves_the_bill_on() {
		// R-BILL-3: Actual wouldn't count a payment dated before the window,
		// so a missed bill would show as unpaid and an auto-post bill would
		// post twice. Veritas writes the next date after this occurrence.
		let budget = budget_with(&bill(monthly(), true), "2026-12-15");
		assert_eq!(
			paid_on(&budget, -150_000, "2026-12-01", "2026-12-20").writes,
			[ScheduleWrite::NextDate {
				schedule: ScheduleId::new("rent"),
				write: NextDateWrite::Local(day("2027-01-15"))
			}]
		);
		let once = budget_with(&bill(BillDate::Once(day("2026-12-15")), true), "2026-12-15");
		assert_eq!(
			paid_on(&once, -150_000, "2026-12-01", "2026-12-20").writes,
			[
				ScheduleWrite::Complete(ScheduleId::new("rent")),
				ScheduleWrite::ClearScheduleRun
			]
		);
	}

	#[test]
	fn paid_early_on_a_date_veritas_cannot_read_is_left_to_actual() {
		let mut budget = budget_with(&bill(monthly(), false), "2026-12-15");
		let rule = budget.rules.get_mut(&RuleId::new("rule")).unwrap();
		let mut conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).unwrap();
		for condition in &mut conditions {
			if condition["field"] == "date" {
				condition["value"] = Value::from("2026-W50-2");
			}
		}
		rule.conditions_json = Value::from(conditions).to_string();
		let plan = paid(&budget, -150_000, "2026-12-01");
		assert!(plan.posts.is_empty() && plan.writes.is_empty());
		assert_eq!(plan.left[0].by, LeftBy::Paid);
	}

	#[test]
	fn the_service_posts_due_and_missed_bills_and_moves_paid_ones() {
		let budget = budget_with(&bill(monthly(), true), "2026-08-15");
		let book = RuleBook::new(&budget);
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			day("2026-10-15"),
		);
		let dates: Vec<String> = plan
			.posts
			.iter()
			.map(|p| p.transaction.date.to_string())
			.collect();
		assert_eq!(
			dates,
			["2026-08-15", "2026-09-15", "2026-10-15"],
			"missed ones catch up; due today posts and stops"
		);
		assert_eq!(plan.writes.len(), 3);
		assert_eq!(
			plan.writes.last(),
			Some(&ScheduleWrite::ScheduleRunDone(day("2026-10-15")))
		);

		let mut paid_budget = budget_with(&bill(monthly(), false), "2026-10-15");
		paid_budget.transactions.insert(
			TransactionId::new("t"),
			Transaction {
				id: TransactionId::new("t"),
				account: AccountId::new("checking"),
				date: day("2026-10-14"),
				amount: Money::from_minor(-150_000),
				payee: None,
				imported_payee: None,
				category: None,
				notes: None,
				cleared: true,
				reconciled: false,
				split: veritas_domain::SplitRole::None,
				transfer: None,
				schedule: Some(ScheduleId::new("rent")),
				starting_balance: false,
				sort_order: 0.0,
				tombstone: false,
				split_error: None,
			},
		);
		let book = RuleBook::new(&paid_budget);
		let mut payees = BudgetPayees::new(&paid_budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&paid_budget,
			&LinkedRows::new(&paid_budget),
			&mut payees,
			day("2026-10-20"),
		);
		assert!(plan.posts.is_empty());
		assert_eq!(
			plan.writes,
			[
				ScheduleWrite::NextDate {
					schedule: ScheduleId::new("rent"),
					write: NextDateWrite::Local(day("2026-11-15"))
				},
				ScheduleWrite::ScheduleRunDone(day("2026-10-20"))
			]
		);
	}

	fn add_rule(
		budget: &mut BudgetData,
		id: &str,
		conditions: serde_json::Value,
		actions: serde_json::Value,
	) {
		budget.rules.insert(
			RuleId::new(id),
			Rule {
				id: RuleId::new(id),
				stage: RuleStage::Default,
				conditions_op: ConditionsOp::And,
				conditions_json: conditions.to_string(),
				actions_json: actions.to_string(),
				tombstone: false,
			},
		);
	}

	#[test]
	fn a_bill_that_meets_a_rule_veritas_cannot_run_is_left_whole() {
		// Missed since Aug 15. The Aug 15 post renames to a new payee, and the
		// Sep 15 post meets a template rule, so the whole bill goes to Actual:
		// no posts, no next-date writes past occurrences nobody posted, no new
		// payee, and today's run isn't recorded (D60).
		let mut budget = budget_with(&bill(monthly(), true), "2026-08-15");
		add_rule(
			&mut budget,
			"rename",
			serde_json::json!([{"op": "is", "field": "date", "value": "2026-08-15"}]),
			serde_json::json!([{"op": "set", "field": "payee_name", "value": "New Landlord"}]),
		);
		add_rule(
			&mut budget,
			"template",
			serde_json::json!([{"op": "is", "field": "date", "value": "2026-09-15"}]),
			serde_json::json!([{"op": "set", "field": "notes", "value": "", "options": {"template": "{{date}}"}}]),
		);
		let book = RuleBook::new(&budget);
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			day("2026-10-15"),
		);
		assert!(plan.posts.is_empty());
		assert!(plan.writes.is_empty());
		assert!(
			payees.created.is_empty(),
			"the payee the Aug 15 post made goes too"
		);
		assert_eq!(plan.left.len(), 1);
		let left = &plan.left[0];
		assert_eq!(left.schedule, ScheduleId::new("rent"));
		assert_eq!(left.partial.date, day("2026-09-15"));
		assert_eq!(left.undetermined, [RuleId::new("template")]);
		assert_eq!(
			left.note(),
			"Veritas left this bill for Actual: it has settings only Actual can apply (a template action). Actual posts it the next time it opens this budget."
		);
	}

	#[test]
	fn a_post_whose_transfer_leg_cannot_run_is_left_to_actual_whole() {
		// D60: the bill pays into savings, and a rule on the savings side has a
		// template, so the leg can't be built here; nothing of the turn is kept.
		let mut paying = bill(monthly(), true);
		paying.payee = Some(PayeeId::new("to-savings"));
		let mut budget = budget_with(&paying, "2026-10-15");
		budget.accounts.insert(
			AccountId::new("savings"),
			Account {
				id: AccountId::new("savings"),
				name: "Savings".into(),
				..budget.accounts[&AccountId::new("checking")].clone()
			},
		);
		budget.payees.insert(
			PayeeId::new("to-savings"),
			veritas_domain::Payee {
				id: PayeeId::new("to-savings"),
				name: String::new(),
				transfer_account: Some(AccountId::new("savings")),
				favorite: false,
				learn_categories: false,
				tombstone: false,
			},
		);
		budget
			.payee_mapping
			.insert(PayeeId::new("to-savings"), PayeeId::new("to-savings"));
		add_rule(
			&mut budget,
			"template",
			serde_json::json!([{"op": "is", "field": "acct", "value": "savings"}]),
			serde_json::json!([{"op": "set", "field": "notes", "value": "", "options": {"template": "{{date}}"}}]),
		);
		let book = RuleBook::new(&budget);
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			day("2026-10-15"),
		);
		assert!(plan.posts.is_empty());
		assert!(plan.writes.is_empty(), "no lastScheduleRun either");
		assert_eq!(plan.left.len(), 1);
		assert_eq!(plan.left[0].undetermined, [RuleId::new("template")]);
	}

	#[test]
	fn the_note_for_a_left_bill_says_what_happens_next() {
		// A Paid or Post now that meets a rule Veritas can't run isn't posted by
		// Actual on its own, unlike the daily service's case.
		let mut budget = budget_with(&bill(monthly(), false), "2026-12-15");
		add_rule(
			&mut budget,
			"template",
			serde_json::json!([{"op": "lt", "field": "amount", "value": 0}]),
			serde_json::json!([{"op": "set", "field": "notes", "value": "", "options": {"template": "{{date}}"}}]),
		);
		let book = RuleBook::new(&budget);
		let id = ScheduleId::new("rent");
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let paid = pay(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			&id,
			&PayRequest::in_full(
				day("2026-12-15"),
				Money::from_minor(-150_000),
				day("2026-12-14"),
			),
			day("2026-12-14"),
		)
		.unwrap();
		assert!(paid.posts.is_empty() && paid.writes.is_empty());
		assert_eq!(paid.left[0].by, LeftBy::Paid);
		assert_eq!(
			paid.left[0].note(),
			"Veritas didn't record this payment: this bill has settings only Actual can apply (a template action). Enter the payment in Actual instead."
		);
		let posted = post_now(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			&id,
			&PostRequest {
				occurrence: day("2026-12-15"),
				showed: None,
				dated_today: false,
			},
			day("2026-12-14"),
		)
		.unwrap();
		assert_eq!(posted.left[0].by, LeftBy::PostNow);
		assert!(
			posted.left[0]
				.note()
				.ends_with("Use Post transaction on it in Actual instead.")
		);
	}

	#[test]
	fn paid_on_a_due_auto_post_bill_left_to_actual_warns_against_paying_twice() {
		let mut budget = budget_with(&bill(monthly(), true), "2026-12-15");
		add_rule(
			&mut budget,
			"template",
			serde_json::json!([{"op": "lt", "field": "amount", "value": 0}]),
			serde_json::json!([{"op": "set", "field": "notes", "value": "", "options": {"template": "{{date}}"}}]),
		);
		let book = RuleBook::new(&budget);
		let id = ScheduleId::new("rent");
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let mut paid_on = |today: &str| {
			pay(
				&book,
				&budget,
				&LinkedRows::new(&budget),
				&mut payees,
				&id,
				&PayRequest::in_full(
					day("2026-12-15"),
					Money::from_minor(-149_000),
					day("2026-12-15"),
				),
				day(today),
			)
			.unwrap()
			.left
			.remove(0)
		};
		assert_eq!(paid_on("2026-12-14").by, LeftBy::Paid, "not due yet");
		assert_eq!(paid_on("2026-12-20").by, LeftBy::PaidWhileDue, "missed");
		let due = paid_on("2026-12-15");
		assert_eq!(due.by, LeftBy::PaidWhileDue);
		assert_eq!(
			due.note(),
			"Veritas didn't record this payment: this bill has settings only Actual can apply (a template action). Actual posts this bill at its scheduled amount the next time it opens this budget, so don't enter it there as well. Change the amount on that transaction if you paid a different amount."
		);
	}

	#[test]
	fn d2_a_bill_amount_problem_never_says_rule_in_the_note() {
		for amount in ["\"lots\"", "-1500.5"] {
			let mut budget = budget_with(&bill(monthly(), true), "2026-10-15");
			let rule = budget.rules.get_mut(&RuleId::new("rule")).unwrap();
			rule.conditions_json = rule.conditions_json.replace("-150000", amount);
			let book = RuleBook::new(&budget);
			let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
			let mut left = advance_schedules(
				&book,
				&budget,
				&LinkedRows::new(&budget),
				&mut payees,
				day("2026-10-15"),
			)
			.left
			.remove(0);
			for by in [
				LeftBy::Service,
				LeftBy::Paid,
				LeftBy::PaidWhileDue,
				LeftBy::PostNow,
			] {
				left.by = by;
				let note = left.note();
				assert!(note.contains("a bill amount"), "{note}");
				assert!(
					!note.to_lowercase().contains("rule"),
					"{amount}, {by:?}: {note}"
				);
			}
		}
	}

	#[test]
	fn an_amount_veritas_cannot_read_says_so() {
		let mut budget = budget_with(&bill(monthly(), true), "2026-10-15");
		let rule = budget.rules.get_mut(&RuleId::new("rule")).unwrap();
		rule.conditions_json = rule.conditions_json.replace("-150000", "\"lots\"");
		let book = RuleBook::new(&budget);
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			day("2026-10-15"),
		);
		assert_eq!(
			plan.left[0].reasons[&RuleId::new("rule")],
			"a bill amount Veritas can't read"
		);
	}

	#[test]
	fn an_amount_that_is_not_whole_cents_is_left_to_actual() {
		let mut budget = budget_with(&bill(monthly(), true), "2026-10-15");
		let rule = budget.rules.get_mut(&RuleId::new("rule")).unwrap();
		rule.conditions_json = rule.conditions_json.replace("-150000", "-1500.5");
		let book = RuleBook::new(&budget);
		let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&book,
			&budget,
			&LinkedRows::new(&budget),
			&mut payees,
			day("2026-10-15"),
		);
		assert!(plan.posts.is_empty());
		assert_eq!(
			plan.left[0].reasons[&RuleId::new("rule")],
			"a bill amount that isn't whole cents"
		);
	}

	#[test]
	fn completing_or_restarting_an_auto_post_bill_lets_the_service_run_again() {
		// allowAutoPostingToRunAgainToday (app.ts:318-333).
		let budget = budget_with(&bill(monthly(), true), "2026-12-15");
		let id = ScheduleId::new("rent");
		assert_eq!(
			complete(&budget, &id).unwrap().writes,
			[
				ScheduleWrite::Complete(id.clone()),
				ScheduleWrite::ClearScheduleRun
			]
		);
		assert_eq!(
			restart(&budget, &LinkedRows::new(&budget), &id, day("2026-12-16"))
				.unwrap()
				.writes
				.last(),
			Some(&ScheduleWrite::ClearScheduleRun)
		);
	}

	fn posted_now(budget: &BudgetData, dated_today: bool, today: &str) -> SchedulePlan {
		let book = RuleBook::new(budget);
		let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
		post_now(
			&book,
			budget,
			&LinkedRows::new(budget),
			&mut payees,
			&ScheduleId::new("rent"),
			&PostRequest {
				occurrence: waiting(budget, today),
				showed: None,
				dated_today,
			},
			day(today),
		)
		.unwrap()
	}

	// Actual 26.12: posting before `next_date` pays the upcoming occurrence,
	// so the schedule moves on, or completes when nothing follows
	// (`postTransactionForSchedule`, schedules/app.ts:624-635).
	#[test]
	fn posting_early_moves_the_bill_on() {
		let id = ScheduleId::new("rent");
		let moved = [ScheduleWrite::NextDate {
			schedule: id.clone(),
			write: NextDateWrite::Local(day("2027-01-15")),
		}];
		for posts in [false, true] {
			let budget = budget_with(&bill(monthly(), posts), "2026-12-15");
			let on_next = posted_now(&budget, false, "2026-12-01");
			assert_eq!(on_next.posts[0].transaction.date, day("2026-12-15"));
			assert_eq!(on_next.writes, moved);
			let today = posted_now(&budget, true, "2026-12-01");
			assert_eq!(today.posts[0].transaction.date, day("2026-12-01"));
			assert_eq!(today.writes, moved);
		}

		let once = budget_with(
			&bill(BillDate::Once(day("2026-12-15")), false),
			"2026-12-15",
		);
		assert_eq!(
			posted_now(&once, true, "2026-12-01").writes,
			[ScheduleWrite::Complete(id.clone())]
		);
		let auto_once = budget_with(&bill(BillDate::Once(day("2026-12-15")), true), "2026-12-15");
		assert_eq!(
			posted_now(&auto_once, false, "2026-12-01").writes,
			[
				ScheduleWrite::Complete(id.clone()),
				ScheduleWrite::ClearScheduleRun
			]
		);

		let mut last = bill(monthly(), false);
		if let BillDate::Repeat(repeat) = &mut last.date {
			repeat.end = RepeatEnd::AfterOccurrences(5);
		}
		let last = budget_with(&last, "2026-12-15");
		assert_eq!(
			posted_now(&last, false, "2026-12-01").writes,
			[ScheduleWrite::Complete(id.clone())]
		);
	}

	#[test]
	fn posting_on_or_after_the_next_date_leaves_it_to_the_service() {
		let budget = budget_with(&bill(monthly(), false), "2026-12-15");
		for today in ["2026-12-15", "2026-12-20"] {
			for dated_today in [false, true] {
				let plan = posted_now(&budget, dated_today, today);
				assert_eq!(plan.posts.len(), 1);
				assert!(plan.writes.is_empty(), "{today} {dated_today}");
			}
		}
	}

	/// The bill's account deleted (`gone`) or missing from the budget.
	fn on_a_dead_account(gone: bool, posts: bool) -> BudgetData {
		let mut budget = budget_with(&bill(monthly(), posts), "2026-12-15");
		let checking = AccountId::new("checking");
		if gone {
			budget.accounts.get_mut(&checking).unwrap().tombstone = true;
		} else {
			budget.accounts.remove(&checking);
		}
		budget
	}

	fn asked_to_post(
		budget: &BudgetData,
		occurrence: &str,
		today: &str,
	) -> Result<SchedulePlan, CoreError> {
		let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
		post_now(
			&RuleBook::new(budget),
			budget,
			&LinkedRows::new(budget),
			&mut payees,
			&ScheduleId::new("rent"),
			&PostRequest {
				occurrence: day(occurrence),
				showed: None,
				dated_today: true,
			},
			day(today),
		)
	}

	// Actual returns quietly with nothing posted or moved when the schedule
	// has no live account (schedules/app.ts:604-606, through
	// aql/compiler.ts:166-187), and posts into a closed one. BL-6 rules 10
	// and 11 refuse both and say so.
	#[test]
	fn posting_without_an_open_account_is_refused() {
		let mut accountless = bill(monthly(), false);
		accountless.account = None;
		let accountless = budget_with(&accountless, "2026-12-15");
		for budget in [
			accountless,
			on_a_dead_account(true, true),
			on_a_dead_account(false, false),
		] {
			assert!(matches!(
				asked_to_post(&budget, "2026-12-15", "2026-12-01"),
				Err(CoreError::Invalid(_))
			));
		}
	}

	fn close(budget: &mut BudgetData, account: &str) {
		let account = budget.accounts.get_mut(&AccountId::new(account)).unwrap();
		account.closed = true;
	}

	/// The bill moves money to a savings account.
	fn moving_to_savings(posts: bool) -> BudgetData {
		let mut bill = bill(monthly(), posts);
		bill.payee = Some(PayeeId::new("to-savings"));
		let mut budget = budget_with(&bill, "2026-12-15");
		let savings = AccountId::new("savings");
		let mut account = budget.accounts[&AccountId::new("checking")].clone();
		account.id = savings.clone();
		budget.accounts.insert(savings.clone(), account);
		for (id, to) in [
			("to-savings", savings),
			("to-checking", AccountId::new("checking")),
		] {
			let id = PayeeId::new(id);
			budget.payee_mapping.insert(id.clone(), id.clone());
			budget.payees.insert(
				id.clone(),
				veritas_domain::Payee {
					id,
					name: String::new(),
					transfer_account: Some(to),
					favorite: false,
					learn_categories: true,
					tombstone: false,
				},
			);
		}
		budget
	}

	// BL-6 rule 11, Ryan 2026-12-26.
	#[test]
	fn nothing_a_person_posts_goes_into_a_closed_account() {
		let id = ScheduleId::new("rent");
		let mark_paid = |budget: &BudgetData| {
			let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
			pay(
				&RuleBook::new(budget),
				budget,
				&LinkedRows::new(budget),
				&mut payees,
				&id,
				&PayRequest::in_full(
					day("2026-12-15"),
					Money::from_minor(-150_000),
					day("2026-12-15"),
				),
				day("2026-12-15"),
			)
		};
		for auto_post in [false, true] {
			for (closed, moves) in [("checking", false), ("checking", true), ("savings", true)] {
				let mut budget = if moves {
					moving_to_savings(auto_post)
				} else {
					budget_with(&bill(monthly(), auto_post), "2026-12-15")
				};
				assert_eq!(
					asked_to_post(&budget, "2026-12-15", "2026-12-15")
						.unwrap()
						.posts
						.len(),
					1
				);
				assert_eq!(mark_paid(&budget).unwrap().posts.len(), 1);
				close(&mut budget, closed);
				for refused in [
					asked_to_post(&budget, "2026-12-15", "2026-12-15"),
					asked_to_post(&budget, "2026-12-15", "2026-12-01"),
					mark_paid(&budget),
				] {
					assert!(
						matches!(refused, Err(CoreError::Invalid(_))),
						"{closed}: {refused:?}"
					);
				}
				assert_eq!(
					waiting(&budget, "2026-12-15"),
					day("2026-12-15"),
					"still to pay"
				);
				assert!(
					!skip(&budget, &LinkedRows::new(&budget), &id)
						.unwrap()
						.writes
						.is_empty()
				);
				assert!(!complete(&budget, &id).unwrap().writes.is_empty());
				assert!(
					!restart(&budget, &LinkedRows::new(&budget), &id, day("2026-12-16"))
						.unwrap()
						.writes
						.is_empty()
				);
			}
		}
	}

	// The other side is the one the row would be written with, rules and all.
	#[test]
	fn the_other_side_is_read_from_the_row_a_rule_would_write() {
		let with_rule = |bill: BudgetData, actions: &str| {
			let mut budget = bill;
			budget.rules.insert(
				RuleId::new("changes"),
				Rule {
					id: RuleId::new("changes"),
					stage: RuleStage::Post,
					conditions_op: ConditionsOp::And,
					conditions_json: r#"[{"op":"is","field":"acct","value":"checking"}]"#.into(),
					actions_json: actions.into(),
					tombstone: false,
				},
			);
			close(&mut budget, "savings");
			budget
		};
		let away = with_rule(
			moving_to_savings(false),
			r#"[{"op":"set","field":"description","value":"landlord"}]"#,
		);
		let plan = asked_to_post(&away, "2026-12-15", "2026-12-15").unwrap();
		assert_eq!(
			plan.posts[0].transaction.payee,
			Some(PayeeId::new("landlord"))
		);
		let posts_itself = |mut budget: BudgetData| {
			let rent = budget.schedules.get_mut(&ScheduleId::new("rent")).unwrap();
			rent.posts_transaction = true;
			budget
		};
		assert_eq!(daily_run(&posts_itself(away), "2026-12-15").posts.len(), 1);

		let mut plain = moving_to_savings(false);
		let rent = budget_with(&bill(monthly(), false), "2026-12-15");
		plain.rules.clone_from(&rent.rules);
		let split = with_rule(
			plain,
			r#"[{"op":"set-split-amount","value":-50000,"options":{"splitIndex":1,"method":"fixed-amount"}},{"op":"set","field":"description","value":"to-savings","options":{"splitIndex":1}},{"op":"set-split-amount","value":null,"options":{"splitIndex":2,"method":"remainder"}}]"#,
		);
		let mut open = split.clone();
		open.accounts
			.get_mut(&AccountId::new("savings"))
			.unwrap()
			.closed = false;
		let plan = asked_to_post(&open, "2026-12-15", "2026-12-15").unwrap();
		assert_eq!(plan.posts[0].transaction.splits.len(), 2);
		assert!(matches!(
			asked_to_post(&split, "2026-12-15", "2026-12-15"),
			Err(CoreError::Invalid(_))
		));
		assert_eq!(daily_run(&posts_itself(open), "2026-12-15").posts.len(), 1);
		assert!(
			daily_run(&posts_itself(split), "2026-12-15")
				.posts
				.is_empty()
		);
	}

	/// What a transfer's other account can be that takes nothing (BL-6 rule 11).
	fn shut(budget: &mut BudgetData, how: AccountProblem, missing: bool) {
		let savings = AccountId::new("savings");
		if missing {
			budget.accounts.remove(&savings);
			return;
		}
		let account = budget.accounts.get_mut(&savings).unwrap();
		match how {
			AccountProblem::OtherClosed => account.closed = true,
			_ => account.tombstone = true,
		}
	}

	const SHUT: [(AccountProblem, bool); 3] = [
		(AccountProblem::OtherClosed, false),
		(AccountProblem::OtherDeleted, false),
		(AccountProblem::OtherDeleted, true),
	];

	fn daily_run(budget: &BudgetData, today: &str) -> SchedulePlan {
		let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
		let plan = advance_schedules(
			&RuleBook::new(budget),
			budget,
			&LinkedRows::new(budget),
			&mut payees,
			day(today),
		);
		assert!(payees.created.is_empty());
		plan
	}

	fn left_to_pay(budget: &BudgetData, today: &str) -> Vec<CivilDate> {
		unpaid_dates(
			budget,
			&LinkedRows::new(budget),
			&ScheduleId::new("rent"),
			day(today),
			day(today),
		)
		.unwrap()
	}

	// Actual's service only looks at the bill's own account
	// (schedules/app.ts:687-695), so it posts these. BL-6 rule 11 doesn't.
	#[test]
	fn the_daily_run_never_moves_money_to_a_closed_or_deleted_account() {
		let today = "2027-02-20";
		let missed = [day("2026-12-15"), day("2027-01-15"), day("2027-02-15")];
		let open = moving_to_savings(true);
		let rent = ScheduleId::new("rent");
		assert!(crate::auto_posting(&open, &rent));
		assert_eq!(
			crate::posted_only_by_actual(&open, &LinkedRows::new(&open), &rent),
			None
		);
		let all: Vec<_> = daily_run(&open, today).posts;
		assert_eq!(all.len(), 3);
		for (problem, missing) in SHUT {
			let mut budget = open.clone();
			shut(&mut budget, problem, missing);
			let id = ScheduleId::new("rent");
			assert_eq!(crate::account_problem(&budget, &id), Some(problem));
			assert!(
				!crate::auto_posting(&budget, &id),
				"it doesn't say it posts itself"
			);
			assert_eq!(
				crate::posted_only_by_actual(&budget, &LinkedRows::new(&budget), &id),
				Some(problem)
			);
			let rent = |change: fn(&mut Schedule)| {
				let mut budget = budget.clone();
				change(budget.schedules.get_mut(&ScheduleId::new("rent")).unwrap());
				budget
			};
			for quiet in [
				rent(|rent| rent.posts_transaction = false),
				rent(|rent| rent.completed = true),
				rent(|rent| rent.tombstone = true),
			] {
				assert_eq!(
					crate::posted_only_by_actual(&quiet, &LinkedRows::new(&quiet), &id),
					None
				);
			}
			assert_eq!(
				daily_run(&budget, today),
				SchedulePlan {
					writes: vec![ScheduleWrite::ScheduleRunDone(day(today))],
					..SchedulePlan::default()
				},
				"{problem:?}: nothing written, and the day counts as run"
			);
			assert_eq!(left_to_pay(&budget, today), missed);

			budget.accounts.clone_from(&open.accounts);
			assert_eq!(
				daily_run(&budget, today).posts,
				all,
				"opened again, it catches up"
			);
		}
	}

	// Actual never posts a one-time schedule again once it's paid
	// (schedules/app.ts:724-728), but it goes on to a repeating one's next date.
	#[test]
	fn actual_has_nothing_left_to_post_for_a_paid_one_time_transfer() {
		let id = ScheduleId::new("rent");
		for (recurring, left) in [(false, None), (true, Some(AccountProblem::OtherClosed))] {
			let mut budget = moving_to_savings(true);
			if !recurring {
				let mut once = bill(BillDate::Once(day("2026-12-15")), true);
				once.payee = Some(PayeeId::new("to-savings"));
				budget.rules = budget_with(&once, "2026-12-15").rules;
			}
			let plan = asked_to_post(&budget, "2026-12-15", "2026-12-15").unwrap();
			let mut unpaid = budget.clone();
			shut(&mut unpaid, AccountProblem::OtherClosed, false);
			assert_eq!(
				crate::posted_only_by_actual(&unpaid, &LinkedRows::new(&unpaid), &id),
				Some(AccountProblem::OtherClosed)
			);
			apply(&mut budget, &plan);
			shut(&mut budget, AccountProblem::OtherClosed, false);
			assert_eq!(
				crate::posted_only_by_actual(&budget, &LinkedRows::new(&budget), &id),
				left
			);
		}
	}

	#[test]
	fn a_skipped_transfer_still_moves_on_from_a_date_already_paid() {
		let today = "2027-02-20";
		for (problem, missing) in SHUT {
			let mut budget = moving_to_savings(true);
			let plan = asked_to_post(&budget, "2026-12-15", "2026-12-15").unwrap();
			apply(&mut budget, &plan);
			shut(&mut budget, problem, missing);
			let before = left_to_pay(&budget, today);
			assert_eq!(before, [day("2027-01-15"), day("2027-02-15")]);
			let plan = daily_run(&budget, today);
			assert!(plan.posts.is_empty());
			assert_eq!(
				plan.writes,
				[
					ScheduleWrite::NextDate {
						schedule: ScheduleId::new("rent"),
						write: NextDateWrite::Local(day("2027-01-15"))
					},
					ScheduleWrite::ScheduleRunDone(day(today))
				],
				"to the first unpaid date, and not past it"
			);
			budget
				.schedules
				.get_mut(&ScheduleId::new("rent"))
				.unwrap()
				.next_date = Some(day("2027-01-15"));
			assert_eq!(
				left_to_pay(&budget, today),
				before,
				"the run changes no figure"
			);
		}
	}

	#[test]
	fn a_one_time_transfer_is_never_completed_unposted() {
		for (problem, missing) in SHUT {
			let mut budget = moving_to_savings(true);
			let mut once = bill(BillDate::Once(day("2026-12-15")), true);
			once.payee = Some(PayeeId::new("to-savings"));
			budget.rules = budget_with(&once, "2026-12-15").rules;
			assert_eq!(daily_run(&budget, "2026-12-20").posts.len(), 1);
			shut(&mut budget, problem, missing);
			let plan = daily_run(&budget, "2026-12-20");
			assert!(plan.posts.is_empty());
			assert_eq!(
				plan.writes,
				[ScheduleWrite::ScheduleRunDone(day("2026-12-20"))]
			);
		}
	}

	#[test]
	fn a_transfer_to_a_deleted_account_is_refused_with_its_own_words() {
		for (problem, missing) in SHUT {
			let mut budget = moving_to_savings(false);
			shut(&mut budget, problem, missing);
			for today in ["2026-12-01", "2026-12-15"] {
				assert!(matches!(
					asked_to_post(&budget, "2026-12-15", today),
					Err(CoreError::Invalid(ref note)) if note == problem.refusal()
				));
			}
			let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
			let paid = pay(
				&RuleBook::new(&budget),
				&budget,
				&LinkedRows::new(&budget),
				&mut payees,
				&ScheduleId::new("rent"),
				&PayRequest::in_full(
					day("2026-12-15"),
					Money::from_minor(-150_000),
					day("2026-12-15"),
				),
				day("2026-12-15"),
			);
			assert!(matches!(paid, Err(CoreError::Invalid(ref note)) if note == problem.refusal()));
		}
	}

	/// Writes a plan into the budget as the session does.
	fn apply(budget: &mut BudgetData, plan: &SchedulePlan) {
		for posting in &plan.posts {
			let id = TransactionId::new(format!("posted-{}", budget.transactions.len()));
			budget.transactions.insert(
				id.clone(),
				Transaction {
					id,
					account: posting.transaction.account.clone(),
					date: posting.transaction.date,
					amount: posting.transaction.amount,
					payee: None,
					imported_payee: None,
					category: None,
					notes: None,
					cleared: false,
					reconciled: false,
					split: veritas_domain::SplitRole::None,
					transfer: None,
					schedule: posting.transaction.schedule.clone(),
					starting_balance: false,
					sort_order: 0.0,
					tombstone: false,
					split_error: None,
				},
			);
		}
		let schedule = budget.schedules.get_mut(&ScheduleId::new("rent")).unwrap();
		for write in &plan.writes {
			match write {
				ScheduleWrite::NextDate {
					write: NextDateWrite::Local(date),
					..
				} => schedule.next_date = Some(*date),
				ScheduleWrite::Complete(_) => schedule.completed = true,
				ScheduleWrite::ClearScheduleRun => {}
				other => panic!("{other:?}"),
			}
		}
	}

	// BL-6 rule 10's table: paid on its date the next date waits for the daily
	// run, and paid ahead it moves at once. The same request pays neither twice.
	#[test]
	fn the_same_date_is_never_posted_twice() {
		let today = "2026-12-15";
		let mut budget = budget_with(&bill(monthly(), false), "2026-12-15");
		for (occurrence, next) in [("2026-12-15", "2026-12-15"), ("2027-01-15", "2027-02-15")] {
			assert_eq!(waiting(&budget, today), day(occurrence));
			let plan = asked_to_post(&budget, occurrence, today).unwrap();
			assert_eq!(plan.posts.len(), 1);
			assert_eq!(plan.posts[0].transaction.date, day(today));
			apply(&mut budget, &plan);
			assert_eq!(
				budget.schedules[&ScheduleId::new("rent")].next_date,
				Some(day(next))
			);
			assert!(
				matches!(
					asked_to_post(&budget, occurrence, today),
					Err(CoreError::Invalid(_))
				),
				"{occurrence} again"
			);
		}
		assert_eq!(waiting(&budget, today), day("2027-02-15"));
	}

	// BL-6 rule 10: the row's date is the one it is written with. A rule that
	// moves it to before the paid window leaves the date unpaid in Actual's
	// eyes, so the bill has to move on, or it could be posted again.
	#[test]
	fn a_post_a_rule_dates_too_early_still_moves_the_bill_on() {
		let today = "2026-12-20";
		let dated_by_a_rule = |bill: &Bill, date: &str| {
			let mut budget = budget_with(bill, "2026-12-15");
			budget.rules.insert(
				RuleId::new("early"),
				Rule {
					id: RuleId::new("early"),
					stage: RuleStage::Post,
					conditions_op: ConditionsOp::And,
					conditions_json: r#"[{"op":"is","field":"account","value":"checking"}]"#.into(),
					actions_json: format!(r#"[{{"op":"set","field":"date","value":"{date}"}}]"#),
					tombstone: false,
				},
			);
			budget
		};
		let mut last = bill(monthly(), true);
		if let BillDate::Repeat(repeat) = &mut last.date {
			repeat.end = RepeatEnd::AfterOccurrences(5);
		}
		let moved = vec![ScheduleWrite::NextDate {
			schedule: ScheduleId::new("rent"),
			write: NextDateWrite::Local(day("2027-01-15")),
		}];
		let ended = vec![
			ScheduleWrite::Complete(ScheduleId::new("rent")),
			ScheduleWrite::ClearScheduleRun,
		];
		for (bill, writes) in [(bill(monthly(), false), moved), (last, ended)] {
			let mut budget = dated_by_a_rule(&bill, "2026-12-01");
			let plan = asked_to_post(&budget, "2026-12-15", today).unwrap();
			assert_eq!(plan.posts[0].transaction.date, day("2026-12-01"));
			assert_eq!(plan.writes, writes);
			apply(&mut budget, &plan);
			assert!(matches!(
				asked_to_post(&budget, "2026-12-15", today),
				Err(CoreError::Invalid(_))
			));
		}
		// Inside the window the row covers the date, and the daily run moves it.
		let covered = dated_by_a_rule(&bill(monthly(), false), "2026-12-13");
		let plan = asked_to_post(&covered, "2026-12-15", today).unwrap();
		assert_eq!(plan.posts[0].transaction.date, day("2026-12-13"));
		assert!(plan.writes.is_empty());
	}

	// The last date of a repeat has nothing to move to, so paying it early
	// completes the bill. Left active, it would be paid again.
	#[test]
	fn the_last_date_is_never_marked_paid_twice() {
		let mut last = bill(monthly(), false);
		if let BillDate::Repeat(repeat) = &mut last.date {
			repeat.end = RepeatEnd::AfterOccurrences(5);
		}
		let mut budget = budget_with(&last, "2026-12-15");
		let mark = |budget: &BudgetData| {
			let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
			pay(
				&RuleBook::new(budget),
				budget,
				&LinkedRows::new(budget),
				&mut payees,
				&ScheduleId::new("rent"),
				&PayRequest::in_full(
					day("2026-12-15"),
					Money::from_minor(-150_000),
					day("2026-12-01"),
				),
				day("2026-12-20"),
			)
		};
		let plan = mark(&budget).unwrap();
		assert_eq!(
			plan.writes,
			[ScheduleWrite::Complete(ScheduleId::new("rent"))]
		);
		apply(&mut budget, &plan);
		assert!(matches!(mark(&budget), Err(CoreError::Invalid(_))));
	}

	#[test]
	fn paid_on_a_deleted_or_missing_account_is_refused() {
		for gone in [true, false] {
			let budget = on_a_dead_account(gone, false);
			let book = RuleBook::new(&budget);
			let mut payees = BudgetPayees::new(&budget, || PayeeId::new("made"));
			let refused = pay(
				&book,
				&budget,
				&LinkedRows::new(&budget),
				&mut payees,
				&ScheduleId::new("rent"),
				&PayRequest::in_full(
					day("2026-12-15"),
					Money::from_minor(-150_000),
					day("2026-12-01"),
				),
				day("2026-12-01"),
			);
			assert!(
				matches!(
					refused,
					Err(CoreError::Invalid(ref note)) if note == "Its account was deleted. Choose another one, so we know where the transaction goes."
				),
				"deleted: {gone}: {refused:?}"
			);
		}
	}

	#[test]
	fn posting_early_on_a_date_veritas_cannot_read_is_left_to_actual() {
		let mut budget = budget_with(&bill(monthly(), false), "2026-12-15");
		let rule = budget.rules.get_mut(&RuleId::new("rule")).unwrap();
		let mut conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).unwrap();
		for condition in &mut conditions {
			if condition["field"] == "date" {
				condition["value"] = Value::from("2026-W50-2");
			}
		}
		rule.conditions_json = Value::from(conditions).to_string();
		let plan = posted_now(&budget, false, "2026-12-01");
		assert!(plan.posts.is_empty() && plan.writes.is_empty());
		assert_eq!(plan.left[0].by, LeftBy::PostNow);
	}

	// Actual 26.12's service also takes schedules with no account
	// (`_account: null`, schedules/app.ts:688-694): never posted, but a paid
	// one moves on or completes.
	#[test]
	fn the_service_moves_paid_bills_without_an_account() {
		let id = ScheduleId::new("rent");
		let linked = |budget: &mut BudgetData, date: &str| {
			budget.transactions.insert(
				TransactionId::new("t"),
				Transaction {
					id: TransactionId::new("t"),
					account: AccountId::new("checking"),
					date: day(date),
					amount: Money::from_minor(-150_000),
					payee: None,
					imported_payee: None,
					category: None,
					notes: None,
					cleared: true,
					reconciled: false,
					split: veritas_domain::SplitRole::None,
					transfer: None,
					schedule: Some(ScheduleId::new("rent")),
					starting_balance: false,
					sort_order: 0.0,
					tombstone: false,
					split_error: None,
				},
			);
		};
		let service = |budget: &BudgetData, today: &str| {
			let book = RuleBook::new(budget);
			let mut payees = BudgetPayees::new(budget, || PayeeId::new("made"));
			advance_schedules(
				&book,
				budget,
				&LinkedRows::new(budget),
				&mut payees,
				day(today),
			)
		};

		let mut recurring = bill(monthly(), true);
		recurring.account = None;
		let mut budget = budget_with(&recurring, "2026-10-15");
		let unpaid = service(&budget, "2026-10-16");
		assert!(unpaid.posts.is_empty());
		assert_eq!(
			unpaid.writes,
			[ScheduleWrite::ScheduleRunDone(day("2026-10-16"))]
		);
		linked(&mut budget, "2026-10-15");
		let plan = service(&budget, "2026-10-16");
		assert!(plan.posts.is_empty());
		assert_eq!(
			plan.writes,
			[
				ScheduleWrite::NextDate {
					schedule: id.clone(),
					write: NextDateWrite::Local(day("2026-11-15"))
				},
				ScheduleWrite::ScheduleRunDone(day("2026-10-16"))
			]
		);

		let mut once = bill(BillDate::Once(day("2026-10-15")), false);
		once.account = None;
		let mut budget = budget_with(&once, "2026-10-15");
		linked(&mut budget, "2026-10-15");
		assert_eq!(
			service(&budget, "2026-10-16").writes,
			[
				ScheduleWrite::Complete(id.clone()),
				ScheduleWrite::ScheduleRunDone(day("2026-10-16"))
			]
		);

		// A closed account still keeps the service away.
		let mut budget = budget_with(&bill(monthly(), false), "2026-10-15");
		budget
			.accounts
			.get_mut(&AccountId::new("checking"))
			.unwrap()
			.closed = true;
		linked(&mut budget, "2026-10-15");
		assert_eq!(
			service(&budget, "2026-10-16").writes,
			[ScheduleWrite::ScheduleRunDone(day("2026-10-16"))]
		);

		// AQL reads a reference to a deleted or missing account as null, so
		// such a bill counts as one without an account: moved on once paid,
		// never posted (compiler.ts:166-187). Closing an account with no
		// transactions deletes it (accounts/app.ts:626-628).
		for gone in [true, false] {
			let mut budget = budget_with(&bill(monthly(), true), "2026-10-15");
			let checking = AccountId::new("checking");
			if gone {
				budget.accounts.get_mut(&checking).unwrap().tombstone = true;
			} else {
				budget.accounts.remove(&checking);
			}
			let unpaid = service(&budget, "2026-10-16");
			assert!(unpaid.posts.is_empty(), "never posted into a dead account");
			linked(&mut budget, "2026-10-15");
			let plan = service(&budget, "2026-10-16");
			assert!(plan.posts.is_empty());
			assert_eq!(
				plan.writes[0],
				ScheduleWrite::NextDate {
					schedule: id.clone(),
					write: NextDateWrite::Local(day("2026-11-15"))
				},
				"deleted: {gone}"
			);
		}
	}

	#[test]
	fn skip_complete_and_restart() {
		let budget = budget_with(&bill(monthly(), false), "2026-12-15");
		let id = ScheduleId::new("rent");
		assert_eq!(
			skip(&budget, &LinkedRows::new(&budget), &id)
				.unwrap()
				.writes,
			[ScheduleWrite::NextDate {
				schedule: id.clone(),
				write: NextDateWrite::Local(day("2027-01-15"))
			}]
		);
		assert!(
			skip(
				&budget_with(
					&bill(BillDate::Once(day("2026-12-15")), false),
					"2026-12-15"
				),
				&LinkedRows::new(&budget_with(
					&bill(BillDate::Once(day("2026-12-15")), false),
					"2026-12-15"
				)),
				&id
			)
			.unwrap()
			.writes
			.is_empty()
		);
		assert_eq!(
			complete(&budget, &id).unwrap().writes,
			[ScheduleWrite::Complete(id.clone())]
		);
		assert_eq!(
			restart(&budget, &LinkedRows::new(&budget), &id, day("2027-03-02"))
				.unwrap()
				.writes,
			[
				ScheduleWrite::Restart(id.clone()),
				ScheduleWrite::NextDate {
					schedule: id.clone(),
					write: NextDateWrite::Reset(day("2027-03-15"))
				}
			]
		);
		assert!(counts_as_paid(&budget, &id, day("2026-12-13")).unwrap());
		assert!(!counts_as_paid(&budget, &id, day("2026-12-12")).unwrap());
		assert!(matches!(
			skip(&budget, &LinkedRows::new(&budget), &ScheduleId::new("nope")),
			Err(CoreError::NotFound { .. })
		));
	}
}
