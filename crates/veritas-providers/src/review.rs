//! Dedupe and review of one statement against the budget (D86 section 3,
//! docs/finance/import-export.md IMP-3 to IMP-9): what in a file is new,
//! already here, held back, or looks like a row typed by hand or brought in by
//! another file, and the loss list for the statement. A read only. Nothing is matched without the user's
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

/// Where a matched row came from, and for an imported one whether the file's
/// own dates cover it (IMP-6.4).
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MatchedFrom {
	Entered,
	Imported { in_file_dates: bool },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum RowStatus {
	New,
	Duplicate(DuplicateKind),
	/// The same account and amount as a row already here, within the window.
	/// `others` counts the other rows that also fit.
	Matched {
		existing: TransactionId,
		from: MatchedFrom,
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
	/// Link the file row to the matching row and change nothing else
	/// about it (IMP-6.5).
	Attach,
	/// The row is the period's interest, at the bank's amount and date.
	AsInterest,
}

impl RowStatus {
	/// A row that is added unless the person says otherwise. A match to an
	/// imported row outside the file's dates is one (IMP-6.4).
	pub fn is_new(&self) -> bool {
		matches!(
			self,
			RowStatus::New
				| RowStatus::Matched {
					from: MatchedFrom::Imported {
						in_file_dates: false
					},
					..
				}
		)
	}

	pub fn default_action(&self) -> RowAction {
		match self {
			status if status.is_new() => RowAction::Add,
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
	let mut part = Part::new(ctx, plan, account);
	assign_matches(ctx, std::slice::from_mut(&mut part));
	part.finish(ctx, plan)
}

/// The reviews of several of a file's accounts that go into one account, in the
/// same order. They share its rows, so none is offered twice (IMP-6.4).
pub fn review_together(
	ctx: &ReviewContext<'_>,
	plan: &StagedTransactions,
	accounts: &[usize],
) -> Vec<Review> {
	let mut parts: Vec<Part<'_>> = accounts
		.iter()
		.map(|account| Part::new(ctx, plan, *account))
		.collect();
	assign_matches(ctx, &mut parts);
	parts
		.into_iter()
		.map(|part| part.finish(ctx, plan))
		.collect()
}

struct Judged<'a> {
	/// The row's index in the plan's transactions.
	index: usize,
	row: &'a StagedTransaction,
	fingerprint: String,
	/// Differing rows of the file have this row's id too (IMP-6.2).
	shares_id: bool,
	status: Option<RowStatus>,
}

/// One of the file's accounts under review.
struct Part<'a> {
	account: usize,
	rows: Vec<Judged<'a>>,
	starting_balance_date: Option<CivilDate>,
}

/// Actual keeps the FITID of an OFX file as its own bank id.
fn is_same_bank_file(source: &ImportSource, provider: ProviderId) -> bool {
	source.provider == provider.as_str()
		|| (source.provider == ImportSource::ACTUAL && provider == ProviderId::OFX)
}

impl<'a> Part<'a> {
	/// Everything about the rows but their matches.
	fn new(ctx: &ReviewContext<'_>, plan: &'a StagedTransactions, account: usize) -> Self {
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
			if is_same_bank_file(source, ctx.provider)
				&& let Some(id) = &source.external_id
			{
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
						(other.date, other.amount, &other.payee)
							!= (row.date, row.amount, &row.payee)
					})
				})
		};

		let mut in_file_ids: HashSet<&str> = HashSet::new();
		let mut occurrences: HashMap<(CivilDate, i64, String), usize> = HashMap::new();
		let mut judged = Vec::with_capacity(rows.len());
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
			judged.push(Judged {
				index,
				row,
				fingerprint: print,
				shares_id: shared,
				status: decided,
			});
		}
		Part {
			account,
			rows: judged,
			starting_balance_date,
		}
	}

	/// The first and last dates of everything the file could read for it.
	fn dates(&self) -> Option<(CivilDate, CivilDate)> {
		let dates = || self.rows.iter().map(|judged| judged.row.date);
		dates().min().zip(dates().max())
	}

	fn finish(self, ctx: &ReviewContext<'_>, plan: &StagedTransactions) -> Review {
		let statement = plan.accounts.get(self.account);
		let rows: Vec<(usize, &StagedTransaction)> = self
			.rows
			.iter()
			.map(|judged| (judged.index, judged.row))
			.collect();
		let out: Vec<ReviewRow> = self
			.rows
			.into_iter()
			.map(|judged| ReviewRow {
				index: judged.index,
				fingerprint: judged.fingerprint,
				status: judged.status.unwrap_or(RowStatus::New),
			})
			.collect();
		let losses = losses(
			ctx,
			plan,
			self.account,
			&rows,
			&out,
			self.starting_balance_date,
		);
		let budget_currency = ctx.data.format.currency_code.as_deref();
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
			starting_balance_date: self.starting_balance_date,
		}
	}
}

/// The rows of one amount on one date that a file row could be.
struct Day {
	date: CivilDate,
	entries: Vec<Candidate>,
	entered: Lanes,
	imported: Lanes,
	/// Imported rows with an id from this file's own kind of source, for this
	/// account. Two ids from one bank account are two transactions, so only a
	/// row without one fits.
	same_bank: Lanes,
}

struct Candidate {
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
	fn first_free(&mut self, entries: &[Candidate]) -> Option<usize> {
		while let Some(&index) = self.members.get(self.next) {
			if entries.get(index).is_some_and(|entry| !entry.taken) {
				return Some(index);
			}
			self.next += 1;
		}
		None
	}
}

#[derive(Default)]
struct Lanes {
	any: Lane,
	/// The entries whose payee is not empty, by normalized payee.
	by_payee: HashMap<String, Lane>,
}

impl Lanes {
	fn add(&mut self, index: usize, payee: String) {
		self.any.members.push(index);
		if !payee.is_empty() {
			self.by_payee.entry(payee).or_default().members.push(index);
		}
	}

	fn len(&self) -> usize {
		self.any.members.len()
	}

	/// The lowest id with the same payee, else the lowest id.
	fn best_for(&mut self, payee: &str, entries: &[Candidate]) -> Option<Best> {
		let same = self
			.by_payee
			.get_mut(payee)
			.and_then(|lane| lane.first_free(entries));
		let entry = same.or_else(|| self.any.first_free(entries))?;
		Some(Best {
			imported: false,
			other_payee: same.is_none(),
			entry,
		})
	}
}

/// What a file row would take on one date. Of two, the lesser is the better.
#[derive(Clone, Copy, PartialEq, Eq, PartialOrd, Ord)]
struct Best {
	imported: bool,
	other_payee: bool,
	entry: usize,
}

/// IMP-6.4: what a match leaves out by default is paired first, so a row
/// outside the file's dates never takes a file row from one the person typed.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Pass {
	LeftOut,
	Added,
}

impl Day {
	fn fits(&self, window: &Window) -> usize {
		let same_bank = if window.has_own_id {
			0
		} else {
			self.same_bank.len()
		};
		self.entered.len() + self.imported.len() + same_bank
	}

	fn best_for(&mut self, window: &Window, pass: Pass) -> Option<Best> {
		let payee = window.payee.as_str();
		if pass == Pass::LeftOut
			&& let Some(entered) = self.entered.best_for(payee, &self.entries)
		{
			return Some(entered);
		}
		if window.covers(self.date) != (pass == Pass::LeftOut) {
			return None;
		}
		let imported = self.imported.best_for(payee, &self.entries);
		let same_bank = if window.has_own_id {
			None
		} else {
			self.same_bank.best_for(payee, &self.entries)
		};
		let best = imported.into_iter().chain(same_bank).min()?;
		Some(Best {
			imported: true,
			..best
		})
	}
}

/// A staged row, and the dates of one amount that are within the window of it.
struct Window {
	part: usize,
	position: usize,
	index: usize,
	amount: i64,
	date: CivilDate,
	payee: String,
	has_own_id: bool,
	file_dates: (CivilDate, CivilDate),
	first: usize,
	end: usize,
	fits: usize,
}

impl Window {
	fn covers(&self, date: CivilDate) -> bool {
		(self.file_dates.0..=self.file_dates.1).contains(&date)
	}
}

/// IMP-6.3: the rows of the account that a row of the file could be, by amount
/// and then by date.
fn candidates(ctx: &ReviewContext<'_>, parts: &[Part<'_>]) -> BTreeMap<i64, Vec<Day>> {
	let data = ctx.data;
	let mut claimed_ids: HashSet<&str> = HashSet::new();
	let mut claimed_prints: HashSet<&str> = HashSet::new();
	for judged in parts.iter().flat_map(|part| &part.rows) {
		match judged.status {
			Some(RowStatus::Duplicate(DuplicateKind::ExternalId)) => {
				claimed_ids.extend(judged.row.external_id.as_deref());
			}
			Some(RowStatus::Duplicate(DuplicateKind::Fingerprint)) => {
				claimed_prints.insert(&judged.fingerprint);
			}
			_ => {}
		}
	}
	let is_claimed = |source: &ImportSource| {
		let holds = |claimed: &HashSet<&str>, own: &Option<String>| {
			own.as_deref().is_some_and(|own| claimed.contains(own))
		};
		&source.account == ctx.target
			&& (holds(&claimed_prints, &source.fingerprint)
				|| (is_same_bank_file(source, ctx.provider)
					&& holds(&claimed_ids, &source.external_id)))
	};

	let mut found: Vec<(i64, CivilDate, TransactionId, String)> = Vec::new();
	for row in data.transactions.values() {
		let adjustment = data
			.transaction_meta
			.get(&row.id)
			.is_some_and(|meta| meta.adjustment);
		if row.tombstone
			|| &row.account != ctx.target
			|| matches!(row.split, SplitRole::Child { .. })
			|| row.starting_balance
			|| adjustment
			|| data.import_sources.get(&row.id).is_some_and(is_claimed)
			|| data.value_updates.contains_key(&row.id)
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
		found.push((row.amount.minor(), row.date, row.id.clone(), payee));
	}
	found.sort();

	let mut by_amount: BTreeMap<i64, Vec<Day>> = BTreeMap::new();
	for (amount, date, id, payee) in found {
		let days = by_amount.entry(amount).or_default();
		if days.last().is_none_or(|day| day.date != date) {
			days.push(Day {
				date,
				entries: Vec::new(),
				entered: Lanes::default(),
				imported: Lanes::default(),
				same_bank: Lanes::default(),
			});
		}
		let Some(day) = days.last_mut() else {
			continue;
		};
		let lanes = match data.imported_from(&id) {
			None => &mut day.entered,
			Some(source)
				if source.external_id.is_some()
					&& source.provider == ctx.provider.as_str()
					&& &source.account == ctx.target =>
			{
				&mut day.same_bank
			}
			Some(_) => &mut day.imported,
		};
		lanes.add(day.entries.len(), payee);
		day.entries.push(Candidate { id, taken: false });
	}
	by_amount
}

fn days_apart(a: CivilDate, b: CivilDate) -> i64 {
	a.naive().signed_duration_since(b.naive()).num_days()
}

/// The undecided rows that some candidate fits, in file order.
fn windows(by_amount: &BTreeMap<i64, Vec<Day>>, parts: &[Part<'_>]) -> Vec<Window> {
	let mut out = Vec::new();
	for (at, part) in parts.iter().enumerate() {
		let Some(file_dates) = part.dates() else {
			continue;
		};
		for (position, judged) in part.rows.iter().enumerate() {
			let row = judged.row;
			let amount = row.amount.minor();
			let Some(days) = by_amount.get(&amount).filter(|_| judged.status.is_none()) else {
				continue;
			};
			let first =
				days.partition_point(|day| days_apart(day.date, row.date) < -MATCH_WINDOW_DAYS);
			let end = first
				+ days
					.get(first..)
					.unwrap_or_default()
					.partition_point(|day| days_apart(day.date, row.date) <= MATCH_WINDOW_DAYS);
			let mut window = Window {
				part: at,
				position,
				index: judged.index,
				amount,
				date: row.date,
				payee: normalize_payee(row.payee.as_deref().unwrap_or_default()),
				has_own_id: row.external_id.is_some() && !judged.shares_id,
				file_dates,
				first,
				end,
				fits: 0,
			};
			let near = days.get(first..end).unwrap_or_default();
			window.fits = near.iter().map(|day| day.fits(&window)).sum();
			if window.fits > 0 {
				out.push(window);
			}
		}
	}
	out.sort_by_key(|window| window.index);
	out
}

/// IMP-6.4: file rows and candidates are paired one to one, nearest date first.
/// Pairs are taken in order of distance, then file order, then an entered row
/// before an imported one, then same payee, then id, which is done by day and
/// not by listing every pair, so a file of identical rows against many
/// identical ones stays linear.
fn assign_matches(ctx: &ReviewContext<'_>, parts: &mut [Part<'_>]) {
	let mut by_amount = candidates(ctx, parts);
	let windows = windows(&by_amount, parts);
	for pass in [Pass::LeftOut, Pass::Added] {
		for distance in 0..=MATCH_WINDOW_DAYS {
			for window in &windows {
				let Some(judged) = parts
					.get_mut(window.part)
					.and_then(|part| part.rows.get_mut(window.position))
					.filter(|judged| judged.status.is_none())
				else {
					continue;
				};
				let Some(days) = by_amount
					.get_mut(&window.amount)
					.and_then(|days| days.get_mut(window.first..window.end))
				else {
					continue;
				};
				let best = days
					.iter_mut()
					.filter(|day| days_apart(day.date, window.date).abs() == distance)
					.filter_map(|day| {
						let best = day.best_for(window, pass)?;
						Some((best, &mut day.entries))
					})
					.min_by(|(a, a_entries), (b, b_entries)| {
						let rank = |best: &Best, entries: &[Candidate]| {
							let id = entries.get(best.entry).map(|entry| entry.id.clone());
							(best.imported, best.other_payee, id)
						};
						rank(a, a_entries).cmp(&rank(b, b_entries))
					});
				let Some((best, entries)) = best else {
					continue;
				};
				let Some(entry) = entries.get_mut(best.entry) else {
					continue;
				};
				entry.taken = true;
				judged.status = Some(RowStatus::Matched {
					existing: entry.id.clone(),
					from: if best.imported {
						MatchedFrom::Imported {
							in_file_dates: pass == Pass::LeftOut,
						}
					} else {
						MatchedFrom::Entered
					},
					others: window.fits - 1,
				});
			}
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
			"{} marked as {} in the file. {} in as {}. To link a pair, select both and choose Mark as Move Money.",
			plural(transfers, "row is", "rows are"),
			if transfers == 1 {
				"a transfer"
			} else {
				"transfers"
			},
			if transfers == 1 {
				"It comes"
			} else {
				"They come"
			},
			if transfers == 1 {
				"an ordinary transaction"
			} else {
				"ordinary transactions"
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
