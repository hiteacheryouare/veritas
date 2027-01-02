use std::collections::BTreeSet;

use veritas_domain::{AccountId, BudgetData, CardKind, CivilDate, CoreError, Money};
use veritas_reports::{Classification, account_balances};

use crate::wallet::ordered_cards;

use veritas_domain::NumberFormat;

/// docs/finance/statements.md ST-9.2, in the order the sidebar lists them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
pub enum AccountGroupKind {
	Cash,
	Credit,
	/// Open gift cards and tracked transit cards (WAL-2.3).
	GiftAndTransit,
	Investments,
	Loans,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OverviewAccount {
	pub id: AccountId,
	pub name: String,
	/// Cents as of today, Actual's sign: liabilities are negative (ST-9.6).
	pub balance: Money,
	pub closed: bool,
	/// Tombstoned but still carrying live rows (ST-9.4).
	pub deleted: bool,
	/// Placed only by its negative balance, so the shell offers "Set account
	/// type" (ST-9.5).
	pub placed_by_balance: bool,
	/// The day a loan was paid off, while it owes exactly nothing (CEL-1).
	pub paid_off_on: Option<CivilDate>,
}

/// What the shell shows when a budget opens: its name and its accounts.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Overview {
	pub budget_name: Option<String>,
	/// The budget's preferences, with Actual's defaults filled in. Always set;
	/// the option is kept so the record's shape doesn't change.
	pub number_format: Option<NumberFormat>,
	pub groups: Vec<OverviewGroup>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct OverviewGroup {
	pub kind: AccountGroupKind,
	pub accounts: Vec<OverviewAccount>,
	pub total: Money,
}

/// The accounts sidebar: every group in ST-9.2 order, including empty ones,
/// with accounts in the budget's own order. Gift and transit cards have a group
/// once there is one to list, in the Wallet's order.
pub fn account_groups(
	data: &BudgetData,
	classification: &Classification,
	today: CivilDate,
) -> Result<Vec<OverviewGroup>, CoreError> {
	let with_rows: BTreeSet<&AccountId> = classification
		.rows()
		.iter()
		.map(|row| &row.account)
		.collect();
	let mut groups: Vec<OverviewGroup> = [
		AccountGroupKind::Cash,
		AccountGroupKind::Credit,
		AccountGroupKind::GiftAndTransit,
		AccountGroupKind::Investments,
		AccountGroupKind::Loans,
	]
	.into_iter()
	.map(|kind| OverviewGroup {
		kind,
		accounts: Vec::new(),
		total: Money::ZERO,
	})
	.collect();

	for line in account_balances(data, classification, today)? {
		let Some(account) = data.accounts.get(&line.account) else {
			continue;
		};
		if account.tombstone && !with_rows.contains(&account.id) {
			continue;
		}
		let (liability, placed_by_balance) = placement(data, &account.id, line.balance);
		let on_card = data.stored_value_card(&account.id).is_some();
		if on_card && account.closed && line.balance == Money::ZERO {
			continue;
		}
		let kind = match (account.off_budget, liability) {
			_ if on_card => AccountGroupKind::GiftAndTransit,
			(false, false) => AccountGroupKind::Cash,
			(false, true) => AccountGroupKind::Credit,
			(true, false) => AccountGroupKind::Investments,
			(true, true) => AccountGroupKind::Loans,
		};
		let Some(group) = groups.iter_mut().find(|group| group.kind == kind) else {
			continue;
		};
		group.total = group.total.checked_add(line.balance)?;
		let paid_off_on = if account.off_budget && line.balance == Money::ZERO {
			crate::payoff::paid_off_on(data, &account.id, today)?
		} else {
			None
		};
		group.accounts.push(OverviewAccount {
			id: account.id.clone(),
			name: account.name.clone(),
			balance: line.balance,
			closed: account.closed,
			deleted: account.tombstone,
			placed_by_balance: placed_by_balance && !on_card,
			paid_off_on,
		});
	}
	// The Wallet's order, so the two agree.
	let cards: Vec<AccountId> = [CardKind::Gift, CardKind::Transit]
		.into_iter()
		.flat_map(|kind| ordered_cards(data, kind))
		.filter_map(|card| card.account)
		.collect();
	for group in &mut groups {
		if group.kind == AccountGroupKind::GiftAndTransit {
			group
				.accounts
				.sort_by_key(|account| cards.iter().position(|card| *card == account.id));
		}
	}
	groups.retain(|group| {
		group.kind != AccountGroupKind::GiftAndTransit || !group.accounts.is_empty()
	});
	Ok(groups)
}

/// ST-9.1 through the one shared test (ST-11.9). Returns whether the account
/// is a liability, and whether only the balance said so.
pub(crate) fn placement(data: &BudgetData, id: &AccountId, balance: Money) -> (bool, bool) {
	let found = veritas_reports::placement(data, id, balance);
	(
		found.liability,
		found.rule == veritas_reports::PlacementRule::NegativeBalance,
	)
}

#[cfg(test)]
mod tests {
	use veritas_domain::{
		Account, AccountKind, AccountMeta, BudgetType, CategoryId, SplitRole, Transaction,
		TransactionId,
	};

	use veritas_reports::classify;

	use super::*;

	struct Case {
		name: &'static str,
		off_budget: bool,
		kind: Option<AccountKind>,
		balance: i64,
		loan_payment: Option<i64>,
		lender: bool,
		closed: bool,
	}

	fn today() -> CivilDate {
		CivilDate::new(2026, 11, 10).unwrap()
	}

	fn budget(cases: &[Case]) -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for (index, case) in cases.iter().enumerate() {
			let id = AccountId::new(case.name);
			data.accounts.insert(
				id.clone(),
				Account {
					last_reconciled: None,
					id: id.clone(),
					name: case.name.to_owned(),
					off_budget: case.off_budget,
					closed: case.closed,
					group: None,
					sort_order: index as f64,
					tombstone: false,
				},
			);
			data.account_meta.insert(
				id.clone(),
				AccountMeta {
					kind: case.kind,
					loan_payment: case.loan_payment.map(Money::from_minor),
					lender: case.lender.then(|| "Lender".to_owned()),
					..AccountMeta::default()
				},
			);
			if case.balance != 0 {
				let transaction = TransactionId::new(format!("{}-opening", case.name));
				data.transactions.insert(
					transaction.clone(),
					Transaction {
						id: transaction,
						account: id,
						date: CivilDate::new(2026, 10, 1).unwrap(),
						amount: Money::from_minor(case.balance),
						payee: None,
						imported_payee: None,
						category: None::<CategoryId>,
						notes: None,
						cleared: true,
						reconciled: false,
						split: SplitRole::None,
						transfer: None,
						schedule: None,
						starting_balance: true,
						sort_order: 0.0,
						tombstone: false,
						split_error: None,
					},
				);
			}
		}
		data
	}

	fn case(name: &'static str, off_budget: bool, kind: Option<AccountKind>, balance: i64) -> Case {
		Case {
			name,
			off_budget,
			kind,
			balance,
			loan_payment: None,
			lender: false,
			closed: false,
		}
	}

	#[test]
	fn the_sidebar_groups_follow_st_9_examples() {
		// docs/finance/statements.md ST-9, examples G-1 to G-10.
		use AccountKind::{Asset, Liability};
		let cases = [
			case("G-1", false, None, 120_000),
			case("G-2", false, Some(Liability), -45_000),
			case("G-3", false, Some(Liability), 2_000),
			case("G-4", false, None, -1_500),
			case("G-5", false, Some(Asset), -1_500),
			case("G-6", true, None, 900_000),
			Case {
				lender: true,
				..case("G-7", true, Some(Liability), -25_000_000)
			},
			Case {
				loan_payment: Some(41_000),
				..case("G-8", false, None, 0)
			},
			Case {
				closed: true,
				..case("G-9", false, Some(Liability), 0)
			},
			case("G-10", false, None, 0),
		];
		let data = budget(&cases);
		let groups = account_groups(&data, &classify(&data), today()).unwrap();
		let names = |kind: AccountGroupKind| -> Vec<&str> {
			groups
				.iter()
				.find(|group| group.kind == kind)
				.unwrap()
				.accounts
				.iter()
				.map(|account| account.name.as_str())
				.collect()
		};
		assert_eq!(names(AccountGroupKind::Cash), ["G-1", "G-5", "G-10"]);
		assert_eq!(
			names(AccountGroupKind::Credit),
			["G-2", "G-3", "G-4", "G-8", "G-9"]
		);
		assert_eq!(names(AccountGroupKind::Investments), ["G-6"]);
		assert_eq!(names(AccountGroupKind::Loans), ["G-7"]);

		let credit = &groups[1];
		assert_eq!(credit.total, Money::from_minor(-45_000 + 2_000 - 1_500));
		let flagged: Vec<_> = credit
			.accounts
			.iter()
			.filter(|account| account.placed_by_balance)
			.map(|account| account.name.as_str())
			.collect();
		assert_eq!(flagged, ["G-4"]);
		assert!(
			credit
				.accounts
				.iter()
				.any(|account| account.name == "G-9" && account.closed)
		);
	}

	#[test]
	fn a_deleted_account_shows_only_while_it_still_has_live_rows() {
		// ST-9.4
		let mut data = budget(&[
			case("kept", false, None, 5_000),
			case("gone", false, None, 0),
		]);
		for account in data.accounts.values_mut() {
			account.tombstone = true;
		}
		let groups = account_groups(&data, &classify(&data), today()).unwrap();
		let cash = &groups[0].accounts;
		assert_eq!(cash.len(), 1);
		assert_eq!(cash[0].name, "kept");
		assert!(cash[0].deleted);
	}
}
