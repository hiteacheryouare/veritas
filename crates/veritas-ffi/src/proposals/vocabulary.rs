use std::collections::BTreeMap;

use veritas_bridge::proposal::{
	AccountEntry, CategoryEntry, GoalEntry, MonthFigures, PayeeEntry, Proposal, TransactionEntry,
	Vocabulary,
};
use veritas_domain::{BudgetData, CoreError, TransactionId, YearMonth};
use veritas_engine::EnvelopeSheet;
use veritas_reports::Classification;

use crate::budget::budget_month;
use crate::goals::{GoalState, goal_list};

/// What a proposal's references resolve against: the budget's live
/// categories, goals, accounts and payees, the transactions it names, and
/// the envelope figures of the months it names.
pub(crate) fn vocabulary(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	classification: &Classification,
	proposal: &Proposal,
) -> Result<Vocabulary, CoreError> {
	let categories = data
		.categories
		.values()
		.filter(|category| !category.tombstone)
		.map(|category| CategoryEntry {
			id: category.id.to_string(),
			name: category.name.clone(),
			group_name: data
				.category_groups
				.get(&category.group)
				.map(|group| group.name.clone())
				.unwrap_or_default(),
			is_income: category.is_income,
		})
		.collect();
	let goals = goal_list(data, sheet, classification)?
		.goals
		.into_iter()
		.map(|goal| GoalEntry {
			target_date: goal
				.target_date
				.as_deref()
				.and_then(|text| crate::budget::civil_date(text).ok()),
			closed: goal.state == GoalState::Closed,
			id: goal.id,
			name: goal.name,
			category_id: goal.category_id,
			target: goal.target,
		})
		.collect();
	let accounts = data
		.accounts
		.values()
		.filter(|account| !account.tombstone)
		.map(|account| AccountEntry {
			id: account.id.to_string(),
			name: account.name.clone(),
		})
		.collect();
	let payees = data
		.payees
		.values()
		.filter(|payee| !payee.tombstone)
		.map(|payee| PayeeEntry {
			id: payee.id.to_string(),
			name: payee.name.clone(),
		})
		.collect();
	let transactions = proposal
		.transaction_ids()
		.into_iter()
		.filter_map(|id| data.transactions.get(&TransactionId::new(id)))
		.filter(|row| !row.tombstone)
		.map(|row| {
			(
				row.id.to_string(),
				TransactionEntry {
					id: row.id.to_string(),
					amount: row.amount.minor(),
					category_id: super::commands::filed_in(data, row).map(ToString::to_string),
					takes_no_category: super::commands::takes_no_category(data, row)
						.map(str::to_owned),
				},
			)
		})
		.collect();
	let mut months = BTreeMap::new();
	for month in proposal.months() {
		if let Some(figures) = month_figures(data, sheet, month)? {
			months.insert(month, figures);
		}
	}
	Ok(Vocabulary {
		categories,
		goals,
		accounts,
		payees,
		transactions,
		months,
	})
}

/// `None` for a month the sheet doesn't hold: the read is never clamped
/// (PROP-2.2).
fn month_figures(
	data: &BudgetData,
	sheet: &EnvelopeSheet,
	month: YearMonth,
) -> Result<Option<MonthFigures>, CoreError> {
	if !sheet.months().contains(&month) {
		return Ok(None);
	}
	let read = budget_month(data, sheet, crate::Month::from(month))?;
	Ok(Some(MonthFigures {
		to_budget: read.to_budget,
		envelopes: read
			.groups
			.iter()
			.flat_map(|group| &group.envelopes)
			.map(|envelope| (envelope.id.clone(), (envelope.budgeted, envelope.available)))
			.collect(),
	}))
}

/// The month a categorize change is in: its transaction's (PROP-0).
pub(super) fn transaction_month(data: &BudgetData, id: &str) -> Option<YearMonth> {
	data.transactions
		.get(&TransactionId::new(id))
		.map(|row| row.date.year_month())
}
