//! Rows a bill's own rule links (docs/finance/loans.md LN-5.10): when several
//! dates are waiting, each pays only the dates its amount covers.

use std::collections::BTreeSet;

use veritas_domain::{
	BillPayment, BudgetData, CivilDate, CoreError, Row, ScheduleId, SplitRole, Transaction,
	TransactionId,
};
use veritas_rules::{Counted, LinkedRows, PaidLine, RuleBook};

use crate::import::apply_rows;

/// The rows of `rows` that take a bill's schedule id they didn't have, except
/// the ones `rows` also records as paying one.
pub(crate) fn gained(data: &BudgetData, rows: &[Row]) -> BTreeSet<TransactionId> {
	let recorded: BTreeSet<&TransactionId> = rows
		.iter()
		.filter_map(|row| match row {
			Row::BillPayment(row) if row.value.is_some() => Some(&row.transaction),
			_ => None,
		})
		.collect();
	rows.iter()
		.filter_map(|row| match row {
			Row::Transaction(row) => Some(row),
			_ => None,
		})
		.filter(|row| {
			let before = data.transactions.get(&row.id).filter(|row| !row.tombstone);
			row.schedule.is_some()
				&& !matches!(row.split, SplitRole::Child { .. })
				&& before.is_none_or(|before| before.schedule != row.schedule)
				&& !recorded.contains(&row.id)
		})
		.map(|row| row.id.clone())
		.collect()
}

/// What counting the `gained` rows changes, given the budget that holds them.
pub(crate) fn counted(
	data: &BudgetData,
	gained: &BTreeSet<TransactionId>,
	today: Option<CivilDate>,
) -> Result<Vec<Row>, CoreError> {
	let recorded = |id: &TransactionId| data.bill_payments.contains_key(id);
	let mut rows: Vec<(&Transaction, &ScheduleId)> = gained
		.iter()
		.filter(|id| !recorded(id))
		.filter_map(|id| data.transactions.get(id))
		.filter(|row| !row.tombstone && !row.transfer.as_ref().is_some_and(recorded))
		.filter_map(|row| Some((row, row.schedule.as_ref()?)))
		.filter(|(row, bill)| goes_its_way(data, bill, row))
		.collect();
	if rows.is_empty() {
		return Ok(Vec::new());
	}
	rows.sort_by_key(|(row, _)| (row.date, -row.amount.minor().saturating_abs(), &row.id));
	let mut work = data.clone();
	let groups: Vec<Vec<Transaction>> = rows
		.iter()
		.map(|(row, _)| take(&mut work, &row.id))
		.collect();
	let mut written = Vec::new();
	for ((row, bill), group) in rows.into_iter().zip(groups) {
		let today = today.unwrap_or(row.date);
		let linked = LinkedRows::new(&work);
		let counted =
			veritas_rules::count_linked(&work, &linked, bill, row.amount, row.date, today)?;
		let rows = match counted {
			Some(counted) => count(&work, bill, row, group, counted)?,
			None => {
				apply_rows(
					&mut work,
					&group.into_iter().map(Row::Transaction).collect::<Vec<_>>(),
				);
				continue;
			}
		};
		apply_rows(&mut work, &rows);
		written.extend(rows);
	}
	Ok(written)
}

/// Whether the row pays the bill, as the other side of a transfer doesn't.
fn goes_its_way(data: &BudgetData, bill: &ScheduleId, row: &Transaction) -> bool {
	veritas_rules::schedule_parts(data, bill)
		.and_then(|(.., amount)| amount)
		.is_some_and(|amount| amount.signum() == row.amount.minor().signum())
}

/// Takes a row out of the budget with its lines and their other sides, the
/// row itself first.
fn take(work: &mut BudgetData, id: &TransactionId) -> Vec<Transaction> {
	let lines: Vec<TransactionId> = crate::transactions::children(work, id)
		.iter()
		.map(|line| line.id.clone())
		.collect();
	let own: Vec<Transaction> = std::iter::once(id.clone())
		.chain(lines)
		.filter_map(|id| work.transactions.remove(&id))
		.collect();
	let others: Vec<Transaction> = own
		.iter()
		.filter_map(|row| work.transactions.remove(row.transfer.as_ref()?))
		.collect();
	own.into_iter().chain(others).collect()
}

fn count(
	data: &BudgetData,
	bill: &ScheduleId,
	row: &Transaction,
	mut group: Vec<Transaction>,
	counted: Counted,
) -> Result<Vec<Row>, CoreError> {
	let received = counted.received;
	if !received.keeps_id {
		for row in &mut group {
			row.schedule = row.schedule.take().filter(|of| of != bill);
		}
	}
	let mut rows = Vec::new();
	let known = received.joins.asks.is_empty() && !received.split_unknown;
	let mut undivided = !known || received.lines.iter().any(|line| line.part.is_some());
	if known && divides(data, row, &group, &received.lines) {
		let whole = Transaction {
			split: SplitRole::None,
			transfer: None,
			split_error: None,
			schedule: received.keeps_id.then(|| bill.clone()),
			..row.clone()
		};
		undivided = false;
		rows = crate::bill_offers::divided(data, bill, &whole, &received.lines, &received.joins)?;
		let kept: BTreeSet<TransactionId> = rows
			.iter()
			.filter_map(|row| match row {
				Row::Transaction(row) => Some(row.id.clone()),
				_ => None,
			})
			.collect();
		let replaced = group.into_iter().filter(|row| !kept.contains(&row.id));
		rows.extend(replaced.map(|row| {
			Row::Transaction(Transaction {
				tombstone: true,
				transfer: None,
				..row
			})
		}));
	} else {
		rows.extend(group.into_iter().map(Row::Transaction));
	}
	rows.push(Row::BillPayment(
		BillPayment {
			transaction: row.id.clone(),
			bill: bill.clone(),
			date: counted.pays,
			through: counted.through,
			undivided,
		}
		.into(),
	));
	let book = RuleBook::new(data);
	rows.extend(crate::bills::plan_rows(data, received.plan, &[], &book, 0.0)?.rows);
	Ok(rows)
}

/// Whether the row pays a loan as `lines` say. One that is the other side of
/// somebody else's split stays as it is.
fn divides(
	data: &BudgetData,
	row: &Transaction,
	group: &[Transaction],
	lines: &[PaidLine],
) -> bool {
	let own = |leg: &Transaction| match &leg.split {
		SplitRole::Child { parent } => *parent == row.id,
		_ => true,
	};
	group.iter().all(own)
		&& lines.iter().any(|line| line.part.is_some())
		&& crate::loans::check_lines(data, row.amount, lines).is_ok()
}
