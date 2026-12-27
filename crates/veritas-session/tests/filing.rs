//! RC-4.2: filing a payment from a report card gives it an envelope and
//! leaves the other side of a broken transfer alone.

#![allow(clippy::unwrap_used, reason = "tests fail by panicking")]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, Category, CategoryGroup, CategoryGroupId,
	CategoryId, Change, CivilDate, CoreError, Money, Payee, PayeeId, Row, SplitRole, Transaction,
	TransactionId,
};
use veritas_reports::{classify, is_unreviewed};
use veritas_session::transactions::file;
use veritas_session::writes::applied;

fn date(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|p| p.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

fn account(data: &mut BudgetData, id: &str, name: &str, off_budget: bool) {
	data.accounts.insert(
		AccountId::new(id),
		Account {
			id: AccountId::new(id),
			name: name.to_owned(),
			off_budget,
			closed: false,
			group: None,
			sort_order: 0.0,
			tombstone: false,
			last_reconciled: None,
		},
	);
	let payee = PayeeId::new(format!("to-{id}"));
	data.payee_mapping.insert(payee.clone(), payee.clone());
	data.payees.insert(
		payee.clone(),
		Payee {
			id: payee,
			name: name.to_owned(),
			transfer_account: Some(AccountId::new(id)),
			favorite: false,
			learn_categories: false,
			tombstone: false,
		},
	);
}

fn category(data: &mut BudgetData, id: &str, group: &str, is_income: bool) {
	let group_id = CategoryGroupId::new(group);
	data.category_groups
		.entry(group_id.clone())
		.or_insert_with(|| CategoryGroup {
			id: group_id.clone(),
			name: group.to_owned(),
			is_income,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		});
	data.category_mapping
		.insert(CategoryId::new(id), CategoryId::new(id));
	data.categories.insert(
		CategoryId::new(id),
		Category {
			id: CategoryId::new(id),
			name: id.to_owned(),
			group: group_id,
			is_income,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
}

fn row(id: &str, account: &str, day: &str, minor: i64, category: Option<&str>) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: date(day),
		amount: Money::from_minor(minor),
		payee: None,
		imported_payee: None,
		category: category.map(CategoryId::new),
		notes: None,
		cleared: false,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: 0.0,
		tombstone: false,
		split_error: None,
	}
}

/// `id` in Checking, paid to `to`, linked to `transfer` when there is one.
fn paid(data: &mut BudgetData, id: &str, to: &str, minor: i64, transfer: Option<&str>) {
	let mut out = row(id, "checking", "2026-10-05", minor, None);
	out.payee = Some(PayeeId::new(format!("to-{to}")));
	out.transfer = transfer.map(TransactionId::new);
	Change::put(data, Row::Transaction(out)).apply(data);
}

fn received(data: &mut BudgetData, id: &str, account: &str, minor: i64, transfer: &str) {
	let mut incoming = row(id, account, "2026-10-05", minor, None);
	incoming.payee = Some(PayeeId::new("to-checking"));
	incoming.transfer = Some(TransactionId::new(transfer));
	Change::put(data, Row::Transaction(incoming)).apply(data);
}

fn household() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "checking", "Checking", false);
	account(&mut data, "savings", "Savings", false);
	account(&mut data, "loan", "Car loan", true);
	category(&mut data, "car", "Debt", false);
	data
}

fn unreviewed(data: &BudgetData, id: &str) -> bool {
	classify(data)
		.rows()
		.iter()
		.any(|row| row.id == TransactionId::new(id) && is_unreviewed(row))
}

#[test]
fn a_payment_with_a_broken_other_side_gets_its_envelope_and_nothing_else_moves() {
	let mut data = household();
	paid(&mut data, "alone", "loan", -35_000, None);
	paid(&mut data, "short", "loan", -20_000, Some("short-in"));
	received(&mut data, "short-in", "loan", 19_000, "short");
	paid(&mut data, "gone", "loan", -8_000, Some("no-such-row"));
	paid(&mut data, "whole", "loan", -9_000, Some("whole-in"));
	received(&mut data, "whole-in", "loan", 9_000, "whole");

	for id in ["alone", "short", "gone", "whole"] {
		assert!(unreviewed(&data, id), "{id}");
		let before = data.transactions[&TransactionId::new(id)].clone();
		let rows = file(&data, &TransactionId::new(id), &CategoryId::new("car")).unwrap();
		assert_eq!(
			rows,
			[Row::Transaction(Transaction {
				category: Some(CategoryId::new("car")),
				..before
			})],
			"{id}: one row, and only its envelope"
		);
		data = applied(&data, &rows);
	}
	let after: i64 = data
		.transactions
		.values()
		.filter(|row| row.account == AccountId::new("loan"))
		.map(|row| row.amount.minor())
		.sum();
	assert_eq!(after, 28_000, "the loan's balance is what it was");
}

#[test]
fn a_transfer_between_budget_accounts_is_refused_because_no_envelope_settles_it() {
	let mut data = household();
	paid(&mut data, "move", "savings", -5_000, Some("no-such-row"));
	assert!(unreviewed(&data, "move"));
	let category = CategoryId::new("car");
	assert!(matches!(
		file(&data, &TransactionId::new("move"), &category),
		Err(CoreError::Invalid(_))
	));
	data.accounts
		.get_mut(&AccountId::new("savings"))
		.unwrap()
		.tombstone = true;
	assert!(file(&data, &TransactionId::new("move"), &category).is_err());
	assert!(matches!(
		file(
			&data,
			&TransactionId::new("move"),
			&CategoryId::new("no-such-envelope")
		),
		Err(CoreError::Invalid(_) | CoreError::NotFound { .. })
	));
}
