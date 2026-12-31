//! FC-1, Payments recorded before the schedule: past rows nothing links that a
//! schedule's own dates and terms fit. They leave the monthly series and the Not
//! forecast note, and help say what the schedule feeds. Nothing is linked, and
//! nothing else reads them.

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, IdMap, Money, Payee, PayeeId,
	Schedule, ScheduleId, SplitRole, Transaction, TransactionId, day_after, day_before,
	days_between, payee_key,
};
use veritas_reports::ClassifiedRow;
use veritas_rules::{BillLine, DateValue, LinkedRows, ParsedRule};

use crate::flows::ScheduleAmount;
use crate::history::BillRows;
use crate::math::{round_half_up, to_money};
use crate::schedules::{Bill, bill};

/// How far a row can be from a date.
const DAYS_APART: i64 = 2;

/// Each row that counts as a schedule's, a split's lines one by one.
#[derive(Default)]
pub(crate) struct EarlierRows<'a>(IdMap<&'a TransactionId, &'a ScheduleId>);

/// What a schedule's payments look like, and when they are.
struct Terms<'a> {
	schedule: &'a ScheduleId,
	looks: Looks<'a>,
	date: DateValue,
}

/// What the payments of a schedule or a loan look like.
pub(crate) struct Looks<'a> {
	pub accounts: BTreeSet<AccountId>,
	pub payees: BTreeMap<&'a PayeeId, Envelopes<'a>>,
	/// The amounts one can be, by size, then the ones a row can have.
	pub usual: (i64, i64),
	pub near: (i64, i64),
	pub is_out: bool,
}

/// The ones a payee's rows can be in. A row in none is taken too, but a split
/// needs a line in one.
#[derive(Default)]
pub(crate) struct Envelopes<'a> {
	pub any: bool,
	pub of: BTreeSet<&'a CategoryId>,
}

pub(crate) type Lines<'a> = IdMap<&'a TransactionId, Vec<&'a Transaction>>;

pub(crate) struct Candidate<'a> {
	pub row: &'a Transaction,
	/// From the amounts it can be.
	pub apart: i64,
}

impl<'a> EarlierRows<'a> {
	pub fn new(
		budget: &'a BudgetData,
		linked: &LinkedRows<'a>,
		bill_rows: &BillRows<'a>,
		last: CivilDate,
	) -> Result<Self, CoreError> {
		let mut own: BTreeMap<&ScheduleId, Vec<&Transaction>> = BTreeMap::new();
		for (row, schedule) in linked.owners() {
			let rows = own.entry(schedule).or_default();
			rows.extend(budget.transactions.get(row));
		}
		let own_of = |id: &ScheduleId| own.get(id).map_or(&[][..], Vec::as_slice);
		let own_lines = lines_of(budget, own.values().flatten().copied());
		let is_loan =
			|account: &AccountId| veritas_rules::splits_payments(budget, linked, account, last);
		let mut all = Vec::new();
		for schedule in budget.schedules.values() {
			let linked = own_of(&schedule.id);
			all.extend(Terms::of(budget, schedule, linked, &own_lines, is_loan)?);
		}
		let mut found = IdMap::default();
		if all.is_empty() {
			return Ok(EarlierRows(found));
		}
		let looks: Vec<&Looks> = all.iter().map(|terms| &terms.looks).collect();
		let candidates = candidates(budget, &looks, bill_rows);
		let lines = lines_of(budget, candidates.iter().flatten().map(|one| one.row));
		let mut taken: IdMap<&TransactionId, ()> = IdMap::default();
		for (terms, candidates) in all.iter().zip(candidates) {
			let mut left = candidates;
			left.retain(|one| {
				!taken.contains_key(&one.row.id)
					&& terms.looks.takes(budget, one.row, &lines, bill_rows)
			});
			let paid = own_of(terms.schedule).iter().map(|row| {
				let recorded = budget.bill_payments.get(&row.id);
				recorded.map_or(row.date, |paid| paid.date)
			});
			for row in terms.matched(left, &paid.collect::<Vec<_>>()) {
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
		self.of(&row.id)
	}

	pub fn of(&self, row: &TransactionId) -> bool {
		self.0.contains_key(row)
	}
}

impl<'a> Terms<'a> {
	/// `None` for a schedule that is over, happens once or names no payee a row
	/// can have.
	fn of(
		budget: &'a BudgetData,
		schedule: &'a Schedule,
		linked: &[&'a Transaction],
		own_lines: &Lines<'a>,
		is_loan: impl Fn(&AccountId) -> Result<bool, CoreError>,
	) -> Result<Option<Self>, CoreError> {
		let rule = budget.rules.get(&schedule.rule);
		let Some(rule) =
			rule.filter(|rule| !rule.tombstone && !schedule.tombstone && !schedule.completed)
		else {
			return Ok(None);
		};
		let Ok(bill) = bill(&ParsedRule::parse(rule)) else {
			return Ok(None);
		};
		let lines = veritas_rules::bill_lines(budget, &schedule.id).unwrap_or_default();
		let payees = payees(budget, &bill, &lines, linked, own_lines, is_loan)?;
		let (low, high) = match bill.amount {
			ScheduleAmount::Is(amount) | ScheduleAmount::IsApprox(amount) => (amount, amount),
			ScheduleAmount::IsBetween(low, high) => (low, high),
		};
		let is_out = low.is_negative();
		if payees.is_empty() || low == Money::ZERO || is_out != high.is_negative() {
			return Ok(None);
		}
		let (low, high) = (low.checked_abs()?.minor(), high.checked_abs()?.minor());
		let usual = (low.min(high), low.max(high));
		Ok(Some(Terms {
			schedule: &schedule.id,
			looks: Looks {
				accounts: BTreeSet::from([bill.account]),
				payees,
				usual,
				near: near(usual)?,
				is_out,
			},
			date: bill.date,
		}))
	}
}

impl<'a> Looks<'a> {
	fn candidate(&self, row: &'a Transaction) -> Option<Candidate<'a>> {
		let size = row.amount.minor().checked_abs()?;
		let fits = self.accounts.contains(&row.account)
			&& row.amount.is_negative() == self.is_out
			&& (self.near.0..=self.near.1).contains(&size);
		fits.then_some(Candidate {
			row,
			apart: (self.usual.0 - size).max(size - self.usual.1).max(0),
		})
	}

	pub fn takes(
		&self,
		budget: &BudgetData,
		row: &Transaction,
		lines: &Lines,
		bill_rows: &BillRows,
	) -> bool {
		let payee = row.payee.as_ref().and_then(|id| budget.resolve_payee(id));
		let Some(Envelopes { any, of }) = payee.and_then(|id| self.payees.get(id)) else {
			return false;
		};
		let in_one = |row: &Transaction| {
			let id = row
				.category
				.as_ref()
				.and_then(|id| budget.resolve_category(id));
			id.map(|id| of.contains(id))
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
					&& (*any || lines.iter().any(|line| in_one(line) == Some(true)))
			}
			None => *any || in_one(row) != Some(false),
		}
	}
}

impl<'a> Terms<'a> {
	/// The rows its dates take, `paid` being the dates its own rows took.
	fn matched(&self, mut left: Vec<Candidate<'a>>, paid: &[CivilDate]) -> Vec<&'a Transaction> {
		left.sort_by_key(|one| (one.row.date, &one.row.id));
		let (Some(first), Some(last)) = (left.first(), left.last()) else {
			return Vec::new();
		};
		let from = (0..3 * DAYS_APART).try_fold(first.row.date, |date, _| day_before(date));
		let through = (0..3 * DAYS_APART).try_fold(last.row.date, |date, _| day_after(date));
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

/// The amounts within 7.5% of `usual`.
pub(crate) fn near(usual: (i64, i64)) -> Result<(i64, i64), CoreError> {
	let margin = |amount: i64| to_money(round_half_up(i128::from(amount) * 75, 1000));
	Ok((
		usual.0 - margin(usual.0)?.minor(),
		usual.1.saturating_add(margin(usual.1)?.minor()),
	))
}

pub(crate) fn days(a: CivilDate, b: CivilDate) -> i64 {
	days_between(a.min(b), a.max(b))
}

/// Who a schedule's earlier rows can be paid to, and the envelopes they can be
/// in. `linked` are its own payments and `lines` the lines of their splits.
fn payees<'a>(
	budget: &'a BudgetData,
	bill: &Bill,
	bill_lines: &[BillLine],
	linked: &[&'a Transaction],
	lines: &Lines<'a>,
	is_loan: impl Fn(&AccountId) -> Result<bool, CoreError>,
) -> Result<BTreeMap<&'a PayeeId, Envelopes<'a>>, CoreError> {
	let of = |id: &PayeeId| {
		let id = budget.resolve_payee(id)?;
		Some((id, budget.payees.get(id)?.transfer_account.as_ref()))
	};
	let mut found: BTreeMap<_, Envelopes> = BTreeMap::new();
	let own = bill.payee.as_ref().map(|id| PayeeId::new(id.clone()));
	if let Some((id, None)) = own.as_ref().and_then(of) {
		let of_lines = bill_lines.iter().filter_map(|line| line.category.as_ref());
		let set = bill.category.as_ref().into_iter().chain(of_lines);
		let of: BTreeSet<_> = set.filter_map(|id| budget.resolve_category(id)).collect();
		found.insert(
			id,
			Envelopes {
				any: of.is_empty(),
				of,
			},
		);
	}
	let paid = bill_lines.iter().filter_map(|line| line.payee.as_ref());
	let accounts = own.iter().chain(paid).filter_map(|id| of(id)?.1);
	let mut loans = BTreeSet::new();
	for account in accounts.collect::<BTreeSet<_>>() {
		if is_loan(account)? {
			loans.insert(account);
		}
	}
	if loans.is_empty() {
		return Ok(found);
	}
	for lender in lenders(budget, &loans) {
		found.entry(lender).or_default().any = true;
	}
	for row in linked {
		let whole = match &row.split {
			SplitRole::Child { parent } => budget.transactions.get(parent),
			_ => Some(*row),
		};
		let payee = whole.and_then(|whole| of(whole.payee.as_ref()?));
		let Some((id, None)) = payee else { continue };
		let lines = lines.get(&row.id).map_or(&[][..], Vec::as_slice);
		let envelopes = lines
			.iter()
			.chain([row])
			.filter_map(|row| row.category.as_ref());
		let envelopes = envelopes.filter_map(|id| budget.resolve_category(id));
		found.entry(id).or_default().of.extend(envelopes);
	}
	Ok(found)
}

/// The payees with the name of one of the loans' lenders.
pub(crate) fn lenders<'a>(
	budget: &'a BudgetData,
	loans: &BTreeSet<&AccountId>,
) -> Vec<&'a PayeeId> {
	let names = loans
		.iter()
		.filter_map(|loan| budget.account_meta.get(*loan)?.lender.as_deref());
	let names: BTreeSet<String> = names.map(payee_key).collect();
	let is_one = |payee: &&Payee| {
		let name = payee_key(&payee.name);
		payee.transfer_account.is_none() && !name.is_empty() && names.contains(&name)
	};
	let payees = budget.payees.values().filter(is_one);
	payees.map(|payee| &payee.id).collect()
}

/// The rows each of `all` could take, by payee, account and amount.
pub(crate) fn candidates<'a>(
	budget: &'a BudgetData,
	all: &[&Looks<'a>],
	bill_rows: &BillRows<'a>,
) -> Vec<Vec<Candidate<'a>>> {
	let mut by_payee: BTreeMap<&PayeeId, Vec<usize>> = BTreeMap::new();
	for (at, looks) in all.iter().enumerate() {
		for id in looks.payees.keys() {
			by_payee.entry(id).or_default().push(at);
		}
	}
	let raw = budget.payee_mapping.iter();
	let wanted: IdMap<&PayeeId, &Vec<usize>> = raw
		.filter_map(|(raw, payee)| Some((raw, by_payee.get(payee)?)))
		.collect();
	let mut found: Vec<Vec<Candidate>> = all.iter().map(|_| Vec::new()).collect();
	for row in budget.transactions.values() {
		let Some(ones) = row.payee.as_ref().and_then(|payee| wanted.get(payee)) else {
			continue;
		};
		let is_whole = !row.tombstone
			&& row.transfer.is_none()
			&& !matches!(row.split, SplitRole::Child { .. });
		if !is_whole || row.schedule.is_some() || bill_rows.of(&row.id).is_some() {
			continue;
		}
		for at in *ones {
			if let Some((looks, found)) = all.get(*at).zip(found.get_mut(*at)) {
				found.extend(looks.candidate(row));
			}
		}
	}
	found
}

/// The live lines of the splits among `rows`.
pub(crate) fn lines_of<'a>(
	budget: &'a BudgetData,
	rows: impl Iterator<Item = &'a Transaction>,
) -> Lines<'a> {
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
