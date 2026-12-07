use std::fmt::Write;

use veritas_domain::Money;

use super::AiSnapshotAmounts;
use super::conventions;
use super::text::amount as amount_text;
use super::value::{Bill, Counterpart, FORMAT, Figures, Snapshot, VERSION};

fn cell(text: &str) -> String {
	text.replace('\\', "\\\\").replace('|', "\\|")
}

fn optional(text: &Option<String>) -> String {
	text.as_deref().map(cell).unwrap_or_default()
}

fn row(out: &mut String, cells: &[String]) {
	out.push('|');
	for text in cells {
		let _ = write!(out, " {text} |");
	}
	out.push('\n');
}

fn table(out: &mut String, headers: &[&str], rows: impl IntoIterator<Item = Vec<String>>) {
	row(
		out,
		&headers
			.iter()
			.map(|header| (*header).to_owned())
			.collect::<Vec<_>>(),
	);
	row(
		out,
		&headers.iter().map(|_| "---".to_owned()).collect::<Vec<_>>(),
	);
	for cells in rows {
		row(out, &cells);
	}
	out.push('\n');
}

fn flagged(name: &str, flags: &[(&str, bool)]) -> String {
	let mut text = cell(name);
	for (label, on) in flags {
		if *on {
			let _ = write!(text, " ({label})");
		}
	}
	text
}

fn kind_words(kind: &str) -> String {
	match kind {
		"debt_principal" => "debt principal (not spending)".to_owned(),
		"savings" => "savings (not spending)".to_owned(),
		other => other.to_owned(),
	}
}

fn counterpart(counterpart: &Option<Counterpart>) -> String {
	counterpart
		.as_ref()
		.map(|other| cell(&other.name))
		.unwrap_or_default()
}

fn state_words(state: &str) -> &str {
	match state {
		"active" => "Active",
		"reached" => "Reached",
		"reachedSpent" => "Reached → Spent",
		"closed" => "Closed",
		other => other,
	}
}

fn month_label(month: &str, partial: bool) -> String {
	if partial {
		format!("{month} (current month, not complete)")
	} else {
		month.to_owned()
	}
}

fn bill_rows<'a>(
	bills: &'a [Bill],
	money: &'a impl Fn(Money) -> String,
) -> impl Iterator<Item = Vec<String>> + 'a {
	bills.iter().map(move |bill| {
		vec![
			bill.date.clone(),
			bill.missed_count
				.map(|count| count.to_string())
				.unwrap_or_default(),
			optional(&bill.name),
			optional(&bill.payee),
			optional(&bill.account),
			bill.amount.map_or_else(|| "null".to_owned(), money),
			bill.amount_kind.unwrap_or_default().to_owned(),
			bill.direction.to_owned(),
			if bill.auto_post { "yes" } else { "no" }.to_owned(),
			counterpart(&bill.transfers_to),
			bill.transfers_to
				.as_ref()
				.and_then(|other| other.kind)
				.unwrap_or_default()
				.to_owned(),
		]
	})
}

const BILL_HEADERS: [&str; 11] = [
	"Date",
	"Missed",
	"Bill",
	"Payee",
	"Account",
	"Amount",
	"Amount kind",
	"Direction",
	"Auto-post",
	"Pays into",
	"Type",
];

pub(super) fn render(snapshot: &Snapshot) -> String {
	let amounts: AiSnapshotAmounts = snapshot.redaction.amounts;
	let money = |amount: Money| amount_text(amount, amounts);
	let mut out = String::new();
	let name = snapshot
		.budget_name
		.as_deref()
		.map_or_else(|| "Budget".to_owned(), cell);
	let _ = writeln!(out, "# {name}: Veritas snapshot\n");
	let _ = write!(
		out,
		"As of {}. Date {}.",
		snapshot.as_of, snapshot.as_of_date
	);
	if let Some(currency) = &snapshot.currency {
		let _ = write!(out, " Currency {currency}.");
	}
	let _ = writeln!(out, " Format {FORMAT}/{VERSION}.\n");
	let _ = writeln!(out, "## Conventions\n");
	for line in conventions::lines(snapshot) {
		let _ = writeln!(out, "- {line}");
	}
	out.push('\n');

	let _ = writeln!(out, "## Accounts\n");
	table(
		&mut out,
		&["Account", "Id", "Type", "Label", "Balance"],
		snapshot.accounts.iter().map(|account| {
			vec![
				flagged(
					&account.name,
					&[("closed", account.closed), ("deleted", account.deleted)],
				),
				account.id.clone(),
				account.kind.to_owned(),
				account.label.unwrap_or_default().to_owned(),
				money(account.balance),
			]
		}),
	);
	let _ = writeln!(
		out,
		"Assets {}. Liabilities {}. Net worth {}.\n",
		money(snapshot.totals.assets),
		money(snapshot.totals.liabilities),
		money(snapshot.totals.net_worth),
	);

	for month in &snapshot.months {
		let _ = writeln!(out, "## Budget {}\n", month.month);
		let _ = writeln!(
			out,
			"To Budget {}. Budget income {}. From last month {}. Overspent last month {}. Budgeted {}. Held for next month {}. Activity {}. Available {}.\n",
			money(month.to_budget),
			money(month.budget_income),
			money(month.from_last_month),
			money(month.overspent_last_month),
			money(month.budgeted),
			money(month.for_next_month),
			money(month.activity),
			money(month.available),
		);
		let mut expense = Vec::new();
		let mut income = Vec::new();
		for group in &month.groups {
			let group_name = flagged(&group.name, &[("hidden", group.hidden)]);
			match &group.figures {
				Figures::Expense {
					budgeted,
					activity,
					available,
				} => {
					expense.push(vec![
						group_name.clone(),
						"(group total)".to_owned(),
						String::new(),
						String::new(),
						String::new(),
						money(*budgeted),
						money(*activity),
						money(*available),
					]);
				}
				Figures::Income { received } => {
					income.push(vec![
						group_name.clone(),
						"(group total)".to_owned(),
						String::new(),
						money(*received),
					]);
				}
			}
			for envelope in &group.envelopes {
				let envelope_name = flagged(
					&envelope.name,
					&[
						("hidden", envelope.hidden),
						("archived", envelope.archived),
						("closed goal", envelope.closed_goal),
					],
				);
				match &envelope.figures {
					Figures::Expense {
						budgeted,
						activity,
						available,
					} => expense.push(vec![
						group_name.clone(),
						envelope_name,
						envelope.id.clone(),
						kind_words(envelope.kind),
						if envelope.rollover { "on" } else { "off" }.to_owned(),
						money(*budgeted),
						money(*activity),
						money(*available),
					]),
					Figures::Income { received } => income.push(vec![
						group_name.clone(),
						envelope_name,
						envelope.id.clone(),
						money(*received),
					]),
				}
			}
		}
		table(
			&mut out,
			&[
				"Group",
				"Envelope",
				"Id",
				"Kind",
				"Rollover",
				"Budgeted",
				"Activity",
				"Available",
			],
			expense,
		);
		let _ = writeln!(out, "Received (money in)\n");
		table(&mut out, &["Group", "Envelope", "Id", "Received"], income);
	}

	let _ = writeln!(out, "## Goals\n");
	table(
		&mut out,
		&[
			"Goal",
			"Id",
			"State",
			"Target",
			"Target date",
			"Available",
			"Progress %",
			"Suggested monthly",
			"Months left",
			"Pace",
			"Reached",
			"Closed",
		],
		snapshot.goals.iter().map(|goal| {
			vec![
				cell(&goal.name),
				goal.id.clone(),
				state_words(goal.state).to_owned(),
				money(goal.target),
				goal.target_date.clone().unwrap_or_default(),
				goal.available.map(money).unwrap_or_default(),
				goal.progress_percent
					.map(|percent| percent.to_string())
					.unwrap_or_default(),
				goal.suggested_monthly.map(money).unwrap_or_default(),
				goal.months_left
					.map(|months| months.to_string())
					.unwrap_or_default(),
				goal.pace.unwrap_or_default().to_owned(),
				goal.reached_month.clone().unwrap_or_default(),
				goal.closed_month.clone().unwrap_or_default(),
			]
		}),
	);

	let _ = writeln!(out, "## Missed (dated before today, not paid)\n");
	table(
		&mut out,
		&BILL_HEADERS,
		bill_rows(&snapshot.missed_bills, &money),
	);
	let _ = writeln!(out, "## Bills, next 60 days\n");
	table(&mut out, &BILL_HEADERS, bill_rows(&snapshot.bills, &money));

	let _ = writeln!(out, "## Net Profit, last 6 months\n");
	table(
		&mut out,
		&[
			"Month",
			"Income",
			"Expenses",
			"Net Profit",
			"Debt paydown (not spending)",
			"Savings (not spending)",
			"Net cash flow",
			"Unreviewed transfers (not in Net cash flow)",
		],
		snapshot.net_profit.iter().map(|month| {
			vec![
				month_label(&month.month, month.partial),
				money(month.income),
				money(month.expenses),
				money(month.net_profit),
				money(month.debt_paydown),
				money(month.savings),
				money(month.net_cash_flow),
				money(month.unreviewed),
			]
		}),
	);

	if let Some(transactions) = &snapshot.transactions {
		let _ = writeln!(
			out,
			"## Transactions {} to {}\n",
			transactions.effective_from, transactions.to
		);
		let _ = write!(
			out,
			"{} of {} transactions in the range, newest first.",
			transactions.rows.len(),
			transactions.total_matching
		);
		if let Some(day) = &transactions.partial_day {
			let _ = write!(out, " {day} is only partly listed.");
		}
		out.push_str("\n\n");
		let mut rows = Vec::new();
		for transaction in &transactions.rows {
			rows.push(vec![
				transaction.date.clone(),
				cell(&transaction.account),
				money(transaction.amount),
				optional(&transaction.payee),
				optional(&transaction.category),
				transaction.kind.unwrap_or_default().to_owned(),
				transaction.leg.unwrap_or_default().to_owned(),
				transaction.flags.join(" "),
				transaction.adjustment.unwrap_or_default().to_owned(),
				counterpart(&transaction.transfer_to),
				optional(&transaction.notes),
			]);
			if let Some(difference) = transaction.split_difference {
				rows.push(vec![
					String::new(),
					"split difference".to_owned(),
					money(difference),
					String::new(),
					String::new(),
					String::new(),
					String::new(),
					String::new(),
					String::new(),
					String::new(),
					String::new(),
				]);
			}
			for line in &transaction.lines {
				rows.push(vec![
					String::new(),
					"split line".to_owned(),
					money(line.amount),
					optional(&line.payee),
					optional(&line.category),
					line.kind.unwrap_or_default().to_owned(),
					line.leg.unwrap_or_default().to_owned(),
					line.flags.join(" "),
					String::new(),
					counterpart(&line.transfer_to),
					optional(&line.notes),
				]);
			}
		}
		table(
			&mut out,
			&[
				"Date",
				"Account",
				"Amount",
				"Payee",
				"Category",
				"Kind",
				"Leg",
				"Flags",
				"Adjustment",
				"Transfer to",
				"Notes",
			],
			rows,
		);
	}
	out
}
