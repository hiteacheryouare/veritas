//! docs/finance/valuations.md on classified rows: the derived rows of a
//! valued account next to the rows a person or Actual typed.

#![allow(clippy::unwrap_used)]

mod support;

use support::*;
use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AssetValuation, BudgetData, Money, TransactionId,
	TransactionKind::Adjustment, ValuationId, ValuationSource, materialize,
};
use veritas_reports::{AdjustmentSource, classify, owners_equity};

fn valued_book() -> Book {
	let mut book = Book::new();
	book.account("checking", false).account("brokerage", true);
	book.budget.account_meta.insert(
		AccountId::new("brokerage"),
		AccountMeta {
			kind: Some(AccountKind::Asset),
			..AccountMeta::default()
		},
	);
	book
}

fn value(budget: &mut BudgetData, id: &str, on: &str, cents: i64) {
	budget.asset_valuations.insert(
		ValuationId::new(id),
		AssetValuation {
			id: ValuationId::new(id),
			account: AccountId::new("brokerage"),
			date: date(on),
			value: Money::from_minor(cents),
			source: ValuationSource::Manual,
			note: None,
			needs_review: false,
			previous_value: None,
			release: 0,
			created_at: 1,
		},
	);
}

/// VT-21 and CLS-5: the note Actual's reconcile writes keeps an off-budget
/// row at E4 next to a valued account's E5, and the next value absorbs it.
#[test]
fn an_actual_reconcile_row_in_a_valued_account_stays_e4_vt21() {
	let mut book = valued_book();
	book.row("open", "brokerage", "2027-01-01", 1_000_000)
		.starting_balance = true;
	book.row("reconcile", "brokerage", "2027-02-10", 500).notes =
		Some("Reconciliation balance adjustment".to_owned());
	value(&mut book.budget, "v1", "2027-02-28", 1_020_000);
	let budget = materialize(book.budget).unwrap();
	let classification = classify(&budget);

	assert_row(
		&classification,
		"reconcile",
		3,
		Adjustment,
		veritas_reports::Leg::Primary,
	);
	assert_eq!(
		row(&classification, "reconcile").adjustment_source(),
		Some(AdjustmentSource::Reconciliation)
	);
	assert_row(
		&classification,
		"v1",
		11,
		Adjustment,
		veritas_reports::Leg::Primary,
	);
	assert_eq!(
		row(&classification, "v1").adjustment_source(),
		Some(AdjustmentSource::OffBudgetRevaluation)
	);
	assert_eq!(
		budget.transactions[&TransactionId::new("v1")]
			.amount
			.minor(),
		19_500
	);

	let equity =
		owners_equity(&budget, &classification, period("2027-01-01", "2027-12-31")).unwrap();
	assert_eq!(equity.reconciliation_adjustments.total.minor(), 500);
	assert_eq!(equity.revaluations.total.minor(), 19_500);
	assert_eq!(equity.starting_balances.total.minor(), 1_000_000);
	assert_eq!(equity.unexplained().unwrap(), Money::ZERO);
}
