//! The Bills page's figures and cards (docs/finance/bills.md BL-6): Left to
//! pay, Paid in the month and Still coming in, and the cards under them.

use std::collections::{BTreeMap, BTreeSet};

use chrono::Days;
use veritas_domain::{
	BudgetData, CategoryId, CivilDate, CoreError, Filing, LiveRows, Money, ScheduleId,
};
use veritas_rules::{AmountRange, Direction, DueDate, LinkedRows, RuleBook};
use veritas_session::filing::filing;

use crate::FfiError;
use crate::bill_tools::{BillWait, card_facts};
use crate::bills::{BillFiling, BillState, BillStatus, BillSummary, schedule_payee_name, summary};
use crate::budget::civil_date;
use crate::session::Session;

/// BL-6 rule 3: which way a bill's money goes. `in` is money arriving from
/// outside the budget's accounts, `out` money leaving them, and `move`
/// neither, such as a move between two off-budget accounts.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BillFlow {
	Out,
	In,
	Move,
}

impl From<Direction> for BillFlow {
	fn from(direction: Direction) -> Self {
		match direction {
			Direction::Out => BillFlow::Out,
			Direction::In => BillFlow::In,
			Direction::Move => BillFlow::Move,
		}
	}
}

/// BL-6 rule 5: a sum of bill amounts as magnitudes. `low == high` is one
/// amount, otherwise a range; `about` marks either as an estimate.
/// `noAmountCount` is how many bills in it have no amount, which add nothing.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct BillFigure {
	pub low: i64,
	pub high: i64,
	pub about: bool,
	pub no_amount_count: u32,
}

/// v78, BL-7 rule 10: how much of Left to pay or Still coming in is filed
/// as scheduled transactions, whose cards are on Automations.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct ScheduledPart {
	pub figure: BillFigure,
	/// Occurrences in `figure`.
	pub count: u32,
	/// How many of them are missed. Always 0 for Still coming in.
	pub missed_count: u32,
	/// How many of them have no amount. `figure.no_amount_count` counts
	/// schedules instead, whatever their dates.
	pub no_amount_dates: u32,
}

/// v78, BL-7 rule 10: the same for Paid, from real rows.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct ScheduledPaid {
	pub amount: i64,
	/// Payments.
	pub count: u32,
}

/// v86, LN-5.6: a date some of whose money is in.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct BillPartPaid {
	/// A magnitude.
	pub paid: i64,
	/// The date's whole amount.
	pub amount: BillFigure,
}

/// One active bill's card in Needs you or Coming up (BL-6 rule 7).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct BillCard {
	pub bill_id: String,
	/// The Veritas display name, then Actual's name.
	pub name: Option<String>,
	pub payee_name: Option<String>,
	pub icon: Option<String>,
	pub account_name: Option<String>,
	pub category_name: Option<String>,
	pub flow: BillFlow,
	/// v78, BL-7.
	pub filing: BillFiling,
	/// v78, BL-7 rule 4: where it can be filed, `scheduled` last.
	pub allowed_filings: Vec<BillFiling>,
	/// v78. Left to pay counts `date`: money out, due by the horizon.
	pub in_left_to_pay: bool,
	/// Needs you: every missed and due date together. Coming up: the one date.
	pub amount: BillFigure,
	/// The card's first date, `YYYY-MM-DD`: the oldest missed one, or the next.
	pub date: String,
	/// `missed`, `due` or `upcoming`. v86: a date paid in part is `due`
	/// whenever it falls, and `missed` is a date nobody has touched (LN-5.6).
	pub status: BillStatus,
	/// Missed dates on the card, the oldest being `date`.
	pub missed_count: u32,
	/// One of the card's dates is today.
	pub due_today: bool,
	/// Further unpaid dates through the horizon, which Left to pay counts too.
	pub later_dates: Vec<String>,
	/// The bill posts itself: auto-post with a live, open account.
	pub auto_post: bool,
	/// What Mark Paid opens on, signed as a transaction: a range's rounded
	/// middle. v86, LN-5.4: what is left of every missed and due date.
	pub posts_amount: Option<i64>,
	/// Skip moves past the card's `date`. v86: or lets go of the rest of it.
	pub can_skip: bool,
	/// v86. What `date` alone still needs, to send back as `showed`. `nil`
	/// for a bill with no amount.
	#[uniffi(default = None)]
	pub date_left: Option<BillFigure>,
	/// v86. Set when `date` is paid in part. It never posts on its own.
	#[uniffi(default = None)]
	pub part_paid: Option<BillPartPaid>,
	/// v86, LN-5.9. The bill's usual amount, when `date` was given its own.
	#[uniffi(default = None)]
	pub usual: Option<BillFigure>,
	/// v86, LN-3. Why it waits for the person. `amount` is 0 for `paidOff`,
	/// whose card is in `comingUp`, before the others.
	#[uniffi(default = None)]
	pub wait: Option<BillWait>,
	/// v86. The day the last of its loans was paid off, for `paidOff`.
	#[uniffi(default = None)]
	pub paid_off_on: Option<String>,
	/// v86. Mark Paid shows lines: a bill with several, or one for a loan.
	#[uniffi(default = false)]
	pub divides: bool,
}

/// One bill's payments, or money received, dated in the month (BL-6 rule 6).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PaidBillCard {
	pub bill_id: String,
	pub name: Option<String>,
	pub payee_name: Option<String>,
	pub icon: Option<String>,
	/// `out` is paid and counts in `BillsOverview.paid`; `in` is received and doesn't.
	pub flow: BillFlow,
	/// v78, BL-7. A deleted schedule keeps its filing.
	pub filing: BillFiling,
	/// Magnitude of the real rows, summed.
	pub amount: i64,
	pub count: u32,
	/// `YYYY-MM-DD` of the latest row.
	pub last_date: String,
	/// `nil` for a deleted bill.
	pub state: Option<BillState>,
	/// The bill's next unpaid date, for an active bill.
	pub next_date: Option<String>,
	/// v86, LN-5.6. What is left of the date these payments paid in part.
	#[uniffi(default = None)]
	pub still_due: Option<BillFigure>,
}

/// The Bills page as of `today` (BL-6). The figures count every schedule.
/// v78: the cards are bills and paychecks only (BL-7), and every one of
/// them that isn't deleted is in exactly one of `needsYou`, `comingUp`,
/// `paychecks`, `undated`, `paused`, `ended` and `endedPaychecks`.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct BillsOverview {
	/// `YYYY-MM`, today's month.
	pub month: String,
	/// The horizon, `YYYY-MM-DD`: the later of month end and today + 7.
	pub through: String,
	pub left_to_pay: BillFigure,
	/// Income from today through the horizon. Never netted against Left to pay.
	pub coming_in: BillFigure,
	/// Income dates already missed, left out of `comingIn`.
	pub missed_income_count: u32,
	/// Paid in the month, exact.
	pub paid: i64,
	/// v78, BL-7 rule 10.
	pub left_scheduled: ScheduledPart,
	/// v78, BL-7 rule 10.
	pub coming_in_scheduled: ScheduledPart,
	/// v78, BL-7 rule 10.
	pub paid_scheduled: ScheduledPaid,
	pub needs_you: Vec<BillCard>,
	/// v78: bills only.
	pub coming_up: Vec<BillCard>,
	/// v78: paychecks with nothing missed or due.
	pub paychecks: Vec<BillCard>,
	pub paid_cards: Vec<PaidBillCard>,
	/// v78. Active, but with no date still to come and not finished.
	pub undated: Vec<BillSummary>,
	/// v78.
	pub paused: Vec<BillSummary>,
	/// v78, BL-7 rule 15: bills only.
	pub ended: Vec<BillSummary>,
	/// v78, BL-7 rule 15.
	pub ended_paychecks: Vec<BillSummary>,
}

/// v78. The Automations page's scheduled transactions as of `today` (BL-7).
/// Each one that isn't deleted is in exactly one list.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct AutomationsOverview {
	/// Left to pay's horizon, `YYYY-MM-DD`.
	pub through: String,
	pub needs_you: Vec<BillCard>,
	pub coming_up: Vec<BillCard>,
	pub undated: Vec<BillSummary>,
	pub paused: Vec<BillSummary>,
	/// BL-7 rule 15, latest payment first.
	pub finished: Vec<BillSummary>,
}

#[derive(Default)]
pub(crate) struct Sum {
	low: Money,
	high: Money,
	about: bool,
	without: BTreeSet<ScheduleId>,
}

impl Sum {
	pub(crate) fn add(
		&mut self,
		id: &ScheduleId,
		range: Option<AmountRange>,
	) -> Result<(), CoreError> {
		match range {
			Some(range) => {
				self.low = self.low.checked_add(range.low)?;
				self.high = self.high.checked_add(range.high)?;
				self.about |= range.about;
			}
			None => {
				self.without.insert(id.clone());
			}
		}
		Ok(())
	}

	pub(crate) fn figure(&self) -> Result<BillFigure, CoreError> {
		Ok(BillFigure {
			low: self.low.minor(),
			high: self.high.minor(),
			about: self.about,
			no_amount_count: u32::try_from(self.without.len()).map_err(|_| CoreError::Overflow)?,
		})
	}
}

fn exact(amount: Money, about: bool) -> BillFigure {
	BillFigure {
		low: amount.minor(),
		high: amount.minor(),
		about,
		..BillFigure::default()
	}
}

fn exactly(amount: Money) -> AmountRange {
	AmountRange {
		low: amount,
		high: amount,
		about: false,
	}
}

fn of_range(range: AmountRange) -> BillFigure {
	BillFigure {
		low: range.low.minor(),
		high: range.high.minor(),
		about: range.about,
		..BillFigure::default()
	}
}

pub(crate) fn part_paid(due: &DueDate) -> bool {
	due.paid > Money::ZERO
}

pub(crate) fn paid_in_part(due: &DueDate) -> Option<BillPartPaid> {
	part_paid(due).then(|| BillPartPaid {
		paid: due.paid.minor(),
		amount: exact(
			due.own.unwrap_or_default(),
			due.left.is_some_and(|left| left.about),
		),
	})
}

/// What posting this date would write, signed as the bill's amount is.
pub(crate) fn posts_amount(due: &DueDate, scheduled: Option<i64>) -> Option<i64> {
	let scheduled = scheduled?;
	Some(match (due.own, due.left) {
		(Some(_), Some(left)) if scheduled < 0 => -left.low.minor(),
		(Some(_), Some(left)) => left.low.minor(),
		_ => scheduled,
	})
}

/// The later of month end and today + 7 (BL-6 rule 1).
fn horizon(today: CivilDate) -> Result<CivilDate, CoreError> {
	let month_end = today
		.year_month()
		.offset(1)?
		.first_day()
		.naive()
		.checked_sub_days(Days::new(1))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)?;
	let week = today
		.naive()
		.checked_add_days(Days::new(7))
		.map(CivilDate::from)
		.ok_or(CoreError::Overflow)?;
	Ok(month_end.max(week))
}

fn state_of(data: &BudgetData, id: &ScheduleId) -> Option<BillState> {
	let schedule = data.schedules.get(id).filter(|s| !s.tombstone)?;
	Some(match (schedule.completed, data.schedule_meta.get(id)) {
		(false, _) => BillState::Active,
		(true, Some(meta)) if meta.paused => BillState::Paused,
		(true, _) => BillState::Ended,
	})
}

fn status_of(date: CivilDate, today: CivilDate) -> BillStatus {
	match date.cmp(&today) {
		std::cmp::Ordering::Less => BillStatus::Missed,
		std::cmp::Ordering::Equal => BillStatus::Due,
		std::cmp::Ordering::Greater => BillStatus::Upcoming,
	}
}

fn card_order(a: &BillCard, b: &BillCard) -> std::cmp::Ordering {
	a.date
		.cmp(&b.date)
		.then_with(|| a.name.cmp(&b.name))
		.then_with(|| a.bill_id.cmp(&b.bill_id))
}

#[derive(Default)]
struct Part {
	sum: Sum,
	count: u32,
	missed: u32,
	without: u32,
}

impl Part {
	fn add(
		&mut self,
		id: &ScheduleId,
		range: Option<AmountRange>,
		missed: bool,
	) -> Result<(), CoreError> {
		self.sum.add(id, range)?;
		self.count = self.count.checked_add(1).ok_or(CoreError::Overflow)?;
		if missed {
			self.missed = self.missed.checked_add(1).ok_or(CoreError::Overflow)?;
		}
		if range.is_none() {
			self.without = self.without.checked_add(1).ok_or(CoreError::Overflow)?;
		}
		Ok(())
	}

	fn record(&self) -> Result<ScheduledPart, CoreError> {
		Ok(ScheduledPart {
			figure: self.sum.figure()?,
			count: self.count,
			missed_count: self.missed,
			no_amount_dates: self.without,
		})
	}
}

/// Both pages: the figures over every schedule, and each schedule in one
/// lane of one page (BL-7 rule 8).
pub(crate) struct Pages {
	pub(crate) bills: BillsOverview,
	pub(crate) automations: AutomationsOverview,
}

pub(crate) fn overview(data: &BudgetData, today: CivilDate) -> Result<BillsOverview, CoreError> {
	Ok(pages(data, &LinkedRows::among(&LiveRows::new(data)), today)?.bills)
}

pub(crate) fn automations(
	data: &BudgetData,
	today: CivilDate,
) -> Result<AutomationsOverview, CoreError> {
	Ok(pages(data, &LinkedRows::among(&LiveRows::new(data)), today)?.automations)
}

pub(crate) fn pages(
	data: &BudgetData,
	linked: &LinkedRows,
	today: CivilDate,
) -> Result<Pages, CoreError> {
	let through = horizon(today)?;
	let month = today.year_month();
	let mut left = Sum::default();
	let mut coming = Sum::default();
	let mut left_scheduled = Part::default();
	let mut coming_scheduled = Part::default();
	let mut missed_income = 0u32;
	let mut needs_you = Vec::new();
	let mut coming_up = Vec::new();
	let mut listed = BTreeSet::new();
	let mut next_unpaid = BTreeMap::new();
	let mut rests = BTreeMap::new();
	let book = RuleBook::new(data);
	for schedule in data
		.schedules
		.values()
		.filter(|schedule| !schedule.tombstone)
	{
		let id = &schedule.id;
		let dates = veritas_rules::due_dates(data, linked, id, through, today)?;
		let Some(&first) = dates.first() else {
			continue;
		};
		next_unpaid.insert(id.clone(), first.date);
		let bill = summary(data, linked, id, today)?;
		let scheduled = bill.filing == BillFiling::Scheduled;
		let direction = veritas_rules::direction(data, id);
		for &DueDate {
			date, left: range, ..
		} in dates.iter().filter(|due| due.date <= through)
		{
			match direction {
				Direction::Out => {
					left.add(id, range)?;
					if scheduled {
						left_scheduled.add(id, range, date < today)?;
					}
				}
				Direction::In if date >= today => {
					coming.add(id, range)?;
					if scheduled {
						coming_scheduled.add(id, range, false)?;
					}
				}
				Direction::In => {
					missed_income = missed_income.checked_add(1).ok_or(CoreError::Overflow)?
				}
				Direction::Move => {}
			}
		}
		listed.insert(id.clone());
		if part_paid(&first)
			&& let Some(left) = first.left
		{
			rests.insert(id.clone(), of_range(left));
		}
		let facts = card_facts(data, &book, linked, id, today)?;
		let paid_off = facts.wait == Some(BillWait::PaidOff);
		let needs = dates
			.iter()
			.take_while(|due| due.date <= today || part_paid(due))
			.count();
		let mut amount = Sum::default();
		if paid_off {
			amount.add(id, Some(exactly(Money::ZERO)))?;
		} else {
			for due in dates.iter().take(needs.max(1)) {
				amount.add(id, due.left)?;
			}
		}
		let missed = dates.iter().filter(|due| due.date < today).count();
		let usual = veritas_rules::amount_range(data, id);
		let own = first
			.own
			.filter(|own| !part_paid(&first) && usual != Some(exactly(*own)));
		let posts = first.left.and(posts_amount(&first, bill.scheduled_amount));
		let later = dates
			.iter()
			.skip(needs.max(1))
			.filter(|due| due.date <= through)
			.map(|due| due.date.to_string())
			.collect();
		let card = BillCard {
			bill_id: bill.id.clone(),
			name: bill.display_name.clone().or_else(|| bill.name.clone()),
			payee_name: bill.payee_name.clone(),
			icon: bill.icon.clone(),
			account_name: bill.account_name.clone(),
			category_name: bill
				.category_id
				.as_ref()
				.and_then(|id| data.categories.get(&CategoryId::new(id.as_str())))
				.filter(|category| !category.tombstone)
				.map(|category| category.name.clone()),
			flow: direction.into(),
			filing: bill.filing,
			allowed_filings: bill.allowed_filings.clone(),
			in_left_to_pay: direction == Direction::Out && first.date <= through,
			amount: amount.figure()?,
			date: first.date.to_string(),
			status: if dates.iter().any(|due| due.date < today && !part_paid(due)) {
				BillStatus::Missed
			} else if needs > 0 {
				BillStatus::Due
			} else {
				status_of(first.date, today)
			},
			missed_count: u32::try_from(missed).map_err(|_| CoreError::Overflow)?,
			due_today: dates.iter().any(|due| due.date == today),
			later_dates: later,
			auto_post: veritas_rules::auto_posting(data, id),
			posts_amount: match posts {
				Some(posts) if needs > 1 || facts.divides => {
					let opens = veritas_rules::opening_amount(data, linked, id, today, today)?;
					Some(opens.minor() * posts.signum())
				}
				posts => posts,
			},
			can_skip: bill.can_skip && Some(first.date) == schedule.next_date
				|| veritas_rules::first_rest(data, linked, id) == Some(first.date),
			date_left: first.left.map(of_range),
			part_paid: paid_in_part(&first),
			usual: own.and(usual).map(of_range),
			wait: facts.wait,
			paid_off_on: facts.paid_off.map(|date| date.to_string()),
			divides: facts.divides,
		};
		if needs > 0 && !paid_off {
			needs_you.push(card);
		} else {
			coming_up.push(card);
		}
	}
	needs_you.sort_by(card_order);
	coming_up.sort_by(|a, b| {
		let owes = |card: &BillCard| card.wait != Some(BillWait::PaidOff);
		owes(a).cmp(&owes(b)).then_with(|| card_order(a, b))
	});

	let mut paid = Money::from_minor(0);
	let mut paid_scheduled = (Money::from_minor(0), 0u32);
	let mut by_bill: BTreeMap<ScheduleId, [(Money, u32, Option<CivilDate>); 2]> = BTreeMap::new();
	let mut payees = BTreeMap::new();
	for payment in veritas_rules::month_payments(data, linked, month) {
		if let Some(payee) = &payment.payee {
			payees
				.entry(payment.schedule.clone())
				.or_insert_with(|| payee.clone());
		}
		let sides = by_bill.entry(payment.schedule.clone()).or_default();
		let side = &mut sides[usize::from(!payment.out)];
		side.0 = side.0.checked_add(payment.amount)?;
		side.1 = side.1.checked_add(1).ok_or(CoreError::Overflow)?;
		side.2 = side.2.max(Some(payment.date));
		if payment.out {
			paid = paid.checked_add(payment.amount)?;
			if filing(data, linked, &payment.schedule, today)? == Filing::Scheduled {
				paid_scheduled.0 = paid_scheduled.0.checked_add(payment.amount)?;
				paid_scheduled.1 = paid_scheduled.1.checked_add(1).ok_or(CoreError::Overflow)?;
			}
		}
	}
	let mut paid_cards = Vec::new();
	for (id, [out, received]) in by_bill {
		let filed = filing(data, linked, &id, today)?;
		if filed == Filing::Scheduled {
			continue;
		}
		let (flow, (amount, count, last)) = if out.1 > 0 {
			(BillFlow::Out, out)
		} else {
			(BillFlow::In, received)
		};
		let Some(last) = last else { continue };
		let schedule = data.schedules.get(&id);
		let meta = data.schedule_meta.get(&id);
		let live = schedule.is_some_and(|s| !s.tombstone);
		paid_cards.push(PaidBillCard {
			bill_id: id.to_string(),
			name: meta
				.and_then(|meta| meta.display_name.clone())
				.or_else(|| schedule.and_then(|s| s.name.clone())),
			payee_name: if live {
				schedule_payee_name(data, &id)
			} else {
				payees
					.get(&id)
					.and_then(|payee| crate::bills::payee_name(data, payee))
			},
			icon: meta.and_then(|meta| meta.icon.clone()),
			flow,
			filing: filed.into(),
			amount: amount.minor(),
			count,
			last_date: last.to_string(),
			state: state_of(data, &id),
			next_date: next_unpaid.get(&id).map(ToString::to_string),
			still_due: rests.get(&id).copied(),
		});
	}
	paid_cards.sort_by(|a, b| {
		a.last_date
			.cmp(&b.last_date)
			.then_with(|| a.name.cmp(&b.name))
			.then_with(|| a.bill_id.cmp(&b.bill_id))
	});

	let rest = crate::bills::bills_except(data, linked, &listed, today)?;
	let (scheduled, own): (Vec<_>, Vec<_>) = rest
		.into_iter()
		.partition(|bill| bill.filing == BillFiling::Scheduled);
	let own = Resting::sorted(own);
	let scheduled = Resting::sorted(scheduled);
	let (ended_paychecks, ended) = own
		.ended
		.into_iter()
		.partition(|bill| bill.filing == BillFiling::Paycheck);
	let is_scheduled = |card: &BillCard| card.filing == BillFiling::Scheduled;
	let (automations_need, needs_you) = needs_you.into_iter().partition(is_scheduled);
	let (automations_coming, coming_up): (Vec<_>, Vec<_>) =
		coming_up.into_iter().partition(is_scheduled);
	let (paychecks, coming_up) = coming_up
		.into_iter()
		.partition(|card: &BillCard| card.filing == BillFiling::Paycheck);

	Ok(Pages {
		bills: BillsOverview {
			month: month.to_string(),
			through: through.to_string(),
			left_to_pay: left.figure()?,
			coming_in: coming.figure()?,
			missed_income_count: missed_income,
			paid: paid.minor(),
			left_scheduled: left_scheduled.record()?,
			coming_in_scheduled: coming_scheduled.record()?,
			paid_scheduled: ScheduledPaid {
				amount: paid_scheduled.0.minor(),
				count: paid_scheduled.1,
			},
			needs_you,
			coming_up,
			paychecks,
			paid_cards,
			undated: own.undated,
			paused: own.paused,
			ended,
			ended_paychecks,
		},
		automations: AutomationsOverview {
			through: through.to_string(),
			needs_you: automations_need,
			coming_up: automations_coming,
			undated: scheduled.undated,
			paused: scheduled.paused,
			finished: scheduled.ended,
		},
	})
}

/// What has no unpaid date, by lane. The ended ones run latest payment first.
struct Resting {
	undated: Vec<BillSummary>,
	paused: Vec<BillSummary>,
	ended: Vec<BillSummary>,
}

impl Resting {
	fn sorted(bills: Vec<BillSummary>) -> Self {
		let (mut ended, open): (Vec<_>, Vec<_>) = bills.into_iter().partition(|bill| bill.is_ended);
		let (paused, undated) = open
			.into_iter()
			.partition(|bill| bill.state == BillState::Paused);
		ended.sort_by(|a, b| {
			b.last_date
				.cmp(&a.last_date)
				.then_with(|| a.name.cmp(&b.name))
				.then_with(|| a.id.cmp(&b.id))
		});
		Resting {
			undated,
			paused,
			ended,
		}
	}
}

#[uniffi::export]
impl Session {
	/// v75, BL-6: the Bills page's three figures and its cards as of
	/// `today`, `YYYY-MM-DD`.
	pub fn bills_overview(&self, today: String) -> Result<BillsOverview, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			overview(session.data()?, today)
		})
	}

	/// v78, BL-7: the Automations page's scheduled transactions as of
	/// `today`, `YYYY-MM-DD`.
	pub fn automations_overview(&self, today: String) -> Result<AutomationsOverview, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.set_today(today);
			automations(session.data()?, today)
		})
	}
}

#[cfg(test)]
pub(crate) mod tests {
	use veritas_domain::{
		Account, AccountId, AccountKind, AccountMeta, BudgetType, Category, CategoryGroupId,
		ConditionsOp, LiveRows, Payee, PayeeId, Rule, RuleId, RuleStage, Schedule, ScheduleMeta,
		SplitRole, Transaction, TransactionId,
	};
	use veritas_rules::{
		Bill, BillAmount as Amount, BillDate as When, Frequency, Repeat, RepeatEnd,
	};

	use super::*;

	pub(crate) fn day(text: &str) -> CivilDate {
		civil_date(text).unwrap()
	}

	/// Checking, Savings and Visa on-budget; Brokerage and Car Loan off-budget.
	/// Each account has its transfer payee, `to-{account}`.
	pub(crate) struct Book {
		pub(crate) data: BudgetData,
		rows: usize,
	}

	impl Book {
		pub(crate) fn new() -> Self {
			let mut data = BudgetData::empty(BudgetType::Envelope);
			for (id, off_budget) in [
				("checking", false),
				("savings", false),
				("visa", false),
				("brokerage", true),
				("carloan", true),
			] {
				data.accounts.insert(
					AccountId::new(id),
					Account {
						id: AccountId::new(id),
						name: id.to_owned(),
						off_budget,
						closed: false,
						group: None,
						sort_order: 0.0,
						tombstone: false,
						last_reconciled: None,
					},
				);
				Self::payee(&mut data, &format!("to-{id}"), Some(id));
			}
			for payee in ["landlord", "power", "employer", "cleaner"] {
				Self::payee(&mut data, payee, None);
			}
			for (id, is_income) in [("rent", false), ("wages", true)] {
				data.categories.insert(
					CategoryId::new(id),
					Category {
						id: CategoryId::new(id),
						name: id.to_owned(),
						group: CategoryGroupId::new("group"),
						is_income,
						hidden: false,
						sort_order: 0.0,
						tombstone: false,
					},
				);
			}
			for account in ["visa", "carloan"] {
				data.account_meta.insert(
					AccountId::new(account),
					AccountMeta {
						kind: Some(AccountKind::Liability),
						..AccountMeta::default()
					},
				);
			}
			Book { data, rows: 0 }
		}

		pub(crate) fn payee(data: &mut BudgetData, id: &str, account: Option<&str>) {
			data.payees.insert(
				PayeeId::new(id),
				Payee {
					id: PayeeId::new(id),
					name: id.to_owned(),
					transfer_account: account.map(AccountId::new),
					favorite: false,
					learn_categories: true,
					tombstone: false,
				},
			);
			data.payee_mapping
				.insert(PayeeId::new(id), PayeeId::new(id));
		}

		#[allow(clippy::too_many_arguments)]
		pub(crate) fn bill(
			&mut self,
			id: &str,
			account: &str,
			payee: Option<&str>,
			amount: Amount,
			date: When,
			next: &str,
			posts: bool,
			category: Option<&str>,
		) -> ScheduleId {
			let schedule = ScheduleId::new(id);
			let bill = Bill {
				name: Some(id.to_owned()),
				payee: payee.map(PayeeId::new),
				account: Some(AccountId::new(account)),
				amount,
				date,
				category: category.map(CategoryId::new),
				posts_transaction: posts,
			};
			let rule = bill.new_rule(&schedule);
			let rule_id = RuleId::new(format!("rule-{id}"));
			self.data.rules.insert(
				rule_id.clone(),
				Rule {
					id: rule_id.clone(),
					stage: RuleStage::Default,
					conditions_op: ConditionsOp::And,
					conditions_json: rule.conditions_json,
					actions_json: rule.actions_json,
					tombstone: false,
				},
			);
			self.data.schedules.insert(
				schedule.clone(),
				Schedule {
					id: schedule.clone(),
					name: Some(id.to_owned()),
					rule: rule_id,
					posts_transaction: posts,
					completed: false,
					next_date: Some(day(next)),
					tombstone: false,
				},
			);
			schedule
		}

		pub(crate) fn monthly(&mut self, id: &str, amount: Amount, next: &str) -> ScheduleId {
			self.bill(
				id,
				"checking",
				Some("landlord"),
				amount,
				monthly(next),
				next,
				false,
				None,
			)
		}

		pub(crate) fn row(
			&mut self,
			account: &str,
			date: &str,
			amount: i64,
			schedule: Option<&str>,
			payee: Option<&str>,
		) -> TransactionId {
			self.rows += 1;
			let id = TransactionId::new(format!("row-{}", self.rows));
			self.data.transactions.insert(
				id.clone(),
				Transaction {
					id: id.clone(),
					account: AccountId::new(account),
					date: day(date),
					amount: Money::from_minor(amount),
					payee: payee.map(PayeeId::new),
					imported_payee: None,
					category: None,
					notes: None,
					cleared: true,
					reconciled: false,
					split: SplitRole::None,
					transfer: None,
					schedule: schedule.map(ScheduleId::new),
					starting_balance: false,
					sort_order: self.rows as f64,
					tombstone: false,
					split_error: None,
				},
			);
			id
		}

		/// Both legs of a move, linked to `schedule` as Actual links them.
		pub(crate) fn transfer(
			&mut self,
			from: &str,
			to: &str,
			date: &str,
			amount: i64,
			schedule: &str,
		) {
			let out = self.row(
				from,
				date,
				-amount,
				Some(schedule),
				Some(&format!("to-{to}")),
			);
			let into = self.row(
				to,
				date,
				amount,
				Some(schedule),
				Some(&format!("to-{from}")),
			);
			self.data.transactions.get_mut(&out).unwrap().transfer = Some(into.clone());
			self.data.transactions.get_mut(&into).unwrap().transfer = Some(out);
		}

		pub(crate) fn scheduled_at(&self, today: &str) -> AutomationsOverview {
			automations(&self.data, day(today)).unwrap()
		}

		pub(crate) fn at(&self, today: &str) -> BillsOverview {
			overview(&self.data, day(today)).unwrap()
		}
	}

	pub(crate) fn monthly(start: &str) -> When {
		every(start, Frequency::Monthly)
	}

	pub(crate) fn every(start: &str, frequency: Frequency) -> When {
		When::Repeat(Repeat {
			start: day(start),
			interval: 1,
			frequency,
			patterns: Vec::new(),
			weekend: None,
			end: RepeatEnd::Never,
		})
	}

	pub(crate) fn exact(amount: i64) -> Amount {
		Amount::Exact(Money::from_minor(amount))
	}

	pub(crate) fn figure(low: i64, high: i64, about: bool, no_amount_count: u32) -> BillFigure {
		BillFigure {
			low,
			high,
			about,
			no_amount_count,
		}
	}

	pub(crate) fn one(amount: i64) -> BillFigure {
		figure(amount, amount, false, 0)
	}

	/// A schedule with no amount condition, which Actual allows.
	pub(crate) fn without_amount(book: &mut Book, id: &str, next: &str) {
		let schedule = book.monthly(id, exact(-1), next);
		let rule = book.data.schedules[&schedule].rule.clone();
		let rule = book.data.rules.get_mut(&rule).unwrap();
		let conditions: Vec<serde_json::Value> =
			serde_json::from_str(&rule.conditions_json).unwrap();
		let kept: Vec<_> = conditions
			.into_iter()
			.filter(|c| c["field"] != "amount")
			.collect();
		rule.conditions_json = serde_json::to_string(&kept).unwrap();
	}

	// BL-6 example 1.
	#[test]
	fn about_between_and_no_amount_bills_sum_as_a_range_marked_about() {
		let mut book = Book::new();
		book.monthly(
			"electric",
			Amount::About(Money::from_minor(-9000)),
			"2026-12-22",
		);
		book.monthly(
			"water",
			Amount::Between(Money::from_minor(-4000), Money::from_minor(-6000)),
			"2026-12-28",
		);
		book.bill(
			"visa-payment",
			"checking",
			Some("to-visa"),
			exact(-41200),
			monthly("2026-12-24"),
			"2026-12-24",
			false,
			None,
		);
		without_amount(&mut book, "gym", "2026-12-29");
		book.monthly("rent", exact(-165000), "2027-01-01");
		book.bill(
			"paycheck",
			"checking",
			Some("employer"),
			Amount::Between(Money::from_minor(240000), Money::from_minor(260000)),
			monthly("2026-12-31"),
			"2026-12-31",
			false,
			Some("wages"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.through, "2026-12-31");
		assert_eq!(page.month, "2026-12");
		assert_eq!(page.left_to_pay, figure(54200, 56200, true, 1));
		assert_eq!(page.coming_in, figure(240000, 260000, false, 0));
		assert_eq!(page.paid, 0);
		let needs: Vec<_> = page
			.needs_you
			.iter()
			.map(|c| (c.bill_id.as_str(), c.status))
			.collect();
		assert_eq!(
			needs,
			[
				("electric", BillStatus::Missed),
				("visa-payment", BillStatus::Due)
			]
		);
		let rent = page.coming_up.iter().find(|c| c.bill_id == "rent").unwrap();
		assert_eq!(
			rent.amount,
			one(165000),
			"a bill past the horizon still has its card"
		);
		assert!(rent.later_dates.is_empty());
		assert!(rent.can_skip);
		let gym = page.coming_up.iter().find(|c| c.bill_id == "gym").unwrap();
		assert_eq!(gym.amount, figure(0, 0, false, 1));
		assert_eq!(gym.posts_amount, None, "Mark Paid has nothing to open on");
		let paycheck = page
			.paychecks
			.iter()
			.find(|c| c.bill_id == "paycheck")
			.unwrap();
		assert_eq!(paycheck.flow, BillFlow::In);
	}

	// BL-6 example 2.
	#[test]
	fn the_horizon_crosses_into_next_month_but_paid_stays_this_month() {
		let mut book = Book::new();
		book.monthly("rent", exact(-165000), "2027-01-01");
		book.row(
			"checking",
			"2026-12-01",
			-165000,
			Some("rent"),
			Some("landlord"),
		);
		let page = book.at("2026-12-28");
		assert_eq!(page.through, "2027-01-04");
		assert_eq!(page.left_to_pay, one(165000));
		assert_eq!(page.paid, 165000);
		assert_eq!(page.month, "2026-12");
	}

	// BL-6 examples 3 and 4.
	#[test]
	fn a_weekly_bill_missed_three_times_counts_each_date_and_one_payment_clears_them() {
		let mut book = Book::new();
		book.bill(
			"cleaner",
			"checking",
			Some("cleaner"),
			exact(-8000),
			every("2026-12-03", Frequency::Weekly),
			"2026-12-03",
			false,
			None,
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(40000));
		let card = &page.needs_you[0];
		assert_eq!(card.amount, one(32000));
		assert_eq!(card.missed_count, 3);
		assert!(card.due_today);
		assert_eq!(card.date, "2026-12-03");
		assert_eq!(card.later_dates, ["2026-12-31"]);

		book.row(
			"checking",
			"2026-12-24",
			-8000,
			Some("cleaner"),
			Some("cleaner"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(8000));
		assert_eq!(page.paid, 8000);
		assert!(page.needs_you.is_empty());
		assert_eq!(page.coming_up[0].date, "2026-12-31");
		assert!(!page.coming_up[0].can_skip, "Skip would skip Dec 3");

		book.data
			.schedules
			.get_mut(&ScheduleId::new("cleaner"))
			.unwrap()
			.next_date = Some(day("2026-12-24"));
		assert_eq!(
			book.at("2026-12-24").left_to_pay,
			one(8000),
			"the same after the daily run moves the date"
		);
	}

	// RC-8.1.
	#[test]
	fn the_dashboard_card_shows_one_occurrence_beside_the_oldest_missed_date() {
		for (amount, single, both) in [
			(exact(-8000), one(8000), one(16000)),
			(
				Amount::Between(Money::from_minor(-4000), Money::from_minor(-6000)),
				figure(4000, 6000, false, 0),
				figure(8000, 12000, false, 0),
			),
		] {
			let mut book = Book::new();
			book.bill(
				"cleaner",
				"checking",
				Some("cleaner"),
				amount,
				every("2026-12-15", Frequency::Weekly),
				"2026-12-15",
				false,
				None,
			);
			book.bill(
				"power",
				"checking",
				Some("power"),
				exact(-3000),
				monthly("2026-12-20"),
				"2026-12-20",
				false,
				None,
			);
			let page = book.at("2026-12-28");
			let needs = &page.needs_you[0];
			assert_eq!((needs.missed_count, needs.amount), (2, both));

			let card =
				crate::own_cards::bills(&LiveRows::new(&book.data), day("2026-12-28")).unwrap();
			let next = card.next.unwrap();
			assert_eq!((next.date.as_str(), next.amount), ("2026-12-15", single));
			assert_eq!(card.missed_count, 3, "every missed date is still counted");
			assert_eq!(card.left_to_pay, page.left_to_pay);
			assert_eq!(
				card.left_to_pay.low,
				single.low * 3 + 3000,
				"the two missed, December 29 and the power bill"
			);
		}
	}

	// BL-6 example 16, read by rule 2.2: the stored date is paid, so Actual's
	// daily run moves this manual bill to its next date from today.
	#[test]
	fn a_payment_dated_before_today_on_a_manual_bill_leaves_only_today_due() {
		let mut book = Book::new();
		book.bill(
			"cleaner",
			"checking",
			Some("cleaner"),
			exact(-8000),
			every("2026-12-03", Frequency::Weekly),
			"2026-12-03",
			false,
			None,
		);
		book.row(
			"checking",
			"2026-12-10",
			-8000,
			Some("cleaner"),
			Some("cleaner"),
		);
		let page = book.at("2026-12-24");
		let card = &page.needs_you[0];
		assert_eq!(
			card.date, "2026-12-24",
			"Dec 10 and Dec 17 are before today"
		);
		assert_eq!(card.missed_count, 0);
		assert!(card.due_today);
		assert_eq!(card.amount, one(8000), "Dec 10 is before Dec 24's window");
		assert_eq!(card.later_dates, ["2026-12-31"]);
		assert_eq!(page.left_to_pay, one(16000));
		assert_eq!(page.paid, 8000);
	}

	// BL-6 rule 7: Coming up holds the first unpaid date however far off.
	#[test]
	fn a_bill_every_two_years_paid_today_still_shows_its_next_date() {
		let mut book = Book::new();
		book.bill(
			"passport",
			"checking",
			Some("state"),
			exact(-13000),
			When::Repeat(Repeat {
				start: day("2024-12-24"),
				interval: 2,
				frequency: Frequency::Yearly,
				patterns: Vec::new(),
				weekend: None,
				end: RepeatEnd::Never,
			}),
			"2026-12-24",
			false,
			None,
		);
		book.row(
			"checking",
			"2026-12-24",
			-13000,
			Some("passport"),
			Some("state"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(0));
		let card = page
			.coming_up
			.iter()
			.find(|c| c.bill_id == "passport")
			.unwrap();
		assert_eq!(card.date, "2028-12-24");
	}

	// BL-6 example 14.
	#[test]
	fn an_off_budget_row_that_is_not_a_transfer_is_no_cash_and_in_no_figure() {
		let mut book = Book::new();
		for (id, account, amount) in [
			("interest", "carloan", -800),
			("revalue", "brokerage", 50000),
		] {
			book.bill(
				id,
				account,
				None,
				exact(amount),
				monthly("2026-12-28"),
				"2026-12-28",
				false,
				None,
			);
		}
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(0));
		assert_eq!(page.coming_in, one(0));
		let moves = book.scheduled_at("2026-12-24").coming_up;
		assert!(moves.iter().all(|card| card.flow == BillFlow::Move));
		assert_eq!(moves.len(), 2);

		book.row("carloan", "2026-12-28", -800, Some("interest"), None);
		book.row("brokerage", "2026-12-28", 50000, Some("revalue"), None);
		let page = book.at("2026-12-24");
		assert_eq!(page.paid, 0);
		assert!(
			page.paid_cards.is_empty(),
			"no paid card either: {:?}",
			page.paid_cards
		);

		book.bill(
			"loan-from-brokerage",
			"brokerage",
			Some("to-carloan"),
			exact(-30000),
			monthly("2027-01-20"),
			"2027-01-20",
			false,
			None,
		);
		book.transfer(
			"brokerage",
			"carloan",
			"2026-12-20",
			30000,
			"loan-from-brokerage",
		);
		let page = book.at("2026-12-24");
		assert!(
			page.paid_cards.is_empty(),
			"a move between two off-budget accounts reaches no household money: {:?}",
			page.paid_cards
		);
	}

	// BL-6 example 5.
	#[test]
	fn an_auto_post_bill_counts_until_it_posts_and_keeps_its_missed_dates() {
		let mut book = Book::new();
		book.bill(
			"internet",
			"checking",
			Some("landlord"),
			exact(-6000),
			monthly("2026-12-24"),
			"2026-12-24",
			true,
			None,
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(6000));
		assert!(page.needs_you[0].auto_post);
		book.row(
			"checking",
			"2026-12-24",
			-6000,
			Some("internet"),
			Some("landlord"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(0));
		assert_eq!(page.paid, 6000);

		let mut book = Book::new();
		book.bill(
			"weekly",
			"checking",
			Some("landlord"),
			exact(-1000),
			every("2026-12-10", Frequency::Weekly),
			"2026-12-10",
			true,
			None,
		);
		book.row(
			"checking",
			"2026-12-10",
			-1000,
			Some("weekly"),
			Some("landlord"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(
			page.needs_you[0].date, "2026-12-17",
			"Actual will still post Dec 17"
		);
		assert_eq!(page.needs_you[0].missed_count, 1);
		assert_eq!(page.left_to_pay, one(3000), "Dec 17, 24 and 31");

		let mut manual = Book::new();
		manual.bill(
			"weekly",
			"checking",
			Some("landlord"),
			exact(-1000),
			every("2026-12-10", Frequency::Weekly),
			"2026-12-10",
			false,
			None,
		);
		manual.row(
			"checking",
			"2026-12-10",
			-1000,
			Some("weekly"),
			Some("landlord"),
		);
		let page = manual.at("2026-12-24");
		assert!(
			page.needs_you.iter().all(|c| c.missed_count == 0),
			"a paid manual bill jumps to its next date from today"
		);
		assert_eq!(page.left_to_pay, one(2000));
	}

	// BL-6 example 6.
	#[test]
	fn paid_counts_real_rows_once_whatever_became_of_the_bill() {
		let mut book = Book::new();
		book.monthly("rent", exact(-165000), "2027-01-01");
		book.row(
			"checking",
			"2026-12-01",
			-165000,
			Some("rent"),
			Some("landlord"),
		);
		book.monthly("insurance", exact(-12000), "2027-01-05");
		book.data
			.schedules
			.get_mut(&ScheduleId::new("insurance"))
			.unwrap()
			.completed = true;
		book.row(
			"checking",
			"2026-12-05",
			-12000,
			Some("insurance"),
			Some("power"),
		);
		book.monthly("streaming", exact(-1599), "2027-01-08");
		book.data
			.schedules
			.get_mut(&ScheduleId::new("streaming"))
			.unwrap()
			.tombstone = true;
		book.row(
			"visa",
			"2026-12-08",
			-1599,
			Some("streaming"),
			Some("power"),
		);
		book.monthly("groceries-run", exact(-90000), "2027-01-10");
		let parent = book.row(
			"checking",
			"2026-12-10",
			-90000,
			Some("groceries-run"),
			Some("power"),
		);
		book.data.transactions.get_mut(&parent).unwrap().split = SplitRole::Parent;
		for amount in [-70000, -20000] {
			let child = book.row(
				"checking",
				"2026-12-10",
				amount,
				Some("groceries-run"),
				Some("power"),
			);
			book.data.transactions.get_mut(&child).unwrap().split = SplitRole::Child {
				parent: parent.clone(),
			};
		}
		book.bill(
			"visa-payment",
			"checking",
			Some("to-visa"),
			exact(-41200),
			monthly("2027-01-15"),
			"2027-01-15",
			false,
			None,
		);
		book.transfer("checking", "visa", "2026-12-15", 41200, "visa-payment");
		book.bill(
			"paycheck",
			"checking",
			Some("employer"),
			exact(251240),
			monthly("2027-01-18"),
			"2027-01-18",
			false,
			Some("wages"),
		);
		book.row(
			"checking",
			"2026-12-18",
			251240,
			Some("paycheck"),
			Some("employer"),
		);
		book.monthly("water", exact(-5200), "2027-01-30");
		book.row(
			"checking",
			"2026-11-30",
			-5200,
			Some("water"),
			Some("power"),
		);

		let page = book.at("2026-12-24");
		assert_eq!(page.paid, 309799);
		let out: i64 = page
			.paid_cards
			.iter()
			.filter(|c| c.flow == BillFlow::Out)
			.map(|c| c.amount)
			.sum();
		assert_eq!(out, page.paid, "the paid cards add up to the figure");
		let paycheck = page
			.paid_cards
			.iter()
			.find(|c| c.bill_id == "paycheck")
			.unwrap();
		assert_eq!((paycheck.flow, paycheck.amount), (BillFlow::In, 251240));
		let streaming = page
			.paid_cards
			.iter()
			.find(|c| c.bill_id == "streaming")
			.unwrap();
		assert_eq!(
			streaming.state, None,
			"a deleted bill's payment still counts"
		);
		assert_eq!(
			streaming.payee_name.as_deref(),
			Some("power"),
			"named from its payment, since its rule went with it"
		);
		let insurance = page
			.paid_cards
			.iter()
			.find(|c| c.bill_id == "insurance")
			.unwrap();
		assert_eq!(insurance.state, Some(BillState::Ended));
		assert!(page.paid_cards.iter().all(|c| c.bill_id != "water"));
		assert_eq!(
			page.paid_cards
				.iter()
				.find(|c| c.bill_id == "rent")
				.unwrap()
				.next_date
				.as_deref(),
			Some("2027-01-01")
		);
	}

	// BL-6 example 7.
	#[test]
	fn a_paused_bill_is_in_no_lane_but_its_payments_count() {
		let mut book = Book::new();
		let gym = book.monthly("gym", exact(-3500), "2026-12-01");
		book.data.schedules.get_mut(&gym).unwrap().completed = true;
		book.data.schedule_meta.insert(
			gym,
			ScheduleMeta {
				paused: true,
				display_name: None,
				icon: None,
				filed_as: None,
				image: None,
			},
		);
		book.row("checking", "2026-12-01", -3500, Some("gym"), Some("power"));
		let page = book.at("2026-12-24");
		assert!(page.needs_you.is_empty() && page.coming_up.is_empty());
		assert_eq!(page.left_to_pay, one(0));
		assert_eq!(page.paid, 3500);
		assert_eq!(page.paid_cards[0].state, Some(BillState::Paused));
	}

	// BL-6 examples 8 and 9.
	#[test]
	fn a_move_counts_once_from_either_side_and_a_loan_payment_counts_whole() {
		let mut book = Book::new();
		book.bill(
			"save",
			"savings",
			Some("to-checking"),
			exact(50000),
			monthly("2026-12-30"),
			"2026-12-30",
			false,
			None,
		);
		book.bill(
			"loan",
			"checking",
			Some("to-carloan"),
			exact(-35000),
			monthly("2026-12-28"),
			"2026-12-28",
			false,
			None,
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.left_to_pay, one(85000));
		assert_eq!(page.coming_in, one(0));
		assert!(
			book.scheduled_at("2026-12-24")
				.coming_up
				.iter()
				.all(|c| c.flow == BillFlow::Out)
		);
		let summary = summary(
			&book.data,
			&LinkedRows::new(&book.data),
			&ScheduleId::new("save"),
			day("2026-12-24"),
		)
		.unwrap();
		assert!(
			!summary.is_income,
			"the receiving side of a move isn't income"
		);

		book.transfer("checking", "savings", "2026-12-30", 50000, "save");
		assert_eq!(
			book.at("2026-12-31").paid,
			50000,
			"two linked legs, one payment"
		);
	}

	// BL-6 example 10.
	#[test]
	fn a_drawdown_is_a_move_unless_its_envelope_is_income() {
		let mut book = Book::new();
		book.bill(
			"draw",
			"checking",
			Some("to-brokerage"),
			exact(100000),
			monthly("2026-12-28"),
			"2026-12-28",
			false,
			None,
		);
		let page = book.at("2026-12-24");
		assert_eq!((page.left_to_pay, page.coming_in), (one(0), one(0)));
		assert_eq!(
			book.scheduled_at("2026-12-24").coming_up[0].flow,
			BillFlow::Move
		);

		let mut book = Book::new();
		book.bill(
			"draw",
			"checking",
			Some("to-brokerage"),
			exact(100000),
			monthly("2026-12-28"),
			"2026-12-28",
			false,
			Some("wages"),
		);
		assert_eq!(book.at("2026-12-24").coming_in, one(100000));
	}

	// BL-6 example 11.
	#[test]
	fn missed_income_is_counted_apart_and_never_netted() {
		let mut book = Book::new();
		book.bill(
			"paycheck",
			"checking",
			Some("employer"),
			Amount::Between(Money::from_minor(240000), Money::from_minor(260000)),
			every("2026-12-18", Frequency::Weekly),
			"2026-12-18",
			false,
			Some("wages"),
		);
		book.monthly("rent", exact(-1000), "2026-12-26");
		let page = book.at("2026-12-24");
		assert_eq!(
			page.coming_in,
			figure(240000, 260000, false, 0),
			"Dec 25 only: Jan 1 is past the horizon"
		);
		assert_eq!(page.missed_income_count, 1);
		assert_eq!(page.left_to_pay, one(1000));
		assert_eq!(page.needs_you[0].flow, BillFlow::In);
	}

	// BL-6 example 12.
	#[test]
	fn two_payments_in_a_month_make_one_card() {
		let mut book = Book::new();
		book.monthly("cleaner", exact(-8000), "2027-01-03");
		book.row(
			"checking",
			"2026-12-03",
			-8000,
			Some("cleaner"),
			Some("cleaner"),
		);
		book.row(
			"checking",
			"2026-12-17",
			-8500,
			Some("cleaner"),
			Some("cleaner"),
		);
		let page = book.at("2026-12-24");
		let card = &page.paid_cards[0];
		assert_eq!(
			(card.amount, card.count, card.last_date.as_str()),
			(16500, 2, "2026-12-17")
		);
	}

	// BL-6 example 13.
	#[test]
	fn a_figure_of_only_no_amount_bills_counts_them() {
		let mut book = Book::new();
		without_amount(&mut book, "gym", "2026-12-29");
		assert_eq!(book.at("2026-12-24").left_to_pay, figure(0, 0, false, 1));
	}

	#[test]
	fn a_refund_linked_to_a_bill_is_never_subtracted() {
		let mut book = Book::new();
		book.monthly("rent", exact(-165000), "2027-01-01");
		book.row(
			"checking",
			"2026-12-01",
			-165000,
			Some("rent"),
			Some("landlord"),
		);
		book.row(
			"checking",
			"2026-12-04",
			2000,
			Some("rent"),
			Some("landlord"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.paid, 165000);
		assert_eq!(page.paid_cards.len(), 1);
	}

	#[test]
	fn a_payment_dated_later_this_month_is_already_paid() {
		let mut book = Book::new();
		book.monthly("rent", exact(-165000), "2026-12-30");
		book.row(
			"checking",
			"2026-12-30",
			-165000,
			Some("rent"),
			Some("landlord"),
		);
		let page = book.at("2026-12-24");
		assert_eq!(page.paid, 165000);
		assert_eq!(page.left_to_pay, one(0));
	}

	#[test]
	fn a_between_range_with_ends_on_both_sides_counts_from_zero() {
		let mut book = Book::new();
		book.monthly(
			"odd",
			Amount::Between(Money::from_minor(-5000), Money::from_minor(1000)),
			"2026-12-28",
		);
		assert_eq!(book.at("2026-12-24").left_to_pay, figure(0, 5000, false, 0));

		let mut book = Book::new();
		book.bill(
			"to-savings",
			"savings",
			Some("to-checking"),
			Amount::Between(Money::from_minor(-1000), Money::from_minor(5000)),
			monthly("2026-12-28"),
			"2026-12-28",
			false,
			None,
		);
		let page = book.at("2026-12-24");
		assert_eq!(
			book.scheduled_at("2026-12-24").coming_up[0].flow,
			BillFlow::Out,
			"checking pays it"
		);
		assert_eq!(
			page.left_to_pay,
			figure(0, 5000, false, 0),
			"the end on the receiving side, where its midpoint is"
		);
	}

	#[test]
	fn an_auto_post_bill_on_a_closed_account_does_not_post_itself() {
		let mut book = Book::new();
		book.bill(
			"internet",
			"checking",
			Some("landlord"),
			exact(-6000),
			monthly("2026-12-28"),
			"2026-12-28",
			true,
			None,
		);
		book.data
			.accounts
			.get_mut(&AccountId::new("checking"))
			.unwrap()
			.closed = true;
		assert!(!book.at("2026-12-24").coming_up[0].auto_post);
		let editor = crate::bills::bills(&book.data, day("2026-12-24")).unwrap();
		assert_eq!(
			(editor[0].auto_post, editor[0].account_problem),
			(true, Some(crate::bills::BillAccountProblem::Closed)),
			"set to add itself, and it can't"
		);
		let timeline = crate::bills::upcoming(&book.data, 7, day("2026-12-24")).unwrap();
		assert!(
			!timeline[0].auto_post,
			"the timeline doesn't say it posts either"
		);
	}

	// BL-5 rule 13's four account states, each whether or not it auto-posts.
	#[test]
	fn the_core_says_what_is_wrong_with_a_bills_account() {
		use crate::bills::BillAccountProblem::{Closed, Deleted, NotChosen};
		let checking = AccountId::new("checking");
		for auto_post in [false, true] {
			let mut book = Book::new();
			book.bill(
				"pay",
				"checking",
				None,
				exact(240_000),
				monthly("2026-12-28"),
				"2026-12-28",
				auto_post,
				None,
			);
			let problem = |book: &Book| {
				crate::bills::bills(&book.data, day("2026-12-24")).unwrap()[0].account_problem
			};
			assert_eq!(problem(&book), None);
			book.data.accounts.get_mut(&checking).unwrap().closed = true;
			assert_eq!(problem(&book), Some(Closed));
			book.data.accounts.get_mut(&checking).unwrap().tombstone = true;
			assert_eq!(problem(&book), Some(Deleted));
			book.data.accounts.remove(&checking);
			assert_eq!(problem(&book), Some(Deleted), "gone from the budget");
			for rule in book.data.rules.values_mut() {
				let conditions: Vec<serde_json::Value> =
					serde_json::from_str(&rule.conditions_json).unwrap();
				let kept: Vec<_> = conditions
					.into_iter()
					.filter(|condition| condition["field"] != "acct")
					.collect();
				rule.conditions_json = serde_json::to_string(&kept).unwrap();
			}
			assert_eq!(problem(&book), Some(NotChosen));
		}
	}

	#[test]
	fn the_tray_follows_the_same_unpaid_dates_and_carries_both_ends_of_a_range() {
		let mut manual = Book::new();
		manual.bill(
			"weekly",
			"checking",
			Some("landlord"),
			exact(-1000),
			every("2026-12-10", Frequency::Weekly),
			"2026-12-10",
			false,
			None,
		);
		manual.row(
			"checking",
			"2026-12-10",
			-1000,
			Some("weekly"),
			Some("landlord"),
		);
		let tray = crate::bills::upcoming(&manual.data, 7, day("2026-12-24")).unwrap();
		let dates: Vec<_> = tray
			.iter()
			.map(|item| (item.date.as_str(), item.status))
			.collect();
		assert_eq!(
			dates,
			[
				("2026-12-24", BillStatus::Due),
				("2026-12-31", BillStatus::Upcoming)
			],
			"Dec 17 went with the paid Dec 10"
		);

		let mut book = Book::new();
		book.monthly(
			"water",
			Amount::Between(Money::from_minor(-4000), Money::from_minor(-6000)),
			"2026-12-28",
		);
		let tray = crate::bills::upcoming(&book.data, 7, day("2026-12-24")).unwrap();
		assert_eq!(
			tray[0].amount,
			Some(crate::bills::BillAmount::Between {
				low: -4000,
				high: -6000
			})
		);
		assert_eq!(tray[0].scheduled_amount, Some(-5000));
		assert_eq!(tray[0].flow, BillFlow::Out);
	}

	// docs/finance/loans.md LN-5.6: every figure takes what is left of the date.
	#[test]
	fn a_date_paid_in_part_shows_what_is_left_everywhere() {
		use veritas_rules::{PayRequest, Rest};
		use veritas_session::{bills, writes::applied};

		let today = day("2026-12-24");
		let mut book = Book::new();
		let rent = book.bill(
			"rent",
			"checking",
			Some("landlord"),
			exact(-150_000),
			monthly("2026-12-01"),
			"2026-12-01",
			false,
			Some("rent"),
		);
		let pay = |data: &BudgetData, amount: i64, on: &str| {
			let linked = LinkedRows::new(data);
			let first = veritas_rules::due_dates(data, &linked, &rent, today, today).unwrap()[0];
			let request = PayRequest {
				occurrence: first.date,
				showed: first.left,
				amount: Money::from_minor(-amount),
				date: day(on),
				rest: Rest::StillDue,
				lines: None,
				sides: veritas_rules::Sides::new(),
			};
			let rows = bills::pay_bill(data, &rent, &request, false, today, 1.0).unwrap();
			applied(data, &rows)
		};
		let part = pay(&book.data, 90_000, "2026-12-01");
		let pages_of = |data: &BudgetData| pages(data, &LinkedRows::new(data), today).unwrap();

		let bills = pages_of(&part).bills;
		assert_eq!(bills.left_to_pay, one(60_000));
		assert_eq!(bills.paid, 90_000);
		let card = &bills.needs_you[0];
		assert_eq!(
			(card.date.as_str(), card.amount),
			("2026-12-01", one(60_000))
		);
		assert_eq!((card.missed_count, card.posts_amount), (1, Some(-60_000)));
		assert!(card.can_skip);
		assert_eq!(bills.coming_up.len(), 0, "one card for the bill");

		let month = crate::bills_calendar::calendar(&part, today.year_month(), today).unwrap();
		let first = month
			.days
			.iter()
			.find(|day| day.date == "2026-12-01")
			.unwrap();
		assert_eq!(first.to_pay, one(60_000));
		let tray = crate::bills::upcoming(&part, 14, today).unwrap();
		let shown: Vec<_> = tray
			.iter()
			.map(|item| (item.date.as_str(), item.status, item.scheduled_amount))
			.collect();
		assert_eq!(
			shown,
			[
				("2026-12-01", BillStatus::Missed, Some(-60_000)),
				("2027-01-01", BillStatus::Upcoming, Some(-150_000)),
			]
		);

		let changed = bills::set_date_amount(
			&part,
			&rent,
			day("2027-01-01"),
			Some(Money::from_minor(120_000)),
			today,
		)
		.unwrap();
		let tray = crate::bills::upcoming(&applied(&part, &changed), 14, today).unwrap();
		assert_eq!(tray[1].scheduled_amount, Some(-120_000));

		let paid = pages_of(&pay(&part, 60_000, "2026-12-20")).bills;
		assert_eq!((paid.left_to_pay, paid.paid), (one(0), 150_000));
		assert_eq!(paid.needs_you.len(), 0);
	}
}
