//! What the Wallet page, a card and the forms read (WAL-2). Balances are the
//! sidebar's own, as of today (ST-9.6).

use std::collections::{BTreeMap, BTreeSet};

use veritas_domain::{
	AccountId, BudgetData, Card, CardExpiry, CardId, CardKind, CardMove, CategoryId, CivilDate,
	CoreError, Money, SplitRole, YearMonth,
};
use veritas_engine::Envelope;
use veritas_reports::{Classification, account_balances};

use super::cards::Printed;
use super::set_asides::{live, place, record_for, usable_envelope};
use super::{cards, faces};
use crate::transactions::alive;

#[derive(Clone, Debug, PartialEq)]
pub struct WalletPage {
	/// WAL-2.2. Each is `None` when there is no card for it to count.
	pub left_on_gift_cards: Option<Money>,
	pub on_transit_cards: Option<Money>,
	pub owed_on_credit_cards: Option<Money>,
	/// Gift, transit, credit, debit, each in the person's order. The put-away
	/// ones come last, the latest first.
	pub cards: Vec<CardView>,
}

#[derive(Clone, Debug, PartialEq)]
pub struct CardView {
	pub id: CardId,
	pub kind: CardKind,
	pub name: String,
	pub design: String,
	pub colorway: u32,
	pub has_picture: bool,
	/// `None` for a transit card counted when it's loaded.
	pub account: Option<CardAccount>,
	pub expiry: Option<CardExpiry>,
	pub expiry_state: ExpiryState,
	pub printed: Printed,
	pub envelope: Option<CategoryId>,
	/// GC-2.3: the envelope is there to take part. `false` with an envelope
	/// set means it is hidden or archived. A deleted one isn't set.
	pub envelope_works: bool,
	pub follows_purchases: bool,
	pub put_away: Option<PutAway>,
	/// GC-7.1. Never for a transit card (TR-3.4).
	pub offer_put_away: bool,
	pub can_remove: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CardAccount {
	pub id: AccountId,
	pub name: String,
	/// Actual's sign: what a credit card owes is negative.
	pub balance: Money,
	/// Another card shows the same balance.
	pub shared: bool,
	pub first_row: Option<CivilDate>,
	pub latest_row: Option<CivilDate>,
	/// The latest row that took money off it.
	pub last_spent: Option<CivilDate>,
}

/// GC-8.1. It changes no figure.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum ExpiryState {
	None,
	/// From the first day of the month before the one it runs out in.
	Soon,
	Passed,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct PutAway {
	/// `None` for a card closed in Actual.
	pub on: Option<CivilDate>,
	/// GC-7.5a.
	pub with_money: bool,
}

#[derive(Default)]
struct Rows {
	first: Option<CivilDate>,
	latest: Option<CivilDate>,
	spent: Option<CivilDate>,
	total: Money,
}

pub fn wallet_page(
	data: &BudgetData,
	classification: &Classification,
	today: CivilDate,
) -> Result<WalletPage, CoreError> {
	let mut all: Vec<Card> = Vec::new();
	for kind in [
		CardKind::Gift,
		CardKind::Transit,
		CardKind::Credit,
		CardKind::Debit,
	] {
		all.extend(faces::ordered(data, kind));
	}
	all.retain(|card| {
		!card.kind.is_face()
			|| card.account.as_ref().is_some_and(|account| {
				data.accounts
					.get(account)
					.is_some_and(|account| !account.closed)
			})
	});
	let accounts: BTreeSet<&AccountId> = all
		.iter()
		.filter_map(|card| card.account.as_ref())
		.collect();
	let balances: BTreeMap<AccountId, Money> = if accounts.is_empty() {
		BTreeMap::new()
	} else {
		account_balances(data, classification, today)?
			.into_iter()
			.map(|line| (line.account, line.balance))
			.collect()
	};
	let rows = rows_by_account(data, &accounts, today)?;
	let mut views = Vec::new();
	for card in &all {
		let balance = card
			.account
			.as_ref()
			.and_then(|account| balances.get(account))
			.copied()
			.unwrap_or(Money::ZERO);
		views.push(view(data, card, &all, balance, &rows, today));
	}
	let left_on = |kind: CardKind| {
		let accounts: BTreeMap<&AccountId, Money> = views
			.iter()
			.filter(|view| view.kind == kind && view.put_away.is_none())
			.filter_map(|view| view.account.as_ref())
			.map(|account| (&account.id, account.balance.max(Money::ZERO)))
			.collect();
		sum(accounts.into_values())
	};
	let mut owed: BTreeMap<&AccountId, Money> = BTreeMap::new();
	for view in views.iter().filter(|view| view.kind == CardKind::Credit) {
		if let Some(account) = &view.account {
			owed.insert(&account.id, account.balance.checked_neg()?.max(Money::ZERO));
		}
	}
	let page = WalletPage {
		left_on_gift_cards: left_on(CardKind::Gift)?,
		on_transit_cards: left_on(CardKind::Transit)?,
		owed_on_credit_cards: sum(owed.into_values())?,
		cards: Vec::new(),
	};
	let (mut used_up, mut cards): (Vec<CardView>, Vec<CardView>) =
		views.into_iter().partition(|view| view.put_away.is_some());
	used_up.sort_by_key(|view| std::cmp::Reverse(view.put_away.and_then(|put_away| put_away.on)));
	cards.append(&mut used_up);
	Ok(WalletPage { cards, ..page })
}

/// `None` over nothing, so a figure with no card behind it isn't shown.
fn sum(amounts: impl Iterator<Item = Money>) -> Result<Option<Money>, CoreError> {
	let amounts: Vec<Money> = amounts.collect();
	if amounts.is_empty() {
		return Ok(None);
	}
	Money::checked_sum(amounts).map(Some)
}

fn rows_by_account<'a>(
	data: &BudgetData,
	accounts: &BTreeSet<&'a AccountId>,
	today: CivilDate,
) -> Result<BTreeMap<&'a AccountId, Rows>, CoreError> {
	let mut found: BTreeMap<&AccountId, Rows> = BTreeMap::new();
	for row in data.transactions.values() {
		let Some(account) = accounts.get(&row.account) else {
			continue;
		};
		if row.split == SplitRole::Parent || !alive(data, row) {
			continue;
		}
		let rows = found.entry(account).or_default();
		rows.total = rows.total.checked_add(row.amount)?;
		if row.date > today {
			continue;
		}
		rows.first = Some(rows.first.map_or(row.date, |first| first.min(row.date)));
		rows.latest = rows.latest.max(Some(row.date));
		if row.amount < Money::ZERO {
			rows.spent = rows.spent.max(Some(row.date));
		}
	}
	Ok(found)
}

fn view(
	data: &BudgetData,
	card: &Card,
	all: &[Card],
	balance: Money,
	rows: &BTreeMap<&AccountId, Rows>,
	today: CivilDate,
) -> CardView {
	let account = card
		.account
		.as_ref()
		.and_then(|account| data.accounts.get(account));
	let found = account.and_then(|account| rows.get(&account.id));
	let put_away = account
		.filter(|account| account.closed && !card.kind.is_face())
		.map(|_| PutAway {
			on: card.put_away_on,
			with_money: balance != Money::ZERO,
		});
	let can_remove = match account {
		None => true,
		Some(_) if card.kind.is_face() => !faces::is_last_on_credit_account(data, card),
		Some(_) => found.is_none(),
	};
	CardView {
		id: card.id.clone(),
		kind: card.kind,
		name: match (account, &card.name) {
			(Some(account), None) => account.name.clone(),
			(_, name) => name.clone().unwrap_or_default(),
		},
		design: card.design.clone(),
		colorway: card.colorway,
		has_picture: card.picture.is_some(),
		account: account.map(|account| CardAccount {
			id: account.id.clone(),
			name: account.name.clone(),
			balance,
			shared: all
				.iter()
				.filter(|other| other.account.as_ref() == Some(&account.id))
				.count() > 1,
			first_row: found.and_then(|rows| rows.first),
			latest_row: found.and_then(|rows| rows.latest),
			last_spent: found.and_then(|rows| rows.spent),
		}),
		expiry: card.expiry,
		expiry_state: expiry_state(card.expiry, today),
		printed: Printed {
			last_four: card.last_four.clone(),
			name_on_card: card.name_on_card.clone(),
		},
		envelope: card.envelope.as_ref().and_then(|id| live(data, id)),
		envelope_works: usable_envelope(data, card).is_some(),
		follows_purchases: card.follows_purchases,
		offer_put_away: card.kind == CardKind::Gift
			&& put_away.is_none()
			&& balance == Money::ZERO
			&& found.is_some_and(|rows| rows.total == Money::ZERO),
		put_away,
		can_remove,
	}
}

fn expiry_state(expiry: Option<CardExpiry>, today: CivilDate) -> ExpiryState {
	let Some(expiry) = expiry else {
		return ExpiryState::None;
	};
	if expiry.has_passed(today) {
		return ExpiryState::Passed;
	}
	let from: Option<YearMonth> = expiry.last_day().year_month().offset(-1).ok();
	if from.is_some_and(|from| today.year_month() >= from) {
		ExpiryState::Soon
	} else {
		ExpiryState::None
	}
}

/// A card's picture, read on its own so the page stays small.
pub fn card_picture(data: &BudgetData, card: &CardId) -> Option<Vec<u8>> {
	cards::find(data, card).ok()?.picture
}

/// The account the person last bought or reloaded this card from.
pub fn last_paid_from(data: &BudgetData, card: &CardId) -> Option<AccountId> {
	let account = data.cards.get(card)?.account.as_ref()?;
	data.transactions
		.values()
		.filter(|row| row.account == *account && row.amount > Money::ZERO && alive(data, row))
		.filter_map(|row| Some((row, data.transactions.get(row.transfer.as_ref()?)?)))
		.filter(|(_, leg)| {
			alive(data, leg)
				&& data
					.accounts
					.get(&leg.account)
					.is_some_and(|from| !from.tombstone && !from.closed && !from.off_budget)
				&& data.stored_value_card(&leg.account).is_none()
		})
		.max_by(|(a, _), (b, _)| {
			a.date
				.cmp(&b.date)
				.then(a.sort_order.total_cmp(&b.sort_order))
				.then_with(|| a.id.cmp(&b.id))
		})
		.map(|(_, leg)| leg.account.clone())
}

/// What a set-aside record says moved, between the envelopes as they are now.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct BudgetMoved {
	pub month: YearMonth,
	pub from: Envelope,
	pub to: Envelope,
	pub amount: Money,
}

/// `None` when nothing moved, or when both sides are one envelope now (GC-2.6,
/// Deleted envelopes).
pub fn budget_moved(
	data: &BudgetData,
	record: &CardMove,
) -> Result<Option<BudgetMoved>, CoreError> {
	let own = place(live(data, &record.envelope));
	let other = place(record.other.as_ref().and_then(|id| live(data, id)));
	let (from, to) = if record.amount < Money::ZERO {
		(own, other)
	} else {
		(other, own)
	};
	if from == to || record.amount == Money::ZERO {
		return Ok(None);
	}
	Ok(Some(BudgetMoved {
		month: record.month,
		from,
		to,
		amount: record.amount.checked_abs()?,
	}))
}

/// GC-2.2's caption under a card's row: what its set-aside record says moved.
/// A transfer between two cards has one record, which both of its rows show.
pub fn moved_with(
	data: &BudgetData,
	transaction: &veritas_domain::TransactionId,
) -> Option<BudgetMoved> {
	record_for(data, transaction).and_then(|record| budget_moved(data, record).ok().flatten())
}
