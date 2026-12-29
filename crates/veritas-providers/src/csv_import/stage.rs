//! From an analysis to the staged rows and the loss lines the file alone
//! decides (CSV-12). Lines that depend on the user's account and category
//! choices are built in the session, from the functions in `loss.rs`.

use veritas_domain::Money;

use super::analyze::{Analysis, ParsedRow, RefusalKind};
use super::date::DateFormat;
use super::loss;
use crate::ProviderId;
use crate::plan::{
	CsvRowMeta, ImportPlan, Loss, MAX_REJECTED_SAMPLE, PlanContent, RejectedRow, StagedAccount,
	StagedAccountKind, StagedTransaction, StagedTransactions,
};

fn staged_row(
	row: &ParsedRow,
	account: usize,
	assigned: &dyn Fn(&str) -> bool,
) -> StagedTransaction {
	let hint = row
		.category
		.as_deref()
		.filter(|text| !assigned(text))
		.map(str::to_owned);
	StagedTransaction {
		account,
		external_id: row.id.clone(),
		date: row.date,
		amount: Money::from_minor(row.amount),
		payee: row.payee.clone(),
		memo: row.notes.clone(),
		check_number: None,
		category_hint: hint,
		transfer_hint: None,
		splits: Vec::new(),
		split_mismatch: false,
		type_mismatch: false,
		other_type: false,
		interest: false,
		extra_fields: false,
		original_currency: false,
		correction: None,
		csv: Some(CsvRowMeta {
			number: row.number,
			imported_payee: row.imported_payee.clone(),
			source_category: row.category.clone(),
			parent_category: row.parent_category.clone(),
			excluded: row.excluded,
			recurring: row.recurring,
			marked_transfer: row.marked_transfer,
			starting_balance: row.starting_balance,
			split_part: row.split_part,
			owner: row.owner,
			tags_changed: row.tags_changed,
			tags_dropped: row.tags_dropped,
		}),
	}
}

/// The readable rows as staged rows. `assigned` says whether the user mapped a
/// source category to a category, so that only the rows left uncategorized
/// keep their text as a hint (L3).
pub fn stage(
	analysis: &Analysis,
	file_name: &str,
	assigned: &dyn Fn(&str) -> bool,
) -> StagedTransactions {
	let accounts: Vec<StagedAccount> = if analysis.has_accounts {
		analysis
			.accounts
			.iter()
			.map(|source| {
				let mut account = StagedAccount::new(source.label(), StagedAccountKind::Bank);
				account.declared_name = Some(source.name.clone());
				account
			})
			.collect()
	} else {
		let mut account = StagedAccount::new(file_name.to_owned(), StagedAccountKind::Bank);
		account.ledger_balance = analysis.balance().offered;
		account.value = analysis.value.clone();
		vec![account]
	};
	StagedTransactions {
		accounts,
		transactions: analysis
			.rows()
			.map(|row| staged_row(row, row.account.unwrap_or(0), assigned))
			.collect(),
	}
}

/// What the file alone says is lost or changed, in the order of CSV-12.
pub fn file_losses(
	analysis: &Analysis,
	format: Option<DateFormat>,
	tagged_excluded: bool,
	money: &dyn Fn(i64) -> String,
) -> Vec<Loss> {
	let mut out = Vec::new();
	let mut push = |line: Loss| {
		if line.count > 0 {
			out.push(line);
		}
	};
	let unreadable = analysis.refusals().count();
	push(loss::unreadable(unreadable));
	let count_of = |kind| analysis.refusals().filter(|r| r.kind == kind).count();
	if let Some(format) = format {
		push(loss::date_format_mismatch(
			count_of(RefusalKind::DateFormat),
			format.label(),
		));
	}
	push(loss::choose_decimal_mark(count_of(
		RefusalKind::AmountTwoWays,
	)));
	push(loss::pending(analysis.pending()));
	push(loss::tags_changed(analysis.tag_changed));
	push(loss::tags_dropped(analysis.tag_dropped));
	let mut unmapped = analysis.unmapped_columns.clone();
	unmapped.dedup();
	push(loss::columns_not_imported(&unmapped));
	let balance = analysis.balance();
	if balance.disagreeing > 0 {
		push(loss::balance_disagrees(balance.disagreeing));
	}
	let excluded: Vec<&ParsedRow> = analysis.rows().filter(|row| row.excluded).collect();
	let going_out: i64 = excluded
		.iter()
		.map(|row| row.amount)
		.filter(|a| *a < 0)
		.sum();
	push(loss::excluded(
		excluded.len(),
		(going_out < 0).then(|| money(-going_out)).as_deref(),
		tagged_excluded,
	));
	push(loss::recurring(
		analysis.rows().filter(|row| row.recurring).count(),
	));
	push(loss::owner(analysis.rows().filter(|row| row.owner).count()));
	push(loss::marked_transfers(
		analysis.rows().filter(|row| row.marked_transfer).count(),
	));
	push(loss::starting_balance_rows(
		analysis.rows().filter(|row| row.starting_balance).count(),
	));
	push(loss::split_part_rows(
		analysis.rows().filter(|row| row.split_part).count(),
	));
	out
}

pub fn rejected(analysis: &Analysis) -> Vec<RejectedRow> {
	analysis
		.refusals()
		.take(MAX_REJECTED_SAMPLE)
		.map(|refusal| RejectedRow {
			account: 0,
			position: format!("row {}", refusal.number),
			reason: refusal.reason.clone(),
		})
		.collect()
}

/// The plan of a file under a confirmed mapping.
pub fn plan(
	analysis: &Analysis,
	provider: ProviderId,
	file_name: &str,
	format: Option<DateFormat>,
	tagged_excluded: bool,
	money: &dyn Fn(i64) -> String,
	assigned: &dyn Fn(&str) -> bool,
) -> ImportPlan {
	ImportPlan {
		provider,
		content: PlanContent::Transactions(stage(analysis, file_name, assigned)),
		losses: file_losses(analysis, format, tagged_excluded, money),
		open: Vec::new(),
		rejected: rejected(analysis),
	}
}
