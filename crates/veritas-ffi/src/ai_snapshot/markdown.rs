use std::fmt::Write;

use veritas_domain::{CoreError, Money};

use super::conventions;
use super::text::Shown;
use super::value::{Bill, Counterpart, FORMAT, Figures, Snapshot, Transactions, VERSION};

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
	match counterpart {
		Some(other) if other.left_out => "left out".to_owned(),
		Some(other) => cell(&other.name),
		None => String::new(),
	}
}

/// SNAP-7.10: which way money went, for a row whose amount is not shown.
fn direction(money: Money) -> String {
	if money.is_negative() {
		"out"
	} else if money.minor() > 0 {
		"in"
	} else {
		""
	}
	.to_owned()
}

/// A figure as its amount, or as its share of `base` with a `%`, or "n/a"
/// when the base is at or below 0 (SNAP-7.9).
fn figure(shown: Shown, money: Money, base: Money) -> Result<String, CoreError> {
	let text = shown.of(money, base)?;
	Ok(match text {
		Some(text) if shown.percent() => format!("{text}%"),
		Some(text) => text,
		None => "n/a".to_owned(),
	})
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

/// The interest of the listed accounts that keep track of it.
fn interest_table(out: &mut String, snapshot: &Snapshot, shown: Shown) {
	let mut rows = Vec::new();
	for account in &snapshot.accounts {
		let Some(interest) = &account.interest else {
			continue;
		};
		let rate = interest
			.rate
			.as_ref()
			.map(|(rate, basis)| format!("{rate}% {}", basis.to_uppercase()));
		let home = match (interest.posting, interest.paying) {
			(Some(posting), _) => posting,
			(None, Some(true)) => "paying",
			(None, _) => "added to the loan",
		};
		let mut cells = vec![
			cell(&account.name),
			account.id.clone(),
			rate.unwrap_or_default(),
			home.to_owned(),
		];
		let waiting = interest.waiting.iter().map(|(date, amount)| {
			if shown.percent() {
				date.clone()
			} else {
				format!("{date}: {}", shown.amount(*amount))
			}
		});
		cells.push(waiting.collect::<Vec<_>>().join(", "));
		if !shown.percent() {
			let unpaid = interest.unpaid.map(|unpaid| shown.amount(unpaid));
			cells.push(unpaid.unwrap_or_default());
		}
		rows.push(cells);
	}
	if rows.is_empty() {
		return;
	}
	let _ = writeln!(out, "### Interest\n");
	let mut headers = vec!["Account", "Id", "Rate", "Interest", "Waiting (estimate)"];
	if !shown.percent() {
		headers.push("Unpaid (estimate)");
	}
	table(out, &headers, rows);
}

fn flag_words(flags: &[&str], estimate: bool) -> String {
	let mut words = flags.to_vec();
	if estimate {
		words.push("estimate");
	}
	words.join(" ")
}

fn bill_rows(bills: &[Bill], shown: Shown) -> impl Iterator<Item = Vec<String>> + '_ {
	bills.iter().map(move |bill| {
		let mut cells = vec![
			bill.date.clone(),
			bill.missed_count
				.map(|count| count.to_string())
				.unwrap_or_default(),
			optional(&bill.name),
			optional(&bill.payee),
			optional(&bill.account),
		];
		if !shown.percent() {
			cells.push(
				bill.amount
					.map_or_else(|| "null".to_owned(), |money| shown.amount(money)),
			);
		}
		cells.extend([
			bill.amount_kind.unwrap_or_default().to_owned(),
			bill.direction.to_owned(),
			bill.filed_as.to_owned(),
			if bill.auto_post { "yes" } else { "no" }.to_owned(),
			counterpart(&bill.transfers_to),
			bill.transfers_to
				.as_ref()
				.and_then(|other| other.kind)
				.unwrap_or_default()
				.to_owned(),
		]);
		cells
	})
}

fn bill_headers(shown: Shown) -> Vec<&'static str> {
	let mut headers = vec!["Date", "Missed", "Name", "Payee", "Account"];
	if !shown.percent() {
		headers.push("Amount");
	}
	headers.extend([
		"Amount kind",
		"Direction",
		"Filed as",
		"Auto-post",
		"Pays into",
		"Type",
	]);
	headers
}

pub(super) fn render(snapshot: &Snapshot) -> Result<String, CoreError> {
	let shown = Shown(snapshot.redaction.amounts);
	let percent = shown.percent();
	let totals = &snapshot.totals;
	let mut out = String::new();
	let name = snapshot
		.budget_name
		.as_deref()
		.map_or_else(|| "Budget".to_owned(), cell);
	let _ = writeln!(out, "# {name}: Veritas snapshot\n");
	if let Some(id) = &snapshot.budget_id {
		let _ = write!(out, "Budget id {id}. ");
	}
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
	let dated = snapshot
		.accounts
		.iter()
		.any(|account| account.value_updated_on.is_some());
	let cards = snapshot
		.accounts
		.iter()
		.any(|account| account.card_kind.is_some());
	let mut accounts = Vec::new();
	for account in &snapshot.accounts {
		let base = if account.balance.is_negative() {
			totals.liabilities
		} else {
			totals.assets
		};
		accounts.push(vec![
			flagged(
				&account.name,
				&[("closed", account.closed), ("deleted", account.deleted)],
			),
			account.id.clone(),
			account.kind.to_owned(),
			account.label.unwrap_or_default().to_owned(),
			figure(shown, account.balance, base)?,
		]);
		if dated {
			accounts
				.last_mut()
				.into_iter()
				.for_each(|cells| cells.push(optional(&account.value_updated_on)));
		}
		if cards {
			accounts
				.last_mut()
				.into_iter()
				.for_each(|cells| cells.push(account.card_kind.unwrap_or_default().to_owned()));
		}
	}
	let mut headers = vec!["Account", "Id", "Type", "Label", "Balance"];
	if dated {
		headers.push("Value updated");
	}
	if cards {
		headers.push("Card kind");
	}
	table(&mut out, &headers, accounts);
	if !percent {
		let _ = write!(out, "Assets {}. ", shown.amount(totals.assets));
	}
	let _ = writeln!(
		out,
		"Liabilities {}. Net worth {}.\n",
		figure(shown, totals.liabilities, totals.assets)?,
		figure(shown, totals.net_worth, totals.assets)?,
	);
	interest_table(&mut out, snapshot, shown);

	for month in &snapshot.months {
		let base = month.budget_income;
		let of = |money: Money| figure(shown, money, base);
		let _ = writeln!(out, "## Budget {}\n", month.month);
		let _ = write!(out, "To Budget {}.", of(month.to_budget)?);
		if !percent {
			let _ = write!(out, " Budget income {}.", shown.amount(base));
		}
		let _ = writeln!(
			out,
			" From last month {}. Overspent last month {}. Budgeted {}. Held for next month {}. Activity {}. Available {}.\n",
			of(month.from_last_month)?,
			of(month.overspent_last_month)?,
			of(month.budgeted)?,
			of(month.for_next_month)?,
			of(month.activity)?,
			of(month.available)?,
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
						of(*budgeted)?,
						of(*activity)?,
						of(*available)?,
					]);
				}
				Figures::Income { received } => {
					income.push(vec![
						group_name.clone(),
						"(group total)".to_owned(),
						String::new(),
						of(*received)?,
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
						of(*budgeted)?,
						of(*activity)?,
						of(*available)?,
					]),
					Figures::Income { received } => income.push(vec![
						group_name.clone(),
						envelope_name,
						envelope.id.clone(),
						of(*received)?,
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
	let goal_headers: Vec<&str> = if percent {
		vec![
			"Goal",
			"Id",
			"State",
			"Target date",
			"Progress %",
			"Months left",
			"Pace",
			"Reached",
			"Closed",
		]
	} else {
		vec![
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
		]
	};
	table(
		&mut out,
		&goal_headers,
		snapshot.goals.iter().map(|goal| {
			let money = |amount: Option<Money>| amount.map(|money| shown.amount(money));
			let mut cells = vec![
				cell(&goal.name),
				goal.id.clone(),
				state_words(goal.state).to_owned(),
			];
			if !percent {
				cells.push(shown.amount(goal.target));
			}
			cells.push(goal.target_date.clone().unwrap_or_default());
			if !percent {
				cells.push(money(goal.available).unwrap_or_default());
			}
			cells.push(
				goal.progress_percent
					.map(|percent| percent.to_string())
					.unwrap_or_default(),
			);
			if !percent {
				cells.push(money(goal.suggested_monthly).unwrap_or_default());
			}
			cells.extend([
				goal.months_left
					.map(|months| months.to_string())
					.unwrap_or_default(),
				goal.pace.unwrap_or_default().to_owned(),
				goal.reached_month.clone().unwrap_or_default(),
				goal.closed_month.clone().unwrap_or_default(),
			]);
			cells
		}),
	);

	let _ = writeln!(out, "## Missed (dated before today, nothing recorded)\n");
	table(
		&mut out,
		&bill_headers(shown),
		bill_rows(&snapshot.missed_bills, shown),
	);
	let _ = writeln!(
		out,
		"## Bills, paychecks and scheduled transactions, next 60 days\n"
	);
	table(
		&mut out,
		&bill_headers(shown),
		bill_rows(&snapshot.bills, shown),
	);

	let _ = writeln!(out, "## Net Profit, last 6 months\n");
	let mut profit_headers = vec!["Month"];
	if !percent {
		profit_headers.push("Income");
	}
	let adds_interest = snapshot
		.net_profit
		.iter()
		.any(|month| month.interest_added != Money::ZERO);
	profit_headers.push("Expenses");
	if adds_interest {
		profit_headers.push("Interest added to loans (in Expenses, no money moved)");
	}
	profit_headers.extend([
		"Net Profit",
		"Debt paydown (not spending)",
		"Savings (not spending)",
		"Net cash flow",
		"Unreviewed transfers (not in Net cash flow)",
	]);
	let mut profit = Vec::new();
	for month in &snapshot.net_profit {
		let base = month.income;
		let mut cells = vec![month_label(&month.month, month.partial)];
		if !percent {
			cells.push(shown.amount(base));
		}
		cells.push(figure(shown, month.expenses, base)?);
		if adds_interest {
			cells.push(figure(shown, month.interest_added, base)?);
		}
		for money in [
			month.net_profit,
			month.debt_paydown,
			month.savings,
			month.net_cash_flow,
			month.unreviewed,
		] {
			cells.push(figure(shown, money, base)?);
		}
		profit.push(cells);
	}
	table(&mut out, &profit_headers, profit);

	match &snapshot.transactions {
		Some(transactions) => transaction_table(&mut out, transactions, shown),
		None => {
			let _ = writeln!(out, "## Transactions\n\n{}\n", conventions::LEFT_OUT_LIST);
		}
	}
	if snapshot.append_instructions {
		let _ = write!(out, "---\n\n{}", veritas_bridge::proposal::instructions());
	}
	Ok(out)
}

fn transaction_table(out: &mut String, transactions: &Transactions, shown: Shown) {
	let money = |amount: Money| {
		if shown.percent() {
			direction(amount)
		} else {
			shown.amount(amount)
		}
	};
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
			transaction.id.clone(),
			cell(&transaction.account),
			money(transaction.amount),
			if transaction.value_update {
				veritas_session::valuations::VALUE_UPDATE.to_owned()
			} else {
				optional(&transaction.payee)
			},
			optional(&transaction.category),
			transaction.kind.unwrap_or_default().to_owned(),
			transaction.leg.unwrap_or_default().to_owned(),
			flag_words(&transaction.flags, transaction.estimate),
			transaction.adjustment.unwrap_or_default().to_owned(),
			counterpart(&transaction.transfer_to),
			optional(&transaction.notes),
		]);
		if let Some(difference) = transaction.split_difference
			&& !shown.percent()
		{
			let mut cells = vec![String::new(); 12];
			cells[2] = "split difference".to_owned();
			cells[3] = money(difference);
			rows.push(cells);
		}
		for line in &transaction.lines {
			rows.push(vec![
				String::new(),
				String::new(),
				"split line".to_owned(),
				money(line.amount),
				optional(&line.payee),
				optional(&line.category),
				line.kind.unwrap_or_default().to_owned(),
				line.leg.unwrap_or_default().to_owned(),
				flag_words(&line.flags, line.estimate),
				String::new(),
				counterpart(&line.transfer_to),
				optional(&line.notes),
			]);
		}
	}
	table(
		out,
		&[
			"Date",
			"Id",
			"Account",
			if shown.percent() {
				"Direction"
			} else {
				"Amount"
			},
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
