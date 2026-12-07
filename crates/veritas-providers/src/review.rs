//! Dedupe and review of one statement against the budget (D86 section 3,
//! docs/finance/import-export.md IMP-3 to IMP-9): what in a file is new,
//! already here, held back, or looks like a row typed by hand, and the loss
//! list for the statement. A read only. Nothing is matched without the user's
//! click.

use std::collections::{BTreeMap, HashMap, HashSet};

use veritas_domain::{AccountId, BudgetData, CivilDate, SplitRole, TransactionId};

use crate::plan::{CorrectionAction, plural};
use crate::{
	LedgerBalance, Loss, LossKind, ProviderId, StagedAccount, StagedTransaction, StagedTransactions,
};

/// How far apart, in days, a typed row and a file row may be and still match.
const MATCH_WINDOW_DAYS: i64 = 4;

pub fn match_window_days() -> i64 {
	MATCH_WINDOW_DAYS
}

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
}

/// What happens to a file row when the plan is applied.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RowAction {
	Add,
	Skip,
	/// Link the file row to the matching entered row and change nothing else
	/// about it (IMP-6.5).
	Attach,
}

impl RowStatus {
	pub fn default_action(&self) -> RowAction {
		match self {
			RowStatus::New => RowAction::Add,
			_ => RowAction::Skip,
		}
	}

	pub fn allows(&self, action: RowAction) -> bool {
		matches!(
			(self, action),
			(_, RowAction::Skip)
				| (RowStatus::New | RowStatus::HeldBack(_), RowAction::Add)
				| (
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

struct Candidate {
	date: CivilDate,
	id: TransactionId,
	payee: String,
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
		if source.provider == ctx.provider.as_str()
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

	assign_matches(data, target, &rows, &mut statuses);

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

/// IMP-6.3, IMP-6.4: candidates are live rows the user entered with the same
/// amount within the window, paired one to one, nearest date first.
fn assign_matches(
	data: &BudgetData,
	target: &AccountId,
	rows: &[(usize, &StagedTransaction)],
	statuses: &mut [(usize, String, Option<RowStatus>)],
) {
	let mut by_amount: BTreeMap<i64, Vec<Candidate>> = BTreeMap::new();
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
			|| data.import_sources.contains_key(&row.id)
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
		by_amount
			.entry(row.amount.minor())
			.or_default()
			.push(Candidate {
				date: row.date,
				id: row.id.clone(),
				payee,
			});
	}
	for candidates in by_amount.values_mut() {
		candidates.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
	}
	struct Pair {
		position: usize,
		candidate: usize,
		distance: i64,
		same_payee: bool,
	}
	let mut pairs: Vec<Pair> = Vec::new();
	let mut fits: HashMap<usize, usize> = HashMap::new();
	for (position, (_, row)) in rows.iter().enumerate() {
		if statuses.get(position).is_none_or(|(_, _, s)| s.is_some()) {
			continue;
		}
		let Some(candidates) = by_amount.get(&row.amount.minor()) else {
			continue;
		};
		let payee = normalize_payee(row.payee.as_deref().unwrap_or_default());
		let offset = |entered: &Candidate| {
			entered
				.date
				.naive()
				.signed_duration_since(row.date.naive())
				.num_days()
		};
		let first = candidates.partition_point(|entered| offset(entered) < -MATCH_WINDOW_DAYS);
		for (candidate, entered) in candidates.iter().enumerate().skip(first) {
			let distance = offset(entered).abs();
			if distance > MATCH_WINDOW_DAYS {
				break;
			}
			*fits.entry(position).or_insert(0) += 1;
			pairs.push(Pair {
				position,
				candidate,
				distance,
				same_payee: !payee.is_empty() && entered.payee == payee,
			});
		}
	}
	pairs.sort_by(|a, b| {
		let id = |p: &Pair| {
			rows.get(p.position).and_then(|(_, row)| {
				by_amount
					.get(&row.amount.minor())
					.and_then(|c| c.get(p.candidate))
					.map(|c| c.id.clone())
			})
		};
		a.distance
			.cmp(&b.distance)
			.then(a.position.cmp(&b.position))
			.then(b.same_payee.cmp(&a.same_payee))
			.then_with(|| id(a).cmp(&id(b)))
	});
	let mut taken: HashSet<(i64, usize)> = HashSet::new();
	let mut done: HashSet<usize> = HashSet::new();
	for pair in pairs {
		let Some((_, row)) = rows.get(pair.position) else {
			continue;
		};
		let key = (row.amount.minor(), pair.candidate);
		if done.contains(&pair.position) || taken.contains(&key) {
			continue;
		}
		let Some(entered) = by_amount
			.get(&row.amount.minor())
			.and_then(|c| c.get(pair.candidate))
		else {
			continue;
		};
		taken.insert(key);
		done.insert(pair.position);
		let others = fits.get(&pair.position).copied().unwrap_or(1) - 1;
		if let Some(slot) = statuses.get_mut(pair.position) {
			slot.2 = Some(RowStatus::Matched {
				existing: entered.id.clone(),
				others,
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
				"{} dated before this account's starting balance on {date}. The starting balance may already include {}. {} not selected.",
				plural(before_start, "row is", "rows are"),
				if before_start == 1 { "it" } else { "them" },
				if before_start == 1 { "It's" } else { "They're" }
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
			"{} bank fields (merchant codes, payee addresses) that Veritas doesn't keep.",
			plural(extra, "row has", "rows have")
		),
	);
	out
}
