//! The combined registers and their header figures (ST-12), over the worked
//! example in docs/finance/statements.md.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, Category, CategoryGroup, CategoryGroupId,
	CategoryId, Change, CivilDate, Money, Row, SplitRole, Transaction, TransactionId,
};
use veritas_session::make_transfer::can_make_transfer;
use veritas_session::register::{Filter, Scope, Sort, SortKey, Totals, first_date, page, totals};

fn date(day: u32) -> CivilDate {
	CivilDate::new(2026, 11, day).unwrap()
}

fn account(id: &str, name: &str, off_budget: bool, closed: bool, tombstone: bool) -> Account {
	Account {
		id: AccountId::new(id),
		name: name.to_owned(),
		off_budget,
		closed,
		group: None,
		sort_order: 0.0,
		tombstone,
		last_reconciled: None,
	}
}

#[derive(Clone, Copy)]
struct Flags {
	cleared: bool,
}

fn txn(id: &str, account: &str, day: u32, minor: i64, flags: Flags) -> Transaction {
	Transaction {
		id: TransactionId::new(id),
		account: AccountId::new(account),
		date: date(day),
		amount: Money::from_minor(minor),
		payee: None,
		imported_payee: None,
		category: None,
		notes: None,
		cleared: flags.cleared,
		reconciled: false,
		split: SplitRole::None,
		transfer: None,
		schedule: None,
		starting_balance: false,
		sort_order: f64::from(day),
		tombstone: false,
		split_error: None,
	}
}

fn put(data: &mut BudgetData, rows: impl IntoIterator<Item = Row>) {
	for row in rows {
		Change::put(data, row).apply(data);
	}
}

/// CHK, VISA, BRK, MTG, OLD (closed) and GONE (deleted), as ST-12's example.
fn world() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	data.category_groups.insert(
		CategoryGroupId::new("g"),
		CategoryGroup {
			id: CategoryGroupId::new("g"),
			name: "Bills".to_owned(),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
	data.categories.insert(
		CategoryId::new("food"),
		Category {
			id: CategoryId::new("food"),
			name: "Food".to_owned(),
			group: CategoryGroupId::new("g"),
			is_income: false,
			hidden: false,
			sort_order: 0.0,
			tombstone: false,
		},
	);
	data.category_mapping
		.insert(CategoryId::new("food"), CategoryId::new("food"));
	for (id, name, off, closed, gone) in [
		("chk", "Checking", false, false, false),
		("visa", "Visa", false, false, false),
		("brk", "Brokerage", true, false, false),
		("mtg", "Mortgage", true, false, false),
		("old", "Old", false, true, false),
		("gone", "Gone", false, false, true),
	] {
		data.accounts
			.insert(AccountId::new(id), account(id, name, off, closed, gone));
	}
	let cleared = Flags { cleared: true };
	let open = Flags { cleared: false };
	let mut coffee = txn("coffee", "chk", 3, -2500, open);
	coffee.notes = Some("coffee".to_owned());
	let mut parent = txn("split", "chk", 4, -6000, open);
	parent.split = SplitRole::Parent;
	let mut food = txn("line-food", "chk", 4, -4000, open);
	food.split = SplitRole::Child {
		parent: parent.id.clone(),
	};
	food.category = Some(CategoryId::new("food"));
	let mut other = txn("line-other", "chk", 4, -2000, open);
	other.split = SplitRole::Child {
		parent: parent.id.clone(),
	};
	put(
		&mut data,
		[
			txn("salary", "chk", 1, 100_000, cleared),
			coffee,
			parent,
			food,
			other,
			txn("visa-paid", "visa", 2, -45_000, cleared),
			txn("visa-open", "visa", 5, -15_000, open),
			txn("brk", "brk", 1, 900_000, cleared),
			txn("mtg", "mtg", 1, -25_000_000, cleared),
			txn("old", "old", 1, 1_500, cleared),
			txn("gone", "gone", 1, 777, cleared),
		]
		.into_iter()
		.map(Row::Transaction),
	);
	data
}

fn sums(data: &BudgetData, scope: &Scope, filter: &Filter) -> (i64, i64, i64, Option<i64>) {
	let Totals {
		balance,
		cleared,
		uncleared,
		filtered,
	} = totals(data, scope, filter).unwrap();
	(
		balance.minor(),
		cleared.minor(),
		uncleared.minor(),
		filtered.map(Money::minor),
	)
}

fn listed(data: &BudgetData, scope: &Scope, filter: &Filter, sort: Sort) -> Vec<String> {
	page(data, scope, filter, sort, 0, 100)
		.unwrap()
		.rows
		.into_iter()
		.map(|row| row.id.to_string())
		.collect()
}

const NEWEST: Sort = Sort::DEFAULT;

#[test]
fn st_12_header_figures_per_scope() {
	let data = world();
	let none = Filter::default();
	assert_eq!(
		sums(&data, &Scope::Account(AccountId::new("chk")), &none),
		(91_500, 100_000, -8_500, None)
	);
	assert_eq!(
		sums(&data, &Scope::Account(AccountId::new("visa")), &none),
		(-60_000, -45_000, -15_000, None)
	);
	assert_eq!(
		sums(&data, &Scope::OnBudget, &none),
		(31_500, 55_000, -23_500, None)
	);
	assert_eq!(
		sums(&data, &Scope::OffBudget, &none),
		(-24_100_000, -24_100_000, 0, None)
	);
	assert_eq!(
		sums(&data, &Scope::All, &none),
		(-24_067_000, -24_043_500, -23_500, None)
	);
}

#[test]
fn cleared_and_uncleared_always_add_up_to_the_balance() {
	let data = world();
	for scope in [
		Scope::OnBudget,
		Scope::OffBudget,
		Scope::All,
		Scope::Account(AccountId::new("chk")),
	] {
		let (balance, cleared, uncleared, _) = sums(&data, &scope, &Filter::default());
		assert_eq!(cleared + uncleared, balance);
	}
}

#[test]
fn on_budget_and_off_budget_leave_closed_accounts_out_and_all_keeps_them() {
	let data = world();
	let ids = |scope| {
		let mut ids = listed(&data, &scope, &Filter::default(), NEWEST);
		ids.sort();
		ids
	};
	assert!(!ids(Scope::OnBudget).contains(&"old".to_owned()));
	assert!(ids(Scope::All).contains(&"old".to_owned()));
	assert!(!ids(Scope::All).contains(&"gone".to_owned()));
	let all = sums(&data, &Scope::All, &Filter::default()).0;
	let on = sums(&data, &Scope::OnBudget, &Filter::default()).0;
	let off = sums(&data, &Scope::OffBudget, &Filter::default()).0;
	assert_eq!(all, on + off + 1_500, "On + Off + closed rows = All");
}

#[test]
fn closing_an_account_moves_its_rows_out_of_on_budget_only() {
	let mut data = world();
	data.accounts
		.get_mut(&AccountId::new("old"))
		.unwrap()
		.closed = false;
	assert_eq!(sums(&data, &Scope::OnBudget, &Filter::default()).0, 33_000);
	data.accounts
		.get_mut(&AccountId::new("old"))
		.unwrap()
		.closed = true;
	assert_eq!(sums(&data, &Scope::OnBudget, &Filter::default()).0, 31_500);
	assert_eq!(sums(&data, &Scope::All, &Filter::default()).0, -24_067_000);
}

#[test]
fn a_filter_adds_the_filtered_balance_and_leaves_the_scope_figures() {
	let data = world();
	let coffee = Filter {
		search: Some("coffee".to_owned()),
		..Filter::default()
	};
	assert_eq!(
		sums(&data, &Scope::All, &coffee),
		(-24_067_000, -24_043_500, -23_500, Some(-2_500))
	);
	assert_eq!(listed(&data, &Scope::All, &coffee, NEWEST), ["coffee"]);
	let nothing = Filter {
		search: Some("zebra".to_owned()),
		..Filter::default()
	};
	assert_eq!(sums(&data, &Scope::All, &nothing).3, Some(0));
}

#[test]
fn a_category_filter_sums_the_matching_line_never_the_parent() {
	let data = world();
	let food = Filter {
		category: Some(CategoryId::new("food")),
		..Filter::default()
	};
	assert_eq!(listed(&data, &Scope::All, &food, NEWEST), ["split"]);
	assert_eq!(sums(&data, &Scope::All, &food).3, Some(-4_000));
}

#[test]
fn an_empty_scope_reads_zero() {
	let data = BudgetData::empty(BudgetType::Envelope);
	assert_eq!(
		sums(&data, &Scope::OnBudget, &Filter::default()),
		(0, 0, 0, None)
	);
}

#[test]
fn the_account_column_sorts_across_accounts_in_either_direction() {
	let data = world();
	let by_account = |ascending| {
		let sort = Sort {
			key: SortKey::Account,
			ascending,
		};
		let rows = page(&data, &Scope::OnBudget, &Filter::default(), sort, 0, 100)
			.unwrap()
			.rows;
		rows.iter()
			.map(|row| row.account_name.clone())
			.collect::<Vec<_>>()
	};
	let up = by_account(true);
	assert_eq!(up.first().map(String::as_str), Some("Checking"));
	assert_eq!(up.last().map(String::as_str), Some("Visa"));
	let down = by_account(false);
	assert_eq!(down.first().map(String::as_str), Some("Visa"));
}

#[test]
fn a_combined_register_has_no_running_balance() {
	let data = world();
	let rows = page(&data, &Scope::All, &Filter::default(), NEWEST, 0, 100)
		.unwrap()
		.rows;
	assert!(rows.iter().all(|row| row.running_balance.is_none()));
}

#[test]
fn rows_of_two_accounts_in_one_register_can_be_linked_as_a_transfer() {
	let mut data = world();
	let open = Flags { cleared: false };
	put(
		&mut data,
		[
			Row::Transaction(txn("out", "chk", 6, -7_000, open)),
			Row::Transaction(txn("in", "brk", 6, 7_000, open)),
		],
	);
	let ids = [TransactionId::new("out"), TransactionId::new("in")];
	assert!(can_make_transfer(&data, &ids));
	assert!(!can_make_transfer(&data, &ids[..1]));
	assert!(!can_make_transfer(
		&data,
		&[ids[0].clone(), TransactionId::new("coffee")]
	));
}

#[test]
fn a_transfer_moves_on_budget_and_off_budget_and_leaves_all_unchanged() {
	let before = world();
	let mut after = world();
	let open = Flags { cleared: false };
	let mut out = txn("out", "chk", 6, -7_000, open);
	out.transfer = Some(TransactionId::new("in"));
	let mut into = txn("in", "brk", 6, 7_000, open);
	into.transfer = Some(TransactionId::new("out"));
	put(&mut after, [Row::Transaction(out), Row::Transaction(into)]);
	let balance = |data: &BudgetData, scope| sums(data, &scope, &Filter::default()).0;
	assert_eq!(
		balance(&after, Scope::OnBudget) - balance(&before, Scope::OnBudget),
		-7_000
	);
	assert_eq!(
		balance(&after, Scope::OffBudget) - balance(&before, Scope::OffBudget),
		7_000
	);
	assert_eq!(balance(&after, Scope::All), balance(&before, Scope::All));
}

#[test]
fn a_search_of_only_spaces_is_no_filter() {
	let data = world();
	let spaces = Filter {
		search: Some("   ".to_owned()),
		..Filter::default()
	};
	assert_eq!(
		sums(&data, &Scope::All, &spaces),
		sums(&data, &Scope::All, &Filter::default())
	);
	assert_eq!(
		sums(&data, &Scope::All, &spaces).3,
		None,
		"no Filtered balance for whitespace"
	);
	assert_eq!(
		listed(&data, &Scope::All, &spaces, NEWEST),
		listed(&data, &Scope::All, &Filter::default(), NEWEST)
	);
}

/// ST-9.8: where a graph over all dates starts, from the rows the balance sums.
#[test]
fn the_first_date_is_the_earliest_counted_row_up_to_today() {
	let mut data = world();
	let of = |data: &BudgetData, id: &str, today: u32| {
		first_date(data, &Scope::Account(AccountId::new(id)), date(today))
	};
	assert_eq!(of(&data, "chk", 20), Some(date(1)));
	assert_eq!(of(&data, "visa", 20), Some(date(2)));
	assert_eq!(of(&data, "visa", 2), Some(date(2)), "today counts");
	assert_eq!(of(&data, "visa", 1), None, "rows still to come don't");
	assert_eq!(first_date(&data, &Scope::All, date(20)), Some(date(1)));

	let cleared = Flags { cleared: true };
	let mut parent = txn("trip", "old", 2, -300, cleared);
	parent.split = SplitRole::Parent;
	let mut line = txn("trip-line", "old", 6, -300, cleared);
	line.split = SplitRole::Child {
		parent: parent.id.clone(),
	};
	let mut opening = txn("old", "old", 1, 1_500, cleared);
	opening.tombstone = true;
	put(
		&mut data,
		[opening, parent, line].into_iter().map(Row::Transaction),
	);
	assert_eq!(
		of(&data, "old", 20),
		Some(date(6)),
		"neither a deleted row nor a split's parent is in the balance"
	);
}
