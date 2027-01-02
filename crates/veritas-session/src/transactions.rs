//! Register writes as Actual's `batchUpdateTransactions` makes them (R-ACC-2,
//! docs/actual-format.md §4.1–§4.3): rules on a typed row (D60, D64), the
//! transfer hooks, splits kept line by line, and category learning (§4.5).

use std::collections::{BTreeMap, BTreeSet};

use chrono::Days;
use serde_json::Value;
use veritas_domain::{
	AccountId, AccountKind, AccountLabel, BudgetData, CategoryId, CivilDate, CoreError, Money,
	Payee, PayeeId, PayeeMapping, Row, Rule, RuleId, RuleStage, SplitRole, Transaction,
	TransactionId, TransactionMeta, TransactionMetaRow,
};
use veritas_engine::MAX_SAFE_MINOR;
use veritas_rules::{
	BudgetPayees, PaidLine, RuleBook, RuleTransaction, SplitLine, Transfers, counterpart,
	manual_entry, transfers,
};

use crate::transfers::borrowed_not_income;

/// A transaction as the register edits it. A split has `splits`; their
/// amounts must add up to `amount` (edge case 6).
#[derive(Clone, Debug, PartialEq)]
pub struct Draft {
	/// For a new row, the id the app chose for it, as Actual's client makes
	/// ids; `None` makes one. Ignored by an edit.
	pub id: Option<TransactionId>,
	pub account: AccountId,
	pub date: CivilDate,
	pub amount: Money,
	pub payee: Option<PayeeId>,
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
	pub cleared: bool,
	pub splits: Vec<Line>,
}

/// One split line. `id` names an existing line when editing, so it keeps its
/// row; `None` is a new line.
#[derive(Clone, Debug, PartialEq)]
pub struct Line {
	pub id: Option<TransactionId>,
	pub amount: Money,
	pub payee: Option<PayeeId>,
	pub category: Option<CategoryId>,
	pub notes: Option<String>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Planned {
	pub rows: Vec<Row>,
	pub id: TransactionId,
	/// D64's "may need Actual" note, when a rule couldn't run.
	pub note: Option<String>,
}

/// Live, and for a split line, its parent is live too (schema/index.ts:404-411).
pub fn alive(data: &BudgetData, row: &Transaction) -> bool {
	if row.tombstone {
		return false;
	}
	match &row.split {
		SplitRole::Child { parent } => data.transactions.get(parent).is_some_and(|p| !p.tombstone),
		_ => true,
	}
}

/// The payee Actual keeps for transfers to `account`.
pub fn transfer_payee(data: &BudgetData, account: &AccountId) -> Option<PayeeId> {
	data.payees
		.values()
		.find(|payee| !payee.tombstone && payee.transfer_account.as_ref() == Some(account))
		.map(|payee| payee.id.clone())
}

/// The live account a payee transfers to, read through `payee_mapping`.
pub fn transfer_account(data: &BudgetData, payee: Option<&PayeeId>) -> Option<AccountId> {
	let payee = payee?;
	let payee = data.resolve_payee(payee).unwrap_or(payee);
	let account = data.payees.get(payee)?.transfer_account.clone()?;
	data.accounts
		.get(&account)
		.filter(|account| !account.tombstone)
		.map(|account| account.id.clone())
}

pub(crate) fn off_budget(data: &BudgetData, account: &AccountId) -> bool {
	data.accounts.get(account).is_some_and(|a| a.off_budget)
}

fn new_transaction_id() -> TransactionId {
	TransactionId::new(veritas_actual::new_id())
}

fn top_level<'a>(data: &'a BudgetData, id: &TransactionId) -> Result<&'a Transaction, CoreError> {
	let row = data
		.transactions
		.get(id)
		.filter(|row| alive(data, row))
		.ok_or_else(|| CoreError::NotFound {
			entity: "transaction",
			id: id.to_string(),
		})?;
	if matches!(row.split, SplitRole::Child { .. }) {
		return Err(CoreError::Invalid(
			"That's one line of a split. Edit the split to change it.".to_owned(),
		));
	}
	Ok(row)
}

pub fn children<'a>(data: &'a BudgetData, parent: &TransactionId) -> Vec<&'a Transaction> {
	let mut lines: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| !row.tombstone)
		.filter(|row| matches!(&row.split, SplitRole::Child { parent: p } if p == parent))
		.collect();
	lines.sort_by(|a, b| {
		b.sort_order
			.total_cmp(&a.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	lines
}

/// An amount Actual can load: within its MAX_SAFE_NUMBER, 2^51 - 1 minor
/// units (loot-core/src/shared/util.ts:426), either sign.
pub fn storable(amount: Money) -> Result<Money, CoreError> {
	if amount.minor().unsigned_abs() > MAX_SAFE_MINOR.unsigned_abs() {
		return Err(CoreError::Overflow);
	}
	Ok(amount)
}

fn check(data: &BudgetData, draft: &Draft) -> Result<(), CoreError> {
	check_stored(data, draft)?;
	if draft.splits.is_empty() {
		return Ok(());
	}
	let total = storable(Money::checked_sum(
		draft.splits.iter().map(|line| line.amount),
	)?)?;
	if total != draft.amount {
		return Err(CoreError::Invalid(format!(
			"The split lines add up to {total}, not {}. Make them match before saving.",
			draft.amount
		)));
	}
	Ok(())
}

/// The account exists and every amount is storable; the lines needn't add up.
fn check_stored(data: &BudgetData, draft: &Draft) -> Result<(), CoreError> {
	data.accounts
		.get(&draft.account)
		.filter(|account| !account.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "account",
			id: draft.account.to_string(),
		})?;
	storable(draft.amount)?;
	for line in &draft.splits {
		storable(line.amount)?;
	}
	Ok(())
}

fn ruled(draft: &Draft) -> RuleTransaction {
	RuleTransaction {
		account: draft.account.clone(),
		date: draft.date,
		amount: draft.amount,
		payee: draft.payee.clone(),
		category: draft.category.clone(),
		notes: draft.notes.clone().filter(|notes| !notes.is_empty()),
		imported_payee: None,
		cleared: Some(draft.cleared),
		reconciled: Some(false),
		schedule: None,
		deleted: false,
		splits: draft
			.splits
			.iter()
			.map(|line| SplitLine {
				amount: line.amount,
				// `makeChild`: a line without a payee takes the parent's.
				payee: line.payee.clone().or_else(|| draft.payee.clone()),
				category: line.category.clone(),
				notes: line.notes.clone(),
				schedule: None,
			})
			.collect(),
		is_child: false,
	}
}

/// A row typed by hand (D64): the rules fill what was left empty when every
/// rule ran; otherwise it is saved as typed with the "may need Actual" note.
/// Payees a rule makes are written only from a run that wholly ran (D60).
pub fn add(
	data: &BudgetData,
	draft: &Draft,
	book: &RuleBook,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	let mut planned = add_with(data, draft, None, book, now_ms)?;
	file_budget_side(data, draft, &planned.id, &mut planned.rows);
	borrowed_not_income(data, &mut planned.rows, |category| chose(draft, category))?;
	Ok(planned)
}

/// Whether the person picked this envelope for the row or one of its lines.
fn chose(draft: &Draft, category: &CategoryId) -> bool {
	let lines = draft.splits.iter().map(|line| &line.category);
	std::iter::once(&draft.category)
		.chain(lines)
		.any(|chosen| chosen.as_ref() == Some(category))
}

/// A move entered from the account outside the budget: the envelope chosen
/// for it goes on the budget's row, the only one that takes one (CLS-1).
fn file_budget_side(data: &BudgetData, draft: &Draft, id: &TransactionId, rows: &mut [Row]) {
	if !off_budget(data, &draft.account) {
		return;
	}
	let chosen: Vec<(TransactionId, CategoryId)> = if draft.splits.is_empty() {
		draft
			.category
			.iter()
			.map(|category| (id.clone(), category.clone()))
			.collect()
	} else {
		let lines = rows.iter().filter_map(|row| match row {
			Row::Transaction(row) if !row.tombstone => match &row.split {
				SplitRole::Child { parent } if parent == id => Some(row.id.clone()),
				_ => None,
			},
			_ => None,
		});
		lines
			.zip(&draft.splits)
			.filter_map(|(row, line)| Some((row, line.category.clone()?)))
			.collect()
	};
	for row in rows {
		let Row::Transaction(row) = row else { continue };
		let choice = chosen
			.iter()
			.find(|(source, _)| row.transfer.as_ref() == Some(source));
		if let Some((_, category)) = choice
			&& !row.tombstone
			&& !off_budget(data, &row.account)
		{
			row.category = Some(category.clone());
		}
	}
}

/// A row from a bank file (D86). It runs the rules as a typed row does, with
/// the file's payee text kept as `imported_payee`, which rules can match. An
/// income envelope the file or a rule gives money from a loan is dropped, so one
/// row never stops the file.
pub fn add_imported(
	data: &BudgetData,
	draft: &Draft,
	imported_payee: Option<String>,
	book: &RuleBook,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	let mut planned = add_with(data, draft, imported_payee, book, now_ms)?;
	borrowed_not_income(data, &mut planned.rows, |_| false)?;
	Ok(planned)
}

fn add_with(
	data: &BudgetData,
	draft: &Draft,
	imported_payee: Option<String>,
	book: &RuleBook,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	check(data, draft)?;
	let mut entered = ruled(draft);
	entered.imported_payee = imported_payee;
	let mut payees = BudgetPayees::new(data, || PayeeId::new(veritas_actual::new_id()));
	let outcome = book.run(&entered, data, &mut payees);
	let entry = manual_entry(&entered, &outcome, &[]);
	let mut rows = Vec::new();
	if entry.note.is_none() {
		rows.extend(made_payees(&payees));
	}
	let with_payees;
	let base = if rows.is_empty() {
		data
	} else {
		with_payees = crate::writes::applied(data, &rows);
		&with_payees
	};
	let mut planned = write_new(
		base,
		draft.id.clone(),
		&entry.transaction,
		Some(book),
		now_ms,
	)?;
	if let Some(note) = &entry.note {
		planned.rows.push(meta(&planned.id, note));
	}
	rows.append(&mut planned.rows);
	Ok(Planned {
		rows,
		id: planned.id,
		note: entry.note,
	})
}

/// A new row written without running rules on it, as `transaction-add` does
/// for a closing transfer or a duplicate. Counterparts still go through the
/// rules when `book` is given, as `addTransfer` does.
pub fn insert(
	data: &BudgetData,
	draft: &Draft,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	check(data, draft)?;
	write_new(data, draft.id.clone(), &ruled(draft), book, now_ms)
}

/// A row a schedule posts, already through its rules, written with its
/// transfer leg as `addTransactions` writes it (`schedules/app.ts:589-625`).
pub fn post(
	data: &BudgetData,
	added: &RuleTransaction,
	book: &RuleBook,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	write_new(data, None, added, Some(book), now_ms)
}

/// A row about to be added, written again as the lines of the bill it pays. It
/// keeps its id and everything the bank said about it. `carried` is the payee
/// it came with, then its bill's.
pub(crate) fn with_paid_lines(
	data: &BudgetData,
	row: &Transaction,
	carried: [Option<&PayeeId>; 2],
	lines: &[PaidLine],
	book: &RuleBook,
) -> Result<Planned, CoreError> {
	let mut payees = BudgetPayees::new(data, || PayeeId::new(veritas_actual::new_id()));
	let whole = match lines {
		[line] if line.part.is_none() => Some(line),
		_ => None,
	};
	let added = RuleTransaction {
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		payee: whole
			.and_then(|line| line.payee.clone())
			.or_else(|| row.payee.clone()),
		category: whole.and_then(|line| line.category.clone()),
		notes: row.notes.clone(),
		imported_payee: row.imported_payee.clone(),
		cleared: Some(row.cleared),
		reconciled: Some(row.reconciled),
		schedule: row.schedule.clone(),
		deleted: false,
		splits: lines
			.iter()
			.filter(|_| whole.is_none())
			.map(|line| SplitLine {
				amount: line.amount,
				payee: veritas_rules::line_payee(data, line, carried, &mut payees),
				category: line.category.clone(),
				notes: line.notes.clone(),
				schedule: None,
			})
			.collect(),
		is_child: false,
	};
	let mut planned = write_new(
		data,
		Some(row.id.clone()),
		&added,
		Some(book),
		row.sort_order,
	)?;
	planned.rows.extend(made_payees(&payees));
	Ok(planned)
}

pub(crate) fn made_payees(payees: &BudgetPayees) -> Vec<Row> {
	let made = payees.created.iter();
	made.flat_map(|(id, name)| {
		[
			Row::Payee(new_payee(id, name)),
			Row::PayeeMapping(PayeeMapping {
				from: id.clone(),
				to: id.clone(),
			}),
		]
	})
	.collect()
}

pub(crate) fn new_payee(id: &PayeeId, name: &str) -> Payee {
	Payee {
		id: id.clone(),
		name: name.to_owned(),
		transfer_account: None,
		favorite: false,
		learn_categories: true,
		tombstone: false,
	}
}

fn meta(id: &TransactionId, note: &str) -> Row {
	Row::TransactionMeta(TransactionMetaRow {
		transaction: id.clone(),
		meta: TransactionMeta {
			adjustment: false,
			needs_actual: Some(note.to_owned()),
		},
	})
}

/// `batchUpdateTransactions` for one added row: insert it (a parent or an
/// off-budget row gets no category), then `onInsert`'s `addTransfer` for the
/// row or each split line with a transfer payee.
fn write_new(
	data: &BudgetData,
	id: Option<TransactionId>,
	added: &RuleTransaction,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	let Transfers { transaction, legs } = transfers(added, data);
	let id = match id {
		Some(id) if data.transactions.contains_key(&id) => {
			return Err(CoreError::Invalid(
				"That transaction is already in this budget.".to_owned(),
			));
		}
		Some(id) => id,
		None => new_transaction_id(),
	};
	let off = off_budget(data, &transaction.account);
	let cleared = transaction.cleared.unwrap_or(true);
	let reconciled = transaction.reconciled.unwrap_or(false);
	let split = !transaction.splits.is_empty();
	let mut top = Transaction {
		id: id.clone(),
		account: transaction.account.clone(),
		date: transaction.date,
		amount: transaction.amount,
		payee: transaction.payee.clone(),
		imported_payee: transaction.imported_payee.clone(),
		category: if split || off {
			None
		} else {
			transaction.category.clone()
		},
		notes: transaction.notes.clone(),
		cleared,
		reconciled,
		split: if split {
			SplitRole::Parent
		} else {
			SplitRole::None
		},
		transfer: None,
		schedule: transaction.schedule.clone(),
		starting_balance: false,
		sort_order: now_ms,
		tombstone: transaction.deleted,
		split_error: None,
	};
	let mut lines: Vec<Transaction> = transaction
		.splits
		.iter()
		.enumerate()
		.map(|(n, line)| Transaction {
			id: new_transaction_id(),
			account: top.account.clone(),
			date: top.date,
			amount: line.amount,
			payee: line.payee.clone(),
			imported_payee: None,
			category: if off { None } else { line.category.clone() },
			notes: line.notes.clone(),
			cleared,
			reconciled,
			split: SplitRole::Child { parent: id.clone() },
			transfer: None,
			schedule: line.schedule.clone(),
			starting_balance: false,
			sort_order: -((n + 1) as f64),
			tombstone: transaction.deleted,
			split_error: None,
		})
		.collect();
	let mut extra = Vec::new();
	if !transaction.deleted {
		for leg in legs {
			let source = match leg.line {
				None => &mut top,
				Some(n) => match lines.get_mut(n) {
					Some(line) => line,
					None => continue,
				},
			};
			let (other, note) = counterpart_row(data, &leg.mirror, &source.id, book, now_ms);
			source.transfer = Some(other.id.clone());
			link_back(source, &other);
			if let Some(note) = note {
				extra.push(meta(&other.id, &note));
			}
			extra.push(Row::Transaction(other));
		}
	}
	let mut rows = vec![Row::Transaction(top)];
	rows.extend(lines.into_iter().map(Row::Transaction));
	rows.extend(extra);
	Ok(Planned {
		rows,
		id,
		note: None,
	})
}

/// `addTransfer`'s counterpart: the mirror run through the rules, keeping
/// only `notes`, `cleared` and `schedule` (transfer.ts:61-79). A run that
/// can't finish keeps the mirror as built and says so (D60).
fn counterpart_row(
	data: &BudgetData,
	mirror: &RuleTransaction,
	source: &TransactionId,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> (Transaction, Option<String>) {
	let (kept, note) = match book {
		Some(book) => {
			let mut payees = BudgetPayees::new(data, || PayeeId::new(veritas_actual::new_id()));
			let outcome = book.run(mirror, data, &mut payees);
			match &outcome.transaction {
				Some(ruled) => (counterpart(mirror, ruled), None),
				None => (mirror.clone(), veritas_rules::may_need_actual(&outcome)),
			}
		}
		None => (mirror.clone(), None),
	};
	(
		Transaction {
			id: new_transaction_id(),
			account: kept.account.clone(),
			date: kept.date,
			amount: kept.amount,
			payee: kept.payee.clone(),
			imported_payee: None,
			category: None,
			notes: kept.notes.clone(),
			cleared: kept.cleared.unwrap_or(false),
			reconciled: false,
			split: SplitRole::None,
			transfer: Some(source.clone()),
			schedule: kept.schedule.clone(),
			starting_balance: false,
			sort_order: now_ms,
			tombstone: false,
			split_error: None,
		},
		note,
	)
}

/// `Transfers::link_back` on a stored row: the leg's schedule, when it has
/// one, goes onto the row or line it came from (transfer.ts:81-85).
fn link_back(source: &mut Transaction, leg: &Transaction) {
	if leg.schedule.is_some() {
		source.schedule = leg.schedule.clone();
	}
}

fn as_ruled(row: &Transaction) -> RuleTransaction {
	RuleTransaction {
		account: row.account.clone(),
		date: row.date,
		amount: row.amount,
		payee: row.payee.clone(),
		category: row.category.clone(),
		notes: row.notes.clone(),
		imported_payee: row.imported_payee.clone(),
		cleared: Some(row.cleared),
		reconciled: Some(row.reconciled),
		schedule: row.schedule.clone(),
		deleted: false,
		splits: Vec::new(),
		is_child: matches!(row.split, SplitRole::Child { .. }),
	}
}

/// `removeTransfer` (transfer.ts:95-118): a counterpart that is a split line
/// becomes an ordinary line; any other is deleted.
fn remove_counterpart(data: &BudgetData, counterpart: &TransactionId) -> Option<Row> {
	let other = data
		.transactions
		.get(counterpart)
		.filter(|row| alive(data, row))?;
	Some(Row::Transaction(match other.split {
		SplitRole::Child { .. } => Transaction {
			transfer: None,
			payee: None,
			..other.clone()
		},
		_ => Transaction {
			tombstone: true,
			..other.clone()
		},
	}))
}

/// `onUpdate` for one row as it now stands (transfer.ts:154-172). `row` is
/// updated in place; the counterpart's rows are returned.
pub(crate) fn sync_transfer(
	data: &BudgetData,
	row: &mut Transaction,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	if row.split == SplitRole::Parent {
		if let Some(counterpart) = row.transfer.take() {
			rows.extend(remove_counterpart(data, &counterpart));
		}
		return Ok(rows);
	}
	let to = transfer_account(data, row.payee.as_ref());
	match (to, row.transfer.clone()) {
		(Some(_), None) => {
			let Transfers { transaction, legs } = transfers(&as_ruled(row), data);
			row.category = transaction.category;
			if let Some(leg) = legs.into_iter().next() {
				let (other, note) = counterpart_row(data, &leg.mirror, &row.id, book, now_ms);
				row.transfer = Some(other.id.clone());
				link_back(row, &other);
				if let Some(note) = note {
					rows.push(meta(&other.id, &note));
				}
				rows.push(Row::Transaction(other));
			}
		}
		(None, Some(counterpart)) => {
			rows.extend(remove_counterpart(data, &counterpart));
			row.transfer = None;
		}
		(Some(to), Some(counterpart)) => {
			let Some(other) = data
				.transactions
				.get(&counterpart)
				.filter(|o| alive(data, o))
			else {
				return Ok(rows);
			};
			let same_side = off_budget(data, &row.account) == off_budget(data, &to);
			if same_side {
				row.category = None;
			}
			rows.push(Row::Transaction(Transaction {
				account: to,
				payee: transfer_payee(data, &row.account),
				notes: row.notes.clone(),
				amount: row.amount.checked_neg()?,
				schedule: row.schedule.clone(),
				category: if same_side {
					None
				} else {
					other.category.clone()
				},
				date: row.date,
				..other.clone()
			}));
			if let SplitRole::Child { parent } = &other.split
				&& other.date != row.date
			{
				rows.extend(redate_split(data, parent, &other.id, &row.id, row.date));
			}
		}
		(None, None) => {}
	}
	Ok(rows)
}

/// Gives a payment an envelope and changes nothing else (RC-4.2): no transfer
/// hook touches the other account, and no rule is learned from it. A transfer
/// between two budget accounts is refused, since no envelope explains one.
pub fn file(
	data: &BudgetData,
	id: &TransactionId,
	category: &CategoryId,
) -> Result<Vec<Row>, CoreError> {
	let row = top_level(data, id)?;
	if row.split == SplitRole::Parent {
		return Err(CoreError::Invalid(
			"Choose the envelope for each line of a split instead.".to_owned(),
		));
	}
	let to_budget_account = row
		.payee
		.as_ref()
		.map(|payee| data.resolve_payee(payee).unwrap_or(payee))
		.and_then(|payee| data.payees.get(payee)?.transfer_account.as_ref())
		.and_then(|account| data.accounts.get(account))
		.is_some_and(|account| !account.off_budget);
	if to_budget_account || off_budget(data, &row.account) {
		return Err(CoreError::Invalid("This payment can't go under an envelope, because it either moves money between two budget accounts or comes from an account outside the budget.".to_owned()));
	}
	if data.categories.get(category).is_none_or(|c| c.tombstone) {
		return Err(CoreError::NotFound {
			entity: "category",
			id: category.to_string(),
		});
	}
	let mut rows = vec![Row::Transaction(Transaction {
		category: Some(category.clone()),
		..row.clone()
	})];
	borrowed_not_income(data, &mut rows, |_| true)?;
	Ok(rows)
}

/// R-XFER-3 when the other side is a split line: the parent and the other
/// lines take the new date too, and so does the far side of any other line
/// that is a transfer, so neither the split nor its pairs straddle two dates.
/// Actual's client date sync moves the line and its parent
/// (TransactionsTable.tsx:1286-1327).
fn redate_split(
	data: &BudgetData,
	parent: &TransactionId,
	line: &TransactionId,
	source: &TransactionId,
	date: CivilDate,
) -> Vec<Row> {
	let mut rows = Vec::new();
	if let Some(found) = data.transactions.get(parent).filter(|p| alive(data, p)) {
		rows.push(Row::Transaction(Transaction {
			date,
			..found.clone()
		}));
	}
	for sibling in children(data, parent) {
		if &sibling.id == line {
			continue;
		}
		rows.push(Row::Transaction(Transaction {
			date,
			..sibling.clone()
		}));
		let far = sibling
			.transfer
			.as_ref()
			.filter(|far| *far != source)
			.and_then(|far| data.transactions.get(far))
			.filter(|far| alive(data, far));
		if let Some(far) = far {
			rows.push(Row::Transaction(Transaction {
				date,
				..far.clone()
			}));
		}
	}
	rows
}

/// Edits a transaction in place, line by line for a split, and runs the
/// transfer hooks. Editing never runs rules (§6.2). A split's stored error
/// is cleared, since the draft must add up (edge case 6).
pub fn edit(
	data: &BudgetData,
	id: &TransactionId,
	draft: &Draft,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> Result<Vec<Row>, CoreError> {
	check(data, draft)?;
	let existing = top_level(data, id)?;
	let off = off_budget(data, &draft.account);
	let moved = existing.account != draft.account;
	// Actual's status cell on a locked row offers only to unlock it
	// (TransactionsTable.tsx:1212-1227), so a reconciled row is never unchecked.
	if existing.reconciled && existing.cleared && !draft.cleared && !moved {
		return Err(CoreError::Invalid(
			"That transaction is reconciled, so unlock it before you mark it uncleared.".to_owned(),
		));
	}
	let split = !draft.splits.is_empty();
	let mut top = Transaction {
		account: draft.account.clone(),
		date: draft.date,
		amount: draft.amount,
		payee: draft.payee.clone(),
		category: if split || off {
			None
		} else {
			draft.category.clone()
		},
		notes: draft.notes.clone().filter(|notes| !notes.is_empty()),
		cleared: draft.cleared,
		reconciled: existing.reconciled && !moved,
		split: if split {
			SplitRole::Parent
		} else {
			SplitRole::None
		},
		sort_order: if existing.date == draft.date {
			existing.sort_order
		} else {
			now_ms
		},
		// `recalculateSplit`: the draft adds up, so Actual stops flagging it.
		split_error: None,
		..existing.clone()
	};
	let old_lines = children(data, id);
	let kept: BTreeSet<&TransactionId> =
		draft.splits.iter().filter_map(|l| l.id.as_ref()).collect();
	let mut rows = Vec::new();
	let mut lines = Vec::new();
	let mut lowest = old_lines.iter().map(|l| l.sort_order).fold(0.0, f64::min);
	for line in &draft.splits {
		let base = match &line.id {
			Some(line_id) => old_lines
				.iter()
				.find(|old| &old.id == line_id)
				.map(|old| (*old).clone())
				.ok_or_else(|| CoreError::NotFound {
					entity: "split line",
					id: line_id.to_string(),
				})?,
			None => {
				lowest -= 1.0;
				Transaction {
					id: new_transaction_id(),
					transfer: None,
					imported_payee: None,
					schedule: None,
					starting_balance: false,
					sort_order: lowest,
					tombstone: false,
					..top.clone()
				}
			}
		};
		lines.push(Transaction {
			account: top.account.clone(),
			date: top.date,
			cleared: top.cleared,
			reconciled: top.reconciled,
			amount: line.amount,
			payee: line.payee.clone().or_else(|| draft.payee.clone()),
			category: if off { None } else { line.category.clone() },
			notes: line.notes.clone().filter(|notes| !notes.is_empty()),
			split: SplitRole::Child { parent: id.clone() },
			split_error: None,
			..base
		});
	}
	for old in &old_lines {
		if kept.contains(&old.id) {
			continue;
		}
		if let Some(counterpart) = &old.transfer {
			rows.extend(remove_counterpart(data, counterpart));
		}
		rows.push(Row::Transaction(Transaction {
			tombstone: true,
			transfer: None,
			..(*old).clone()
		}));
	}
	let mut hooks = sync_transfer(data, &mut top, book, now_ms)?;
	for line in &mut lines {
		hooks.extend(sync_transfer(data, line, book, now_ms)?);
	}
	rows.push(Row::Transaction(top));
	rows.extend(lines.into_iter().map(Row::Transaction));
	rows.extend(hooks);
	file_budget_side(data, draft, id, &mut rows);
	borrowed_not_income(data, &mut rows, |category| chose(draft, category))?;
	Ok(rows)
}

/// Deletes a transaction with its split lines, and each transfer counterpart
/// (§4.2 `removeTransfer`, §4.3 deleting). When the other side of the row is
/// a split line, the whole split goes too, rather than Actual's unlink:
/// deleting the loan side of a payment deletes the payment (R-XFER-3,
/// DEBT-6 A.5). [`delete_preview`] says what goes with it.
pub fn delete(data: &BudgetData, id: &TransactionId) -> Result<Vec<Row>, CoreError> {
	let top = top_level(data, id)?;
	let mut doomed = vec![top];
	doomed.extend(children(data, id));
	if let Some(parent) = counterpart_parent(data, top) {
		let parent = top_level(data, &parent)?;
		doomed.push(parent);
		doomed.extend(children(data, &parent.id));
	}
	let ids: BTreeSet<&TransactionId> = doomed.iter().map(|row| &row.id).collect();
	let mut rows = Vec::new();
	for row in &doomed {
		if let Some(counterpart) = row.transfer.as_ref().filter(|c| !ids.contains(c)) {
			rows.extend(remove_counterpart(data, counterpart));
		}
		rows.push(Row::Transaction(Transaction {
			tombstone: true,
			transfer: None,
			..(*row).clone()
		}));
	}
	Ok(rows)
}

/// `delete` for several rows as one write, as Actual's batch delete does.
/// A row that an earlier row's cascade already removed (its transfer's
/// other leg, a payment's split) is skipped rather than reported missing.
pub fn delete_many(data: &BudgetData, ids: &[TransactionId]) -> Result<Vec<Row>, CoreError> {
	if ids.is_empty() {
		return Err(CoreError::Invalid(
			"Select at least one transaction to delete.".to_owned(),
		));
	}
	let mut gone: BTreeSet<TransactionId> = BTreeSet::new();
	let mut rows = Vec::new();
	for id in ids {
		if gone.contains(id) {
			continue;
		}
		for row in delete(data, id)? {
			if let Row::Transaction(transaction) = &row
				&& transaction.tombstone
			{
				gone.insert(transaction.id.clone());
			}
			rows.push(row);
		}
	}
	Ok(rows)
}

/// What a delete takes beyond the rows chosen, for its toast (DEBT-6 A.5).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum AlsoDeleted {
	/// The whole payment a loan's row came from, and the account that paid it.
	Payment { paid_from: AccountId },
	/// A transfer's rows in one other account.
	Rows { account: AccountId, rows: usize },
	/// Rows in other accounts, and whether whole loan payments went with them.
	Several { payments: bool },
}

/// What [`delete_many`] would do that the rows chosen don't show.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DeletePreview {
	/// What isn't in `ids`. `None` when nothing else goes.
	pub also: Option<AlsoDeleted>,
	/// Accounts losing a reconciled row, chosen or not. Actual asks first in
	/// the same cases (useTransactionBatchActions.ts:456-478 for the rows
	/// chosen, :481-515 for their other sides).
	pub reconciled: BTreeSet<AccountId>,
}

pub fn delete_preview(
	data: &BudgetData,
	ids: &[TransactionId],
) -> Result<DeletePreview, CoreError> {
	let rows = delete_many(data, ids)?;
	let reconciled = rows
		.iter()
		.filter_map(|row| match row {
			Row::Transaction(row) if row.tombstone && row.reconciled => Some(row.account.clone()),
			_ => None,
		})
		.collect();
	Ok(DeletePreview {
		also: also_deleted(data, ids, rows)?,
		reconciled,
	})
}

fn also_deleted(
	data: &BudgetData,
	ids: &[TransactionId],
	deleted: Vec<Row>,
) -> Result<Option<AlsoDeleted>, CoreError> {
	let chosen: BTreeSet<&TransactionId> = ids.iter().collect();
	let mut others: BTreeMap<TransactionId, AccountId> = BTreeMap::new();
	for row in deleted {
		if let Row::Transaction(row) = row
			&& row.tombstone
			&& !matches!(row.split, SplitRole::Child { .. })
			&& !chosen.contains(&row.id)
		{
			others.insert(row.id, row.account);
		}
	}
	let mut paid_from = None;
	for id in &chosen {
		if let Some(payment) = loan_payment(data, top_level(data, id)?)? {
			paid_from = paid_from.or_else(|| others.get(&payment).cloned());
		}
	}
	let accounts: BTreeSet<&AccountId> = others.values().collect();
	let Some(account) = accounts.first().map(|account| (*account).clone()) else {
		return Ok(None);
	};
	Ok(Some(match paid_from {
		Some(paid_from) if chosen.len() == 1 => AlsoDeleted::Payment { paid_from },
		None if chosen.len() == 1 && accounts.len() == 1 => AlsoDeleted::Rows {
			account,
			rows: others.len(),
		},
		paid_from => AlsoDeleted::Several {
			payments: paid_from.is_some(),
		},
	}))
}

/// The split payment that `row`, money paid to a loan, is one part of.
fn loan_payment(data: &BudgetData, row: &Transaction) -> Result<Option<TransactionId>, CoreError> {
	let payment = counterpart_parent(data, row).filter(|_| row.amount > Money::ZERO);
	Ok(if payment.is_some() && is_loan_before(data, row)? {
		payment
	} else {
		None
	})
}

/// Whether the row's account is a loan. An account with no type is one if it owed money just before the row.
fn is_loan_before(data: &BudgetData, row: &Transaction) -> Result<bool, CoreError> {
	let account = &row.account;
	let meta = data.account_meta.get(account);
	let label = meta
		.and_then(|meta| meta.label.as_deref())
		.and_then(AccountLabel::from_code);
	if label == Some(AccountLabel::CreditCard) {
		return Ok(false);
	}
	if meta.is_some_and(|meta| {
		meta.kind != Some(AccountKind::Asset)
			&& (meta.loan_payment.is_some()
				|| meta.loan_payment_day.is_some()
				|| meta.lender.is_some())
	}) {
		return Ok(true);
	}
	if !data.accounts.get(account).is_some_and(|it| it.off_budget) {
		return Ok(label.is_some_and(|label| label.kind() == AccountKind::Liability));
	}
	let owed = crate::loans::balance_on(data, account, row.date)?.checked_sub(row.amount)?;
	Ok(veritas_reports::placement(data, account, owed).liability)
}

/// The split a row's transfer counterpart is a line of, if it is one.
pub fn counterpart_parent(data: &BudgetData, row: &Transaction) -> Option<TransactionId> {
	let other = data
		.transactions
		.get(row.transfer.as_ref()?)
		.filter(|other| alive(data, other))?;
	match &other.split {
		SplitRole::Child { parent } => Some(parent.clone()),
		_ => None,
	}
}

/// The draft that reproduces a transaction and its lines.
pub fn draft_of(data: &BudgetData, id: &TransactionId) -> Result<Draft, CoreError> {
	let top = top_level(data, id)?;
	Ok(Draft {
		id: None,
		account: top.account.clone(),
		date: top.date,
		amount: top.amount,
		payee: top.payee.clone(),
		category: top.category.clone(),
		notes: top.notes.clone(),
		cleared: top.cleared,
		splits: children(data, id)
			.into_iter()
			.map(|line| Line {
				id: Some(line.id.clone()),
				amount: line.amount,
				payee: line.payee.clone(),
				category: line.category.clone(),
				notes: line.notes.clone(),
			})
			.collect(),
	})
}

/// Actual's Duplicate (useTransactionBatchActions.ts:286-316): a copy with new
/// ids, uncleared and unreconciled, through the add path without rules, so a
/// transfer gets a counterpart of its own.
pub fn duplicate(
	data: &BudgetData,
	id: &TransactionId,
	new_id: Option<TransactionId>,
	book: Option<&RuleBook>,
	now_ms: f64,
) -> Result<Planned, CoreError> {
	let mut draft = draft_of(data, id)?;
	draft.cleared = false;
	draft.id = new_id;
	for line in &mut draft.splits {
		line.id = None;
	}
	// An imported split that doesn't add up is copied as it is, error and
	// all, as Actual's copy keeps every field (edge case 6).
	check_stored(data, &draft)?;
	let mut planned = write_new(data, draft.id.clone(), &ruled(&draft), book, now_ms)?;
	let error = top_level(data, id)?.split_error.clone();
	for row in &mut planned.rows {
		if let Row::Transaction(row) = row
			&& row.id == planned.id
		{
			row.split_error = error.clone();
		}
	}
	Ok(planned)
}

/// Checks rows off (or back on), as a batch edit does: reconciled rows are
/// skipped, and a split's lines follow it (§4.7).
pub fn set_cleared(
	data: &BudgetData,
	ids: &[TransactionId],
	cleared: bool,
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	for id in ids {
		let top = top_level(data, id)?;
		if top.reconciled || top.cleared == cleared {
			continue;
		}
		rows.push(Row::Transaction(Transaction {
			cleared,
			..top.clone()
		}));
		for line in children(data, id) {
			rows.push(Row::Transaction(Transaction {
				cleared,
				..line.clone()
			}));
		}
	}
	Ok(rows)
}

/// Unlocks a reconciled row, leaving `cleared` alone (TransactionsTable.tsx:1212-1227).
pub fn unreconcile(data: &BudgetData, id: &TransactionId) -> Result<Vec<Row>, CoreError> {
	let top = top_level(data, id)?;
	let mut rows = vec![Row::Transaction(Transaction {
		reconciled: false,
		..top.clone()
	})];
	for line in children(data, id) {
		rows.push(Row::Transaction(Transaction {
			reconciled: false,
			..line.clone()
		}));
	}
	Ok(rows)
}

/// The payee named `name`, reused case-insensitively from the live ordinary
/// payees, or made with its mapping (`getPayeeByName`, `insertPayee`).
pub fn payee_named(data: &BudgetData, name: &str) -> Result<(Vec<Row>, PayeeId), CoreError> {
	let name = name.trim();
	if name.is_empty() {
		return Err(CoreError::Invalid("Enter a payee name.".to_owned()));
	}
	if let Some(found) = veritas_rules::payee_called(data, name) {
		return Ok((Vec::new(), found.clone()));
	}
	let id = PayeeId::new(veritas_actual::new_id());
	Ok((
		vec![
			Row::Payee(new_payee(&id, name)),
			Row::PayeeMapping(PayeeMapping {
				from: id.clone(),
				to: id.clone(),
			}),
		],
		id,
	))
}

/// Rows as `v_transactions` orders them: date, newest first, then the
/// starting balance, then `sort_order` descending, then id.
pub(crate) fn register_order(a: &Transaction, b: &Transaction) -> std::cmp::Ordering {
	b.date
		.cmp(&a.date)
		.then(b.starting_balance.cmp(&a.starting_balance))
		.then(b.sort_order.total_cmp(&a.sort_order))
		.then_with(|| a.id.cmp(&b.id))
}

/// `updateCategoryRules` (transaction-rules.ts:952-1047), for the rows just
/// saved: a payee whose 5 latest rows include one of them, and agree on a
/// category at least 3 times, gets a rule that sets it.
///
/// `rows` are what the command writes, before they are in `data`.
pub fn learn_categories(
	data: &BudgetData,
	rows: &[Row],
	saved: &[TransactionId],
	today: CivilDate,
) -> Result<Vec<Row>, CoreError> {
	let teaches = |row: &Row| {
		matches!(row, Row::Transaction(row)
			if saved.contains(&row.id) && row.payee.is_some() && row.category.is_some())
	};
	if !rows.iter().any(teaches) {
		return Ok(Vec::new());
	}
	let data = &with_payees_history(data, rows, saved);
	let saved_rows: Vec<&Transaction> = saved
		.iter()
		.filter_map(|id| data.transactions.get(id))
		.filter(|row| row.split != SplitRole::Parent && row.category.is_some())
		.collect();
	let Some(oldest) = saved_rows.iter().map(|row| row.date).min() else {
		return Ok(Vec::new());
	};
	let from = oldest
		.naive()
		.checked_sub_days(Days::new(180))
		.map(CivilDate::from);
	let until = today
		.naive()
		.checked_add_days(Days::new(180))
		.map(CivilDate::from);
	let (Some(from), Some(until)) = (from, until) else {
		return Ok(Vec::new());
	};
	let saved_ids: BTreeSet<&TransactionId> = saved.iter().collect();
	let mapped_payee = |row: &Transaction| {
		row.payee
			.as_ref()
			.map(|payee| data.resolve_payee(payee).unwrap_or(payee).clone())
	};
	let mapped_category = |row: &Transaction| {
		row.category
			.as_ref()
			.and_then(|category| data.resolve_category(category))
			.filter(|category| data.categories.get(*category).is_some_and(|c| !c.tombstone))
			.cloned()
	};
	let payees: BTreeSet<PayeeId> = saved_rows
		.iter()
		.filter_map(|row| mapped_payee(row))
		.collect();
	let mut register: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| alive(data, row) && row.split != SplitRole::Parent)
		.filter(|row| row.date >= from && row.date <= until)
		.filter(|row| data.accounts.get(&row.account).is_some_and(|a| !a.closed))
		.filter(|row| {
			mapped_payee(row)
				.and_then(|payee| data.payees.get(&payee))
				.is_some_and(|payee| payee.learn_categories)
		})
		.collect();
	register.sort_by(|a, b| register_order(a, b));
	let mut by_payee: BTreeMap<PayeeId, Vec<&Transaction>> = BTreeMap::new();
	for row in register {
		if let Some(payee) = mapped_payee(row)
			&& payees.contains(&payee)
		{
			by_payee.entry(payee).or_default().push(row);
		}
	}
	let mut rows = Vec::new();
	for (payee, latest) in by_payee {
		let latest: Vec<&Transaction> = latest.into_iter().take(5).collect();
		if !latest.iter().any(|row| saved_ids.contains(&row.id)) {
			continue;
		}
		let categories: Vec<Option<CategoryId>> =
			latest.iter().map(|row| mapped_category(row)).collect();
		if let Some(category) = probable_category(&categories) {
			rows.extend(category_rule(data, &payee, &category)?);
		}
	}
	Ok(rows)
}

/// `getProbableCategory`, quirks included: the first row's score is the bar,
/// so an uncategorized newest row stops anything being learned.
fn probable_category(categories: &[Option<CategoryId>]) -> Option<CategoryId> {
	let mut scores: BTreeMap<&CategoryId, usize> = BTreeMap::new();
	for category in categories.iter().flatten() {
		*scores.entry(category).or_default() += 1;
	}
	let score =
		|category: &Option<CategoryId>| category.as_ref().and_then(|c| scores.get(c).copied());
	let mut winner: Option<(Option<usize>, &Option<CategoryId>)> = None;
	for category in categories {
		let candidate = score(category);
		winner = match winner {
			None => Some((candidate, category)),
			Some((best, _))
				if candidate.is_some() && best.is_some_and(|best| candidate > Some(best)) =>
			{
				Some((candidate, category))
			}
			kept => kept,
		};
	}
	let (score, category) = winner?;
	(score? >= 3).then(|| category.clone()).flatten()
}

fn stored(rule: &Rule) -> Option<(Vec<Value>, Vec<Value>)> {
	let conditions: Vec<Value> = serde_json::from_str(&rule.conditions_json).ok()?;
	let actions: Vec<Value> = serde_json::from_str(&rule.actions_json).ok()?;
	Some((conditions, actions))
}

/// An id as `migrateIds` reads it: one lookup in the union of the category
/// and payee mappings, which a merge keeps flat.
fn migrated(data: &BudgetData, id: &Value) -> Value {
	let Some(raw) = id.as_str() else {
		return id.clone();
	};
	let target = data
		.resolve_category(&CategoryId::new(raw))
		.map(CategoryId::as_str)
		.or_else(|| data.resolve_payee(&PayeeId::new(raw)).map(PayeeId::as_str))
		.filter(|target| !target.is_empty());
	Value::String(target.unwrap_or(raw).to_owned())
}

/// A payee condition or category action as `serialize()` writes it back.
fn serialized(item: &Value, value: Value) -> Value {
	let mut out = serde_json::json!({
		"op": item["op"],
		"field": item["field"],
		"value": value,
		"type": "id",
	});
	if let Some(options) = item.get("options").filter(|options| !options.is_null()) {
		out["options"] = options.clone();
	}
	out
}

/// What `learn_categories` reads of `data` with `rows` applied: the only
/// transactions are those of the saved rows' payees, so the rest of a large
/// budget isn't cloned (R-PERF-2).
fn with_payees_history(data: &BudgetData, rows: &[Row], saved: &[TransactionId]) -> BudgetData {
	let mut after = BudgetData {
		accounts: data.accounts.clone(),
		categories: data.categories.clone(),
		category_mapping: data.category_mapping.clone(),
		payees: data.payees.clone(),
		payee_mapping: data.payee_mapping.clone(),
		rules: data.rules.clone(),
		..BudgetData::empty(data.budget_type)
	};
	crate::writes::apply(&mut after, rows);
	let resolved = |after: &BudgetData, row: &Transaction| {
		let payee = row.payee.as_ref()?;
		Some(after.resolve_payee(payee).unwrap_or(payee).clone())
	};
	let payees: BTreeSet<PayeeId> = saved
		.iter()
		.filter_map(|id| resolved(&after, after.transactions.get(id)?))
		.collect();
	let history: Vec<&Transaction> = data
		.transactions
		.values()
		.filter(|row| resolved(&after, row).is_some_and(|payee| payees.contains(&payee)))
		.collect();
	for row in history {
		let parent = match &row.split {
			SplitRole::Child { parent } => data.transactions.get(parent),
			_ => None,
		};
		for row in parent.into_iter().chain([row]) {
			after
				.transactions
				.entry(row.id.clone())
				.or_insert_with(|| row.clone());
		}
	}
	after
}

/// Updates every `payee is <payee> → set category` rule, or adds one unless
/// a `payee oneOf […]` rule already sets that category (§4.5). Rules are read
/// through the mappings, as Actual's in-memory rules are, so a rule written
/// for a payee since merged into `payee` is that payee's rule. An update
/// writes the rule back as Actual serializes it, with the mapped payee.
fn category_rule(
	data: &BudgetData,
	payee: &PayeeId,
	category: &CategoryId,
) -> Result<Vec<Row>, CoreError> {
	let setter = |action: &Value| action["op"] == "set" && action["field"] == "category";
	let mut rows = Vec::new();
	let mut found = false;
	let mut one_of = false;
	for rule in data
		.rules
		.values()
		.filter(|r| !r.tombstone && r.stage == RuleStage::Default)
	{
		let Some((conditions, actions)) = stored(rule) else {
			continue;
		};
		let [condition] = conditions.as_slice() else {
			continue;
		};
		let [action] = actions.as_slice() else {
			continue;
		};
		if !setter(action) || condition["field"] != "description" {
			continue;
		}
		let sets = migrated(data, &action["value"]);
		let op = condition["op"].as_str().unwrap_or_default();
		if op == "is" || op == "isNot" {
			let names = migrated(data, &condition["value"]);
			if names != payee.as_str() {
				continue;
			}
			found = true;
			if sets != category.as_str() {
				let condition = serialized(condition, names);
				let action = serialized(action, Value::String(category.to_string()));
				rows.push(Row::Rule(Rule {
					conditions_json: Value::Array(vec![condition]).to_string(),
					actions_json: Value::Array(vec![action]).to_string(),
					..rule.clone()
				}));
			}
		} else if op == "oneOf"
			&& sets == category.as_str()
			&& condition["value"].as_array().is_some_and(|values| {
				values
					.iter()
					.any(|value| migrated(data, value) == payee.as_str())
			}) {
			one_of = true;
		}
	}
	if !found && !one_of {
		rows.push(Row::Rule(Rule {
			id: RuleId::new(veritas_actual::new_id()),
			stage: RuleStage::Default,
			conditions_op: veritas_domain::ConditionsOp::And,
			conditions_json: serde_json::json!([
				{"op": "is", "field": "description", "value": payee.as_str(), "type": "id"}
			])
			.to_string(),
			actions_json: serde_json::json!([
				{"op": "set", "field": "category", "value": category.as_str(), "type": "id"}
			])
			.to_string(),
			tombstone: false,
		}));
	}
	Ok(rows)
}
