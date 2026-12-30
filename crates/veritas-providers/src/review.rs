//! Dedupe and review of one statement against the budget (D86 section 3,
//! docs/finance/import-export.md IMP-3 to IMP-9): what in a file is new,
//! already here, held back, or looks like a row typed by hand, and the loss
//! list for the statement. A read only. Nothing is matched without the user's
//! click.

use std::collections::{BTreeMap, HashMap, HashSet};

use veritas_domain::{
	AccountId, BudgetData, CivilDate, HeldDays, ImportSource, MATCH_WINDOW_DAYS, Money, SplitRole,
	TransactionId, UnpaidFigureId,
};

use crate::plan::{CorrectionAction, plural};
use crate::{
	LedgerBalance, Loss, LossKind, ProviderId, StagedAccount, StagedTransaction, StagedTransactions,
};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DuplicateKind {
	/// This id was imported before into this account.
	ExternalId,
	/// This row's fingerprint was imported before.
	Fingerprint,
	/// The file lists the same row twice.
	RepeatedInFile,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum HoldReason {
	/// A QIF transfer to the account being imported into: an opening balance (IMP-3.5).
	TransferToSameAccount,
	/// Dated before the account's starting balance (IMP-4.3).
	BeforeStartingBalance,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RowStatus {
	New,
	Duplicate(DuplicateKind),
	/// The same account and amount as a row the user entered, within the window.
	/// `others` counts the other entered rows that also fit.
	Matched {
		existing: TransactionId,
		others: usize,
	},
	/// Not selected until the user selects it.
	HeldBack(HoldReason),
	/// A correction record, which never edits an existing row (IMP-7.1).
	CorrectionNotApplied,
	/// The interest of a period Veritas works out (docs/finance/interest.md INT-7).
	Interest(InterestRow),
	/// Interest on a loan that takes it from its payments (INT-7.7).
	InterestInPayments,
}

/// The entry a file row is the interest of, and what it has now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct InterestRow {
	pub start: CivilDate,
	pub end: CivilDate,
	/// The days of a loan its figure is for.
	pub holds: Option<HeldDays>,
	/// The unpaid interest a person typed that it is, instead of a period's.
	pub unpaid: Option<UnpaidFigureId>,
	pub now: InterestFigure,
	/// What we work out for it, signed as its row would be.
	pub ours: Money,
	/// Only the amounts are close, so the person has to say.
	pub asks: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InterestFigure {
	/// No row has it yet.
	Missing,
	Estimate(TransactionId),
	/// The person typed or kept it. `same` when it equals the bank's.
	Own {
		row: TransactionId,
		same: bool,
	},
	/// Reconciled or split, so its amount stays.
	Locked(TransactionId),
	/// A bank's row has it already, or one in this file does, and this is one more.
	Banks(Option<TransactionId>),
}

impl InterestFigure {
	pub fn row(&self) -> Option<&TransactionId> {
		match self {
			InterestFigure::Missing => None,
			InterestFigure::Estimate(row)
			| InterestFigure::Own { row, .. }
			| InterestFigure::Locked(row) => Some(row),
			InterestFigure::Banks(row) => row.as_ref(),
		}
	}
}

/// What happens to a file row when the plan is applied.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RowAction {
	Add,
	Skip,
	/// Link the file row to the matching entered row and change nothing else
	/// about it (IMP-6.5).
	Attach,
	/// The row is the period's interest, at the bank's amount and date.
	AsInterest,
}

impl RowStatus {
	pub fn default_action(&self) -> RowAction {
		match self {
			RowStatus::New => RowAction::Add,
			RowStatus::Interest(row) if !row.asks => match row.now {
				InterestFigure::Missing | InterestFigure::Estimate(_) => RowAction::AsInterest,
				InterestFigure::Own { .. } | InterestFigure::Locked(_) => RowAction::Attach,
				InterestFigure::Banks(_) => RowAction::Add,
			},
			_ => RowAction::Skip,
		}
	}

	/// Whether the person has to choose before the import runs (INT-7.2).
	pub fn asks(&self) -> bool {
		matches!(self, RowStatus::Interest(row) if row.asks)
	}

	/// Whether the action makes a new row.
	pub fn adds(&self, action: RowAction) -> bool {
		let missing = |row: &InterestRow| row.now == InterestFigure::Missing;
		action == RowAction::Add
			|| (action == RowAction::AsInterest
				&& matches!(self, RowStatus::Interest(row) if missing(row)))
	}

	pub fn allows(&self, action: RowAction) -> bool {
		if let RowStatus::Interest(row) = self {
			return match action {
				RowAction::Skip | RowAction::Add => true,
				RowAction::Attach => {
					!matches!(row.now, InterestFigure::Missing | InterestFigure::Banks(_))
				}
				RowAction::AsInterest => !matches!(
					row.now,
					InterestFigure::Locked(_) | InterestFigure::Banks(_)
				),
			};
		}
		matches!(
			(self, action),
			(_, RowAction::Skip)
				| (
					RowStatus::New | RowStatus::HeldBack(_) | RowStatus::InterestInPayments,
					RowAction::Add
				) | (
				RowStatus::Matched { .. },
				RowAction::Add | RowAction::Attach
			)
		)
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ReviewRow {
	/// The row's index in the plan's transactions.
	pub index: usize,
	pub fingerprint: String,
	pub status: RowStatus,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CurrencyMismatch {
	pub file: String,
	pub budget: String,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Review {
	pub rows: Vec<ReviewRow>,
	pub losses: Vec<Loss>,
	pub ledger_balance: Option<LedgerBalance>,
	pub currency_mismatch: Option<CurrencyMismatch>,
	pub starting_balance_date: Option<CivilDate>,
}

#[derive(Clone, Copy)]
pub struct ReviewContext<'a> {
	pub data: &'a BudgetData,
	pub target: &'a AccountId,
	pub provider: ProviderId,
	pub today: CivilDate,
}

/// Lowercase, one space between words, no `|`.
pub fn normalize_payee(payee: &str) -> String {
	payee
		.replace('|', " ")
		.to_lowercase()
		.split_whitespace()
		.collect::<Vec<_>>()
		.join(" ")
}

/// `account, date, amount, normalized payee, n`, where `n` is the row's place
/// among identical rows in its file.
pub fn fingerprint(
	account: &AccountId,
	date: CivilDate,
	minor: i64,
	payee: &str,
	n: usize,
) -> String {
	format!("v1|{account}|{date}|{minor}|{}|{n}", normalize_payee(payee))
}

pub fn review(ctx: &ReviewContext<'_>, plan: &StagedTransactions, account: usize) -> Review {
	let data = ctx.data;
	let target = ctx.target;
	let statement: Option<&StagedAccount> = plan.accounts.get(account);
	let rows: Vec<(usize, &StagedTransaction)> = plan.rows_of(account).collect();

	let mut seen_ids: HashSet<&str> = HashSet::new();
	let mut seen_fingerprints: HashSet<&str> = HashSet::new();
	for source in data
		.import_sources
		.values()
		.filter(|s| &s.account == target)
	{
		// Actual keeps the FITID of an OFX file as its own bank id.
		let is_same_bank_file = source.provider == ctx.provider.as_str()
			|| (source.provider == ImportSource::ACTUAL && ctx.provider == ProviderId::OFX);
		if is_same_bank_file && let Some(id) = &source.external_id {
			seen_ids.insert(id);
		}
		if let Some(fingerprint) = &source.fingerprint {
			seen_fingerprints.insert(fingerprint);
		}
	}

	let own_names: Vec<String> = data
		.accounts
		.get(target)
		.map(|a| normalize_payee(&a.name))
		.into_iter()
		.chain(
			statement
				.and_then(|s| s.declared_name.as_deref())
				.map(normalize_payee),
		)
		.filter(|name| !name.is_empty())
		.collect();
	let file_ids: HashSet<&str> = rows
		.iter()
		.filter_map(|(_, row)| row.external_id.as_deref())
		.collect();
	let starting_balance_date = data
		.transactions
		.values()
		.filter(|t| !t.tombstone && t.starting_balance && &t.account == target)
		.filter(|t| !data.value_updates.contains_key(&t.id))
		.map(|t| t.date)
		.min();

	let mut by_id: HashMap<&str, Vec<&StagedTransaction>> = HashMap::new();
	for (_, row) in &rows {
		if let Some(id) = row.external_id.as_deref() {
			by_id.entry(id).or_default().push(row);
		}
	}
	let shares_id_with_different_row = |row: &StagedTransaction| {
		row.external_id
			.as_deref()
			.and_then(|id| by_id.get(id))
			.is_some_and(|group| {
				group.iter().any(|other| {
					(other.date, other.amount, &other.payee) != (row.date, row.amount, &row.payee)
				})
			})
	};

	let mut in_file_ids: HashSet<&str> = HashSet::new();
	let mut occurrences: HashMap<(CivilDate, i64, String), usize> = HashMap::new();
	let mut statuses: Vec<(usize, String, Option<RowStatus>)> = Vec::with_capacity(rows.len());
	for &(index, row) in &rows {
		let payee = normalize_payee(row.payee.as_deref().unwrap_or_default());
		let n = {
			let slot = occurrences
				.entry((row.date, row.amount.minor(), payee.clone()))
				.or_insert(0);
			let n = *slot;
			*slot += 1;
			n
		};
		let print = fingerprint(target, row.date, row.amount.minor(), &payee, n);
		let shared = shares_id_with_different_row(row);
		let id = row.external_id.as_deref();
		let decided = if let Some(correction) = &row.correction {
			let applied_before = seen_ids.contains(correction.target_id.as_str())
				|| file_ids.contains(correction.target_id.as_str());
			(correction.action == CorrectionAction::Delete || applied_before)
				.then_some(RowStatus::CorrectionNotApplied)
		} else {
			None
		};
		let decided = decided.or_else(|| match id {
			Some(id) if !shared && !in_file_ids.insert(id) => {
				Some(RowStatus::Duplicate(DuplicateKind::RepeatedInFile))
			}
			Some(id) if !shared && seen_ids.contains(id) => {
				Some(RowStatus::Duplicate(DuplicateKind::ExternalId))
			}
			Some(id) if shared => {
				in_file_ids.insert(id);
				seen_fingerprints
					.contains(print.as_str())
					.then_some(RowStatus::Duplicate(DuplicateKind::Fingerprint))
			}
			Some(_) => None,
			None => seen_fingerprints
				.contains(print.as_str())
				.then_some(RowStatus::Duplicate(DuplicateKind::Fingerprint)),
		});
		let decided = decided.or_else(|| {
			if row
				.transfer_hint
				.as_deref()
				.is_some_and(|hint| own_names.contains(&normalize_payee(hint)))
			{
				Some(RowStatus::HeldBack(HoldReason::TransferToSameAccount))
			} else if starting_balance_date.is_some_and(|start| row.date < start) {
				Some(RowStatus::HeldBack(HoldReason::BeforeStartingBalance))
			} else {
				None
			}
		});
		statuses.push((index, print, decided));
	}

	let already_here: HashSet<&str> = statuses
		.iter()
		.zip(&rows)
		.filter(|((.., status), _)| {
			*status == Some(RowStatus::Duplicate(DuplicateKind::ExternalId))
		})
		.filter_map(|(_, (_, row))| row.external_id.as_deref())
		.collect();
	assign_matches(data, target, &rows, &already_here, &mut statuses);

	let out: Vec<ReviewRow> = statuses
		.into_iter()
		.map(|(index, fingerprint, status)| ReviewRow {
			index,
			fingerprint,
			status: status.unwrap_or(RowStatus::New),
		})
		.collect();
	let losses = losses(ctx, plan, account, &rows, &out, starting_balance_date);
	let budget_currency = data.format.currency_code.as_deref();
	let currency_mismatch = statement
		.and_then(|s| s.currency.as_deref())
		.zip(budget_currency)
		.filter(|(file, budget)| !file.eq_ignore_ascii_case(budget))
		.map(|(file, budget)| CurrencyMismatch {
			file: file.to_owned(),
			budget: budget.to_owned(),
		});
	Review {
		rows: out,
		losses,
		ledger_balance: statement.and_then(|s| s.ledger_balance),
		currency_mismatch,
		starting_balance_date,
	}
}

/// The typed rows of one amount on one date.
struct Day {
	date: CivilDate,
	entries: Vec<Entered>,
	/// Every entry, in id order.
	any: Lane,
	/// The entries whose payee is not empty, in id order, by normalized payee.
	by_payee: HashMap<String, Lane>,
}

struct Entered {
	id: TransactionId,
	taken: bool,
}

/// Entries in id order, with a cursor past the taken ones so that the next
/// free entry is found in amortized constant time.
#[derive(Default)]
struct Lane {
	members: Vec<usize>,
	next: usize,
}

impl Lane {
	fn first_free(&mut self, entries: &[Entered]) -> Option<usize> {
		while let Some(&index) = self.members.get(self.next) {
			if entries.get(index).is_some_and(|entered| !entered.taken) {
				return Some(index);
			}
			self.next += 1;
		}
		None
	}
}

impl Day {
	/// The entry this staged row would take on this date: the lowest id with
	/// the same payee, else the lowest id.
	fn best_for(&mut self, payee: &str) -> Option<(bool, usize)> {
		let same = self
			.by_payee
			.get_mut(payee)
			.and_then(|lane| lane.first_free(&self.entries));
		match same {
			Some(index) => Some((true, index)),
			None => self
				.any
				.first_free(&self.entries)
				.map(|index| (false, index)),
		}
	}
}

/// A staged row, and the dates of one amount that are within the window of it.
struct Window {
	position: usize,
	amount: i64,
	date: CivilDate,
	payee: String,
	first: usize,
	end: usize,
	fits: usize,
}

/// IMP-6.3, IMP-6.4: candidates are live rows the user entered with the same
/// amount within the window, paired one to one, nearest date first. Pairs are
/// taken in order of distance, then file order, then same payee, then id, which
/// is done by day and not by listing every pair, so a file of identical rows
/// against many identical typed rows stays linear. A row that came from Actual
/// is a candidate until its bank id has accounted for a row of this file, so
/// the next purchase of the same amount isn't offered against it (IMP-6.9).
fn assign_matches(
	data: &BudgetData,
	target: &AccountId,
	rows: &[(usize, &StagedTransaction)],
	already_here: &HashSet<&str>,
	statuses: &mut [(usize, String, Option<RowStatus>)],
) {
	let mut typed: Vec<(i64, CivilDate, TransactionId, String)> = Vec::new();
	for row in data.transactions.values() {
		let adjustment = data
			.transaction_meta
			.get(&row.id)
			.is_some_and(|meta| meta.adjustment);
		if row.tombstone
			|| &row.account != target
			|| matches!(row.split, SplitRole::Child { .. })
			|| row.starting_balance
			|| adjustment
			|| data.import_sources.get(&row.id).is_some_and(|source| {
				source.provider != ImportSource::ACTUAL
					|| source
						.external_id
						.as_deref()
						.is_some_and(|id| already_here.contains(id))
			}) || data.value_updates.contains_key(&row.id)
		{
			continue;
		}
		let payee = row
			.payee
			.as_ref()
			.map(|id| data.resolve_payee(id).unwrap_or(id))
			.and_then(|id| data.payees.get(id))
			.map(|p| normalize_payee(&p.name))
			.unwrap_or_default();
		typed.push((row.amount.minor(), row.date, row.id.clone(), payee));
	}
	typed.sort();
	let mut by_amount: BTreeMap<i64, Vec<Day>> = BTreeMap::new();
	for (amount, date, id, payee) in typed {
		let days = by_amount.entry(amount).or_default();
		if days.last().is_none_or(|day| day.date != date) {
			days.push(Day {
				date,
				entries: Vec::new(),
				any: Lane::default(),
				by_payee: HashMap::new(),
			});
		}
		let Some(day) = days.last_mut() else {
			continue;
		};
		let index = day.entries.len();
		day.entries.push(Entered { id, taken: false });
		day.any.members.push(index);
		if !payee.is_empty() {
			day.by_payee.entry(payee).or_default().members.push(index);
		}
	}

	let days_apart =
		|a: CivilDate, b: CivilDate| a.naive().signed_duration_since(b.naive()).num_days();
	let mut windows: Vec<Window> = Vec::new();
	for (position, (_, row)) in rows.iter().enumerate() {
		if statuses.get(position).is_none_or(|(_, _, s)| s.is_some()) {
			continue;
		}
		let amount = row.amount.minor();
		let Some(days) = by_amount.get(&amount) else {
			continue;
		};
		let first = days.partition_point(|day| days_apart(day.date, row.date) < -MATCH_WINDOW_DAYS);
		let end = first
			+ days
				.get(first..)
				.unwrap_or_default()
				.partition_point(|day| days_apart(day.date, row.date) <= MATCH_WINDOW_DAYS);
		let fits = days
			.get(first..end)
			.unwrap_or_default()
			.iter()
			.map(|day| day.entries.len())
			.sum();
		if fits > 0 {
			windows.push(Window {
				position,
				amount,
				date: row.date,
				payee: normalize_payee(row.payee.as_deref().unwrap_or_default()),
				first,
				end,
				fits,
			});
		}
	}

	for distance in 0..=MATCH_WINDOW_DAYS {
		for window in &windows {
			let Some(slot) = statuses.get_mut(window.position) else {
				continue;
			};
			if slot.2.is_some() {
				continue;
			}
			let Some(days) = by_amount.get_mut(&window.amount) else {
				continue;
			};
			let mut best: Option<(usize, usize, bool)> = None;
			for day_index in window.first..window.end {
				let Some(day) = days.get_mut(day_index) else {
					continue;
				};
				if days_apart(day.date, window.date).abs() != distance {
					continue;
				}
				let Some((same_payee, entry)) = day.best_for(&window.payee) else {
					continue;
				};
				let better = best.is_none_or(|(held_day, held_entry, held_same)| {
					let id_of = |day: usize, entry: usize| {
						days.get(day)
							.and_then(|d| d.entries.get(entry))
							.map(|entered| &entered.id)
					};
					(!same_payee, id_of(day_index, entry))
						< (!held_same, id_of(held_day, held_entry))
				});
				if better {
					best = Some((day_index, entry, same_payee));
				}
			}
			let Some((day_index, entry, _)) = best else {
				continue;
			};
			let Some(entered) = days
				.get_mut(day_index)
				.and_then(|day| day.entries.get_mut(entry))
			else {
				continue;
			};
			entered.taken = true;
			slot.2 = Some(RowStatus::Matched {
				existing: entered.id.clone(),
				others: window.fits - 1,
			});
		}
	}
}

fn losses(
	ctx: &ReviewContext<'_>,
	plan: &StagedTransactions,
	account: usize,
	rows: &[(usize, &StagedTransaction)],
	reviewed: &[ReviewRow],
	starting_balance_date: Option<CivilDate>,
) -> Vec<Loss> {
	let count = |f: &dyn Fn(&StagedTransaction) -> bool| rows.iter().filter(|(_, r)| f(r)).count();
	let status_count =
		|f: &dyn Fn(&RowStatus) -> bool| reviewed.iter().filter(|r| f(&r.status)).count();
	let same_account =
		status_count(&|s| matches!(s, RowStatus::HeldBack(HoldReason::TransferToSameAccount)));
	let mut shared_ids = 0;
	let mut by_id: HashMap<&str, Vec<&StagedTransaction>> = HashMap::new();
	for (_, row) in rows {
		if let Some(id) = row.external_id.as_deref() {
			by_id.entry(id).or_default().push(row);
		}
	}
	for group in by_id.values() {
		let first = group.first();
		if let Some(first) = first
			&& group
				.iter()
				.any(|o| (o.date, o.amount, &o.payee) != (first.date, first.amount, &first.payee))
		{
			shared_ids += group.len();
		}
	}
	let statement = plan.accounts.get(account);
	let before_start =
		status_count(&|s| matches!(s, RowStatus::HeldBack(HoldReason::BeforeStartingBalance)));
	let mut out = Vec::new();
	let mut push = |kind: LossKind, n: usize, message: String| {
		if n > 0 {
			out.push(Loss::new(kind, n, message));
		}
	};
	let unreadable = statement.map_or(0, |s| s.unreadable);
	push(
		LossKind::Unreadable,
		unreadable,
		format!(
			"{} couldn't be read and left out.",
			plural(unreadable, "row", "rows")
		),
	);
	let mismatch = count(&|r| r.type_mismatch);
	push(
		LossKind::TypeDisagreesWithSign,
		mismatch,
		format!(
			"{} a type that doesn't match the sign of the amount. {} with the amount as given.",
			plural(mismatch, "row has", "rows have"),
			if mismatch == 1 {
				"It's imported"
			} else {
				"They're imported"
			}
		),
	);
	let categories = count(&|r| r.category_hint.is_some());
	push(
		LossKind::CategoriesNotImported,
		categories,
		format!(
			"{} had a category in the file that wasn't imported.",
			plural(categories, "row", "rows")
		),
	);
	let transfers = count(&|r| r.transfer_hint.is_some()) - same_account;
	push(
		LossKind::TransfersAsOrdinary,
		transfers,
		format!(
			"{} marked as {} in the file. {} imported as {}. Select both legs and choose Make transfer to link them.",
			plural(transfers, "row is", "rows are"),
			if transfers == 1 {
				"a transfer"
			} else {
				"transfers"
			},
			if transfers == 1 { "It's" } else { "They're" },
			if transfers == 1 {
				"an ordinary row"
			} else {
				"ordinary rows"
			}
		),
	);
	let other_type = count(&|r| r.other_type);
	push(
		LossKind::TransactionTypeNotKept,
		other_type,
		format!(
			"{} a transaction type (such as interest, fee or transfer) that was not kept.",
			plural(other_type, "row had", "rows had")
		),
	);
	push(
		LossKind::SameAccountTransfer,
		same_account,
		format!(
			"{} marked as a transfer to this same account. {} not selected.",
			plural(same_account, "row is", "rows are"),
			if same_account == 1 { "It's" } else { "They're" }
		),
	);
	let split = count(&|r| r.split_mismatch);
	push(
		LossKind::SplitMismatch,
		split,
		format!(
			"{} didn't add up to {} total and {} imported as one row.",
			plural(split, "split row", "split rows"),
			if split == 1 { "its" } else { "their" },
			if split == 1 { "is" } else { "are" }
		),
	);
	if let Some(date) = starting_balance_date {
		push(
			LossKind::BeforeStartingBalance,
			before_start,
			format!(
				"{} dated before this account's starting balance on {date}, which may already include {}, so {} selected.",
				plural(before_start, "row is", "rows are"),
				if before_start == 1 { "it" } else { "them" },
				if before_start == 1 {
					"it isn't"
				} else {
					"they aren't"
				}
			),
		);
	}
	let pending = statement.map_or(0, |s| s.pending);
	push(
		LossKind::PendingLeftOut,
		pending,
		format!(
			"{} left out.",
			plural(
				pending,
				"pending transaction was",
				"pending transactions were"
			)
		),
	);
	let future = count(&|r| r.date > ctx.today);
	push(
		LossKind::FutureDated,
		future,
		format!(
			"{} dated after today.",
			plural(future, "row is", "rows are")
		),
	);
	push(
		LossKind::SharedIds,
		shared_ids,
		format!(
			"{} share an id with another row in this file.",
			plural(shared_ids, "row", "rows")
		),
	);
	let corrections = status_count(&|s| matches!(s, RowStatus::CorrectionNotApplied));
	push(
		LossKind::CorrectionsNotApplied,
		corrections,
		format!(
			"{} not applied.",
			plural(
				corrections,
				"correction record was",
				"correction records were"
			)
		),
	);
	let others = plan.accounts.len().saturating_sub(1);
	push(
		LossKind::OtherStatements,
		others,
		format!(
			"{} in this file {} imported.",
			plural(others, "other statement", "other statements"),
			if others == 1 { "wasn't" } else { "weren't" }
		),
	);
	let currency = count(&|r| r.original_currency);
	push(
		LossKind::OriginalCurrency,
		currency,
		format!(
			"{} an original currency. {} converted.",
			plural(currency, "row carries", "rows carry"),
			if currency == 1 {
				"It wasn't"
			} else {
				"They weren't"
			}
		),
	);
	let extra = count(&|r| r.extra_fields);
	push(
		LossKind::ExtraFields,
		extra,
		format!(
			"{} bank fields (merchant codes, payee addresses) that we don't keep.",
			plural(extra, "row has", "rows have")
		),
	);
	if let Some(value) = statement.and_then(|s| s.value.as_ref()) {
		push(
			LossKind::InsideEntries,
			value.inside,
			format!(
				"{} inside the account {} not imported.",
				plural(value.inside, "entry", "entries"),
				if value.inside == 1 { "was" } else { "were" }
			),
		);
		let moved = value.securities_transfers;
		push(
			LossKind::SecuritiesTransfers,
			moved,
			format!(
				"{} not recorded. The change in value includes {}.",
				plural(
					moved,
					"transfer of securities is",
					"transfers of securities are"
				),
				if moved == 1 { "it" } else { "them" }
			),
		);
		push(
			LossKind::ShortPositions,
			value.shorts,
			format!(
				"{} against the value.",
				plural(
					value.shorts,
					"short position counts",
					"short positions count"
				)
			),
		);
	}
	out
}
