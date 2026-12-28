//! What a bill's payments did to each of its dates (docs/finance/loans.md
//! LN-5): how much each date still needs, and which dates a row pays.

use std::collections::{BTreeMap, BTreeSet};

use chrono::NaiveDate;
use veritas_domain::{
	BillOccurrence, BillOccurrenceRow, BudgetData, CivilDate, CoreError, Money, ScheduleId,
	SplitRole, Transaction,
};

use crate::bills_page::{AmountRange, amount_range};
use crate::js;
use crate::linked::LinkedRows;
use crate::posting::{bill_dates, schedule_parts};
use crate::schedule::{next_date_after, paid_window_start};

/// One date a bill still needs money for.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct DueDate {
	pub date: CivilDate,
	/// What it still needs, as a magnitude. `None` for a bill with no amount.
	pub left: Option<AmountRange>,
	/// The date's whole amount, when it has one of its own.
	pub own: Option<Money>,
	/// What its payments have paid so far, as a magnitude.
	pub paid: Money,
}

/// What a date takes to be paid in full (LN-5.1), as magnitudes.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct Terms {
	pub amount: Money,
	pub paid_from: Money,
}

impl Terms {
	fn of(occurrence: &BillOccurrence) -> Self {
		Terms {
			amount: magnitude(occurrence.amount),
			paid_from: magnitude(occurrence.paid_from),
		}
	}

	/// As far above `amount` as `paid_from` is below it.
	fn most(self) -> Money {
		plus(self.amount, minus(self.amount, self.paid_from))
	}

	/// What is left after `paid`: nothing once the payments reach `paid_from`.
	pub fn left_after(self, paid: Money) -> Money {
		if paid >= self.paid_from {
			Money::ZERO
		} else {
			minus(self.amount, paid)
		}
	}
}

fn magnitude(amount: Money) -> Money {
	Money::from_minor(amount.minor().saturating_abs())
}

fn minus(a: Money, b: Money) -> Money {
	Money::from_minor(a.minor().saturating_sub(b.minor()))
}

fn plus(a: Money, b: Money) -> Money {
	Money::from_minor(a.minor().saturating_add(b.minor()))
}

/// What a date with no record of its own takes, from the bill's amount.
/// `None` for a bill with no amount to go by.
pub fn usual_terms(budget: &BudgetData, id: &ScheduleId) -> Option<Terms> {
	let range = amount_range(budget, id)?;
	let (.., scheduled) = schedule_parts(budget, id)?;
	let amount = magnitude(Money::from_minor(scheduled?));
	if amount == Money::ZERO {
		return None;
	}
	let paid_from = if range.about {
		let allowance = js::math_round(amount.minor() as f64 * 0.075) as i64;
		minus(amount, Money::from_minor(allowance))
	} else {
		range.low
	};
	Some(Terms {
		amount,
		paid_from: paid_from.max(Money::from_minor(1)).min(amount),
	})
}

/// The most a date with no record of its own could cost.
pub(crate) fn usual_most(budget: &BudgetData, id: &ScheduleId) -> Option<Money> {
	let range = amount_range(budget, id)?;
	let terms = usual_terms(budget, id)?;
	Some(if range.about {
		terms.most()
	} else {
		range.high
	})
}

/// Part of one row, on the date it pays.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Share<'a> {
	pub row: &'a Transaction,
	pub date: CivilDate,
	/// A magnitude. What a row has above every date it pays stays with the
	/// last of them.
	pub amount: Money,
}

/// One bill's dates, judged by its records first and by BL-6 rule 2.1 where
/// it has none.
pub struct Ledger<'a> {
	occurrences: BTreeMap<CivilDate, &'a BillOccurrence>,
	shares: Vec<Share<'a>>,
	/// The dates a payment record names, whether or not its row is live.
	named: BTreeSet<CivilDate>,
	/// The latest linked row that no payment record names.
	unrecorded: Option<CivilDate>,
	/// Dates with an amount of their own that nothing was recorded toward, and
	/// such a row was made for them, by Actual for one.
	paid_elsewhere: BTreeSet<CivilDate>,
	date_op_is: bool,
	posts: bool,
}

impl<'a> Ledger<'a> {
	pub fn new(budget: &'a BudgetData, linked: &'a LinkedRows<'_>, id: &ScheduleId) -> Self {
		assert!(linked.are_of(budget), "an index of another budget");
		let (first, last) = (NaiveDate::MIN.into(), NaiveDate::MAX.into());
		let occurrences: BTreeMap<_, _> = budget
			.bill_occurrences
			.range((id.clone(), first)..=(id.clone(), last))
			.map(|((_, date), occurrence)| (*date, occurrence))
			.collect();
		let sign = schedule_parts(budget, id)
			.and_then(|(.., amount)| amount)
			.unwrap_or(0)
			.signum();
		let mut named = BTreeSet::new();
		let mut rows: Vec<(&Transaction, CivilDate, Option<CivilDate>)> = Vec::new();
		for payment in linked.payments(id) {
			named.insert(payment.date);
			if let Some(row) = budget.paying_row(payment) {
				rows.push((row, payment.date, payment.through));
			}
		}
		rows.retain(|(row, own, _)| {
			let sign = occurrences
				.get(own)
				.map_or(sign, |occurrence| occurrence.amount.minor().signum());
			sign == 0 || row.amount.minor().signum() != -sign
		});
		rows.sort_by_key(|(row, own, through)| (*through, *own, row.date, &row.id));
		let shares = share_out(&occurrences, &rows);
		let facts = budget
			.schedules
			.get(id)
			.and_then(|schedule| crate::posting::facts(schedule, budget));
		let mut unrecorded: Vec<CivilDate> = linked
			.of(id)
			.iter()
			.filter(|row| {
				row.schedule.as_ref() == Some(id)
					&& !budget.bill_payments.contains_key(&row.id)
					&& !other_side_recorded(budget, row)
					&& crate::bills_page::live(budget, row)
			})
			.map(|row| row.date)
			.collect();
		unrecorded.sort();
		let date_op_is = facts.as_ref().is_none_or(|facts| facts.date_op_is);
		let posts = budget
			.schedules
			.get(id)
			.is_some_and(|schedule| schedule.posts_transaction);
		let window = |date| paid_window_start(date_op_is, posts, date);
		let after = |date| {
			let of = facts.as_ref()?.date.as_ref()?;
			next_date_after(of, date).ok().flatten()
		};
		let mut ledger = Ledger {
			occurrences,
			shares,
			named,
			unrecorded: unrecorded.last().copied(),
			paid_elsewhere: BTreeSet::new(),
			date_op_is,
			posts,
		};
		if !unrecorded.is_empty() {
			let mut paid = BTreeSet::new();
			for date in ledger.untouched() {
				let end = after(date).map(window);
				let made_for = |on: &CivilDate| {
					*on == date || (*on >= window(date) && end.is_none_or(|end| *on < end))
				};
				if let Some(at) = unrecorded.iter().position(made_for) {
					unrecorded.remove(at);
					paid.insert(date);
				}
			}
			ledger.paid_elsewhere = paid;
		}
		ledger
	}

	pub fn shares(&self) -> &[Share<'a>] {
		&self.shares
	}

	/// What the date's payments come to.
	pub fn paid(&self, date: CivilDate) -> Money {
		self.shares
			.iter()
			.filter(|share| share.date == date)
			.fold(Money::ZERO, |sum, share| plus(sum, share.amount))
	}

	/// The date's own terms, when it has a record.
	pub fn own_terms(&self, date: CivilDate) -> Option<Terms> {
		self.occurrences.get(&date).copied().map(Terms::of)
	}

	pub fn has_payment(&self, date: CivilDate) -> bool {
		self.shares.iter().any(|share| share.date == date)
	}

	/// Whether a linked row with no payment record covers the date where it
	/// stands (BL-6 rule 2.1).
	pub(crate) fn covered(&self, date: CivilDate) -> bool {
		self.unrecorded
			.is_some_and(|latest| latest >= paid_window_start(self.date_op_is, self.posts, date))
	}

	pub fn unpaid(&self, date: CivilDate) -> bool {
		match self.own_terms(date) {
			Some(_) => !self.settled(date),
			None => !self.has_payment(date) && !self.covered(date),
		}
	}

	/// Whether the bill's own records say the date is paid in full.
	pub fn settled(&self, date: CivilDate) -> bool {
		match self.own_terms(date) {
			Some(terms) => {
				self.paid_elsewhere.contains(&date)
					|| terms.left_after(self.paid(date)) == Money::ZERO
			}
			None => self.has_payment(date),
		}
	}

	/// What each date paid in full came to in all, with its latest row, in the
	/// rows' own direction. A row that paid several dates counts once for each.
	pub fn date_totals(&self) -> Vec<(&'a Transaction, Money)> {
		let mut totals: BTreeMap<CivilDate, (&Transaction, Money)> = BTreeMap::new();
		for share in &self.shares {
			let entry = totals.entry(share.date).or_insert((share.row, Money::ZERO));
			if (share.row.date, &share.row.id) > (entry.0.date, &entry.0.id) {
				entry.0 = share.row;
			}
			entry.1 = plus(entry.1, share.amount);
		}
		totals
			.into_iter()
			.filter(|(date, _)| self.settled(*date))
			.map(|(_, (row, total))| {
				let sign = row.amount.minor().signum();
				(row, Money::from_minor(total.minor() * sign))
			})
			.collect()
	}

	/// The dates that hold a rest of their own: not paid in full, and either
	/// behind the bill's next date or named by a payment.
	pub fn rests(&self, next: Option<CivilDate>) -> Vec<CivilDate> {
		self.occurrences
			.keys()
			.copied()
			.filter(|date| {
				(next.is_some_and(|next| *date < next) || self.touched(*date)) && self.unpaid(*date)
			})
			.collect()
	}

	/// Whether any payment was ever made toward the date.
	pub(crate) fn touched(&self, date: CivilDate) -> bool {
		self.named.contains(&date) || self.has_payment(date)
	}

	/// Dates with an amount of their own that nothing was ever paid toward.
	pub(crate) fn untouched(&self) -> impl Iterator<Item = CivilDate> + '_ {
		self.occurrences
			.keys()
			.copied()
			.filter(|date| !self.touched(*date))
	}

	pub fn due(&self, date: CivilDate, usual: Option<AmountRange>) -> DueDate {
		let paid = self.paid(date);
		match self.own_terms(date) {
			Some(terms) => {
				let left = terms.left_after(paid);
				DueDate {
					date,
					left: Some(AmountRange {
						low: left,
						high: left,
						about: terms.paid_from < terms.amount,
					}),
					own: Some(terms.amount),
					paid,
				}
			}
			None => DueDate {
				date,
				left: usual,
				own: None,
				paid,
			},
		}
	}
}

/// Whether a row is the far side of a transfer some bill payment made. It has
/// the schedule id too, and its money is counted once.
fn other_side_recorded(budget: &BudgetData, row: &Transaction) -> bool {
	let other = row
		.transfer
		.as_ref()
		.and_then(|id| budget.transactions.get(id));
	other.is_some_and(|other| {
		let payment = match &other.split {
			SplitRole::Child { parent } => parent,
			_ => &other.id,
		};
		budget.bill_payments.contains_key(payment)
	})
}

/// What each row puts on each date (LN-5.4): its own date first, then the
/// others it may pay, oldest first. `rows` must run from the row that can
/// reach the fewest dates to the one that can reach the most, so no row's
/// money is left with nowhere to go.
fn share_out<'a>(
	occurrences: &BTreeMap<CivilDate, &BillOccurrence>,
	rows: &[(&'a Transaction, CivilDate, Option<CivilDate>)],
) -> Vec<Share<'a>> {
	let mut paid: BTreeMap<CivilDate, Money> = BTreeMap::new();
	let mut shares = Vec::new();
	for (row, own, through) in rows {
		let mut left = magnitude(row.amount);
		let others = through
			.iter()
			.flat_map(|through| occurrences.range(..=*through))
			.map(|(date, _)| *date)
			.filter(|date| date != own);
		let mut dates: Vec<(CivilDate, Money)> = Vec::new();
		for date in std::iter::once(*own).chain(others) {
			let so_far = paid.entry(date).or_default();
			let share = match occurrences.get(&date) {
				Some(occurrence) => left.min(Terms::of(occurrence).left_after(*so_far)),
				None => left,
			};
			*so_far = plus(*so_far, share);
			left = minus(left, share);
			if share > Money::ZERO {
				dates.push((date, share));
			}
		}
		match dates.last_mut() {
			Some((_, share)) => *share = plus(*share, left),
			None => dates.push((*own, left)),
		}
		shares.extend(
			dates
				.into_iter()
				.map(|(date, amount)| Share { row, date, amount }),
		);
	}
	shares
}

/// What a date still needs, and the most it could still cost.
#[derive(Clone, Copy)]
pub(crate) struct Need {
	left: Money,
	most: Money,
}

/// LN-5.4: `amount` over a row's own date and then the others it may pay,
/// each up to what it needs. A date with no limit of its own (`None`) takes
/// everything that reaches it, and what no date needs stays with the last one
/// paid.
pub(crate) fn spread(
	amount: Money,
	own: CivilDate,
	wants: impl Iterator<Item = (CivilDate, Option<Need>)>,
) -> Vec<(CivilDate, Money)> {
	let mut left = amount;
	let mut out: Vec<(CivilDate, Money)> = Vec::new();
	for (date, need) in wants {
		if left == Money::ZERO {
			break;
		}
		let share = match need {
			Some(need) if left > need.most => need.left.min(left),
			_ => left,
		};
		if share > Money::ZERO {
			out.push((date, share));
			left = minus(left, share);
		}
	}
	match out.last_mut() {
		Some((_, share)) => *share = plus(*share, left),
		None => out.push((own, left)),
	}
	out
}

/// Whether the rest of a date a payment leaves short stays due (LN-5.1).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Rest {
	StillDue,
	ThatsAll,
}

impl Rest {
	/// The answer Mark Paid starts on: we never overstate what is coming in.
	pub fn preselected(amount: Money) -> Self {
		if amount.is_negative() {
			Rest::StillDue
		} else {
			Rest::ThatsAll
		}
	}
}

/// What a payment of some amount does to a bill's dates (LN-5.4).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Payment {
	/// The dates it pays, oldest first after its own, with what each gets.
	pub dates: Vec<(CivilDate, Money)>,
	/// What the one date it leaves short still needs.
	pub short: Option<Money>,
	/// The occurrence records it writes.
	pub(crate) records: Vec<(CivilDate, Terms)>,
	/// The short date stays due.
	pub(crate) keeps_rest: bool,
}

impl Payment {
	pub(crate) fn last(&self, own: CivilDate) -> CivilDate {
		self.dates
			.iter()
			.map(|(date, _)| *date)
			.max()
			.map_or(own, |date| date.max(own))
	}

	/// The last date of a payment of several.
	pub(crate) fn through(&self) -> Option<CivilDate> {
		(self.dates.len() > 1)
			.then(|| self.dates.iter().map(|(date, _)| *date).max())
			.flatten()
	}

	pub(crate) fn pays(&self, date: CivilDate) -> bool {
		self.dates.iter().any(|(paid, _)| *paid == date)
	}
}

/// A row about to pay a bill.
#[derive(Clone, Copy)]
pub(crate) struct Paying {
	/// The date the person was looking at.
	pub(crate) own: CivilDate,
	pub(crate) amount: Money,
	/// The row's date.
	pub(crate) on: CivilDate,
	pub(crate) rest: Rest,
	pub(crate) reach: Reach,
}

/// The dates a row pays beside its own.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Reach {
	Own,
	/// Those due by the row's date (LN-5.4).
	Due,
	/// All it is given, each taking the row's remainder whole up to the most
	/// it could cost (LN-5.10).
	Linked {
		most: Option<Money>,
	},
}

/// The most each date can take before the loans its bill pays owe nothing,
/// for the dates where that is less than the bill.
pub(crate) type Takes = BTreeMap<CivilDate, Money>;

/// Which of the bill's waiting `dates` a row pays.
pub(crate) fn payment(
	ledger: &Ledger,
	dates: &[DueDate],
	usual: Option<Terms>,
	takes: &Takes,
	paying: Paying,
) -> Payment {
	let Paying {
		own,
		amount,
		on,
		rest,
		reach,
	} = paying;
	let terms = |date| ledger.own_terms(date).or(usual);
	let need = |date| {
		terms(date).map(|terms| {
			let paid = ledger.paid(date);
			let left = terms.left_after(paid);
			let most = match reach {
				Reach::Linked { most } => {
					let own = ledger.own_terms(date).map(Terms::most);
					own.or(most).map_or(left, |most| minus(most, paid))
				}
				Reach::Own | Reach::Due => left,
			};
			match takes.get(&date) {
				Some(takes) => Need {
					left: left.min(*takes),
					most: most.min(*takes),
				},
				None => Need { left, most },
			}
		})
	};
	let others = dates
		.iter()
		.map(|due| due.date)
		.filter(|date| *date != own && usual.is_some())
		.filter(|date| match reach {
			Reach::Own => false,
			Reach::Due => *date <= on,
			Reach::Linked { .. } => true,
		});
	let wants = std::iter::once(own)
		.chain(others)
		.map(|date| (date, need(date)));
	let paid = spread(magnitude(amount), own, wants);
	let mut short = None;
	let mut records = Vec::new();
	for (date, share) in &paid {
		let Some(terms) = terms(*date) else { continue };
		let total = plus(ledger.paid(*date), *share);
		let left = terms.left_after(total);
		let has_own = ledger.own_terms(*date).is_some();
		if left == Money::ZERO {
			if paid.len() > 1 && !has_own {
				records.push((*date, terms));
			}
			continue;
		}
		if takes.get(date).is_some_and(|takes| share >= takes) {
			if has_own || paid.len() > 1 {
				records.push((
					*date,
					Terms {
						amount: total,
						paid_from: total,
					},
				));
			}
			continue;
		}
		short = Some(left);
		match rest {
			Rest::StillDue if !has_own => records.push((*date, terms)),
			Rest::ThatsAll if has_own || paid.len() > 1 => records.push((
				*date,
				Terms {
					amount: total,
					paid_from: total,
				},
			)),
			_ => {}
		}
	}
	Payment {
		dates: paid,
		keeps_rest: short.is_some() && rest == Rest::StillDue,
		short,
		records,
	}
}

/// BL-6 rule 2 with LN-5: the bill's dates that still need money, oldest
/// first, through `through`. When none falls on or before it, the first one
/// after it.
pub fn due_dates(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	through: CivilDate,
	today: CivilDate,
) -> Result<Vec<DueDate>, CoreError> {
	let Some(schedule) = budget
		.schedules
		.get(id)
		.filter(|schedule| !schedule.tombstone)
	else {
		return Ok(Vec::new());
	};
	let ledger = Ledger::new(budget, linked, id);
	let mut dates: BTreeSet<CivilDate> = ledger.rests(schedule.next_date).into_iter().collect();
	if !schedule.completed {
		dates.extend(crate::bills_page::coming_dates(
			budget, &ledger, schedule, through, today,
		)?);
	}
	let usual = amount_range(budget, id);
	let within = dates.range(..=through).count().max(1);
	Ok(dates
		.into_iter()
		.take(within)
		.map(|date| ledger.due(date, usual))
		.collect())
}

/// LN-5.7: the record a date with none needs once a transaction changed, when
/// its payments fell from paid in full to below it, or the last of them went
/// and no other row covers it. `before` is what they came to.
pub fn reopened(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	date: CivilDate,
	before: Money,
) -> Option<BillOccurrenceRow> {
	let schedule = budget.schedules.get(id).filter(|s| !s.tombstone)?;
	let ledger = Ledger::new(budget, linked, id);
	let terms = usual_terms(budget, id)?;
	let reopens = if ledger.has_payment(date) {
		before >= terms.paid_from && ledger.paid(date) < terms.paid_from
	} else {
		let still_listed =
			!schedule.completed && schedule.next_date.is_some_and(|next| date >= next);
		!ledger.covered(date) && !still_listed
	};
	reopens.then(|| crate::posting::record(budget, id, date, terms))
}

/// The amounts given to coming dates the bill no longer has, or that go the
/// other way from it now (LN-5.9). `since` is the next date it had before its
/// edit.
pub fn stale_amounts(
	budget: &BudgetData,
	linked: &LinkedRows,
	id: &ScheduleId,
	since: Option<CivilDate>,
) -> Vec<BillOccurrenceRow> {
	let ledger = Ledger::new(budget, linked, id);
	let next = budget.schedules.get(id).and_then(|s| s.next_date);
	let sign = schedule_parts(budget, id)
		.and_then(|(.., amount)| amount)
		.unwrap_or(0)
		.signum();
	ledger
		.untouched()
		.filter(|date| since.is_none_or(|since| *date >= since))
		.filter(|date| {
			let same_way = ledger.occurrences[date].amount.minor().signum() == sign;
			let still_falls = next == Some(*date)
				|| (next.is_none_or(|next| *date > next)
					&& bill_dates(budget, id, *date, *date)
						.is_ok_and(|dates| dates.contains(date)));
			!(same_way && still_falls)
		})
		.map(|date| BillOccurrenceRow {
			bill: id.clone(),
			date,
			value: None,
		})
		.collect()
}
