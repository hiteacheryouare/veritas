//! VAL-16 VT-4 and VT-5 on random valued accounts: the balance on every
//! valuation date is its value, ST-4 closes with no plug, and the derived
//! rows don't depend on the order anything was entered.

#![allow(clippy::unwrap_used)]

mod support;

use std::collections::BTreeMap;

use proptest::prelude::*;
use support::*;
use veritas_domain::{
	AccountId, AccountKind, AccountMeta, AssetValuation, BudgetData, CivilDate, Money, ValuationId,
	ValuationSource, materialize,
};
use veritas_reports::{Period, account_balances, classify, owners_equity};

#[derive(Clone, Debug)]
enum Op {
	Plain { day: u32, amount: i64 },
	Transfer { day: u32, amount: i64 },
}

#[derive(Clone, Debug)]
struct Case {
	ops: Vec<Op>,
	values: BTreeMap<u32, i64>,
}

fn on(day: u32) -> CivilDate {
	CivilDate::from(chrono::NaiveDate::from_yo_opt(2027, day).unwrap())
}

fn case() -> impl Strategy<Value = Case> {
	let op = prop_oneof![
		(1u32..=365, -500_000i64..500_000).prop_map(|(day, amount)| Op::Plain { day, amount }),
		(1u32..=365, -500_000i64..500_000).prop_map(|(day, amount)| Op::Transfer { day, amount }),
	];
	(
		prop::collection::vec(op, 0..24),
		prop::collection::btree_map(1u32..=365, 0i64..5_000_000, 1..8),
	)
		.prop_map(|(ops, values)| Case { ops, values })
}

/// The case as a budget. `order` permutes which id, `sort_order` and
/// `created_at` each row and valuation gets, the way entering them in another
/// order would.
fn build(case: &Case, order: &[usize]) -> BudgetData {
	let mut book = Book::new();
	book.account("checking", false).account("brokerage", true);
	book.budget.account_meta.insert(
		AccountId::new("brokerage"),
		AccountMeta {
			kind: Some(AccountKind::Asset),
			..AccountMeta::default()
		},
	);
	let slot = |index: usize| order.get(index).copied().unwrap_or(index);
	for (index, op) in case.ops.iter().enumerate() {
		let id = format!("t{:03}", slot(index));
		let row = match *op {
			Op::Plain { day, amount } => book.row(&id, "brokerage", &on(day).to_string(), amount),
			Op::Transfer { day, amount } => {
				book.transfer(&id, "brokerage", "checking", &on(day).to_string(), amount)
			}
		};
		row.sort_order = slot(index) as f64;
	}
	let offset = case.ops.len();
	for (index, (day, value)) in case.values.iter().enumerate() {
		let rank = slot(offset + index);
		let id = ValuationId::new(format!("v{rank:03}"));
		book.budget.asset_valuations.insert(
			id.clone(),
			AssetValuation {
				id,
				account: AccountId::new("brokerage"),
				date: on(*day),
				value: Money::from_minor(*value),
				source: ValuationSource::Manual,
				note: None,
				needs_review: false,
				previous_value: None,
				release: 0,
				created_at: rank as i64,
			},
		);
	}
	book.budget
}

fn balance(budget: &BudgetData, account: &str, through: CivilDate) -> Money {
	let classification = classify(budget);
	account_balances(budget, &classification, through)
		.unwrap()
		.into_iter()
		.find(|line| line.account.as_str() == account)
		.map_or(Money::ZERO, |line| line.balance)
}

/// What each valuation date's derived row is: its amount and whether it is
/// the opening starting balance. Ids are left out, since they follow the
/// valuation's id.
fn derived(budget: &BudgetData) -> BTreeMap<CivilDate, (Money, bool)> {
	budget
		.value_updates
		.keys()
		.map(|id| {
			let row = &budget.transactions[id];
			(row.date, (row.amount, row.starting_balance))
		})
		.collect()
}

fn periods() -> Vec<Period> {
	let mut periods: Vec<Period> = (1..=12)
		.map(|month| support::month(&format!("2027-{month:02}")))
		.collect();
	periods.push(period("2027-01-01", "2027-12-31"));
	periods.push(period("2027-02-15", "2027-08-10"));
	periods.push(period("2026-12-01", "2028-01-31"));
	periods
}

proptest! {
	#![proptest_config(ProptestConfig::with_cases(256))]

	#[test]
	fn every_valuation_is_the_balance_on_its_date_and_st4_closes_vt4(case in case()) {
		let identity: Vec<usize> = (0..case.ops.len() + case.values.len()).collect();
		let budget = materialize(build(&case, &identity)).unwrap();
		for (day, value) in &case.values {
			prop_assert_eq!(
				balance(&budget, "brokerage", on(*day)),
				Money::from_minor(*value),
				"VAL-3.3 on day {}", day
			);
		}
		let classification = classify(&budget);
		for period in periods() {
			let equity = owners_equity(&budget, &classification, period).unwrap();
			prop_assert_eq!(equity.unexplained().unwrap(), Money::ZERO, "ST-4 on {:?}", period);
		}
	}

	#[test]
	fn the_derived_rows_do_not_depend_on_entry_order_vt5(
		(case, order) in case().prop_flat_map(|case| {
			let count = case.ops.len() + case.values.len();
			(Just(case), Just((0..count).collect::<Vec<usize>>()).prop_shuffle())
		})
	) {
		let identity: Vec<usize> = (0..order.len()).collect();
		let first = materialize(build(&case, &identity)).unwrap();
		let shuffled = materialize(build(&case, &order)).unwrap();
		prop_assert_eq!(derived(&first), derived(&shuffled));
		prop_assert_eq!(first.value_updates.len(), shuffled.value_updates.len());
	}
}
