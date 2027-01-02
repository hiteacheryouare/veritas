//! Importing transactions from a bank file into an existing account (D86).
//! `preview` reads the file and says what an import would do. `TransactionImport`
//! reads the file again, checks the user's choices against the budget as it
//! stands, and writes the rows through the normal command path so undo works.

use std::collections::BTreeSet;

use veritas_domain::{
	AccountId, BudgetData, CancelToken, CategoryId, Change, CivilDate, CoreError, ImportSource,
	ImportSourceRow, Money, NewAccountKind, PayeeId, Row, Transaction, TransactionId,
};
use veritas_providers::{
	ImportInput, ImportOptions, ImportPlan, PlanContent, ProviderId, Review, ReviewContext,
	RowAction, RowStatus, StagedAccountKind, StagedTransaction, StagedTransactions,
	budget_currency_check, provider_for, review,
};
use veritas_rules::{InterestBook, LinkedRows, RuleBook};

use crate::bill_offers::{self, BillOffer, TowardBill};
use crate::bus::Command;
use crate::interest;
use crate::snapshot::SnapshotReason;
use crate::transactions::{self, Draft, Line, Planned};
use crate::undo_name::UndoName;
use crate::valuations::{StatementReview, has_valuations, set_statement_value, statement_review};

pub const OFF_BUDGET_WARNING: &str = "Rows imported into an off-budget account count as changes in its value, not as income or spending.";
pub const LOAN_WARNING: &str = "This account is a loan, and payments you made from another account already show here as principal. Importing the lender's rows can count a payment or its interest twice.";
pub const VALUED_WARNING: &str =
	"Rows dated after this account's latest value change its balance until you update the value.";

#[derive(Clone, Copy, Debug)]
pub struct Source<'a> {
	pub bytes: &'a [u8],
	pub file_name: &'a str,
}

/// What an import of one statement would do, before anything is written.
#[derive(Clone, Debug)]
pub struct Preview {
	pub plan: ImportPlan,
	pub review: Review,
	pub statement: usize,
	pub warnings: Vec<String>,
	/// What an investment statement says the account is worth (VAL-10).
	pub value: Option<StatementReview>,
	/// The rows that could go toward a bill's date (LN-5.8).
	pub offers: Vec<BillOffer>,
}

impl Preview {
	pub fn staged(&self) -> Result<&StagedTransactions, CoreError> {
		staged_of(&self.plan)
	}
}

fn staged_of(plan: &ImportPlan) -> Result<&StagedTransactions, CoreError> {
	match &plan.content {
		PlanContent::Transactions(staged) => Ok(staged),
		PlanContent::Budget { .. } => Err(CoreError::Invalid(
			"This is a Veritas export of a whole budget, not a list of transactions.".to_owned(),
		)),
	}
}

pub const ALREADY_IMPORTED: &str =
	"This file is already imported. Every row in it is in the budget.";
pub const ALREADY_IMPORTED_WITH_VALUE: &str =
	"This file is already imported. Its rows and its value are in the budget.";
pub const VALUE_ALREADY_IMPORTED: &str =
	"This file is already imported. Its value is in the budget.";

/// The review's line when the file adds nothing: every row was imported
/// before and its value, if it states one Veritas can record, is already saved.
pub fn already_imported<'a>(
	rows: impl IntoIterator<Item = &'a RowStatus>,
	value: Option<&StatementReview>,
) -> Option<&'static str> {
	let mut any_row = false;
	for status in rows {
		if !matches!(status, RowStatus::Duplicate(_)) {
			return None;
		}
		any_row = true;
	}
	let value_saved = match value {
		Some(review) if review.value.is_some() => {
			if !review.unchanged {
				return None;
			}
			true
		}
		_ => false,
	};
	match (any_row, value_saved) {
		(true, true) => Some(ALREADY_IMPORTED_WITH_VALUE),
		(true, false) => Some(ALREADY_IMPORTED),
		(false, true) => Some(VALUE_ALREADY_IMPORTED),
		(false, false) => None,
	}
}

impl Preview {
	pub fn already_imported(&self) -> Option<&'static str> {
		already_imported(
			self.review.rows.iter().map(|row| &row.status),
			self.value.as_ref(),
		)
	}
}

pub const CSV_FILE: &str = "This is a CSV file, so import it with File › Import Transactions…, which matches its columns first.";

fn is_csv_name(name: &str) -> bool {
	name.rsplit_once('.')
		.is_some_and(|(_, extension)| extension.eq_ignore_ascii_case("csv"))
}

fn parse(source: Source<'_>, options: &ImportOptions) -> Result<ImportPlan, CoreError> {
	let input = ImportInput {
		bytes: source.bytes,
		file_name: source.file_name,
	};
	let provider = provider_for(&input).ok_or_else(|| {
		CoreError::Invalid(if is_csv_name(source.file_name) {
			CSV_FILE.to_owned()
		} else {
			"We don't recognize this file. We can import OFX, QFX and QIF files here.".to_owned()
		})
	})?;
	Ok(provider.parse(&input, options)?)
}

pub(crate) fn live_target(data: &BudgetData, account: &AccountId) -> Result<(), CoreError> {
	let found = data
		.accounts
		.get(account)
		.filter(|account| !account.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "account",
			id: account.to_string(),
		})?;
	if found.closed {
		return Err(CoreError::Invalid(
			"This account is closed. Reopen it to import into it.".to_owned(),
		));
	}
	Ok(())
}

/// IMP-8.4 for an account whose type is already chosen, before it exists: an off-budget account, and a loan.
pub fn warnings_for_kind(kind: NewAccountKind) -> Vec<&'static str> {
	let mut out = Vec::new();
	if kind.off_budget() {
		out.push(OFF_BUDGET_WARNING);
	}
	if kind.is_loan() {
		out.push(LOAN_WARNING);
	}
	out
}

/// The one liability test (ST-9.1, ST-11.9), on the account's balance as of
/// `today`, the same as the sidebar's (`loans::balance_on`).
pub(crate) fn is_liability(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<bool, CoreError> {
	let balance = crate::loans::balance_on(data, account, today)?;
	Ok(veritas_reports::placement(data, account, balance).liability)
}

pub(crate) fn warnings(
	data: &BudgetData,
	account: &AccountId,
	today: CivilDate,
) -> Result<Vec<String>, CoreError> {
	let Some(found) = data.accounts.get(account) else {
		return Ok(Vec::new());
	};
	if !found.off_budget {
		return Ok(Vec::new());
	}
	let mut out = vec![OFF_BUDGET_WARNING.to_owned()];
	if is_liability(data, account, today)? {
		out.push(LOAN_WARNING.to_owned());
	} else if has_valuations(data, account) {
		out.push(VALUED_WARNING.to_owned());
	}
	Ok(out)
}

pub fn preview(
	data: &BudgetData,
	source: Source<'_>,
	account: &AccountId,
	statement: usize,
	options: &ImportOptions,
	today: CivilDate,
) -> Result<Preview, CoreError> {
	live_target(data, account)?;
	let plan = parse(source, options)?;
	let staged = staged_of(&plan)?;
	if statement >= staged.accounts.len() {
		return Err(CoreError::Invalid(
			"That statement isn't in the file.".to_owned(),
		));
	}
	let mut reviewed = review(
		&ReviewContext {
			data,
			target: account,
			provider: plan.provider,
			today,
		},
		staged,
		statement,
	);
	let linked = LinkedRows::new(data);
	if data.tracked_interest(account).is_some() {
		let book = InterestBook::new(&linked, today)?;
		interest::match_interest(&book, account, staged, &mut reviewed, today, |_| None)?;
	}
	let value = staged_review(data, staged, statement, account, today)?;
	let offers = bill_offers::offers(&linked, staged, &reviewed, account, today)?;
	Ok(Preview {
		review: reviewed,
		statement,
		warnings: warnings(data, account, today)?,
		value,
		offers,
		plan,
	})
}

/// VAL-10: a statement that states a value goes only into an account that
/// takes one, and only in the budget's currency.
pub(crate) fn staged_review(
	data: &BudgetData,
	staged: &StagedTransactions,
	statement: usize,
	account: &AccountId,
	today: CivilDate,
) -> Result<Option<StatementReview>, CoreError> {
	let Some(found) = staged.accounts.get(statement) else {
		return Ok(None);
	};
	let Some(value) = &found.value else {
		return Ok(None);
	};
	if found.kind == StagedAccountKind::Investment {
		budget_currency_check(
			found.currency.as_deref(),
			data.format.currency_code.as_deref(),
		)?;
	}
	let legs: Vec<(CivilDate, Money)> = staged
		.rows_of(statement)
		.map(|(_, row)| (row.date, row.amount))
		.collect();
	statement_review(
		data,
		account,
		value.date,
		value.value,
		(value.start, value.end),
		&legs,
		today,
	)
	.map(|review| {
		Some(StatementReview {
			summed_rows: value.summed_rows,
			..review
		})
	})
}

/// One row's choice. Rows with none take their status's default.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Choice {
	pub row: usize,
	pub action: RowAction,
	/// For `Attach`: the matching row the user saw. A different match now means
	/// the budget changed under the review.
	pub existing: Option<TransactionId>,
	/// For `Add`: the bill date to put the row toward, one the review offered.
	pub toward: Option<TowardBill>,
}

#[derive(Clone, Debug)]
pub struct TransactionImport {
	pub bytes: Vec<u8>,
	pub file_name: String,
	pub account: AccountId,
	pub statement: usize,
	pub options: ImportOptions,
	pub choices: Vec<Choice>,
	/// Sets `cleared` on every row added or matched (IMP-5.2).
	pub mark_cleared: bool,
	/// The user accepted a file currency that differs from the budget's (IMP-8.3).
	pub confirm_currency: bool,
	pub today: CivilDate,
	pub now_ms: f64,
	/// Names this import in `veritas_import_source.batch`.
	pub batch: String,
	/// The statement's value as the user left it in the review (VAL-10.1).
	pub value: Option<(CivilDate, Money)>,
	/// Stops the import, and hears how many of its rows are done.
	pub cancel: CancelToken,
}

pub(crate) const CHANGED: &str =
	"The file or your transactions changed since you reviewed the import, so review it again.";

fn clean(text: Option<&str>) -> Option<&str> {
	text.map(str::trim).filter(|text| !text.is_empty())
}

fn notes_of(row: &StagedTransaction) -> Option<String> {
	clean(row.memo.as_deref())
		.map(str::to_owned)
		.or_else(|| clean(row.check_number.as_deref()).map(|number| format!("Check {number}")))
}

pub(crate) fn apply_rows(work: &mut BudgetData, rows: &[Row]) {
	for row in rows {
		Change::put(work, row.clone()).apply(work);
	}
}

/// What each row of each review does: its status's default, then the user's choices.
/// A choice names its row by the index the review gave it.
pub(crate) fn pick_actions(
	reviews: &[&Review],
	choices: &[Choice],
) -> Result<Vec<Vec<RowAction>>, CoreError> {
	let mut actions: Vec<Vec<RowAction>> = reviews
		.iter()
		.map(|reviewed| {
			reviewed
				.rows
				.iter()
				.map(|row| row.status.default_action())
				.collect()
		})
		.collect();
	for choice in choices {
		let (which, at) = reviews
			.iter()
			.enumerate()
			.find_map(|(which, reviewed)| {
				reviewed
					.rows
					.iter()
					.position(|row| row.index == choice.row)
					.map(|at| (which, at))
			})
			.ok_or_else(|| CoreError::Invalid(CHANGED.to_owned()))?;
		let row = &reviews[which].rows[at];
		if !row.status.allows(choice.action) {
			return Err(CoreError::Invalid(CHANGED.to_owned()));
		}
		let existing = match &row.status {
			RowStatus::Matched { existing, .. } => Some(existing),
			RowStatus::Interest(interest) => interest.now.row(),
			_ => None,
		};
		if matches!(choice.action, RowAction::Attach | RowAction::AsInterest)
			&& let (Some(seen), Some(existing)) = (&choice.existing, existing)
			&& seen != existing
		{
			return Err(CoreError::Invalid(CHANGED.to_owned()));
		}
		actions[which][at] = choice.action;
	}
	Ok(actions)
}

/// An import waits while a row that may be the interest has no answer.
pub(crate) fn check_answers(reviews: &[&Review], choices: &[Choice]) -> Result<(), CoreError> {
	let answered: BTreeSet<usize> = choices.iter().map(|choice| choice.row).collect();
	let mut rows = reviews.iter().flat_map(|reviewed| &reviewed.rows);
	match rows.any(|row| row.status.asks() && !answered.contains(&row.index)) {
		true => Err(CoreError::Invalid(interest::words::ANSWER_FIRST.to_owned())),
		false => Ok(()),
	}
}

/// Writes one reviewed row, whichever file it came from.
#[derive(Clone, Copy)]
pub(crate) struct Writer {
	pub mark_cleared: bool,
	pub now_ms: f64,
}

impl Writer {
	pub(crate) fn attach(
		&self,
		work: &mut BudgetData,
		existing: &TransactionId,
		staged: &StagedTransaction,
		source: ImportSource,
		rows: &mut Vec<Row>,
	) -> Result<(), CoreError> {
		let current = work
			.transactions
			.get(existing)
			.filter(|row| !row.tombstone)
			.cloned()
			.ok_or_else(|| CoreError::Invalid(CHANGED.to_owned()))?;
		if !current.reconciled {
			let mut edited = current.clone();
			if edited.payee.is_none()
				&& let Some(name) = clean(staged.payee.as_deref())
			{
				let (made, id) = transactions::payee_named(work, name)?;
				apply_rows(work, &made);
				rows.extend(made);
				edited.payee = Some(id);
			}
			if clean(edited.notes.as_deref()).is_none() {
				edited.notes = notes_of(staged).or(edited.notes);
			}
			if let Some(name) = clean(staged.payee.as_deref()) {
				edited.imported_payee = Some(name.to_owned());
			}
			if self.mark_cleared {
				edited.cleared = true;
			}
			if edited != current {
				let cleared_now = edited.cleared && !current.cleared;
				let children: Vec<Transaction> = if cleared_now {
					transactions::children(work, existing)
						.into_iter()
						.cloned()
						.collect()
				} else {
					Vec::new()
				};
				let row = Row::Transaction(edited);
				apply_rows(work, std::slice::from_ref(&row));
				rows.push(row);
				for line in children {
					let line = Row::Transaction(Transaction {
						cleared: true,
						..line
					});
					apply_rows(work, std::slice::from_ref(&line));
					rows.push(line);
				}
			}
		}
		let linked = match work.import_sources.get(existing) {
			Some(before) => before.linked_to(source),
			None => Some(source),
		};
		if let Some(linked) = linked {
			rows.push(Row::ImportSource(ImportSourceRow {
				transaction: existing.clone(),
				value: Some(linked),
			}));
		}
		Ok(())
	}

	#[allow(clippy::too_many_arguments)]
	fn planned(
		&self,
		work: &BudgetData,
		book: &RuleBook,
		account: &AccountId,
		category: Option<CategoryId>,
		staged: &StagedTransaction,
		payee: Option<PayeeId>,
		n: usize,
	) -> Result<Planned, CoreError> {
		let draft = Draft {
			id: None,
			account: account.clone(),
			date: staged.date,
			amount: staged.amount,
			payee,
			category,
			notes: notes_of(staged),
			cleared: self.mark_cleared,
			splits: staged
				.splits
				.iter()
				.map(|line| Line {
					id: None,
					amount: line.amount,
					payee: None,
					category: None,
					notes: clean(line.memo.as_deref()).map(str::to_owned),
				})
				.collect(),
		};
		transactions::add_imported(
			work,
			&draft,
			staged
				.csv
				.as_ref()
				.and_then(|csv| csv.imported_payee.clone())
				.or_else(|| clean(staged.payee.as_deref()).map(str::to_owned)),
			book,
			self.now_ms + n as f64,
		)
	}

	/// The row as the rules would leave it. `work` gains the payee it names.
	pub(crate) fn after_rules(
		&self,
		work: &mut BudgetData,
		book: &RuleBook,
		account: &AccountId,
		staged: &StagedTransaction,
	) -> Result<Option<Transaction>, CoreError> {
		let payee = match clean(staged.payee.as_deref()) {
			Some(name) => {
				let (made, id) = transactions::payee_named(work, name)?;
				apply_rows(work, &made);
				Some(id)
			}
			None => None,
		};
		let planned = self.planned(work, book, account, None, staged, payee, 0)?;
		Ok(planned.rows.into_iter().find_map(|row| match row {
			Row::Transaction(row) if row.id == planned.id => Some(row),
			_ => None,
		}))
	}

	/// Adds the row, and puts it toward a bill's date when asked.
	#[allow(clippy::too_many_arguments)]
	pub(crate) fn add(
		&self,
		work: &mut BudgetData,
		book: &RuleBook,
		account: &AccountId,
		category: Option<CategoryId>,
		staged: &StagedTransaction,
		source: ImportSource,
		n: usize,
		toward: Option<(&TowardBill, CivilDate)>,
		rows: &mut Vec<Row>,
	) -> Result<TransactionId, CoreError> {
		let name = clean(staged.payee.as_deref());
		let payee = match name {
			Some(name) => {
				let (made, id) = transactions::payee_named(work, name)?;
				apply_rows(work, &made);
				rows.extend(made);
				Some(id)
			}
			None => None,
		};
		let mut planned = self.planned(work, book, account, category, staged, payee, n)?;
		if let Some((toward, today)) = toward {
			bill_offers::put_toward(work, toward, &mut planned, today)?;
		}
		apply_rows(work, &planned.rows);
		rows.extend(planned.rows);
		let link = Row::ImportSource(ImportSourceRow {
			transaction: planned.id.clone(),
			value: Some(source),
		});
		apply_rows(work, std::slice::from_ref(&link));
		rows.push(link);
		Ok(planned.id)
	}
}

impl Command for TransactionImport {
	fn plan(&self, data: &BudgetData) -> Result<Vec<Row>, CoreError> {
		let shown = preview(
			data,
			Source {
				bytes: &self.bytes,
				file_name: &self.file_name,
			},
			&self.account,
			self.statement,
			&self.options,
			self.today,
		)?;
		if let Some(mismatch) = &shown.review.currency_mismatch
			&& !self.confirm_currency
		{
			return Err(CoreError::Invalid(format!(
				"This file is in {} and this budget is in {}. Confirm that the amounts are imported as written, without conversion.",
				mismatch.file, mismatch.budget
			)));
		}
		let staged = shown.staged()?;
		let actions = pick_actions(&[&shown.review], &self.choices)?
			.into_iter()
			.next()
			.unwrap_or_default();
		check_answers(&[&shown.review], &self.choices)?;
		let writer = Writer {
			mark_cleared: self.mark_cleared,
			now_ms: self.now_ms,
		};
		let provider = shown.plan.provider;
		let source_of = |row: &StagedTransaction, fingerprint: &str| ImportSource {
			provider: ProviderId::as_str(provider).to_owned(),
			account: self.account.clone(),
			external_id: row.external_id.clone(),
			fingerprint: Some(fingerprint.to_owned()),
			batch: self.batch.clone(),
		};

		let book = RuleBook::new(data);
		let mut work = data.clone();
		let mut rows = Vec::new();
		let mut added = 0usize;
		let toward = bill_offers::chosen(&shown.offers, &self.choices)?;
		let mut closing = bill_offers::Closing::new(&toward);
		let mut picked = Vec::new();
		for (reviewed, action) in shown.review.rows.iter().zip(&actions) {
			picked.push((reviewed, action, added));
			added += usize::from(reviewed.status.adds(*action));
		}
		// What the person put toward a bill goes ahead of the rows its rule
		// links, oldest first, so each loan payment sees the ones before it.
		picked.sort_by_key(|(reviewed, ..)| {
			let row = staged.transactions.get(reviewed.index);
			match toward.contains_key(&reviewed.index) {
				true => (false, row.map(|row| row.date)),
				false => (true, None),
			}
		});
		self.cancel.expect(picked.len() as u64 * 2);
		for (reviewed, action, at) in picked {
			self.cancel.advance(1)?;
			let Some(row) = staged.transactions.get(reviewed.index) else {
				return Err(CoreError::Invalid(CHANGED.to_owned()));
			};
			let source = source_of(row, &reviewed.fingerprint);
			match (action, &reviewed.status) {
				(RowAction::Add, _) => {
					let paying = toward
						.get(&reviewed.index)
						.map(|chosen| closing.next(chosen));
					writer.add(
						&mut work,
						&book,
						&self.account,
						None,
						row,
						source,
						at,
						paying.as_ref().map(|chosen| (chosen, self.today)),
						&mut rows,
					)?;
				}
				(RowAction::Attach, RowStatus::Matched { existing, .. }) => {
					writer.attach(&mut work, existing, row, source, &mut rows)?;
				}
				(RowAction::AsInterest, RowStatus::Interest(found)) => {
					let place = (&self.account, None, at);
					interest::as_interest(
						&writer, &mut work, &book, place, found, row, source, &mut rows,
					)?;
				}
				(RowAction::Attach, RowStatus::Interest(found)) => {
					interest::link(
						&writer,
						&mut work,
						&self.account,
						found,
						row,
						source,
						&mut rows,
					)?;
				}
				_ => {}
			}
		}
		if let Some((on, value)) = self.value {
			if shown.value.is_none() {
				return Err(CoreError::Invalid(CHANGED.to_owned()));
			}
			rows.extend(set_statement_value(
				&work,
				&self.account,
				on,
				value,
				self.today,
				self.now_ms as i64,
			)?);
		}
		if rows.is_empty() {
			return Err(CoreError::Invalid(
				"Nothing is selected to import.".to_owned(),
			));
		}
		Ok(rows)
	}

	fn snapshot_first(&self) -> Option<SnapshotReason> {
		Some(SnapshotReason::Import)
	}

	fn undo_name(&self, _: &BudgetData) -> Option<UndoName> {
		Some(UndoName::ImportTransactions)
	}

	fn cancel(&self) -> Option<&CancelToken> {
		Some(&self.cancel)
	}
}
