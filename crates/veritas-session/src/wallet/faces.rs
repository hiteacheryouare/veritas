//! Credit and debit cards on their accounts, and each kind's order. An open
//! account that is a credit card has a face without anyone adding one
//! (WAL-1.4). It is worked out here, and gets a row only when it is changed.

use veritas_domain::{
	AccountId, AccountLabel, BudgetData, Card, CardId, CardKind, DEFAULT_CARD_DESIGN, Money,
};

use crate::account_type::{AccountType, effective_label};
use crate::accounts::balances;

pub(super) const BETWEEN: f64 = 16384.0;

pub(crate) fn has_loan_details(data: &BudgetData, account: &AccountId) -> bool {
	data.account_meta.get(account).is_some_and(|meta| {
		meta.loan_rate_bps.is_some() || meta.loan_payment.is_some() || meta.lender.is_some()
	})
}

/// WAL-1.4 and ST-11.10.5.
fn is_credit_card(data: &BudgetData, account: &AccountId) -> bool {
	let Some(meta) = data.account_meta.get(account) else {
		return false;
	};
	if meta.label.as_deref() != Some(AccountLabel::CreditCard.code()) {
		return false;
	}
	// Choosing a label pins the side, so the balance is only looked up for a
	// file that has one without the other.
	let balance = match meta.kind {
		Some(_) => Money::ZERO,
		None => balances(data, account).map_or(Money::ZERO, |found| found.total),
	};
	data.accounts.get(account).is_some_and(|open| {
		let placed = veritas_reports::placement(data, account, balance);
		let account_type = AccountType::of(open.off_budget, placed.liability);
		!open.tombstone
			&& !open.closed
			&& effective_label(data, account, account_type) == Some(AccountLabel::CreditCard)
	})
}

/// The faces nobody added, after every stored credit face, in the accounts'
/// order.
pub(crate) fn derived(data: &BudgetData) -> Vec<Card> {
	let mut accounts: Vec<_> = data
		.accounts
		.values()
		.filter(|account| is_credit_card(data, &account.id))
		.filter(|account| !has_loan_details(data, &account.id))
		.filter(|account| {
			!data
				.cards
				.values()
				.any(|card| card.account.as_ref() == Some(&account.id))
		})
		.collect();
	accounts.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	let mut order = data
		.cards
		.values()
		.filter(|card| card.kind == CardKind::Credit)
		.map(|card| card.sort_order)
		.fold(0.0, f64::max);
	accounts
		.into_iter()
		.map(|account| {
			order += BETWEEN;
			Card {
				id: CardId::new(format!("face-{}", account.id)),
				kind: CardKind::Credit,
				account: Some(account.id.clone()),
				name: Some(account.name.clone()),
				design: DEFAULT_CARD_DESIGN.to_owned(),
				colorway: 0,
				picture: None,
				expiry: None,
				sort_order: order,
				envelope: None,
				follows_purchases: true,
				last_four: None,
				name_on_card: None,
				put_away_on: None,
			}
		})
		.collect()
}

/// Every card of a kind that has its account, in the person's order.
pub(crate) fn ordered(data: &BudgetData, kind: CardKind) -> Vec<Card> {
	let mut cards: Vec<Card> = data
		.cards
		.values()
		.filter(|card| card.kind == kind && data.card_applies(card))
		.cloned()
		.chain(derived(data).into_iter().filter(|card| card.kind == kind))
		.collect();
	cards.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	cards
}

/// The credit and debit cards on an account.
pub(crate) fn on(data: &BudgetData, account: &AccountId) -> Vec<Card> {
	data.cards
		.values()
		.filter(|card| card.kind.is_face())
		.cloned()
		.chain(derived(data))
		.filter(|card| card.account.as_ref() == Some(account))
		.collect()
}

pub(crate) fn is_last_on_credit_account(data: &BudgetData, card: &Card) -> bool {
	card.account.as_ref().is_some_and(|account| {
		is_credit_card(data, account) && on(data, account).iter().all(|face| face.id == card.id)
	})
}
