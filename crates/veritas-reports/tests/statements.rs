//! R-REP-5, R-REP-7: balances and net worth (ST-2), the Balance Sheet (ST-3),
//! Owner's Equity (ST-4, ST-5), the Cash Flow Statement (ST-6) and the
//! statement edge cases (ST-7), per docs/finance/statements.md.

#![allow(clippy::unwrap_used)]

mod support;

use support::*;
use veritas_domain::{
	AccountId, AccountKind, AccountMeta, Card, CardId, CardKind, Money, YearMonth,
};
use veritas_reports::Period;
use veritas_reports::{
	AccountGroupSection, BalanceSheet, IncomeStatement, OwnersEquity, Side, TypeHeading,
	account_balances, balance_sheet, cash_flow, cash_flow_by_month, income_statement,
	net_profit_by_month, net_worth, net_worth_by_month, owners_equity,
};

fn sheet(book: &Book, on: &str) -> BalanceSheet {
	balance_sheet(&book.budget, &book.classify(), date(on)).unwrap()
}

fn equity(book: &Book, period: &str) -> OwnersEquity {
	let equity = owners_equity(&book.budget, &book.classify(), month(period)).unwrap();
	assert_eq!(
		equity.unexplained().unwrap(),
		Money::ZERO,
		"ST-4 must close on {period}"
	);
	equity
}

fn lines(equity: &OwnersEquity) -> [i64; 9] {
	[
		equity.opening.minor(),
		equity.net_income.total.minor(),
		equity.capitalized_transfers.total.minor(),
		equity.starting_balances.total.minor(),
		equity.reconciliation_adjustments.total.minor(),
		equity.revaluations.total.minor(),
		equity.unpaired_transfers.total.minor(),
		equity.in_transit.total.minor(),
		equity.closing.minor(),
	]
}

fn balances(book: &Book, on: &str) -> Vec<(String, i64)> {
	account_balances(&book.budget, &book.classify(), date(on))
		.unwrap()
		.into_iter()
		.map(|line| (line.account.to_string(), line.balance.minor()))
		.collect()
}

fn sheet_accounts(sheet: &BalanceSheet, side: Side) -> Vec<(String, i64)> {
	let sections = match side {
		Side::Asset => &sheet.assets,
		Side::Liability => &sheet.liabilities,
	};
	sections
		.iter()
		.flat_map(|section| &section.accounts)
		.map(|line| (line.account.to_string(), line.amount.minor()))
		.collect()
}

fn named(pairs: &[(&str, i64)]) -> Vec<(String, i64)> {
	pairs
		.iter()
		.map(|(name, amount)| ((*name).to_owned(), *amount))
		.collect()
}

#[test]
fn st5_master_january_balances_and_balance_sheet() {
	let book = master();
	assert_eq!(
		balances(&book, "2027-01-31"),
		named(&[
			("CHK", 388_800),
			("VISA", -7_500),
			("SAV", 520_000),
			("LOAN", -948_000),
			("BRK", 1_015_000),
			("CAR", 50_000),
			("CD", 100_000),
		])
	);
	let sheet = sheet(&book, "2027-01-31");
	assert_eq!(sheet.total_assets.minor(), 2_073_800);
	assert_eq!(sheet.total_liabilities.minor(), 955_500);
	assert_eq!(sheet.net_worth.minor(), 1_118_300);
	assert_eq!(
		sheet_accounts(&sheet, Side::Liability),
		named(&[("VISA", 7_500), ("LOAN", 948_000)])
	);
	assert_eq!(
		net_worth(&book.classify(), date("2027-01-31"))
			.unwrap()
			.minor(),
		1_118_300
	);
}

#[test]
fn st5_master_january_equity_reconciles_to_the_cent() {
	let equity = equity(&master(), "2027-01");
	assert_eq!(
		lines(&equity),
		[
			720_000, 234_500, 50_000, 100_000, -1_200, 15_000, 0, 0, 1_118_300
		]
	);
	assert_eq!(equity.capitalized_transfers.rows, ids(&["T8"]));
	assert_eq!(equity.starting_balances.rows, ids(&["T7"]));
	assert_eq!(equity.reconciliation_adjustments.rows, ids(&["T10"]));
	assert_eq!(equity.revaluations.rows, ids(&["T9"]));
}

#[test]
fn st5_master_february_chains_from_january() {
	let book = master();
	let equity = equity(&book, "2027-02");
	assert_eq!(
		lines(&equity),
		[1_118_300, 297_500, 0, 0, 0, 0, 0, 0, 1_415_800]
	);
	assert_eq!(sheet(&book, "2027-02-28").net_worth.minor(), 1_415_800);
	assert_eq!(
		balances(&book, "2027-02-28"),
		named(&[
			("CHK", 678_800),
			("VISA", 0),
			("SAV", 520_000),
			("LOAN", -948_000),
			("BRK", 1_015_000),
			("CAR", 50_000),
			("CD", 100_000),
		])
	);
}

#[test]
fn st6_master_cash_flow_closes_on_budget_cash() {
	let book = master();
	let january = cash_flow(&book.budget, &book.classify(), month("2027-01")).unwrap();
	assert_eq!(
		[
			january.opening,
			january.net_profit.total,
			january.debt_paydown.total,
			january.savings.total,
			january.net_cash_flow.total,
			january.unreviewed_transfers.total,
			january.change_from_operations,
			january.starting_balances.total,
			january.reconciliation_adjustments.total,
			january.closing,
		]
		.map(Money::minor),
		[
			200_000, 234_500, -32_000, -20_000, 182_500, 0, 182_500, 0, -1_200, 381_300
		]
	);
	assert_eq!(january.unexplained().unwrap(), Money::ZERO);

	let february = cash_flow(&book.budget, &book.classify(), month("2027-02")).unwrap();
	assert_eq!(
		(
			february.opening.minor(),
			february.net_cash_flow.total.minor(),
			february.closing.minor()
		),
		(381_300, 297_500, 678_800)
	);
	assert_eq!(february.unexplained().unwrap(), Money::ZERO);
}

#[test]
fn st7_s1_closed_account_with_a_balance_stays_on_the_sheet() {
	let mut book = master();
	book.budget
		.accounts
		.get_mut(&AccountId::new("SAV"))
		.unwrap()
		.closed = true;
	book.budget
		.accounts
		.get_mut(&AccountId::new("CAR"))
		.unwrap()
		.closed = true;
	let sheet = sheet(&book, "2026-12-31");
	let assets = sheet_accounts(&sheet, Side::Asset);
	assert!(assets.contains(&("SAV".to_owned(), 500_000)));
	assert!(
		!assets.iter().any(|(name, _)| name == "CAR"),
		"a zero-balance closed account is omitted"
	);
	assert!(assets.contains(&("CD".to_owned(), 0)), "open accounts stay");
	let line = sheet
		.assets
		.iter()
		.flat_map(|section| &section.accounts)
		.find(|line| line.account == AccountId::new("SAV"))
		.unwrap();
	assert!(line.closed);
	assert_eq!(sheet.net_worth.minor(), 720_000);
}

#[test]
fn st7_s2_off_budget_revaluation_alone() {
	let mut book = master_book();
	book.row("Up", "BRK", "2027-01-25", 15_000);
	let equity = equity(&book, "2027-01");
	assert_eq!(lines(&equity), [720_000, 0, 0, 0, 0, 15_000, 0, 0, 735_000]);
}

#[test]
fn st7_s3_starting_balance_is_equity_not_income() {
	let mut book = master_book();
	book.row("Open", "CD", "2027-01-15", 100_000)
		.starting_balance = true;
	let equity = equity(&book, "2027-01");
	assert_eq!(
		lines(&equity),
		[720_000, 0, 0, 100_000, 0, 0, 0, 0, 820_000]
	);
}

#[test]
fn st7_s4_capitalized_transfer_reversed() {
	let mut book = master_book();
	book.transfer("Sold", "CHK", "CAR", "2027-01-20", 50_000)
		.in_category("Car purchase");
	let equity = equity(&book, "2027-01");
	assert_eq!(
		book.net_profit(month("2027-01")).expenses.total.minor(),
		-50_000
	);
	assert_eq!(equity.capitalized_transfers.total.minor(), -50_000);
	assert_eq!(equity.closing, equity.opening);
}

#[test]
fn st7_s5_debt_payment_moves_net_worth_by_the_interest_only() {
	let mut book = master_book();
	book.parent("Pay", "CHK", "2027-01-10", -40_000);
	book.transfer("Principal", "CHK", "LOAN", "2027-01-10", -32_000)
		.in_category("Loan principal")
		.child_of("Pay");
	book.row("Interest", "CHK", "2027-01-10", -8_000)
		.in_category("Loan interest")
		.child_of("Pay");
	let equity = equity(&book, "2027-01");
	assert_eq!(lines(&equity), [720_000, -8_000, 0, 0, 0, 0, 0, 0, 712_000]);
	assert!(balances(&book, "2027-01-31").contains(&("LOAN".to_owned(), -948_000)));
}

#[test]
fn st7_s6_zero_history_period() {
	let equity = equity(&master(), "2031-06");
	assert_eq!(equity.closing, equity.opening);
	assert!(equity.lines().iter().all(|line| line.rows.is_empty()));
}

#[test]
fn st7_s7_unreviewed_transfer_shows_in_cash_flow_review_line() {
	let mut book = master_book();
	book.row("Pay", "CHK", "2027-05-01", 100_000)
		.in_category("Paycheck");
	book.row("Food", "CHK", "2027-05-02", -20_000)
		.in_category("Groceries");
	book.transfer("Move", "CHK", "BRK", "2027-05-03", -10_000);
	let flow = cash_flow(&book.budget, &book.classify(), month("2027-05")).unwrap();
	assert_eq!(flow.net_cash_flow.total.minor(), 80_000);
	assert_eq!(flow.unreviewed_transfers.total.minor(), -10_000);
	assert_eq!(flow.change_from_operations.minor(), 70_000);
	assert_eq!(
		(flow.closing.checked_sub(flow.opening)).unwrap().minor(),
		70_000
	);
	let equity = equity(&book, "2027-05");
	assert_eq!(equity.unpaired_transfers.total.minor(), 0);
	assert_eq!(equity.net_income.total.minor(), 80_000);
}

#[test]
fn st7_s8_unpaired_transfer_is_line_e6() {
	let mut book = master_book();
	book.row("U", "CHK", "2027-05-03", -10_000)
		.in_category("Savings")
		.payee = Some(Book::transfer_payee("SAV"));
	let equity = equity(&book, "2027-05");
	assert_eq!(
		lines(&equity),
		[720_000, 0, 0, 0, 0, 0, -10_000, 0, 710_000]
	);
	assert_eq!(equity.unpaired_transfers.rows, ids(&["U"]));
	assert_eq!(sheet(&book, "2027-05-31").net_worth, equity.closing);
}

#[test]
fn st4_e6_one_way_link_counts_both_rows_and_nets_to_zero() {
	let mut book = master_book();
	book.transfer("S", "CHK", "SAV", "2027-05-12", -20_000)
		.in_category("Savings");
	book.get("Sm").transfer = None;
	let equity = equity(&book, "2027-05");
	assert_eq!(equity.unpaired_transfers.rows, ids(&["S", "Sm"]));
	assert_eq!(equity.unpaired_transfers.total, Money::ZERO);
}

#[test]
fn st7_s12_the_balance_sign_decides_the_side_and_metadata_only_places_zero() {
	let mut book = master_book();
	book.account("MORT", true);
	for (account, kind) in [
		("LOAN", AccountKind::Liability),
		("MORT", AccountKind::Liability),
		("BRK", AccountKind::Asset),
	] {
		book.budget.account_meta.insert(
			AccountId::new(account),
			AccountMeta {
				kind: Some(kind),
				..AccountMeta::default()
			},
		);
	}
	book.row("Overpaid", "LOAN", "2027-01-05", 985_000);
	book.row("Margin", "BRK", "2027-01-05", -1_100_000);
	let before = sheet(&book, "2027-01-04").net_worth;
	let sheet = sheet(&book, "2027-01-31");
	let assets = sheet_accounts(&sheet, Side::Asset);
	assert!(
		assets.contains(&("LOAN".to_owned(), 5_000)),
		"an overpaid loan is an asset"
	);
	assert_eq!(
		sheet_accounts(&sheet, Side::Liability),
		named(&[("BRK", 100_000), ("MORT", 0)])
	);
	assert!(assets.contains(&("CD".to_owned(), 0)));
	assert_eq!(
		sheet
			.total_assets
			.checked_sub(sheet.total_liabilities)
			.unwrap(),
		sheet.net_worth
	);
	assert_eq!(
		sheet.net_worth.minor(),
		before.minor() + 985_000 - 1_100_000
	);
}

#[test]
fn st7_s9_savings_transfer_legs_on_different_dates_are_in_transit() {
	let mut book = master_book();
	book.transfer("S", "CHK", "SAV", "2027-01-31", -20_000)
		.in_category("Savings");
	book.get("Sm").date = date("2027-02-01");
	let classification = book.classify();
	assert_row(
		&classification,
		"S",
		7,
		veritas_domain::TransactionKind::SavingsContribution,
		veritas_reports::Leg::Primary,
	);
	assert!(!row(&classification, "S").flags.unpaired);
	assert_eq!(
		book.net_profit(month("2027-01")).savings.total.minor(),
		20_000
	);
	assert_eq!(book.net_profit(month("2027-02")).savings.total.minor(), 0);

	let january = equity(&book, "2027-01");
	assert_eq!(january.in_transit.total.minor(), -20_000);
	assert_eq!(january.in_transit.rows, ids(&["S"]));
	assert_eq!(january.closing.minor() - january.opening.minor(), -20_000);
	let february = equity(&book, "2027-02");
	assert_eq!(february.in_transit.total.minor(), 20_000);
	assert_eq!(february.in_transit.rows, ids(&["Sm"]));
	let both = owners_equity(
		&book.budget,
		&book.classify(),
		Period::new(date("2027-01-01"), date("2027-02-28")).unwrap(),
	)
	.unwrap();
	assert_eq!(both.in_transit.total, Money::ZERO);
	assert_eq!(both.unexplained().unwrap(), Money::ZERO);
}

#[test]
fn st7_s9_a_capitalized_purchase_split_across_months_still_closes() {
	let mut book = master_book();
	book.transfer("Car", "CHK", "CAR", "2027-01-31", -50_000)
		.in_category("Car purchase");
	book.get("Carm").date = date("2027-02-01");
	let january = equity(&book, "2027-01");
	assert_eq!(
		lines(&january),
		[720_000, -50_000, 50_000, 0, 0, 0, 0, -50_000, 670_000]
	);
	let february = equity(&book, "2027-02");
	assert_eq!(
		lines(&february),
		[670_000, 0, 0, 0, 0, 0, 0, 50_000, 720_000]
	);
}

#[test]
fn st7_s10_card_payment_legs_on_different_dates_are_in_transit_in_cash_flow() {
	let mut book = master_book();
	book.transfer("Pay", "CHK", "VISA", "2027-01-31", -7_500);
	book.get("Paym").date = date("2027-02-01");
	let flow = |period: &str| cash_flow(&book.budget, &book.classify(), month(period)).unwrap();
	let january = flow("2027-01");
	assert_eq!(january.in_transit.total.minor(), -7_500);
	assert_eq!(january.closing.minor() - january.opening.minor(), -7_500);
	assert_eq!(january.unexplained().unwrap(), Money::ZERO);
	let february = flow("2027-02");
	assert_eq!(february.in_transit.total.minor(), 7_500);
	assert_eq!(february.unexplained().unwrap(), Money::ZERO);
	assert_eq!(equity(&book, "2027-01").in_transit.total.minor(), -7_500);
	assert_eq!(equity(&book, "2027-02").in_transit.total.minor(), 7_500);
	assert_eq!(
		book.net_profit(month("2027-01")).net_cash_flow.total,
		Money::ZERO
	);
}

#[test]
fn st7_s11_amounts_that_do_not_net_to_zero_are_unpaired() {
	let mut book = master_book();
	book.transfer("S", "CHK", "SAV", "2027-01-12", -20_000)
		.in_category("Savings");
	book.get("Sm").amount = Money::from_minor(19_000);
	let classification = book.classify();
	assert!(row(&classification, "S").flags.unpaired);
	assert!(row(&classification, "Sm").flags.unpaired);
	assert_eq!(
		row(&classification, "Sm").leg,
		veritas_reports::Leg::Primary
	);
	let equity = equity(&book, "2027-01");
	assert_eq!(equity.unpaired_transfers.total.minor(), -1_000);
	assert_eq!(equity.closing.minor() - equity.opening.minor(), -1_000);
}

#[test]
fn st7_s13_deleted_account_with_live_rows_stays_labeled_deleted() {
	let mut book = master_book();
	book.budget
		.accounts
		.get_mut(&AccountId::new("BRK"))
		.unwrap()
		.tombstone = true;
	book.row("Up", "BRK", "2027-01-25", 15_000);
	let classification = book.classify();
	assert!(classification.orphans().is_empty());
	let sheet = sheet(&book, "2027-01-31");
	let line = sheet
		.assets
		.iter()
		.flat_map(|section| &section.accounts)
		.find(|line| line.account == AccountId::new("BRK"))
		.unwrap();
	assert!(line.deleted);
	assert_eq!(line.amount.minor(), 1_015_000);
	assert_eq!(equity(&book, "2027-01").revaluations.total.minor(), 15_000);
}

#[test]
fn st3_balance_sheet_groups_accounts_by_account_group() {
	let mut book = master();
	book.account_group("Cash", 2.0)
		.account_group("Investments", 1.0);
	for (account, group) in [("CHK", "Cash"), ("SAV", "Cash"), ("BRK", "Investments")] {
		book.budget
			.accounts
			.get_mut(&AccountId::new(account))
			.unwrap()
			.group = Some(veritas_domain::AccountGroupId::new(group));
	}
	let sheet = sheet(&book, "2027-01-31");
	let groups: Vec<_> = sheet
		.assets
		.iter()
		.map(|section| {
			(
				section.group.as_ref().map(ToString::to_string),
				section.total.minor(),
			)
		})
		.collect();
	assert_eq!(
		groups,
		[
			(Some("Investments".to_owned()), 1_015_000),
			(Some("Cash".to_owned()), 908_800),
			(None, 150_000),
		]
	);
}

#[test]
fn st3_a_budget_with_no_account_groups_falls_back_to_the_st9_type_headings() {
	let book = master();
	assert!(book.budget.account_groups.is_empty());
	let sheet = sheet(&book, "2027-01-31");
	let headings = |sections: &[AccountGroupSection]| -> Vec<(Option<TypeHeading>, i64)> {
		sections
			.iter()
			.map(|section| (section.heading, section.total.minor()))
			.collect()
	};
	for section in sheet.assets.iter().chain(&sheet.liabilities) {
		assert!(section.group.is_none());
		assert!(
			section.heading.is_some(),
			"no account sits outside a heading"
		);
		assert_eq!(
			Money::checked_sum(section.accounts.iter().map(|line| line.amount)).unwrap(),
			section.total
		);
	}
	let assets = headings(&sheet.assets);
	assert!(
		assets.windows(2).all(|pair| pair[0].0 < pair[1].0),
		"ST-9.2 order, one section each: {assets:?}"
	);
	let balances = account_balances(&book.budget, &book.classify(), date("2027-01-31")).unwrap();
	let on_budget_assets: i64 = balances
		.iter()
		.filter(|line| line.side == Side::Asset && line.on_budget)
		.map(|line| line.balance.minor())
		.sum();
	assert_eq!(
		assets
			.iter()
			.find(|(heading, _)| *heading == Some(TypeHeading::Cash))
			.map(|(_, total)| *total),
		Some(on_budget_assets)
	);
	let summed: i64 = assets.iter().map(|(_, total)| total).sum();
	assert_eq!(
		summed,
		sheet.total_assets.minor(),
		"the headings never change a total"
	);
	let summed: i64 = headings(&sheet.liabilities)
		.iter()
		.map(|(_, total)| total)
		.sum();
	assert_eq!(summed, sheet.total_liabilities.minor());
}

#[test]
fn st3_one_account_group_turns_the_type_headings_off() {
	let mut book = master();
	book.account_group("Cash", 1.0);
	book.budget
		.accounts
		.get_mut(&AccountId::new("CHK"))
		.unwrap()
		.group = Some(veritas_domain::AccountGroupId::new("Cash"));
	let sheet = sheet(&book, "2027-01-31");
	assert!(
		sheet
			.assets
			.iter()
			.chain(&sheet.liabilities)
			.all(|section| section.heading.is_none())
	);
	assert_eq!(
		sheet.assets.last().map(|section| section.group.is_none()),
		Some(true),
		"ungrouped accounts come last"
	);
}

#[test]
fn st3_the_fallback_heading_is_chosen_within_st2s_side() {
	// Option B: an off-budget loan paid past zero is an asset by ST-2, so it
	// sits under Investments & other assets, never Loans, and totals don't move.
	let mut book = master();
	book.budget
		.account_meta
		.entry(AccountId::new("LOAN"))
		.or_default()
		.kind = Some(AccountKind::Liability);
	book.row("Payoff", "LOAN", "2027-01-30", 2_000_000);
	let sheet = sheet(&book, "2027-01-31");
	let loan = |sections: &[AccountGroupSection]| {
		sections
			.iter()
			.find(|section| {
				section
					.accounts
					.iter()
					.any(|line| line.account == AccountId::new("LOAN"))
			})
			.and_then(|section| section.heading)
	};
	assert_eq!(loan(&sheet.assets), Some(TypeHeading::Investments));
	assert_eq!(loan(&sheet.liabilities), None);
	assert!(sheet.assets.iter().all(|section| matches!(
		section.heading,
		Some(TypeHeading::Cash | TypeHeading::Investments)
	)));
	assert!(sheet.liabilities.iter().all(|section| matches!(
		section.heading,
		Some(TypeHeading::Credit | TypeHeading::Loans)
	)));
	assert_eq!(
		sheet
			.total_assets
			.checked_sub(sheet.total_liabilities)
			.unwrap(),
		sheet.net_worth
	);
}

#[test]
fn st3_deleted_account_groups_dont_count_for_the_fallback() {
	let mut book = master();
	book.account_group("Old", 1.0);
	book.budget
		.account_groups
		.get_mut(&veritas_domain::AccountGroupId::new("Old"))
		.unwrap()
		.tombstone = true;
	book.budget
		.accounts
		.get_mut(&AccountId::new("CHK"))
		.unwrap()
		.group = Some(veritas_domain::AccountGroupId::new("Old"));
	let sheet = sheet(&book, "2027-01-31");
	assert!(
		sheet
			.assets
			.iter()
			.chain(&sheet.liabilities)
			.all(|section| section.heading.is_some() && section.group.is_none()),
		"a file whose only group is deleted has no account groups"
	);
}

#[test]
fn st3_type_heading_ids_are_stable() {
	let ids: Vec<_> = [
		TypeHeading::Cash,
		TypeHeading::Credit,
		TypeHeading::Investments,
		TypeHeading::Loans,
	]
	.map(|heading| (heading.id(), heading.title()))
	.into();
	assert_eq!(
		ids,
		[
			("type.cash", "Cash"),
			("type.credit", "Credit"),
			("type.investments", "Investments & other assets"),
			("type.loans", "Loans"),
		]
	);
}

#[test]
fn cls1_orphaned_rows_count_in_no_balance() {
	let mut book = master_book();
	book.row("Ghost", "GONE", "2027-01-04", -500);
	assert_eq!(sheet(&book, "2027-01-31").net_worth.minor(), 720_000);
	assert_eq!(equity(&book, "2027-01").closing.minor(), 720_000);
}

#[test]
fn r_rep_5_net_worth_and_income_vs_expense_by_month() {
	let book = master();
	let points = net_worth_by_month(
		&book.budget,
		&book.classify(),
		YearMonth::new(2026, 12).unwrap(),
		YearMonth::new(2027, 2).unwrap(),
	)
	.unwrap();
	let series: Vec<_> = points
		.iter()
		.map(|point| {
			(
				point.month.to_string(),
				point.assets.minor(),
				point.liabilities.minor(),
				point.net_worth.minor(),
			)
		})
		.collect();
	assert_eq!(
		series,
		[
			("2026-12".to_owned(), 1_700_000, 980_000, 720_000),
			("2027-01".to_owned(), 2_073_800, 955_500, 1_118_300),
			("2027-02".to_owned(), 2_363_800, 948_000, 1_415_800),
		]
	);

	let months = net_profit_by_month(
		&book.budget,
		&book.classify(),
		YearMonth::new(2027, 1).unwrap(),
		YearMonth::new(2027, 2).unwrap(),
	)
	.unwrap();
	let income_vs_expense: Vec<_> = months
		.iter()
		.map(|month| (month.income.total.minor(), month.expenses.total.minor()))
		.collect();
	assert_eq!(income_vs_expense, [(300_000, 65_500), (300_000, 2_500)]);
}

#[test]
fn st3_accounts_in_a_deleted_or_missing_group_are_ungrouped() {
	let mut book = master();
	book.account_group("Cash", 1.0).account_group("Old", 2.0);
	book.budget
		.account_groups
		.get_mut(&veritas_domain::AccountGroupId::new("Old"))
		.unwrap()
		.tombstone = true;
	for (account, group) in [("CHK", "Cash"), ("SAV", "Old"), ("BRK", "Gone")] {
		book.budget
			.accounts
			.get_mut(&AccountId::new(account))
			.unwrap()
			.group = Some(veritas_domain::AccountGroupId::new(group));
	}
	let sheet = sheet(&book, "2027-01-31");
	let groups: Vec<_> = sheet
		.assets
		.iter()
		.map(|section| {
			(
				section.group.as_ref().map(ToString::to_string),
				section.total.minor(),
			)
		})
		.collect();
	assert_eq!(
		groups,
		[
			(Some("Cash".to_owned()), 388_800),
			(None, 520_000 + 1_015_000 + 50_000 + 100_000),
		]
	);
	let balances = account_balances(&book.budget, &book.classify(), date("2027-01-31")).unwrap();
	assert!(
		balances
			.iter()
			.filter(|line| ["SAV", "BRK"].contains(&line.account.as_str()))
			.all(|line| line.group.is_none())
	);
}

#[test]
fn r_rep_5_cash_flow_by_month_chains_one_statement_per_month() {
	let book = master();
	let classification = book.classify();
	let series = cash_flow_by_month(
		&book.budget,
		&classification,
		YearMonth::new(2026, 12).unwrap(),
		YearMonth::new(2027, 3).unwrap(),
	)
	.unwrap();
	let summary: Vec<_> = series
		.iter()
		.map(|flow| {
			(
				flow.opening.minor(),
				flow.net_cash_flow.total.minor(),
				flow.closing.minor(),
			)
		})
		.collect();
	assert_eq!(
		summary,
		[
			(0, 0, 200_000),
			(200_000, 182_500, 381_300),
			(381_300, 297_500, 678_800),
			(678_800, 0, 678_800),
		]
	);
	for flow in &series {
		assert_eq!(
			flow,
			&cash_flow(&book.budget, &classification, flow.period).unwrap()
		);
		assert_eq!(flow.unexplained().unwrap(), Money::ZERO);
	}
}

type GroupLines = (String, i64, Vec<(String, i64)>);

fn statement_groups(groups: &[veritas_reports::StatementGroup]) -> Vec<GroupLines> {
	groups
		.iter()
		.map(|group| {
			(
				group
					.group
					.as_ref()
					.map_or_else(|| "(uncategorized)".to_owned(), ToString::to_string),
				group.total.minor(),
				group
					.categories
					.iter()
					.map(|line| {
						(
							line.category
								.as_ref()
								.map_or_else(String::new, ToString::to_string),
							line.total.minor(),
						)
					})
					.collect(),
			)
		})
		.collect()
}

fn income(book: &Book, period: Period) -> IncomeStatement {
	let statement = income_statement(&book.budget, &book.classify(), period).unwrap();
	let net_profit = book.net_profit(period);
	assert_eq!(
		statement.net_income.total, net_profit.net_profit.total,
		"ST-3 check 2"
	);
	assert_eq!(
		statement.total_revenue.total.minor() - statement.total_expenses.total.minor(),
		statement.net_income.total.minor()
	);
	for (groups, total) in [
		(&statement.revenue, statement.total_revenue.total),
		(&statement.expenses, statement.total_expenses.total),
	] {
		assert_eq!(
			groups.iter().map(|group| group.total.minor()).sum::<i64>(),
			total.minor()
		);
	}
	statement
}

#[test]
fn st3_income_statement_is_net_profit_by_group_then_category() {
	let book = master();
	let january = income(&book, month("2027-01"));
	assert_eq!(
		statement_groups(&january.revenue),
		[(
			"Income".to_owned(),
			300_000,
			named(&[("Paycheck", 300_000)])
		)]
	);
	assert_eq!(
		statement_groups(&january.expenses),
		[
			("Food".to_owned(), 5_000, named(&[("Groceries", 5_000)])),
			("Shopping".to_owned(), 2_500, named(&[("Clothing", 2_500)])),
			(
				"Debt costs".to_owned(),
				8_000,
				named(&[("Loan interest", 8_000)])
			),
			(
				"Big purchases".to_owned(),
				50_000,
				named(&[("Car purchase", 50_000)])
			),
		]
	);
	assert_eq!(january.total_revenue.total.minor(), 300_000);
	assert_eq!(january.total_expenses.total.minor(), 65_500);
	assert_eq!(january.net_income.total.minor(), 234_500);
	assert_eq!(january.total_expenses.rows.len(), 5);

	let february = income(&book, month("2027-02"));
	assert_eq!(february.net_income.total.minor(), 297_500);
	assert_eq!(february.total_expenses.total.minor(), 2_500);
}

#[test]
fn st3_income_statement_lists_uncategorized_spending_last_and_keeps_refunds_negative() {
	let mut book = master_book();
	book.row("P", "CHK", "2027-03-01", 100_000)
		.in_category("Paycheck");
	book.row("U", "CHK", "2027-03-02", -4_000);
	book.row("C1", "VISA", "2027-03-03", -2_000)
		.in_category("Clothing");
	book.row("C2", "VISA", "2027-03-04", 10_000)
		.in_category("Clothing");
	let statement = income(&book, month("2027-03"));
	assert_eq!(
		statement_groups(&statement.expenses),
		[
			(
				"Shopping".to_owned(),
				-8_000,
				named(&[("Clothing", -8_000)])
			),
			("(uncategorized)".to_owned(), 4_000, named(&[("", 4_000)])),
		]
	);
	let last = statement.expenses.last().unwrap();
	assert!(last.categories[0].labels.needs_review);
	assert_eq!(statement.net_income.total.minor(), 104_000);
}

#[test]
fn st7_s6_income_statement_for_an_empty_period_is_all_zero() {
	let book = master();
	let statement = income(&book, month("2027-06"));
	assert!(statement.revenue.is_empty() && statement.expenses.is_empty());
	assert_eq!(statement.net_income.total, Money::ZERO);
}

/// A card is a face on an account or an account of its own, and no report asks.
#[test]
fn no_report_looks_at_whether_an_account_is_a_card() {
	let mut book = master();
	let figures = |book: &Book| {
		let classification = book.classify();
		let (budget, both) = (&book.budget, period("2027-01-01", "2027-02-28"));
		let on = date("2027-02-28");
		format!(
			"{:?}",
			(
				balance_sheet(budget, &classification, on).unwrap(),
				income_statement(budget, &classification, both).unwrap(),
				owners_equity(budget, &classification, both).unwrap(),
				cash_flow(budget, &classification, both).unwrap(),
				account_balances(budget, &classification, on).unwrap(),
				net_worth(&classification, on).unwrap(),
			)
		)
	};
	let without = figures(&book);
	for (account, kind) in [
		("CHK", CardKind::Debit),
		("VISA", CardKind::Credit),
		("SAV", CardKind::Gift),
		("CD", CardKind::Transit),
	] {
		let card = Card {
			id: CardId::new(account),
			kind,
			account: Some(AccountId::new(account)),
			name: None,
			design: "plain".to_owned(),
			colorway: 0,
			picture: None,
			expiry: None,
			sort_order: 0.0,
			envelope: None,
			follows_purchases: false,
			last_four: None,
			name_on_card: None,
			put_away_on: None,
		};
		book.budget.cards.insert(card.id.clone(), card);
	}
	assert_eq!(figures(&book), without);
}
