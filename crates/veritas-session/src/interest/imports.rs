//! docs/finance/interest.md INT-7: the interest line in a bank's file is the
//! interest of one period we work out, so the two never both count.

use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, AddedRow, BudgetData, CategoryId, CivilDate, CoreError, ImportSource,
	InterestPeriod, Money, PeriodStatus, Row, SplitRole, Transaction, UnpaidFigure, UnpaidFigureId,
	day_after,
};
use veritas_providers::{
	InterestFigure, InterestRow, MatchedFrom, Review, RowStatus, StagedTransaction,
	StagedTransactions, normalize_payee,
};
use veritas_rules::{Entry, InterestBook, Likeness, Line, RuleBook, can_be_interest, in_window};

use super::entries::held_by;
use super::put_period;
use super::unpaid::put_unpaid;
use crate::import::{CHANGED, Writer, apply_rows};

/// How far from an entered row's own date the bank's can be (INT-7.4).
const NEAR_DAYS: i64 = 3;

/// The names the account's interest has come under.
fn known_names(data: &BudgetData, account: &AccountId) -> BTreeSet<String> {
	let typed = data.unpaid_of(account).into_iter();
	let typed = typed.filter_map(|figure| data.unpaid_row(figure));
	data.periods_of(account)
		.filter_map(|period| data.interest_row(period))
		.chain(typed)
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

fn figure(data: &BudgetData, record: Option<Record>, bank: Money) -> InterestFigure {
	let Some(AddedRow { row, computed }) = record.and_then(|record| record.added(data)) else {
		return InterestFigure::Missing;
	};
	let id = row.id.clone();
	let source = data.import_sources.get(&id);
	if source.is_some_and(|source| source.provider != ImportSource::ACTUAL) {
		InterestFigure::Banks(Some(id))
	} else if row.reconciled || row.split == SplitRole::Parent {
		InterestFigure::Locked(id)
	} else if !row.cleared && computed == Some(row.amount) {
		InterestFigure::Estimate(id)
	} else {
		InterestFigure::Own {
			row: id,
			same: row.amount == bank,
		}
	}
}

/// What says an entry was added: its period's record, or the figure's a person
/// typed as unpaid.
#[derive(Clone, Copy)]
enum Record<'a> {
	Period(&'a InterestPeriod),
	Unpaid(&'a UnpaidFigure),
}

impl<'a> Record<'a> {
	fn of(
		data: &'a BudgetData,
		account: &AccountId,
		end: CivilDate,
		unpaid: Option<&UnpaidFigureId>,
	) -> Option<Self> {
		if let Some(id) = unpaid {
			let figure = data.unpaid_figures.get(&(account.clone(), id.clone()));
			return figure.map(Record::Unpaid);
		}
		let mut periods = data.periods_of(account);
		periods.find(|of| of.end == end).map(Record::Period)
	}

	fn added(self, data: &'a BudgetData) -> Option<AddedRow<'a>> {
		Some(match self {
			Record::Period(period) => AddedRow {
				row: data.interest_row(period)?,
				computed: period.computed,
			},
			Record::Unpaid(figure) => AddedRow {
				row: data.unpaid_row(figure)?,
				computed: figure.computed,
			},
		})
	}

	fn computed(self) -> Option<Money> {
		match self {
			Record::Period(period) => period.computed,
			Record::Unpaid(figure) => figure.computed,
		}
	}

	fn put(self, computed: Option<Money>) -> Row {
		match self {
			Record::Period(period) => put_period(InterestPeriod {
				computed,
				..period.clone()
			}),
			Record::Unpaid(figure) => put_unpaid(UnpaidFigure {
				computed,
				..figure.clone()
			}),
		}
	}
}

struct Found {
	at: usize,
	entry: usize,
	now: InterestFigure,
	sure: bool,
}

/// How well a file's row fits an entry, better first.
type Fit = (bool, bool, i64, i64);

/// One file row as an entry could take it.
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

/// Marks the rows of a review that are interest we work out (INT-7.1 to
/// INT-7.7), each entry's with the row that fits it best.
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
			RowStatus::Matched {
				existing,
				from: MatchedFrom::Entered,
				..
			} => data.is_added_interest(existing),
			status => status.is_new(),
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
		for (which, entry) in entries.iter().enumerate() {
			let record = Record::of(data, account, entry.end, entry.unpaid.as_ref());
			let now = figure(data, record, line.amount);
			let is_owed = entry.unpaid.is_none() || entry.amount != Money::ZERO;
			if !is_owed && now == InterestFigure::Missing {
				continue;
			}
			if let Some((fit, sure)) = fit(data, entry, &now, line, category) {
				let found = Found {
					at: *at,
					entry: which,
					now,
					sure,
				};
				pairs.push((fit, *at, found));
			}
		}
	}
	pairs.sort_by_key(|(fit, at, found)| (*fit, *at, found.entry));
	let (mut rows, mut taken) = (BTreeSet::new(), BTreeSet::new());
	let mut more = Vec::new();
	for (.., found) in pairs {
		if rows.contains(&found.at) {
			continue;
		}
		if matches!(found.now, InterestFigure::Banks(_)) || taken.contains(&found.entry) {
			more.push(found);
			continue;
		}
		rows.insert(found.at);
		taken.insert(found.entry);
		let entry = &entries[found.entry];
		review.rows[found.at].status = matched(entry, found.now, !found.sure);
	}
	for found in more {
		if found.sure && rows.insert(found.at) {
			let row = match found.now {
				InterestFigure::Banks(row) => row,
				_ => None,
			};
			let entry = &entries[found.entry];
			review.rows[found.at].status = matched(entry, InterestFigure::Banks(row), false);
		}
	}
	for (at, line) in &lines {
		let named = line.texts.iter().flatten();
		let mut named = named.map(|text| text.to_lowercase());
		let interest = line.typed || named.any(|text| text.contains("interest"));
		let in_payments = loan && line.amount.is_negative() && !book.adds_on(account, line.date);
		if in_payments && interest && review.rows[*at].status.is_new() {
			review.rows[*at].status = RowStatus::InterestInPayments;
		}
	}
	Ok(())
}

fn matched(entry: &Entry, now: InterestFigure, asks: bool) -> RowStatus {
	RowStatus::Interest(InterestRow {
		start: entry.start,
		end: entry.end,
		holds: entry.holds,
		unpaid: entry.unpaid.clone(),
		now,
		ours: entry.amount,
		asks,
	})
}

fn record<'a>(
	work: &'a BudgetData,
	account: &AccountId,
	found: &InterestRow,
) -> Option<Record<'a>> {
	Record::of(work, account, found.end, found.unpaid.as_ref())
}

fn put(work: &mut BudgetData, rows: &mut Vec<Row>, made: Vec<Row>) {
	apply_rows(work, &made);
	rows.extend(made);
}

/// The bank's figure is the entry's interest: it takes over the row we have, or
/// is added with a record of it (INT-7.3, INT-7.5).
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
		let kept = record(work, account, found);
		let kept = kept.map(|record| record.put(record.computed()));
		put(work, rows, std::iter::once(taken).chain(kept).collect());
		return cleared(writer).attach(work, existing, staged, source, rows);
	}
	let id = writer.add(
		work, book, account, category, staged, source, at, None, rows,
	)?;
	let row = work.transactions.get(&id);
	if let Some(row) = row.filter(|row| can_be_interest(work, row)) {
		let transaction = Some(row.id.clone());
		let record = match record(work, account, found) {
			Some(Record::Unpaid(figure)) => put_unpaid(UnpaidFigure {
				status: PeriodStatus::Booked,
				transaction,
				computed: None,
				..figure.clone()
			}),
			_ if found.unpaid.is_some() => return Err(CoreError::Invalid(CHANGED.to_owned())),
			_ => put_period(InterestPeriod {
				account: account.clone(),
				start: found.start,
				end: found.end,
				status: PeriodStatus::Booked,
				transaction,
				computed: None,
				holds: found.holds,
			}),
		};
		let made = held_by(work, account, record, row);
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
		&& let Some(record) = record(work, account, found)
		&& record.added(work).is_some()
	{
		let kept = record.put(None);
		put(work, rows, vec![kept]);
	}
	Ok(())
}
