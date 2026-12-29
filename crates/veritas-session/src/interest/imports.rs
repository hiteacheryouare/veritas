//! docs/finance/interest.md INT-7: the interest line in a bank's file is the
//! interest of one period we work out, so the two never both count.

use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CategoryId, CivilDate, CoreError, ImportSource, InterestPeriod, Money,
	PeriodStatus, Row, SplitRole, Transaction, day_after,
};
use veritas_providers::{
	InterestFigure, InterestRow, Review, RowStatus, StagedTransaction, StagedTransactions,
	normalize_payee,
};
use veritas_rules::{Entry, InterestBook, Likeness, Line, RuleBook, can_be_interest, in_window};

use super::entries::held_by;
use super::put_period;
use crate::import::{CHANGED, Writer, apply_rows};

/// How far from an entered row's own date the bank's can be (INT-7.4).
const NEAR_DAYS: i64 = 3;

/// The names the account's interest has come under.
fn known_names(data: &BudgetData, account: &AccountId) -> BTreeSet<String> {
	data.periods_of(account)
		.filter_map(|period| data.interest_row(period))
		.flat_map(|row| {
			let payee = row.payee.as_ref();
			let payee = payee.map(|id| data.resolve_payee(id).unwrap_or(id));
			let payee = payee.and_then(|id| data.payees.get(id));
			[payee.map(|payee| &payee.name), row.imported_payee.as_ref()]
		})
		.flatten()
		.map(|name| normalize_payee(name))
		.filter(|name| !name.is_empty())
		.collect()
}

fn figure(data: &BudgetData, period: Option<&InterestPeriod>, bank: Money) -> InterestFigure {
	let Some((period, row)) = period.and_then(|of| Some((of, data.interest_row(of)?))) else {
		return InterestFigure::Missing;
	};
	let id = row.id.clone();
	let source = data.import_sources.get(&id);
	if source.is_some_and(|source| source.provider != ImportSource::ACTUAL) {
		InterestFigure::Banks(Some(id))
	} else if row.reconciled || row.split == SplitRole::Parent {
		InterestFigure::Locked(id)
	} else if !row.cleared && period.computed == Some(row.amount) {
		InterestFigure::Estimate(id)
	} else {
		InterestFigure::Own {
			row: id,
			same: row.amount == bank,
		}
	}
}

struct Found {
	at: usize,
	period: usize,
	now: InterestFigure,
	sure: bool,
}

/// How well a file's row fits a period, better first.
type Fit = (bool, bool, i64, i64);

/// One file row as a period could take it.
fn fit(
	data: &BudgetData,
	entry: &Entry,
	now: &InterestFigure,
	line: &Line,
	category: Option<&CategoryId>,
) -> Option<(Fit, bool)> {
	let booked = now.row().and_then(|row| data.transactions.get(row));
	let apart = |from: CivilDate| (from.naive() - line.date.naive()).num_days().abs();
	let end = match booked {
		Some(row) if !in_window(line.date, entry.end) && apart(row.date) <= NEAR_DAYS => row.date,
		_ => entry.end,
	};
	let ours = booked.map_or(entry.amount, |row| row.amount);
	let likeness = line.likeness(
		end,
		ours,
		&BTreeSet::new(),
		category,
		data.format.smallest_unit(),
	)?;
	let same = matches!(now, InterestFigure::Own { same: true, .. });
	let sure = likeness == Likeness::Sure || same;
	let taken = matches!(now, InterestFigure::Banks(_));
	let off = line
		.amount
		.minor()
		.saturating_sub(ours.minor())
		.saturating_abs();
	Some(((!sure, taken, apart(end), off), sure))
}

/// Marks the rows of a review that are the interest of a period (INT-7.1 to
/// INT-7.7), each period's with the row that fits it best.
pub(crate) fn match_interest<'a>(
	book: &InterestBook,
	account: &AccountId,
	staged: &'a StagedTransactions,
	review: &mut Review,
	today: CivilDate,
	filed: impl Fn(&'a StagedTransaction) -> Option<&'a CategoryId>,
) -> Result<(), CoreError> {
	let data = book.budget();
	if !book.tracks(account) {
		return Ok(());
	}
	let names = known_names(data, account);
	let loan = data
		.tracked_interest(account)
		.is_some_and(|of| of.is_loan());
	let category = book.category(account);
	let mut lines = Vec::new();
	for (at, reviewed) in review.rows.iter().enumerate() {
		let Some(row) = staged.transactions.get(reviewed.index) else {
			continue;
		};
		let ours = |status: &RowStatus| match status {
			RowStatus::New => true,
			RowStatus::Matched { existing, .. } => data.interest_period_of(existing).is_some(),
			_ => false,
		};
		let marked = row
			.csv
			.as_ref()
			.is_some_and(|csv| csv.marked_transfer || csv.starting_balance);
		if !ours(&reviewed.status)
			|| marked || row.transfer_hint.is_some()
			|| !row.splits.is_empty()
			|| row.amount == Money::ZERO
		{
			continue;
		}
		let name = row.payee.as_deref().map(normalize_payee);
		lines.push((
			at,
			Line {
				date: row.date,
				amount: row.amount,
				payee: None,
				texts: [row.payee.as_deref(), row.memo.as_deref(), None],
				category: filed(row),
				typed: row.interest || name.is_some_and(|name| names.contains(&name)),
			},
		));
	}
	let Some(last) = lines.iter().map(|(_, line)| line.date).max() else {
		return Ok(());
	};
	let mut through = last;
	for _ in 0..NEAR_DAYS {
		through = day_after(through)?;
	}
	let entries = book.entries_through(account, through.max(today))?;
	let mut pairs: Vec<(Fit, usize, Found)> = Vec::new();
	for (at, line) in &lines {
		for (period, entry) in entries.iter().enumerate() {
			let record = data.periods_of(account).find(|of| of.end == entry.end);
			let now = figure(data, record, line.amount);
			if let Some((fit, sure)) = fit(data, entry, &now, line, category) {
				let found = Found {
					at: *at,
					period,
					now,
					sure,
				};
				pairs.push((fit, *at, found));
			}
		}
	}
	pairs.sort_by_key(|(fit, at, found)| (*fit, *at, found.period));
	let (mut rows, mut periods) = (BTreeSet::new(), BTreeSet::new());
	let mut more = Vec::new();
	for (.., found) in pairs {
		if rows.contains(&found.at) {
			continue;
		}
		if matches!(found.now, InterestFigure::Banks(_)) || periods.contains(&found.period) {
			more.push(found);
			continue;
		}
		rows.insert(found.at);
		periods.insert(found.period);
		let entry = &entries[found.period];
		review.rows[found.at].status = RowStatus::Interest(InterestRow {
			start: entry.start,
			end: entry.end,
			holds: entry.holds,
			took_unpaid: entry.took_unpaid,
			now: found.now,
			ours: entry.amount,
			asks: !found.sure,
		});
	}
	for found in more {
		if found.sure && rows.insert(found.at) {
			let entry = &entries[found.period];
			let row = match found.now {
				InterestFigure::Banks(row) => row,
				_ => None,
			};
			review.rows[found.at].status = RowStatus::Interest(InterestRow {
				start: entry.start,
				end: entry.end,
				holds: entry.holds,
				took_unpaid: entry.took_unpaid,
				now: InterestFigure::Banks(row),
				ours: entry.amount,
				asks: false,
			});
		}
	}
	for (at, line) in &lines {
		let named = line.texts.iter().flatten();
		let mut named = named.map(|text| text.to_lowercase());
		let interest = line.typed || named.any(|text| text.contains("interest"));
		let in_payments = loan && line.amount.is_negative() && !book.adds_on(account, line.date);
		if in_payments && interest && review.rows[*at].status == RowStatus::New {
			review.rows[*at].status = RowStatus::InterestInPayments;
		}
	}
	Ok(())
}

fn record<'a>(
	work: &'a BudgetData,
	account: &AccountId,
	found: &InterestRow,
) -> Option<&'a InterestPeriod> {
	work.periods_of(account).find(|of| of.end == found.end)
}

fn put(work: &mut BudgetData, rows: &mut Vec<Row>, made: Vec<Row>) {
	apply_rows(work, &made);
	rows.extend(made);
}

/// The bank's figure is the period's interest: it takes over the row we have,
/// or is added with a record of the period (INT-7.3, INT-7.5).
#[expect(
	clippy::too_many_arguments,
	reason = "each is one thing the import knows about the row"
)]
pub(crate) fn as_interest(
	writer: &Writer,
	work: &mut BudgetData,
	book: &RuleBook,
	(account, category, at): (&AccountId, Option<CategoryId>, usize),
	found: &InterestRow,
	staged: &StagedTransaction,
	source: ImportSource,
	rows: &mut Vec<Row>,
) -> Result<(), CoreError> {
	if let Some(existing) = found.now.row() {
		let row = work.transactions.get(existing);
		let row =
			row.filter(|row| !row.tombstone && !row.reconciled && row.split != SplitRole::Parent);
		let row = row.ok_or_else(|| CoreError::Invalid(CHANGED.to_owned()))?;
		let taken = Row::Transaction(Transaction {
			amount: staged.amount,
			date: staged.date,
			..row.clone()
		});
		// The bank's figure isn't the person's, so the record keeps ours.
		let kept = record(work, account, found).cloned().map(put_period);
		put(work, rows, std::iter::once(taken).chain(kept).collect());
		return cleared(writer).attach(work, existing, staged, source, rows);
	}
	let id = writer.add(
		work, book, account, category, staged, source, at, None, rows,
	)?;
	let row = work.transactions.get(&id);
	if let Some(row) = row.filter(|row| can_be_interest(work, row)) {
		let period = InterestPeriod {
			account: account.clone(),
			start: found.start,
			end: found.end,
			status: PeriodStatus::Booked,
			transaction: Some(row.id.clone()),
			computed: None,
			holds: found.holds,
			took_unpaid: found.took_unpaid,
		};
		let made = held_by(work, period, row);
		put(work, rows, made);
	}
	Ok(())
}

/// The bank confirmed interest, whatever the import does with other rows.
fn cleared(writer: &Writer) -> Writer {
	Writer {
		mark_cleared: true,
		..*writer
	}
}

/// The person's figure, or ours when they keep it, is the bank's row
/// (INT-7.4). It is theirs from now on.
pub(crate) fn link(
	writer: &Writer,
	work: &mut BudgetData,
	account: &AccountId,
	found: &InterestRow,
	staged: &StagedTransaction,
	source: ImportSource,
	rows: &mut Vec<Row>,
) -> Result<(), CoreError> {
	let existing = found.now.row();
	let existing = existing.ok_or_else(|| CoreError::Invalid(CHANGED.to_owned()))?;
	cleared(writer).attach(work, existing, staged, source, rows)?;
	if matches!(found.now, InterestFigure::Estimate(_))
		&& let Some(period) = record(work, account, found)
		&& period.status == PeriodStatus::Booked
	{
		let kept = put_period(InterestPeriod {
			computed: None,
			..period.clone()
		});
		put(work, rows, vec![kept]);
	}
	Ok(())
}
