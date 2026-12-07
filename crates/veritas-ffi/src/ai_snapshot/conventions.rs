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
		"In Net Profit, Expenses, Debt paydown, Savings and Unreviewed transfers are shown as positive amounts when money went out. Net Profit and Net cash flow can be negative. A negative Expenses line means refunds were larger than spending. A negative Savings line means more was withdrawn than saved. A negative Debt paydown line means more was borrowed than paid down.",
	),
	(
		"C-3",
		"A negative account balance is money owed. Liabilities is shown as a positive number. Net worth is Assets minus Liabilities.",
	),
	(
		"C-4",
		"Net worth can change without Net Profit changing: asset value updates, starting balances and reconciliation adjustments are not in Net Profit.",
	),
	(
		"C-5",
		"Net Profit is Income minus Expenses. Expenses include interest, fees and escrow, and refunds reduce them. Debt paydown (loan principal) and Savings are not Expenses and are not spending.",
	),
	(
		"C-6",
		"Net cash flow is Net Profit minus Debt paydown minus Savings.",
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
		"Each transaction has a kind: income, expense, internal_transfer, debt_principal, savings_contribution, starting_balance or adjustment. Only income and expense count in Net Profit. Use the kind, not the category name, to decide what is spending.",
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
		"The flags needs_review, misfiled, kind_conflict and unpaired mark rows that may be wrong. The kind already says how the row is counted.",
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
		"Activity is not Net Profit spending. Debt principal and savings envelopes show activity, and refunds count as positive activity.",
	),
	(
		"C-16",
		"To Budget is money not yet assigned to an envelope. Negative means more was assigned than was available. To Budget = Budget income + From last month + Overspent last month (zero or negative) - Budgeted - Held for next month.",
	),
	(
		"C-17",
		"Budget income is what feeds To Budget, from the first income group only. It can differ from the Income line of Net Profit.",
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
		"Bills are scheduled and not in any figure above until they post. A bill paid to a merchant is spending when it posts. A payment to a credit card is moving money. A payment to a loan is interest, escrow and fees (spending) plus principal (not spending). A scheduled deposit is not income until it posts.",
	),
	(
		"C-22",
		"Missed means dated before today and not paid. Due means dated today. Upcoming means dated after today. An amount of null varies.",
	),
	(
		"C-23",
		"The current month column in Net Profit is incomplete. Do not compare it with a full month.",
	),
	(
		"C-24",
		"Built from the user's own records as of {asOf}. Not audited. Not tax, legal or investment advice.",
	),
];

pub(super) const ROUNDING: &str = "Amounts are rounded to the nearest {step} {code}, each on its own, so parts may not add up to totals and the formulas above hold only approximately. A figure shown as 0 may be a small amount.";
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

pub(super) fn lines(snapshot: &Snapshot) -> Vec<String> {
	let mut lines: Vec<String> = ALWAYS
		.iter()
		.map(|(_, line)| fill(line, snapshot))
		.collect();
	let step = match snapshot.redaction.amounts {
		AiSnapshotAmounts::Exact => None,
		AiSnapshotAmounts::RoundTo10 => Some("10"),
		AiSnapshotAmounts::RoundTo100 => Some("100"),
	};
	if let Some(step) = step {
		lines.push(fill(&ROUNDING.replace("{step}", step), snapshot));
	}
	if snapshot.redaction.hide_payees {
		lines.push(PAYEES.to_owned());
	}
	if snapshot.redaction.hide_notes {
		lines.push(NOTES.to_owned());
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
