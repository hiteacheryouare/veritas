//! The fixed block an outside AI reads first (docs/finance/snapshot.md
//! SNAP-8). Each line is word for word the spec's, and a test reads the
//! spec's table to keep them so.

use super::AiSnapshotAmounts;
use super::value::Snapshot;

pub(super) const ALWAYS: [(&str, &str); 24] = [
	(
		"C-1",
		"Amounts are in {code}. In accounts, bills, budget activity and transactions, a negative amount is money out and a positive amount is money in.",
	),
	(
		"C-2",
		"In Net profit, Expenses, Debt paydown, Savings and Unreviewed transfers are shown as positive amounts when money went out. Net profit and Net cash flow can be negative. A negative Expenses line means refunds were larger than spending. A negative Savings line means more was withdrawn than saved. A negative Debt paydown line means more was borrowed than paid down.",
	),
	(
		"C-3",
		"A negative account balance is money owed. Liabilities is shown as a positive number. Net worth is Assets minus Liabilities.",
	),
	(
		"C-4",
		"Net worth can change without Net profit changing: asset value updates, interest earned outside the budget, starting balances and reconciliation adjustments are not in Net profit.",
	),
	(
		"C-5",
		"Net profit is Income minus Expenses. Expenses include interest, fees and escrow, and refunds reduce them. Interest added to a loan is in Expenses although no money moved. Debt paydown (loan principal) and Savings are not Expenses and are not spending.",
	),
	(
		"C-6",
		"Net cash flow is Net profit, plus interest added to loans, minus Debt paydown, minus Savings.",
	),
	(
		"C-7",
		"Unreviewed transfers is money moved between a budget account and an account outside the budget with no category, or a transfer whose other side is missing. Positive means money left, negative means money came in. It is not in Net cash flow.",
	),
	(
		"C-8",
		"Moving money between the user's own accounts is not spending. A card purchase is spending on the day it is made, and paying the card bill is moving money.",
	),
	(
		"C-9",
		"Each transaction has a kind: income, expense, internal_transfer, debt_principal, savings_contribution, starting_balance or adjustment. Only income and expense count in Net profit. Use the kind, not the category name, to decide what is spending.",
	),
	(
		"C-10",
		"A split transaction shows its total and its lines. The lines carry the kind. Do not count the total and the lines both.",
	),
	(
		"C-11",
		"A row with leg mirror repeats the other side of a transfer. Do not count it as a second movement.",
	),
	(
		"C-12",
		"The flags needs_review, misfiled, kind_conflict and unpaired mark rows that may be wrong. The flag no_cash marks interest added to a loan and is not a problem. The kind already says how the row is counted.",
	),
	(
		"C-13",
		"Budgeted is what was assigned to the envelope this month. Activity is the money through its category this month, negative when money went out. Available is the envelope balance: carried in plus Budgeted plus Activity.",
	),
	(
		"C-14",
		"A positive Available carries into next month. A negative Available carries only if Rollover is on. Otherwise it is taken from next month's To Budget.",
	),
	(
		"C-15",
		"Activity is not Net profit spending. Debt principal and savings envelopes show activity, and refunds count as positive activity.",
	),
	(
		"C-16",
		"To Budget is money not yet assigned to an envelope. Negative means more was assigned than was available. To Budget = Budget income + From last month + Overspent last month (zero or negative) - Budgeted - Held for next month.",
	),
	(
		"C-17",
		"Budget income is what feeds To Budget, from the first income group only. It can differ from the Income line of Net profit.",
	),
	(
		"C-18",
		"Rows in an income group show Received. It is money in, not spending.",
	),
	(
		"C-19",
		"Goals: Available is the goal envelope's balance this month. A goal marked Reached stays Reached after money is spent from it, shown as Reached → Spent. Suggested monthly is the amount to budget each month to reach the target by the target date.",
	),
	(
		"C-20",
		"Pace uses the median of the last up to 3 complete months of budgeting for the goal. It is an estimate, not a promise.",
	),
	(
		"C-21",
		"Bills, paychecks and scheduled transactions are not in any figure above until they post. A payment to a merchant is spending when it posts. A payment to a credit card or a transfer to savings is moving money. A payment to a loan is interest, escrow and fees (spending) plus principal (not spending). A scheduled deposit is not income until it posts. A bill's direction is out when a budget account pays it, even into the user's own card, loan or savings. It is in when money from outside the budget, or income, reaches a budget account. Anything else is move, such as money drawn back from savings outside the budget. Do not read direction from the amount's sign: a transfer written from the account that receives it has a positive amount, and its transfersTo is the account that pays.",
	),
	(
		"C-22",
		"Missed means dated before today with no payment or deposit recorded. Due means dated today. Upcoming means dated after today. An amount of null varies.",
	),
	(
		"C-23",
		"The current month column in Net profit is incomplete. Do not compare it with a full month.",
	),
	(
		"C-24",
		"Built from the user's own records as of {asOf}. Not audited. Not tax, legal or investment advice.",
	),
];

pub(super) const PERCENT_C1: &str = "Figures are percents, not amounts in {code}. In accounts and budget activity a negative percent is money out or owed and a positive percent is money in. A transaction or bill shows only out or in.";
pub(super) const PERCENT_C22: &str = "Missed means dated before today with no payment or deposit recorded. Due means dated today. Upcoming means dated after today.";
pub(super) const PERCENT: &str = "Amounts are not shown. Each figure is a percent of a base, to one decimal, each on its own, so percents may not add up to 100 and the formulas above hold only approximately. A figure shown as 0.0 may be a small amount. A percent has the sign of its figure. A percent shown as n/a, or left out, has a base of zero or less.";
pub(super) const BASES: &str = "Bases: an account balance is a percent of total assets when positive and of total liabilities when negative. Liabilities and Net worth are a percent of total assets. Each budget month is a percent of that month's Budget income. Each Net profit column is a percent of that column's Income. Goals show progress only. Bills show no amounts. A transaction shows only whether money went out or came in.";
pub(super) const LEFT_OUT: &str = "Left out by the user: {list}. Totals and group figures still include them, so the items shown may not add up to them.";
pub(super) const LEFT_OUT_ROWS: &str = "Transactions in a left-out account or category are not listed. A transfer to a left-out account shows no account name.";
pub(super) const ROUNDING: &str = "Amounts are rounded to the nearest {step} {code}, each on its own, so parts may not add up to totals and the formulas above hold only approximately. A figure shown as 0 may be a small amount.";
pub(super) const LEFT_OUT_LIST: &str = "The user left out the transaction list. No transactions are listed, and that does not mean there were none.";
pub(super) const VALUE_UPDATED: &str = "An account with a value-updated date has a balance equal to the value the user last stated on that date plus the entries since. It is not a live figure.";
pub(super) const VALUE_UPDATE_ROWS: &str = "A row with valueUpdate true is worked out from a value the user stated for an asset account: its change in value, or its starting balance when it is the first value. No cash moved. It cannot be edited or categorized. The user changes the account's value instead.";
pub(super) const INTEREST: &str = "An account with interest shows its rate in percent a year, where apr means the plain interest rate without fees. Balances do not include unpaid or waiting interest estimates. unpaidEstimate is money owed, shown as a positive number.";
pub(super) const ESTIMATE_ROWS: &str = "A row or line with estimate true holds our own estimate of interest and is already counted. The figure from the bank or lender may differ.";
const PAYEES: &str = "Payee names are replaced by Payee 1, Payee 2 and so on. The same payee has the same number throughout this document.";
const NOTES: &str = "Notes and memos are left out.";
const DELETED: &str =
	"Accounts marked deleted are counted in balances. Their transactions are not listed.";

pub(super) fn code(snapshot: &Snapshot) -> String {
	snapshot
		.currency
		.clone()
		.unwrap_or_else(|| "the budget's currency".to_owned())
}

pub(super) fn fill(line: &str, snapshot: &Snapshot) -> String {
	line.replace("{code}", &code(snapshot))
		.replace("{asOf}", &snapshot.as_of)
}

/// X-4's `{list}`, from the counts alone (SNAP-0.8.4).
pub(super) fn left_out_list(accounts: usize, categories: usize) -> String {
	let part = |count: usize, one: &str, many: &str| match count {
		0 => None,
		1 => Some(format!("1 {one}")),
		_ => Some(format!("{count} {many}")),
	};
	[
		part(accounts, "account", "accounts"),
		part(categories, "category", "categories"),
	]
	.into_iter()
	.flatten()
	.collect::<Vec<_>>()
	.join(" and ")
}

/// X-14's condition: a listed account carries `valueUpdatedOn`.
fn lists_value_dates(snapshot: &Snapshot) -> bool {
	snapshot
		.accounts
		.iter()
		.any(|account| account.value_updated_on.is_some())
}

/// X-15's condition: a listed row carries `valueUpdate`.
fn lists_value_updates(snapshot: &Snapshot) -> bool {
	snapshot
		.transactions
		.as_ref()
		.is_some_and(|list| list.rows.iter().any(|row| row.value_update))
}

/// X-16's condition: a listed account carries `interest`.
fn lists_interest(snapshot: &Snapshot) -> bool {
	snapshot
		.accounts
		.iter()
		.any(|account| account.interest.is_some())
}

/// X-17's condition: a listed row or line carries `estimate`.
fn lists_estimates(snapshot: &Snapshot) -> bool {
	snapshot.transactions.as_ref().is_some_and(|list| {
		list.rows
			.iter()
			.any(|row| row.estimate || row.lines.iter().any(|line| line.estimate))
	})
}

pub(super) fn lines(snapshot: &Snapshot) -> Vec<String> {
	let redaction = &snapshot.redaction;
	let percent = redaction.percent();
	let mut lines: Vec<String> = ALWAYS
		.iter()
		.map(|(id, line)| match *id {
			"C-1" if percent => fill(PERCENT_C1, snapshot),
			"C-22" if percent => PERCENT_C22.to_owned(),
			_ => fill(line, snapshot),
		})
		.collect();
	match redaction.amounts {
		AiSnapshotAmounts::Exact => {}
		AiSnapshotAmounts::RoundTo10 => {
			lines.push(fill(&ROUNDING.replace("{step}", "10"), snapshot));
		}
		AiSnapshotAmounts::RoundTo100 => {
			lines.push(fill(&ROUNDING.replace("{step}", "100"), snapshot));
		}
		AiSnapshotAmounts::Percent => {
			lines.push(PERCENT.to_owned());
			lines.push(BASES.to_owned());
		}
	}
	let bill_payee = snapshot
		.bills
		.iter()
		.chain(&snapshot.missed_bills)
		.any(|bill| bill.payee.is_some());
	if redaction.hide_payees && (snapshot.transactions.is_some() || bill_payee) {
		lines.push(PAYEES.to_owned());
	}
	if redaction.hide_notes && snapshot.transactions.is_some() {
		lines.push(NOTES.to_owned());
	}
	if redaction.leaves_out() {
		lines.push(LEFT_OUT.replace(
			"{list}",
			&left_out_list(redaction.left_out_accounts, redaction.left_out_categories),
		));
	}
	if let Some(transactions) = &snapshot.transactions
		&& transactions.is_cut()
	{
		lines.push(format!(
			"Transactions: showing {} of {} in the range, newest first, from {} to {}. Earlier rows are not listed.",
			transactions.rows.len(),
			transactions.total_matching,
			transactions.effective_from,
			transactions.to,
		));
	}
	match &snapshot.transactions {
		Some(_) if redaction.leaves_out() => lines.push(LEFT_OUT_ROWS.to_owned()),
		Some(_) => {}
		None => lines.push(LEFT_OUT_LIST.to_owned()),
	}
	if lists_value_dates(snapshot) {
		lines.push(VALUE_UPDATED.to_owned());
	}
	if lists_value_updates(snapshot) {
		lines.push(VALUE_UPDATE_ROWS.to_owned());
	}
	if lists_interest(snapshot) {
		lines.push(INTEREST.to_owned());
	}
	if lists_estimates(snapshot) {
		lines.push(ESTIMATE_ROWS.to_owned());
	}
	if let Some(notice) = &snapshot.old_scale_notice {
		lines.push(notice.clone());
	}
	let mut seen = Vec::new();
	for account in &snapshot.accounts {
		if !seen.contains(&account.kind) {
			seen.push(account.kind);
			lines.push(account.sentence.clone());
		}
	}
	lines.push(format!(
		"A snapshot of the budget as of {}.",
		snapshot.as_of_date
	));
	if snapshot.accounts.iter().any(|account| account.deleted) {
		lines.push(DELETED.to_owned());
	}
	lines
}

/// SNAP-0.10: the settings-dependent lines a bridge answer carries, by the
/// part of an answer each belongs to. The helper puts `base` (and `oldScale`)
/// on every figure answer and the rest where SNAP-0.10.1 and 0.10.2 say.
pub(crate) fn bridge_notices(snapshot: &Snapshot) -> serde_json::Value {
	let redaction = &snapshot.redaction;
	let percent = redaction.percent();
	let mut base = vec![if percent {
		fill(PERCENT_C1, snapshot)
	} else {
		ALWAYS
			.iter()
			.find(|(id, _)| *id == "C-1")
			.map(|(_, line)| fill(line, snapshot))
			.unwrap_or_default()
	}];
	match redaction.amounts {
		AiSnapshotAmounts::Exact => {}
		AiSnapshotAmounts::RoundTo10 => {
			base.push(fill(&ROUNDING.replace("{step}", "10"), snapshot))
		}
		AiSnapshotAmounts::RoundTo100 => {
			base.push(fill(&ROUNDING.replace("{step}", "100"), snapshot))
		}
		AiSnapshotAmounts::Percent => {
			base.push(PERCENT.to_owned());
			base.push(BASES.to_owned());
		}
	}
	if redaction.leaves_out() {
		base.push(LEFT_OUT.replace(
			"{list}",
			&left_out_list(redaction.left_out_accounts, redaction.left_out_categories),
		));
	}
	let bills = if percent {
		PERCENT_C22.to_owned()
	} else {
		ALWAYS
			.iter()
			.find(|(id, _)| *id == "C-22")
			.map(|(_, line)| fill(line, snapshot))
			.unwrap_or_default()
	};
	let cut = snapshot
		.transactions
		.as_ref()
		.filter(|transactions| transactions.is_cut())
		.map(|transactions| {
			format!(
				"Transactions: showing {} of {} in the range, newest first, from {} to {}. Earlier rows are not listed.",
				transactions.rows.len(),
				transactions.total_matching,
				transactions.effective_from,
				transactions.to,
			)
		});
	serde_json::json!({
		"base": base,
		"leftOutRows": redaction.leaves_out().then_some(LEFT_OUT_ROWS),
		"payees": redaction.hide_payees.then_some(PAYEES),
		"notes": redaction.hide_notes.then_some(NOTES),
		"bills": bills,
		"cut": cut,
		"oldScale": snapshot.old_scale_notice,
		"leftOutList": snapshot.transactions.is_none().then_some(LEFT_OUT_LIST),
		"valueUpdated": lists_value_dates(snapshot).then_some(VALUE_UPDATED),
		"valueUpdates": lists_value_updates(snapshot).then_some(VALUE_UPDATE_ROWS),
		"interest": lists_interest(snapshot).then_some(INTEREST),
		"estimates": lists_estimates(snapshot).then_some(ESTIMATE_ROWS),
	})
}
