use std::collections::BTreeMap;

use veritas_domain::{CoreError, Money};

use super::AiSnapshotAmounts;
use super::text::round_to;
use super::value::{Figures, Redaction, Snapshot};

const TEN: i64 = 10 * 100;
const HUNDRED: i64 = 100 * 100;

/// Applies the redaction the snapshot records about itself. This runs before
/// any rendering, so JSON and Markdown cannot differ about what was hidden.
pub(super) fn apply(snapshot: &mut Snapshot) -> Result<(), CoreError> {
	let Redaction {
		hide_payees,
		hide_notes,
		amounts,
		..
	} = snapshot.redaction;
	if hide_notes {
		hide_all_notes(snapshot);
	}
	if hide_payees {
		pseudonymize_payees(snapshot);
	}
	match amounts {
		AiSnapshotAmounts::Exact | AiSnapshotAmounts::Percent => Ok(()),
		AiSnapshotAmounts::RoundTo10 => round_amounts(snapshot, TEN),
		AiSnapshotAmounts::RoundTo100 => round_amounts(snapshot, HUNDRED),
	}
}

fn hide_all_notes(snapshot: &mut Snapshot) {
	let Some(transactions) = &mut snapshot.transactions else {
		return;
	};
	for row in &mut transactions.rows {
		row.notes = None;
		for line in &mut row.lines {
			line.notes = None;
		}
	}
}

/// "Payee 1", "Payee 2", in the order payees first appear in this snapshot.
/// The same payee id gets the same name everywhere in it. A transfer's other
/// side is one of the user's accounts, so it keeps its name. A bill's own
/// name goes too, since people name bills after who they pay.
fn pseudonymize_payees(snapshot: &mut Snapshot) {
	let mut names: BTreeMap<String, String> = BTreeMap::new();
	let mut name_for = |id: &str| -> String {
		let next = names.len() + 1;
		names
			.entry(id.to_owned())
			.or_insert_with(|| format!("Payee {next}"))
			.clone()
	};
	if let Some(transactions) = &mut snapshot.transactions {
		for row in &mut transactions.rows {
			if row.transfer_to.is_none() {
				hide(&mut row.payee_id, &mut row.payee, &mut name_for);
			}
			for line in &mut row.lines {
				if line.transfer_to.is_none() {
					hide(&mut line.payee_id, &mut line.payee, &mut name_for);
				}
			}
		}
	}
	for bill in snapshot.missed_bills.iter_mut().chain(&mut snapshot.bills) {
		bill.name = None;
		if bill.transfers_to.is_none() {
			hide(&mut bill.payee_id, &mut bill.payee, &mut name_for);
		}
	}
}

fn hide(
	id: &mut Option<String>,
	name: &mut Option<String>,
	name_for: &mut impl FnMut(&str) -> String,
) {
	*name = id.as_deref().map(name_for);
}

fn round_amounts(snapshot: &mut Snapshot, step: i64) -> Result<(), CoreError> {
	let round = |amount: &mut Money| -> Result<(), CoreError> {
		*amount = round_to(*amount, step)?;
		Ok(())
	};
	let round_option = |amount: &mut Option<Money>| -> Result<(), CoreError> {
		if let Some(amount) = amount {
			*amount = round_to(*amount, step)?;
		}
		Ok(())
	};
	let round_figures = |figures: &mut Figures| -> Result<(), CoreError> {
		match figures {
			Figures::Expense {
				budgeted,
				activity,
				available,
			} => {
				round(budgeted)?;
				round(activity)?;
				round(available)
			}
			Figures::Income { received } => round(received),
		}
	};
	for account in &mut snapshot.accounts {
		round(&mut account.balance)?;
		if let Some(interest) = &mut account.interest {
			round_option(&mut interest.unpaid)?;
			for (_, amount) in &mut interest.waiting {
				round(amount)?;
			}
		}
	}
	round(&mut snapshot.totals.assets)?;
	round(&mut snapshot.totals.liabilities)?;
	round(&mut snapshot.totals.net_worth)?;
	for month in &mut snapshot.months {
		round(&mut month.to_budget)?;
		round(&mut month.budget_income)?;
		round(&mut month.from_last_month)?;
		round(&mut month.overspent_last_month)?;
		round(&mut month.budgeted)?;
		round(&mut month.for_next_month)?;
		round(&mut month.activity)?;
		round(&mut month.available)?;
		for group in &mut month.groups {
			round_figures(&mut group.figures)?;
			for envelope in &mut group.envelopes {
				round_figures(&mut envelope.figures)?;
			}
		}
	}
	for goal in &mut snapshot.goals {
		round(&mut goal.target)?;
		round_option(&mut goal.available)?;
		round_option(&mut goal.suggested_monthly)?;
	}
	for bill in snapshot.missed_bills.iter_mut().chain(&mut snapshot.bills) {
		round_option(&mut bill.amount)?;
	}
	for month in &mut snapshot.net_profit {
		round(&mut month.income)?;
		round(&mut month.expenses)?;
		round(&mut month.interest_added)?;
		round(&mut month.net_profit)?;
		round(&mut month.debt_paydown)?;
		round(&mut month.savings)?;
		round(&mut month.net_cash_flow)?;
		round(&mut month.unreviewed)?;
	}
	if let Some(transactions) = &mut snapshot.transactions {
		for row in &mut transactions.rows {
			round(&mut row.amount)?;
			round_option(&mut row.split_difference)?;
			for line in &mut row.lines {
				round(&mut line.amount)?;
			}
		}
	}
	Ok(())
}
