//! Bills (R-BILL-1 to R-BILL-5) as the session writes them: a schedule, the
//! rule it owns and its `schedules_json_paths` row, kept the way Actual's
//! schedule handlers keep them (`lc/server/schedules/app.ts`), and the
//! postings and next-date moves of a `SchedulePlan`.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BillPayment, BudgetData, CategoryId, CivilDate, ConditionsOp, CoreError, LoanPart,
	Money, NextDateReset, Payee, PayeeId, PayeeMapping, Row, Rule, RuleId, RuleStage, Schedule,
	ScheduleId, ScheduleJsonPathsRow, ScheduleMeta, ScheduleMetaRow, Transaction, TransactionId,
};
use veritas_rules::{
	Bill, BillLine, BudgetPayees, CountedTwice, Ledger, LinesProblem, LinkedRows, NextDate,
	NextDateWrite, OtherSide, PaidLine, PayRequest, PostRequest, Prefill, PrefillFor, RuleBook,
	SchedulePlan, ScheduleWrite, bill_from_schedule, schedule_name,
};

/// What `metadata.json`'s `lastScheduleRun` should become once a write commits.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ScheduleRun {
	/// Today's service run is done.
	Done(CivilDate),
	/// Let the service run again today (`allowAutoPostingToRunAgainToday`).
	Clear,
}

/// A plan as rows, with what it leaves to Actual.
#[derive(Clone, Debug, Default)]
pub struct PlannedBills {
	pub rows: Vec<Row>,
	pub schedule_run: Option<ScheduleRun>,
	pub left: Vec<veritas_rules::LeftBill>,
}

pub use crate::loans::Funding;

fn invalid(message: impl Into<String>) -> CoreError {
	CoreError::Invalid(message.into())
}

fn live_schedule<'a>(data: &'a BudgetData, id: &ScheduleId) -> Result<&'a Schedule, CoreError> {
	data.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "bill",
			id: id.to_string(),
		})
}

fn new_payee_rows(created: &[(PayeeId, String)]) -> Vec<Row> {
	created
		.iter()
		.flat_map(|(id, name)| {
			[
				Row::Payee(Payee {
					id: id.clone(),
					name: name.clone(),
					transfer_account: None,
					favorite: false,
					learn_categories: true,
					tombstone: false,
				}),
				Row::PayeeMapping(PayeeMapping {
					from: id.clone(),
					to: id.clone(),
				}),
			]
		})
		.collect()
}

/// How far apart in milliseconds a plan's payments are, so that all of them come
/// before anything entered later.
const PLACE: f64 = 1.0 / 1024.0;

/// Where a plan's first payment goes among the rows added in this millisecond.
fn first_place(data: &BudgetData, now_ms: f64) -> f64 {
	let places = data.transactions.values().map(|row| row.sort_order);
	places
		.filter(|place| (now_ms..now_ms + 1.0).contains(place))
		.max_by(f64::total_cmp)
		.map_or(now_ms, |last| last + PLACE)
}

/// The rows a plan writes, in its order: the payees its rules made, each
/// post with its transfer leg, then the schedule writes. `lastScheduleRun`
/// changes come back apart, since they live outside SQLite.
pub fn plan_rows(
	data: &BudgetData,
	plan: SchedulePlan,
	created: &[(PayeeId, String)],
	book: &RuleBook,
	now_ms: f64,
) -> Result<PlannedBills, CoreError> {
	let mut rows = new_payee_rows(created);
	let created_payees;
	let with_payees = if rows.is_empty() {
		data
	} else {
		created_payees = crate::writes::applied(data, &rows);
		&created_payees
	};
	let mut place = first_place(data, now_ms);
	for posting in &plan.posts {
		let mut posted = crate::transactions::post(with_payees, &posting.transaction, book, place)?;
		place += PLACE;
		crate::loans::join_rows(data, &mut posted.rows, &posting.joins);
		rows.extend(crate::loans::posted_parts(&posted, &posting.lines));
		rows.extend(posted.rows);
		rows.push(Row::BillPayment(
			BillPayment {
				transaction: posted.id,
				bill: posting.schedule.clone(),
				date: posting.pays,
				through: posting.through,
				undivided: false,
			}
			.into(),
		));
	}
	rows.extend(plan.occurrences.into_iter().map(Row::BillOccurrence));
	let mut schedules: BTreeMap<ScheduleId, Schedule> = BTreeMap::new();
	let mut schedule_run = None;
	for write in plan.writes {
		let current = |id: &ScheduleId| -> Result<Schedule, CoreError> {
			match schedules.get(id) {
				Some(schedule) => Ok(schedule.clone()),
				None => live_schedule(data, id).cloned(),
			}
		};
		let changed = match write {
			ScheduleWrite::NextDate {
				schedule,
				write: NextDateWrite::Local(date),
			} => Schedule {
				next_date: Some(date),
				..current(&schedule)?
			},
			ScheduleWrite::NextDate {
				schedule,
				write: NextDateWrite::Reset(date),
			} => {
				let mut after = current(&schedule)?;
				after.next_date = Some(date);
				rows.push(Row::NextDateReset(NextDateReset {
					schedule: schedule.clone(),
					date: Some(date),
				}));
				schedules.insert(schedule, after);
				continue;
			}
			ScheduleWrite::Complete(schedule) => Schedule {
				completed: true,
				..current(&schedule)?
			},
			ScheduleWrite::Restart(schedule) => Schedule {
				completed: false,
				..current(&schedule)?
			},
			ScheduleWrite::ScheduleRunDone(day) => {
				schedule_run = Some(ScheduleRun::Done(day));
				continue;
			}
			ScheduleWrite::ClearScheduleRun => {
				schedule_run = Some(ScheduleRun::Clear);
				continue;
			}
		};
		rows.push(Row::Schedule(changed.clone()));
		schedules.insert(changed.id.clone(), changed);
	}
	Ok(PlannedBills {
		rows,
		schedule_run,
		left: plan.left,
	})
}

fn payees(data: &BudgetData) -> BudgetPayees<'_> {
	BudgetPayees::new(data, || PayeeId::new(veritas_actual::new_id()))
}

/// The one envelope a bill files its payments under.
pub(crate) fn envelope(data: &BudgetData, id: &ScheduleId) -> Option<CategoryId> {
	let schedule = data.schedules.get(id)?;
	bill_from_schedule(schedule, data.rules.get(&schedule.rule)?, data)?
		.bill
		.category
}

/// Checks the ids a bill points at, then R-BILL-4's own checks.
fn check(data: &BudgetData, bill: &Bill, today: CivilDate) -> Result<(), CoreError> {
	if let Some(payee) = &bill.payee {
		let live = data
			.resolve_payee(payee)
			.and_then(|id| data.payees.get(id))
			.is_some_and(|row| !row.tombstone);
		if !live {
			return Err(CoreError::NotFound {
				entity: "payee",
				id: payee.to_string(),
			});
		}
	}
	if let Some(account) = &bill.account
		&& !data.accounts.get(account).is_some_and(|row| !row.tombstone)
	{
		return Err(CoreError::NotFound {
			entity: "account",
			id: account.to_string(),
		});
	}
	if let Some(category) = &bill.category
		&& !data
			.categories
			.get(category)
			.is_some_and(|row| !row.tombstone)
	{
		return Err(CoreError::NotFound {
			entity: "category",
			id: category.to_string(),
		});
	}
	bill.validate(today)
}

/// `createSchedule` for a bill (`app.ts:336-392`): the rule, then the
/// schedule with its first next date, then the JSON paths `onRuleUpdate` keeps.
pub fn create_bill(
	data: &BudgetData,
	id: &ScheduleId,
	bill: &Bill,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	if data.schedules.contains_key(id) {
		return Err(invalid(format!("A bill with id {id} already exists")));
	}
	check(data, bill, today)?;
	let name = schedule_name(bill.name.as_deref(), None, data)?;
	let written = bill.new_rule(id);
	let rule = RuleId::new(veritas_actual::new_id());
	Ok(vec![
		Row::Rule(Rule {
			id: rule.clone(),
			stage: RuleStage::Default,
			conditions_op: ConditionsOp::And,
			conditions_json: written.conditions_json,
			actions_json: written.actions_json,
			tombstone: false,
		}),
		Row::Schedule(Schedule {
			id: id.clone(),
			name,
			rule,
			posts_transaction: bill.posts_transaction,
			completed: false,
			next_date: bill.next_date(today)?,
			tombstone: false,
		}),
		Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
			schedule: id.clone(),
			paths: written.json_paths,
		}),
	])
}

/// `updateSchedule` with the bill's conditions (`app.ts:394-492`): only the
/// four schedule conditions and the plain amount and category actions
/// change, and the next date resets only when the date or account did (D65),
/// or when a transfer's closed or deleted other account did (BL-6 rule 11), so
/// the dates the daily run skipped aren't posted. When either shut account is
/// replaced and the reset lands on a past date nobody paid, auto-post turns
/// off, so that date waits.
pub fn edit_bill(
	data: &BudgetData,
	id: &ScheduleId,
	bill: &Bill,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	edit_bill_from(data, id, bill, NextDate::ByWhatIsStored, today)
}

/// `edit_bill`, with what BL-9 says about the next date.
pub(crate) fn edit_bill_from(
	data: &BudgetData,
	id: &ScheduleId,
	bill: &Bill,
	next_date: NextDate,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let schedule = live_schedule(data, id)?;
	let rule = data
		.rules
		.get(&schedule.rule)
		.filter(|rule| !rule.tombstone)
		.ok_or_else(|| invalid("This bill's settings are missing, so edit it in Actual."))?;
	let Some(before) = bill_from_schedule(schedule, rule, data) else {
		return Err(invalid(
			"We can't show this bill's settings, so edit it in Actual.",
		));
	};
	check(data, bill, today)?;
	let name = schedule_name(bill.name.as_deref(), Some(id), data)?;
	let mut edited = bill.edit_rule(rule, today)?;
	match next_date {
		NextDate::Keep if before.bill.date == bill.date => edited.reset_next_date = None,
		NextDate::Reset => edited.reset_next_date = Some(bill.next_date(today)?),
		NextDate::Keep | NextDate::ByWhatIsStored => {}
	}
	let (old_payee, old_account, _) = veritas_rules::schedule_parts(data, id).unwrap_or_default();
	let replaces_other = old_payee != bill.payee
		&& veritas_rules::other_account_problem(old_payee.as_ref(), data).is_some();
	let replaces_own = old_account != bill.account
		&& old_account.is_some_and(|old| {
			let old = data.accounts.get(&old);
			old.is_none_or(|old| old.closed || old.tombstone)
		});
	let replaces_shut = replaces_other || replaces_own;
	if edited.reset_next_date.is_none() && replaces_other {
		edited.reset_next_date = Some(bill.next_date(today)?);
	}
	let mut rows = vec![Row::Rule(Rule {
		conditions_json: edited.conditions_json,
		actions_json: edited
			.actions_json
			.unwrap_or_else(|| rule.actions_json.clone()),
		..rule.clone()
	})];
	if data.schedule_json_paths.get(id) != Some(&edited.json_paths) {
		rows.push(Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
			schedule: id.clone(),
			paths: edited.json_paths,
		}));
	}
	if let Some(Some(next)) = edited.reset_next_date
		&& Some(next) != schedule.next_date
	{
		rows.push(Row::NextDateReset(NextDateReset {
			schedule: id.clone(),
			date: Some(next),
		}));
	}
	let mut saved = Schedule {
		name,
		posts_transaction: bill.posts_transaction,
		next_date: rows
			.iter()
			.find_map(|row| match row {
				Row::NextDateReset(reset) => Some(reset.date),
				_ => None,
			})
			.unwrap_or(schedule.next_date),
		..schedule.clone()
	};
	if replaces_shut && saved.posts_transaction && saved.next_date.is_some_and(|next| next < today)
	{
		let with_schedule = [rows.as_slice(), &[Row::Schedule(saved.clone())]].concat();
		let after = crate::writes::applied(data, &with_schedule);
		let linked = LinkedRows::new(&after);
		let ledger = veritas_rules::Ledger::new(&after, &linked, id);
		saved.posts_transaction = !saved.next_date.is_some_and(|next| ledger.unpaid(next));
	}
	rows.push(Row::Schedule(saved));
	if data.bill_occurrences.keys().any(|(bill, _)| bill == id) {
		let edited = crate::writes::applied(data, &rows);
		rows.extend(
			veritas_rules::stale_amounts(
				&edited,
				&LinkedRows::new(&edited),
				id,
				schedule.next_date,
			)
			.into_iter()
			.map(Row::BillOccurrence),
		);
	}
	Ok(rows)
}

/// A bill editor's extra conditions and actions: what the bill's rule holds
/// besides the bill's own fields. `None` keeps the stored ones.
pub type Extras<'a> = (
	&'a [veritas_rules::SentenceCondition],
	&'a [veritas_rules::SentenceAction],
);

/// `rows` from `create_bill` or `edit_bill`, with the rule's extras replaced
/// and its `schedules_json_paths` row written again to match.
pub fn with_extras(
	data: &BudgetData,
	id: &ScheduleId,
	mut rows: Vec<Row>,
	extras: Extras<'_>,
) -> Result<Vec<Row>, CoreError> {
	let Some(rule) = rows.iter_mut().find_map(|row| match row {
		Row::Rule(rule) => Some(rule),
		_ => None,
	}) else {
		return Ok(rows);
	};
	let (conditions_json, actions_json) =
		veritas_rules::with_bill_extras(data, rule, extras.0, extras.1)?;
	if conditions_json == rule.conditions_json && actions_json == rule.actions_json {
		return Ok(rows);
	}
	rule.conditions_json = conditions_json;
	rule.actions_json = actions_json;
	let paths = veritas_rules::json_paths(&rule.conditions_json);
	rows.retain(|row| !matches!(row, Row::ScheduleJsonPaths(_)));
	if data.schedule_json_paths.get(id) != Some(&paths) {
		rows.push(Row::ScheduleJsonPaths(ScheduleJsonPathsRow {
			schedule: id.clone(),
			paths,
		}));
	}
	Ok(rows)
}

/// `rows` from `create_bill` or `edit_bill`, with the bill's lines replaced
/// (LN-16). No lines makes it an ordinary bill again. What else the rule holds
/// stays as it is.
pub fn with_lines(
	data: &BudgetData,
	id: &ScheduleId,
	rows: Vec<Row>,
	bill: &Bill,
	lines: &[BillLine],
) -> Result<Vec<Row>, CoreError> {
	let Some(rule) = rows.iter().find_map(|row| match row {
		Row::Rule(rule) => Some(rule),
		_ => None,
	}) else {
		return Ok(rows);
	};
	let total = bill.amount.posted();
	let outflow = total.minor() <= 0;
	if veritas_rules::rule_lines(rule, bill.payee.as_ref(), outflow).unwrap_or_default() == lines {
		return Ok(rows);
	}
	let magnitude = Money::from_minor(total.minor().saturating_abs());
	if !lines.is_empty()
		&& let Some(problem) = veritas_rules::lines_problem(lines, magnitude)
	{
		return Err(invalid(match problem {
			LinesProblem::NotOneRest => "Choose one line to take the rest of the bill.".to_owned(),
			LinesProblem::NoAmount => {
				"Enter an amount above 0 on every line except the one that takes the rest."
					.to_owned()
			}
			LinesProblem::TooMuch { over } => format!(
				"The split lines come to {} more than the bill, so lower a line or raise the bill's amount.",
				veritas_engine::currency_text(over, &data.format)
			),
		}));
	}
	let extras =
		veritas_rules::bill_extras(data, rule).ok_or_else(|| invalid(veritas_rules::CANT_EDIT))?;
	let mut actions: Vec<_> = extras
		.actions
		.into_iter()
		.filter(|action| action.split == 0)
		.collect();
	actions.extend(veritas_rules::line_actions(
		lines,
		bill.payee.as_ref(),
		outflow,
	));
	with_extras(data, id, rows, (&extras.conditions, &actions))
}

fn label(data: &BudgetData, id: &ScheduleId, paused: bool) -> Row {
	Row::ScheduleMeta(ScheduleMetaRow {
		schedule: id.clone(),
		meta: ScheduleMeta {
			paused,
			..data.schedule_meta.get(id).cloned().unwrap_or_default()
		},
	})
}

/// Pause or End: both are Actual's Complete. `paused` only picks the label.
pub fn end_bill(data: &BudgetData, id: &ScheduleId, paused: bool) -> Result<Vec<Row>, CoreError> {
	let schedule = live_schedule(data, id)?;
	let mut rows = if schedule.completed {
		Vec::new()
	} else {
		plan_rows(
			data,
			veritas_rules::complete(data, id)?,
			&[],
			&RuleBook::new(data),
			0.0,
		)?
		.rows
	};
	let labelled = data.schedule_meta.get(id).map(|meta| meta.paused);
	if labelled != Some(paused) && (paused || labelled.is_some()) {
		rows.push(label(data, id, paused));
	}
	Ok(rows)
}

/// Actual's Delete (`server/schedules/app.ts:501`): the schedule and its rule
/// go, and the transactions it added stay, with what each of them paid. What
/// single dates still needed goes too (LN-5.2).
pub fn delete_bill(data: &BudgetData, id: &ScheduleId) -> Result<Vec<Row>, CoreError> {
	let schedule = live_schedule(data, id)?;
	let mut rows = vec![Row::Schedule(Schedule {
		tombstone: true,
		..schedule.clone()
	})];
	if let Some(rule) = data
		.rules
		.get(&schedule.rule)
		.filter(|rule| !rule.tombstone)
	{
		rows.push(Row::Rule(Rule {
			tombstone: true,
			..rule.clone()
		}));
	}
	rows.extend(
		data.bill_occurrences
			.keys()
			.filter(|(bill, _)| bill == id)
			.map(|(bill, date)| {
				Row::BillOccurrence(veritas_domain::BillOccurrenceRow {
					bill: bill.clone(),
					date: *date,
					value: None,
				})
			}),
	);
	Ok(rows)
}

/// Resume: Actual's Restart, a reset next date from today.
pub fn resume_bill(
	data: &BudgetData,
	id: &ScheduleId,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	if !live_schedule(data, id)?.completed {
		return Err(invalid("This bill isn't paused or ended."));
	}
	let mut rows = plan_rows(
		data,
		veritas_rules::restart(data, &LinkedRows::new(data), id, today)?,
		&[],
		&RuleBook::new(data),
		0.0,
	)?
	.rows;
	if data.schedule_meta.get(id).is_some_and(|meta| meta.paused) {
		rows.push(label(data, id, false));
	}
	Ok(rows)
}

/// Skipping would let go of what is left of a date paid in part.
pub fn skips_the_rest(data: &BudgetData, id: &ScheduleId) -> bool {
	veritas_rules::first_rest(data, &LinkedRows::new(data), id).is_some()
}

/// Skip one occurrence, or what is left of one with part paid (LN-5.2). A
/// one-time bill has nothing after it. `occurrence` is the date the person was
/// looking at, `None` for the first one that can be skipped.
pub fn skip_bill(
	data: &BudgetData,
	id: &ScheduleId,
	occurrence: Option<CivilDate>,
) -> Result<Vec<Row>, CoreError> {
	let next = live_schedule(data, id)?.next_date;
	let linked = LinkedRows::new(data);
	let rest = veritas_rules::first_rest(data, &linked, id);
	if occurrence.is_some() && occurrence != rest.or(next) {
		return Err(invalid(
			"We didn't skip anything, because that date was no longer waiting when you asked.",
		));
	}
	let plan = match rest {
		Some(date) => veritas_rules::let_rest_go(data, &linked, id, date)?,
		None => veritas_rules::skip(data, &linked, id)?,
	};
	let rows = plan_rows(data, plan, &[], &RuleBook::new(data), 0.0)?.rows;
	if rows.is_empty() {
		return Err(invalid(
			"This bill has no later date to skip to. End it instead.",
		));
	}
	Ok(rows)
}

/// LN-5.9: gives one coming date its own amount, a magnitude. `None` goes
/// back to the bill's.
pub fn set_date_amount(
	data: &BudgetData,
	id: &ScheduleId,
	date: CivilDate,
	amount: Option<Money>,
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let linked = LinkedRows::new(data);
	let plan = veritas_rules::set_date_amount(data, &linked, id, date, amount, today)?;
	Ok(plan_rows(data, plan, &[], &RuleBook::new(data), 0.0)?.rows)
}

/// A user's post that met a rule Veritas can't run writes nothing (D60), so
/// the note comes back as the error.
fn posted(planned: PlannedBills) -> Result<Vec<Row>, CoreError> {
	match planned.left.first() {
		Some(left) => Err(invalid(left.note())),
		None => Ok(planned.rows),
	}
}

/// R-BILL-3 Paid, with the person's amount and date, by amount from the unpaid
/// date they were looking at (LN-5.4). `fund_principal` also budgets the loan
/// principal it pays, as [`preview_pay`] says it would.
pub fn pay_bill(
	data: &BudgetData,
	id: &ScheduleId,
	request: &PayRequest,
	fund_principal: bool,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	live_schedule(data, id)?;
	let book = RuleBook::new(data);
	let mut directory = payees(data);
	let linked = LinkedRows::new(data);
	let plan = veritas_rules::pay(&book, data, &linked, &mut directory, id, request, today)?;
	let lines: Vec<PaidLine> = plan
		.posts
		.iter()
		.flat_map(|post| post.lines.clone())
		.collect();
	crate::loans::check_lines(data, request.amount, &lines)?;
	let mut rows = posted(plan_rows(data, plan, &directory.created, &book, now_ms)?)?;
	if fund_principal {
		let set_aside = crate::wallet::given_to_principal(data, &rows, today)?;
		let with_payment = crate::writes::applied(data, &rows);
		let (_, funded) =
			crate::loans::fund_lines(&with_payment, request.date, &lines, &set_aside)?;
		rows.extend(funded);
	}
	Ok(rows)
}

/// What Mark Paid would write, and what budgeting its loan principal would
/// come to.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PayBillPreview {
	pub payment: veritas_rules::Payment,
	pub lines: Vec<PaidLine>,
	/// One for each envelope the principal takes. Empty when no loan is paid.
	pub funding: Vec<Funding>,
	/// The loans with more than one transaction this could be. Mark Paid needs
	/// an answer for each in `PayRequest::sides`.
	pub asks: Vec<OtherSide>,
	/// The ones the request already answers.
	pub answered: Vec<OtherSide>,
	/// One for each loan whose interest was already counted when it was added
	/// (INT-4.1e).
	pub counted_twice: Vec<InterestTwice>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterestTwice {
	pub loan: AccountId,
	/// All of the payment's interest on it.
	pub interest: Money,
	pub twice: CountedTwice,
}

pub fn preview_pay(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	request: &PayRequest,
	today: CivilDate,
) -> Result<PayBillPreview, CoreError> {
	live_schedule(data, id)?;
	let book = RuleBook::new(data);
	let preview =
		veritas_rules::pay_preview(&book, data, linked, &mut payees(data), id, request, today)?;
	let set_aside =
		if preview.asks.is_empty() && data.cards.values().any(|card| !card.kind.is_face()) {
			let mut directory = payees(data);
			let plan = veritas_rules::pay(&book, data, linked, &mut directory, id, request, today)?;
			let planned = plan_rows(data, plan, &directory.created, &book, 0.0)?;
			crate::wallet::given_to_principal(data, &planned.rows, today)?
		} else {
			BTreeMap::new()
		};
	let counted_twice = interest_again(data, linked, id, request, &preview, today)?;
	Ok(PayBillPreview {
		counted_twice,
		payment: preview.payment,
		funding: crate::loans::fund_lines(data, request.date, &preview.lines, &set_aside)?.0,
		lines: preview.lines,
		asks: preview.asks,
		answered: preview.answered,
	})
}

fn interest_again(
	data: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	request: &PayRequest,
	preview: &veritas_rules::PayPreview,
	today: CivilDate,
) -> Result<Vec<InterestTwice>, CoreError> {
	let dates: Vec<CivilDate> = preview
		.payment
		.dates
		.iter()
		.map(|(date, _)| *date)
		.collect();
	let mut by_loan: BTreeMap<&AccountId, (Money, Money)> = BTreeMap::new();
	for line in &preview.lines {
		let Some(loan) = &line.loan else { continue };
		let (interest, principal) = by_loan.entry(loan).or_default();
		match line.part {
			Some(LoanPart::Interest) => {
				*interest = interest.checked_add(line.amount.checked_abs()?)?;
			}
			None => *principal = principal.checked_add(line.amount.checked_abs()?)?,
			Some(_) => {}
		}
	}
	let mut found = Vec::new();
	for (loan, (interest, principal)) in by_loan {
		if interest <= Money::ZERO || data.tracked_interest(loan).is_none() {
			continue;
		}
		let payment = PrefillFor {
			loan,
			on: request.date,
			bill: Some((id, &dates)),
			edits: None,
		};
		let Some(ours) = Prefill::new(linked, payment, today)? else {
			continue;
		};
		found.extend(
			ours.counted_twice(interest, principal)
				.map(|twice| InterestTwice {
					loan: loan.clone(),
					interest,
					twice,
				}),
		);
	}
	Ok(found)
}

/// Whether `pay_bill` ends an auto-post bill, so the service may run again today.
pub fn pay_clears_schedule_run(
	data: &BudgetData,
	id: &ScheduleId,
	request: &PayRequest,
	today: CivilDate,
) -> bool {
	if !clears_schedule_run(data, id) {
		return false;
	}
	let book = RuleBook::new(data);
	clears_run(veritas_rules::pay(
		&book,
		data,
		&LinkedRows::new(data),
		&mut payees(data),
		id,
		request,
		today,
	))
}

/// Whether `post_bill_now` ends an auto-post bill, so the service may run again today.
pub fn post_clears_schedule_run(
	data: &BudgetData,
	id: &ScheduleId,
	request: &PostRequest,
	today: CivilDate,
) -> bool {
	if !clears_schedule_run(data, id) {
		return false;
	}
	let book = RuleBook::new(data);
	clears_run(veritas_rules::post_now(
		&book,
		data,
		&LinkedRows::new(data),
		&mut payees(data),
		id,
		request,
		today,
	))
}

fn clears_run(plan: Result<SchedulePlan, CoreError>) -> bool {
	plan.is_ok_and(|plan| plan.writes.contains(&ScheduleWrite::ClearScheduleRun))
}

/// "Post transaction" on the unpaid date the person was looking at, or "Post transaction
/// today". Posted before that date, the bill moves on or completes.
pub fn post_bill_now(
	data: &BudgetData,
	id: &ScheduleId,
	request: &PostRequest,
	today: CivilDate,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	live_schedule(data, id)?;
	let book = RuleBook::new(data);
	let mut directory = payees(data);
	let linked = LinkedRows::new(data);
	let plan = veritas_rules::post_now(&book, data, &linked, &mut directory, id, request, today)?;
	posted(plan_rows(data, plan, &directory.created, &book, now_ms)?)
}

/// `advanceSchedulesService` for `today`, as rows.
pub fn advance(
	data: &BudgetData,
	today: CivilDate,
	now_ms: f64,
) -> Result<PlannedBills, CoreError> {
	let book = RuleBook::new(data);
	let mut directory = payees(data);
	let linked = LinkedRows::new(data);
	let plan = veritas_rules::advance_schedules(&book, data, &linked, &mut directory, today);
	plan_rows(data, plan, &directory.created, &book, now_ms)
}

/// Whether saving or ending this schedule lets the service run again today,
/// as `allowAutoPostingToRunAgainToday` does for an auto-post bill.
pub fn clears_schedule_run(data: &BudgetData, id: &ScheduleId) -> bool {
	data.schedules
		.get(id)
		.is_some_and(|schedule| schedule.posts_transaction)
}

/// A date with no record of its own that a command's rows may leave less than
/// fully paid, as it stood before (LN-5.7).
struct Watched {
	bill: ScheduleId,
	date: CivilDate,
	paid: Money,
}

/// What a command may change on the bills its rows pay, or whose dates it
/// edits.
#[derive(Default)]
struct Watch {
	dates: Vec<Watched>,
	/// Each bill, with its edited payments.
	bills: BTreeMap<ScheduleId, BTreeSet<TransactionId>>,
	/// Rows a bill's rule just linked.
	gained: BTreeSet<TransactionId>,
}

/// The bills to look at again once `rows` are in. Deleting an account or a
/// bill changes nothing about them.
fn watch(data: &BudgetData, rows: &[Row]) -> Watch {
	let mut watch = Watch {
		gained: crate::linked_rows::gained(data, rows),
		..Watch::default()
	};
	if data.bill_payments.is_empty() {
		return watch;
	}
	let mut dates = BTreeSet::new();
	for row in rows {
		match row {
			Row::Account(account) if account.tombstone => return Watch::default(),
			Row::Schedule(schedule) if schedule.tombstone => return Watch::default(),
			Row::Schedule(after) => {
				let changes = |before: &Schedule| {
					before.next_date != after.next_date || before.completed != after.completed
				};
				if data.schedules.get(&after.id).is_some_and(changes) {
					watch.bills.entry(after.id.clone()).or_default();
				}
			}
			Row::Transaction(after) => {
				let Some((payment, before)) = data
					.bill_payments
					.get(&after.id)
					.zip(data.transactions.get(&after.id))
				else {
					continue;
				};
				let worth = before.amount != after.amount || before.tombstone != after.tombstone;
				if worth {
					dates.insert((payment.bill.clone(), payment.date));
				}
				if worth || before.date != after.date || before.schedule != after.schedule {
					let edited = watch.bills.entry(payment.bill.clone()).or_default();
					edited.insert(after.id.clone());
				}
			}
			_ => {}
		}
	}
	if dates.is_empty() {
		return watch;
	}
	let linked = LinkedRows::new(data);
	watch.dates = dates
		.into_iter()
		.filter_map(|(bill, date)| {
			let ledger = Ledger::new(data, &linked, &bill);
			(ledger.own_terms(date).is_none() && ledger.has_payment(date)).then(|| Watched {
				paid: ledger.paid(date),
				bill,
				date,
			})
		})
		.collect();
	watch
}

/// Adds to a command's `rows` what keeps its bills right: a record for each
/// date taken from paid in full to below it, or whose last payment went, what
/// keeps Actual from posting a paid date again, and what each newly linked row
/// pays. A linked loan payment is split here, so what reads a command's rows
/// as they end up comes after this (GC-2.5).
pub(crate) fn add_followed(
	data: &BudgetData,
	rows: &mut Vec<Row>,
	today: Option<CivilDate>,
) -> Result<(), CoreError> {
	let watched = watch(data, rows);
	if !watched.bills.is_empty() || !watched.gained.is_empty() {
		rows.extend(followed(
			&crate::writes::applied(data, rows),
			&watched,
			today,
		)?);
	}
	Ok(())
}

fn followed(
	data: &BudgetData,
	watch: &Watch,
	today: Option<CivilDate>,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = realigned(data, watch)?;
	if !watch.gained.is_empty() {
		let after;
		let data = if rows.is_empty() {
			data
		} else {
			after = crate::writes::applied(data, &rows);
			&after
		};
		rows.extend(crate::linked_rows::counted(data, &watch.gained, today)?);
	}
	Ok(rows)
}

fn realigned(data: &BudgetData, watch: &Watch) -> Result<Vec<Row>, CoreError> {
	if watch.bills.is_empty() {
		return Ok(Vec::new());
	}
	let linked = LinkedRows::new(data);
	let mut rows = Vec::new();
	let mut reopened: BTreeMap<&ScheduleId, BTreeSet<CivilDate>> = BTreeMap::new();
	for Watched { bill, date, paid } in &watch.dates {
		if let Some(record) = veritas_rules::reopened(data, &linked, bill, *date, *paid) {
			reopened.entry(bill).or_default().insert(*date);
			rows.push(Row::BillOccurrence(record));
		}
	}
	let mut plan = SchedulePlan::default();
	let none = BTreeSet::new();
	for (bill, edited) in &watch.bills {
		let dates = reopened.get(bill).unwrap_or(&none);
		let realigned = veritas_rules::realign(data, &linked, bill, edited, dates);
		plan.writes.extend(realigned.writes);
		for id in &realigned.unlinked {
			let row = data.transactions.get(id);
			let other = row
				.and_then(|row| row.transfer.as_ref())
				.and_then(|id| data.transactions.get(id));
			let carrying = [row, other].into_iter().flatten();
			rows.extend(
				carrying
					.filter(|row| row.schedule.as_ref() == Some(bill))
					.map(|row| {
						Row::Transaction(Transaction {
							schedule: None,
							..row.clone()
						})
					}),
			);
		}
	}
	if !plan.writes.is_empty() {
		rows.extend(plan_rows(data, plan, &[], &RuleBook::new(data), 0.0)?.rows);
	}
	Ok(rows)
}
