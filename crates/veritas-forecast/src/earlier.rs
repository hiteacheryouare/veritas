//! FC-1, Payments recorded before the schedule: past rows nothing links that a
//! schedule's own dates and terms fit. They leave the monthly series and the Not
//! forecast note, and help say what the schedule feeds. Nothing is linked, and
//! nothing else reads them.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, IdMap, Money, PayeeId, Schedule,
	ScheduleId, SplitRole, Transaction, TransactionId, day_after, day_before, days_between,
};
use veritas_reports::ClassifiedRow;
use veritas_rules::{DateValue, LinkedRows, ParsedRule};

use crate::flows::ScheduleAmount;
use crate::history::BillRows;
use crate::math::{round_half_up, to_money};
use crate::schedules::bill;

/// How far a row can be from a date.
const DAYS_APART: i64 = 2;

/// Each row that counts as a schedule's, a split's lines one by one.
pub(crate) struct EarlierRows<'a>(IdMap<&'a TransactionId, &'a ScheduleId>);

/// What a schedule's payments look like.
struct Terms<'a> {
	schedule: &'a ScheduleId,
	account: AccountId,
	payee: PayeeId,
	date: DateValue,
	/// The amounts it can be, by size, then the ones a row can have.
	usual: (i64, i64),
	near: (i64, i64),
	is_out: bool,
	/// Its own or its lines'. Empty when it has none.
	categories: BTreeSet<&'a CategoryId>,
}

struct Candidate<'a> {
	row: &'a Transaction,
	/// From the amounts it can be.
	apart: i64,
}

impl<'a> EarlierRows<'a> {
	pub fn new(
		budget: &'a BudgetData,
		linked: &LinkedRows<'a>,
		bill_rows: &BillRows<'a>,
	) -> Result<Self, CoreError> {
		let mut all = Vec::new();
		for schedule in budget.schedules.values() {
			all.extend(Terms::of(budget, schedule)?);
		}
		let mut found = IdMap::default();
		if all.is_empty() {
			return Ok(EarlierRows(found));
		}
		let candidates = candidates(budget, &all, bill_rows);
		let lines = lines_of(budget, candidates.iter().flatten().map(|one| one.row));
		let paid = paid_dates(budget, linked, &all);
		let mut taken: IdMap<&TransactionId, ()> = IdMap::default();
		for (terms, candidates) in all.iter().zip(candidates) {
			let mut left = candidates;
			left.retain(|one| {
				!taken.contains_key(&one.row.id) && terms.takes(budget, one.row, &lines, bill_rows)
			});
			let paid = paid.get(terms.schedule).map_or(&[][..], Vec::as_slice);
			for row in terms.matched(left, paid) {
				taken.insert(&row.id, ());
				match lines.get(&row.id) {
					Some(lines) => {
						found.extend(lines.iter().map(|line| (&line.id, terms.schedule)));
					}
					None => {
						found.insert(&row.id, terms.schedule);
					}
				}
			}
		}
		Ok(EarlierRows(found))
	}

	pub fn bill(&self, row: &ClassifiedRow) -> Option<&'a ScheduleId> {
		self.0.get(&row.id).copied()
	}

	pub fn has(&self, row: &ClassifiedRow) -> bool {
		self.0.contains_key(&row.id)
	}
}

impl<'a> Terms<'a> {
	/// `None` for a schedule that is over, happens once, names no payee or pays
	/// an account.
	fn of(budget: &'a BudgetData, schedule: &'a Schedule) -> Result<Option<Self>, CoreError> {
		let rule = budget.rules.get(&schedule.rule);
		let Some(rule) =
			rule.filter(|rule| !rule.tombstone && !schedule.tombstone && !schedule.completed)
		else {
			return Ok(None);
		};
		let Ok(bill) = bill(&ParsedRule::parse(rule)) else {
			return Ok(None);
		};
		let payee = bill.payee.as_ref().map(|id| PayeeId::new(id.clone()));
		let Some(payee) = payee.and_then(|payee| budget.resolve_payee(&payee).cloned()) else {
			return Ok(None);
		};
		let is_account = budget
			.payees
			.get(&payee)
			.is_none_or(|payee| payee.transfer_account.is_some());
		let (low, high) = match bill.amount {
			ScheduleAmount::Is(amount) | ScheduleAmount::IsApprox(amount) => (amount, amount),
			ScheduleAmount::IsBetween(low, high) => (low, high),
		};
		let is_out = low.is_negative();
		if is_account || low == Money::ZERO || is_out != high.is_negative() {
			return Ok(None);
		}
		let (low, high) = (low.checked_abs()?.minor(), high.checked_abs()?.minor());
		let usual = (low.min(high), low.max(high));
		let own = bill.category.as_ref();
		let lines = veritas_rules::bill_lines(budget, &schedule.id).unwrap_or_default();
		let of_lines = lines.iter().filter_map(|line| line.category.as_ref());
		let categories = own.into_iter().chain(of_lines);
		Ok(Some(Terms {
			schedule: &schedule.id,
			account: bill.account.clone(),
			payee,
			usual,
			near: (
				usual.0 - margin(usual.0)?,
				usual.1.saturating_add(margin(usual.1)?),
			),
			is_out,
			categories: categories
				.filter_map(|id| budget.resolve_category(id))
				.collect(),
			date: bill.date,
		}))
	}

	fn candidate(&self, row: &'a Transaction) -> Option<Candidate<'a>> {
		let size = row.amount.minor().checked_abs()?;
		let fits = row.account == self.account
			&& row.amount.is_negative() == self.is_out
			&& (self.near.0..=self.near.1).contains(&size);
		fits.then_some(Candidate {
			row,
			apart: (self.usual.0 - size).max(size - self.usual.1).max(0),
		})
	}

	fn takes(
		&self,
		budget: &BudgetData,
		row: &Transaction,
		lines: &IdMap<&TransactionId, Vec<&Transaction>>,
		bill_rows: &BillRows,
	) -> bool {
		let in_one = |row: &Transaction| {
			let id = row
				.category
				.as_ref()
				.and_then(|id| budget.resolve_category(id));
			id.map(|id| self.categories.contains(id))
		};
		match lines.get(&row.id) {
			Some(lines) => {
				let is_linked = |line: &&Transaction| {
					let other = line.transfer.as_ref();
					line.schedule.is_some()
						|| bill_rows.of(&line.id).is_some()
						|| other.is_some_and(|other| bill_rows.of(other).is_some())
				};
				!lines.iter().any(is_linked)
					&& (self.categories.is_empty()
						|| lines.iter().any(|line| in_one(line) == Some(true)))
			}
			None => self.categories.is_empty() || in_one(row) != Some(false),
		}
	}

	/// The rows its dates take, `paid` being the dates its own rows took.
	fn matched(&self, mut left: Vec<Candidate<'a>>, paid: &[CivilDate]) -> Vec<&'a Transaction> {
		left.sort_by_key(|one| (one.row.date, &one.row.id));
		let (Some(first), Some(last)) = (left.first(), left.last()) else {
			return Vec::new();
		};
		let from = (0..DAYS_APART).try_fold(first.row.date, |date, _| day_before(date));
		let through = (0..DAYS_APART).try_fold(last.row.date, |date, _| day_after(date));
		let (Ok(from), Ok(through)) = (from, through) else {
			return Vec::new();
		};
		let Ok(dates) = veritas_rules::dates_run_back(&self.date, from, through) else {
			return Vec::new();
		};
		let mut found = Vec::new();
		let nearest = |paid: &CivilDate| {
			let date = dates.iter().min_by_key(|date| days(**date, *paid));
			date.filter(|date| days(**date, *paid) <= DAYS_APART)
		};
		let paid: BTreeSet<&CivilDate> = paid.iter().filter_map(nearest).collect();
		for date in dates.iter().filter(|date| !paid.contains(date)) {
			let near = left.iter().enumerate();
			let near = near.filter(|(_, one)| days(one.row.date, *date) <= DAYS_APART);
			let best = near.min_by_key(|(_, one)| {
				let row = one.row;
				(one.apart, days(row.date, *date), row.date, &row.id)
			});
			if let Some((at, _)) = best {
				found.push(left.remove(at).row);
			}
		}
		found
	}
}

/// 7.5% of an amount.
fn margin(amount: i64) -> Result<i64, CoreError> {
	Ok(to_money(round_half_up(i128::from(amount) * 75, 1000))?.minor())
}

fn days(a: CivilDate, b: CivilDate) -> i64 {
	days_between(a.min(b), a.max(b))
}

/// The rows each schedule could take, by payee, account and amount.
fn candidates<'a>(
	budget: &'a BudgetData,
	all: &[Terms<'a>],
	bill_rows: &BillRows<'a>,
) -> Vec<Vec<Candidate<'a>>> {
	let mut by_payee: BTreeMap<&PayeeId, Vec<usize>> = BTreeMap::new();
	for (at, terms) in all.iter().enumerate() {
		by_payee.entry(&terms.payee).or_default().push(at);
	}
	let raw = budget.payee_mapping.iter();
	let wanted: IdMap<&PayeeId, &Vec<usize>> = raw
		.filter_map(|(raw, payee)| Some((raw, by_payee.get(payee)?)))
		.collect();
	let mut found: Vec<Vec<Candidate>> = all.iter().map(|_| Vec::new()).collect();
	for row in budget.transactions.values() {
		let Some(schedules) = row.payee.as_ref().and_then(|payee| wanted.get(payee)) else {
			continue;
		};
		let is_whole = !row.tombstone
			&& row.transfer.is_none()
			&& !matches!(row.split, SplitRole::Child { .. });
		if !is_whole || row.schedule.is_some() || bill_rows.of(&row.id).is_some() {
			continue;
		}
		for at in *schedules {
			if let Some((terms, found)) = all.get(*at).zip(found.get_mut(*at)) {
				found.extend(terms.candidate(row));
			}
		}
	}
	found
}

/// The live lines of the splits among `rows`.
fn lines_of<'a>(
	budget: &'a BudgetData,
	rows: impl Iterator<Item = &'a Transaction>,
) -> IdMap<&'a TransactionId, Vec<&'a Transaction>> {
	let splits = rows.filter(|row| row.split == SplitRole::Parent);
	let mut lines: IdMap<_, Vec<_>> = splits.map(|row| (&row.id, Vec::new())).collect();
	if lines.is_empty() {
		return lines;
	}
	for row in budget.transactions.values().filter(|row| !row.tombstone) {
		if let SplitRole::Child { parent } = &row.split
			&& let Some(lines) = lines.get_mut(parent)
		{
			lines.push(row);
		}
	}
	lines
}

/// The dates each schedule's own rows paid.
fn paid_dates<'a>(
	budget: &'a BudgetData,
	linked: &LinkedRows<'a>,
	all: &[Terms<'a>],
) -> BTreeMap<&'a ScheduleId, Vec<CivilDate>> {
	let mut paid: BTreeMap<&ScheduleId, Vec<CivilDate>> = all
		.iter()
		.map(|terms| (terms.schedule, Vec::new()))
		.collect();
	for (row, schedule) in linked.owners() {
		let Some(dates) = paid.get_mut(schedule) else {
			continue;
		};
		let recorded = budget.bill_payments.get(row).map(|paid| paid.date);
		let own = budget.transactions.get(row).map(|row| row.date);
		dates.extend(recorded.or(own));
	}
	paid
}
