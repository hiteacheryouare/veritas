//! ST-11.6, the off-budget flip's confirm: what moving an account to the
//! other side of the budget changes over all of history. Today is
//! 2026-11-22, so the latest complete month is October.

#![allow(clippy::unwrap_used, clippy::expect_used, clippy::panic)]

use veritas_domain::{
	Account, AccountId, BudgetData, BudgetType, Category, CategoryGroup, CategoryGroupId,
	CategoryId, CategoryKind, CategoryMeta, Change, CivilDate, Money, Payee, PayeeId, Row,
	SplitRole, Transaction, TransactionId, YearMonth,
};
use veritas_reports::classify;
use veritas_session::accounts::set_off_budget;
use veritas_session::off_budget_flip::{
	FlipChange, FlipOutcome, FlipReport, OffBudgetFlip, off_budget_flip_preview,
};
use veritas_session::writes::applied;

fn date(text: &str) -> CivilDate {
	let parts: Vec<u32> = text.split('-').map(|p| p.parse().unwrap()).collect();
	CivilDate::new(i32::try_from(parts[0]).unwrap(), parts[1], parts[2]).unwrap()
}

const TODAY: &str = "2026-11-22";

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

fn add(data: &mut BudgetData, transaction: Transaction) {
	Change::put(data, Row::Transaction(transaction)).apply(data);
}

/// A transfer, written as Actual writes it: two linked rows, each with the
/// other account's transfer payee. A category sits on the `from` leg only.
fn transfer(
	data: &mut BudgetData,
	id: &str,
	from: &str,
	to: &str,
	day: &str,
	minor: i64,
	category: Option<&str>,
) {
	let mut out = row(&format!("{id}-out"), from, day, -minor, category);
	out.payee = Some(PayeeId::new(format!("to-{to}")));
	out.transfer = Some(TransactionId::new(format!("{id}-in")));
	let mut incoming = row(&format!("{id}-in"), to, day, minor, None);
	incoming.payee = Some(PayeeId::new(format!("to-{from}")));
	incoming.transfer = Some(TransactionId::new(format!("{id}-out")));
	add(data, out);
	add(data, incoming);
}

/// Checking (on budget) with a paycheck, groceries in September and October,
/// an uncategorized move and a categorized one, both to Savings (off budget).
fn world() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "chk", "Checking", false);
	account(&mut data, "sav", "Savings", true);
	category(&mut data, "pay", "Income", true);
	category(&mut data, "food", "Bills", false);
	category(&mut data, "stash", "Bills", false);
	data.category_meta.insert(
		CategoryId::new("stash"),
		CategoryMeta {
			kind: Some(CategoryKind::Savings),
			tax_bucket: None,
			archived_on: None,
		},
	);
	add(
		&mut data,
		row("pay-oct", "chk", "2026-10-01", 100_000, Some("pay")),
	);
	add(
		&mut data,
		row("food-sep", "chk", "2026-09-12", -4_000, Some("food")),
	);
	add(
		&mut data,
		row("food-oct", "chk", "2026-10-05", -20_000, Some("food")),
	);
	transfer(&mut data, "move", "chk", "sav", "2026-10-10", 30_000, None);
	transfer(
		&mut data,
		"stash",
		"chk",
		"sav",
		"2026-10-15",
		50_000,
		Some("stash"),
	);
	data
}

fn preview(data: &BudgetData, id: &str) -> OffBudgetFlip {
	off_budget_flip_preview(
		data,
		&classify(data),
		&AccountId::new(id),
		date(TODAY),
		None,
	)
	.unwrap()
}

fn change(transfer: bool, outcome: FlipOutcome, rows: u32, amount: i64) -> FlipChange {
	FlipChange {
		transfer,
		outcome,
		rows,
		amount: Money::from_minor(amount),
	}
}

fn effect(flip: &OffBudgetFlip, report: FlipReport) -> (i64, i64) {
	let found = flip
		.effects
		.iter()
		.find(|effect| effect.report == report)
		.unwrap();
	(found.before.minor(), found.after.minor())
}

#[test]
fn flipping_a_checking_account_off_budget_counts_every_row_and_the_latest_month() {
	let data = world();
	let flip = preview(&data, "chk");

	assert!(flip.to_off_budget);
	assert_eq!(flip.name, "Checking");
	assert!(flip.needs_confirm());
	// Three entries (paycheck and two groceries) and two pairs, both legs of
	// each pair.
	assert_eq!(flip.rows_changed, 7);
	assert_eq!(
		flip.changes,
		vec![
			change(true, FlipOutcome::OffBudgetTransfers, 2, 80_000),
			change(false, FlipOutcome::Adjustments, 3, 124_000),
		],
		"primary legs only, a pair counted once, amounts without signs"
	);
	// Every categorized row of the account, whatever happens to its kind:
	// paycheck, two groceries and the categorized move.
	assert_eq!(flip.envelope_entries, 4);
	assert_eq!(flip.envelope_amount.minor(), 174_000);
	assert_eq!(flip.month, YearMonth::parse("2026-10").unwrap());
	assert_eq!(effect(&flip, FlipReport::Income), (100_000, 0));
	assert_eq!(effect(&flip, FlipReport::Expenses), (20_000, 0));
	assert_eq!(effect(&flip, FlipReport::NetProfit), (80_000, 0));
	assert_eq!(effect(&flip, FlipReport::DebtPaydown), (0, 0));
	assert_eq!(effect(&flip, FlipReport::Savings), (50_000, 0));
	assert_eq!(effect(&flip, FlipReport::NetCashFlow), (30_000, 0));
	assert_eq!(
		effect(&flip, FlipReport::UnreviewedTransfers),
		(30_000, 0),
		"the uncategorized move was unreviewed while Savings was across the line"
	);
}

#[test]
fn the_preview_agrees_with_classifying_after_the_write() {
	let data = world();
	let flip = preview(&data, "chk");
	let flipped = applied(
		&data,
		&set_off_budget(&data, &AccountId::new("chk"), true, None, date(TODAY)).unwrap(),
	);

	let before = classify(&data);
	let after = classify(&flipped);
	let changed = after
		.rows()
		.iter()
		.filter(|row| {
			let old = before.get(&row.id).unwrap();
			(old.decision, old.leg, old.flags) != (row.decision, row.leg, row.flags)
		})
		.count();
	assert_eq!(flip.rows_changed as usize, changed);
}

#[test]
fn moving_it_back_on_budget_reads_as_the_same_rows_the_other_way() {
	let data = world();
	let flipped = applied(
		&data,
		&set_off_budget(&data, &AccountId::new("chk"), true, None, date(TODAY)).unwrap(),
	);
	let back = preview(&flipped, "chk");

	assert!(!back.to_off_budget);
	assert_eq!(back.rows_changed, 7);
	assert_eq!(
		back.changes,
		vec![
			change(false, FlipOutcome::Income, 1, 100_000),
			change(false, FlipOutcome::Expenses, 2, 24_000),
			change(true, FlipOutcome::Savings, 1, 50_000),
			change(true, FlipOutcome::UnreviewedTransfers, 1, 30_000),
		]
	);
	assert_eq!(back.envelope_entries, 4, "they start counting again");
	assert_eq!(effect(&back, FlipReport::Income), (0, 100_000));
	assert_eq!(effect(&back, FlipReport::Expenses), (0, 20_000));
	assert_eq!(effect(&back, FlipReport::NetProfit), (0, 80_000));
	assert_eq!(effect(&back, FlipReport::DebtPaydown), (0, 0));
	assert_eq!(effect(&back, FlipReport::Savings), (0, 50_000));
	assert_eq!(effect(&back, FlipReport::NetCashFlow), (0, 30_000));
	assert_eq!(effect(&back, FlipReport::UnreviewedTransfers), (0, 30_000));
}

#[test]
fn an_account_with_nothing_to_reclassify_needs_no_confirm() {
	let mut data = world();
	account(&mut data, "empty", "Old card", false);
	let flip = preview(&data, "empty");

	assert_eq!(flip.rows_changed, 0);
	assert!(flip.changes.is_empty());
	assert_eq!(flip.envelope_entries, 0);
	assert!(!flip.needs_confirm());
	for figure in &flip.effects {
		assert_eq!(figure.before, figure.after, "{:?}", figure.report);
	}
}

#[test]
fn a_categorized_entry_alone_still_needs_the_confirm() {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "chk", "Checking", false);
	category(&mut data, "food", "Bills", false);
	add(
		&mut data,
		row("lone", "chk", "2026-10-05", -1_234, Some("food")),
	);
	let flip = preview(&data, "chk");

	assert_eq!(flip.envelope_entries, 1);
	assert_eq!(flip.envelope_amount.minor(), 1_234);
	assert!(flip.needs_confirm());
	assert_eq!(flip.rows_changed, 1);
	assert_eq!(
		flip.changes,
		vec![change(false, FlipOutcome::Adjustments, 1, 1_234)]
	);
	assert_eq!(effect(&flip, FlipReport::Expenses), (1_234, 0));
	assert_eq!(effect(&flip, FlipReport::NetProfit), (-1_234, 0));
	assert_eq!(effect(&flip, FlipReport::NetCashFlow), (-1_234, 0));
}

#[test]
fn only_the_second_leg_of_a_pair_goes_without_a_line() {
	// ST-11.6.2: every changed primary leg has a line, so what `n` counts
	// beyond the lines is the second leg of each of the two pairs.
	let data = world();
	for (id, to) in [("chk", true), ("sav", false)] {
		let flip = preview(&data, id);
		assert_eq!(flip.to_off_budget, to);
		let lines: u32 = flip.changes.iter().map(|line| line.rows).sum();
		let secondary_legs = flip.rows_changed - lines;
		assert_eq!(
			secondary_legs, 2,
			"{id}: only the second leg of each pair has no line of its own"
		);
	}
}

#[test]
fn a_deleted_or_unknown_account_is_refused_before_anything_is_computed() {
	let data = world();
	let result = off_budget_flip_preview(
		&data,
		&classify(&data),
		&AccountId::new("missing"),
		date(TODAY),
		None,
	);
	assert!(result.is_err());
}

/// Checking and a student loan, both on budget (statements.md A-6): a
/// payment pair on the 20th of August, September and October, and interest
/// recorded on the loan at the end of August.
fn loan_world() -> BudgetData {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "chk", "CHK", false);
	account(&mut data, "sl", "SL", false);
	category(&mut data, "interest", "Bills", false);
	for (id, day) in [
		("aug", "2026-08-20"),
		("sep", "2026-09-20"),
		("oct", "2026-10-20"),
	] {
		transfer(&mut data, id, "chk", "sl", day, 38_550, None);
	}
	add(
		&mut data,
		row("interest", "sl", "2026-08-31", -9_000, Some("interest")),
	);
	data
}

#[test]
fn a6_moving_the_loan_off_budget_reads_as_the_spec_says() {
	let flip = preview(&loan_world(), "sl");

	assert_eq!(flip.rows_changed, 7);
	assert_eq!(
		flip.changes,
		vec![
			change(true, FlipOutcome::UnreviewedTransfers, 3, 115_650),
			change(false, FlipOutcome::Adjustments, 1, 9_000),
		]
	);
	assert_eq!(flip.envelope_entries, 1);
	assert_eq!(flip.envelope_amount.minor(), 9_000);
	assert_eq!(flip.month, YearMonth::parse("2026-10").unwrap());
	assert_eq!(effect(&flip, FlipReport::UnreviewedTransfers), (0, 38_550));
	assert_eq!(effect(&flip, FlipReport::Expenses), (0, 0));
	assert_eq!(effect(&flip, FlipReport::NetProfit), (0, 0));
	assert_eq!(effect(&flip, FlipReport::NetCashFlow), (0, 0));
}

#[test]
fn a6_with_today_in_september_reads_august() {
	let data = loan_world();
	let flip = off_budget_flip_preview(
		&data,
		&classify(&data),
		&AccountId::new("sl"),
		date("2026-09-15"),
		None,
	)
	.unwrap();

	assert_eq!(flip.month, YearMonth::parse("2026-08").unwrap());
	assert_eq!(effect(&flip, FlipReport::Expenses), (9_000, 0));
	assert_eq!(effect(&flip, FlipReport::NetProfit), (-9_000, 0));
	assert_eq!(effect(&flip, FlipReport::NetCashFlow), (-9_000, 0));
	assert_eq!(effect(&flip, FlipReport::UnreviewedTransfers), (0, 38_550));
}

#[test]
fn a_categorized_starting_balance_changes_no_row_but_still_asks() {
	// Its decision is the same on either side of the budget, so n is 0 and
	// only the envelope line remains (ST-11.6).
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "chk", "Checking", false);
	category(&mut data, "pay", "Income", true);
	let mut start = row("start", "chk", "2026-01-01", 123_400, Some("pay"));
	start.starting_balance = true;
	add(&mut data, start);
	let flip = preview(&data, "chk");

	assert_eq!(flip.rows_changed, 0);
	assert!(flip.changes.is_empty());
	assert_eq!(flip.envelope_entries, 1);
	assert_eq!(flip.envelope_amount.minor(), 123_400);
	assert!(flip.needs_confirm());
	for figure in &flip.effects {
		assert_eq!(
			figure.before, figure.after,
			"{:?}: the block reads that no figure changes",
			figure.report
		);
	}
}

#[test]
fn lines_that_share_an_outcome_list_transfers_before_entries() {
	// ST-11.6.2. Checking is off budget with a categorized purchase and a
	// categorized move to Savings. Moved on budget, the purchase becomes an
	// expense (row 13) and the move one too (row 8), two lines of one outcome.
	let mut data = BudgetData::empty(BudgetType::Envelope);
	account(&mut data, "chk", "Checking", true);
	account(&mut data, "sav", "Savings", true);
	category(&mut data, "food", "Bills", false);
	add(
		&mut data,
		row("buy", "chk", "2026-10-05", -2_000, Some("food")),
	);
	transfer(
		&mut data,
		"move",
		"chk",
		"sav",
		"2026-10-10",
		5_000,
		Some("food"),
	);
	let flip = preview(&data, "chk");

	assert_eq!(
		flip.changes,
		vec![
			change(true, FlipOutcome::Expenses, 1, 5_000),
			change(false, FlipOutcome::Expenses, 1, 2_000),
		]
	);
}
