//! The Wallet (docs/finance/wallet.md): its page, everything a person can do
//! to a card, and the numbers and PINs behind the budget's card password. A
//! number, a PIN or a password is only ever an argument or a returned value
//! here, never part of a command or an error.

use std::sync::Arc;

use veritas_domain::{
	AccountId, BudgetData, BudgetType, CardExpiry, CardField, CardId, CategoryId, CoreError, Money,
	PayeeId, TransactionId,
};
use veritas_session::wallet::{self as core, Cost, Secret};
use veritas_session::{
	Backend, CancelToken as CoreCancel, Command as _, Session as CoreSession, UndoName,
};

use crate::blocking::{CancelToken, run};
use crate::budget::{civil_date, envelope, money};
use crate::closing::{BudgetPlace, budget_place};
use crate::commands::Command;
use crate::records::Change;
use crate::session::{Core, Session};
use crate::{FfiError, Month};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CardKind {
	Gift,
	Transit,
	Credit,
	Debit,
}

impl From<veritas_domain::CardKind> for CardKind {
	fn from(kind: veritas_domain::CardKind) -> Self {
		match kind {
			veritas_domain::CardKind::Gift => CardKind::Gift,
			veritas_domain::CardKind::Transit => CardKind::Transit,
			veritas_domain::CardKind::Credit => CardKind::Credit,
			veritas_domain::CardKind::Debit => CardKind::Debit,
		}
	}
}

impl From<CardKind> for veritas_domain::CardKind {
	fn from(kind: CardKind) -> Self {
		match kind {
			CardKind::Gift => veritas_domain::CardKind::Gift,
			CardKind::Transit => veritas_domain::CardKind::Transit,
			CardKind::Credit => veritas_domain::CardKind::Credit,
			CardKind::Debit => veritas_domain::CardKind::Debit,
		}
	}
}

/// What a credit or debit card keeps of the real one. Its `Debug` says only
/// whether each is there.
#[derive(Clone, Default, PartialEq, Eq, uniffi::Record)]
pub struct CardPrint {
	/// Exactly four digits.
	pub last_four: Option<String>,
	pub name_on_card: Option<String>,
}

impl std::fmt::Debug for CardPrint {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		core::Printed::from(self).fmt(f)
	}
}

impl From<&CardPrint> for core::Printed {
	fn from(print: &CardPrint) -> Self {
		core::Printed {
			last_four: print.last_four.clone(),
			name_on_card: print.name_on_card.clone(),
		}
	}
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WalletPage {
	/// WAL-2.2. Each is `None` when there is no card for it to count.
	pub left_on_gift_cards: Option<i64>,
	pub on_transit_cards: Option<i64>,
	pub owed_on_credit_cards: Option<i64>,
	/// Gift, transit, credit, debit, each in the person's order, then the
	/// put-away ones, the latest first.
	pub cards: Vec<WalletCard>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WalletCard {
	pub id: String,
	pub kind: CardKind,
	pub name: String,
	pub design: String,
	pub colorway: u32,
	/// `walletPicture` has it.
	pub has_picture: bool,
	/// `None` for a transit card counted when it's loaded, which has no
	/// balance at all (WAL-2.1).
	pub account: Option<WalletCardAccount>,
	/// `2028-06`, or `2028-06-14` for a card that names a day.
	pub expiry: Option<String>,
	pub expiry_state: CardExpiryState,
	pub print: CardPrint,
	pub envelope_id: Option<String>,
	/// `false` with an `envelopeId` means that envelope is hidden or archived,
	/// so nothing is set aside in it (GC-2.3). A deleted one has no id here.
	pub envelope_works: bool,
	pub follows_purchases: bool,
	pub put_away: Option<CardPutAway>,
	/// GC-7.1. Never for a transit card.
	pub offer_put_away: bool,
	pub can_remove: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WalletCardAccount {
	pub id: String,
	pub name: String,
	/// Signed as the sidebar shows it: what a credit card owes is negative.
	pub balance: i64,
	/// Another card shows the same balance.
	pub shared: bool,
	pub first_row: Option<String>,
	pub latest_row: Option<String>,
	/// The latest row that took money off it.
	pub last_spent: Option<String>,
}

/// GC-8.1. It changes no figure.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CardExpiryState {
	None,
	/// From the first day of the month before the one it runs out in.
	Soon,
	Passed,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardPutAway {
	/// `None` for a card closed in Actual.
	pub on: Option<String>,
	/// It still holds money (GC-7.5a).
	pub with_money: bool,
}

fn page(page: core::WalletPage) -> WalletPage {
	WalletPage {
		left_on_gift_cards: page.left_on_gift_cards.map(Money::minor),
		on_transit_cards: page.on_transit_cards.map(Money::minor),
		owed_on_credit_cards: page.owed_on_credit_cards.map(Money::minor),
		cards: page.cards.into_iter().map(card).collect(),
	}
}

fn card(card: core::CardView) -> WalletCard {
	let date = |date: veritas_domain::CivilDate| date.to_string();
	WalletCard {
		id: card.id.to_string(),
		kind: card.kind.into(),
		name: card.name,
		design: card.design,
		colorway: card.colorway,
		has_picture: card.has_picture,
		account: card.account.map(|account| WalletCardAccount {
			id: account.id.to_string(),
			name: account.name,
			balance: account.balance.minor(),
			shared: account.shared,
			first_row: account.first_row.map(date),
			latest_row: account.latest_row.map(date),
			last_spent: account.last_spent.map(date),
		}),
		expiry: card.expiry.map(CardExpiry::stored),
		expiry_state: match card.expiry_state {
			core::ExpiryState::None => CardExpiryState::None,
			core::ExpiryState::Soon => CardExpiryState::Soon,
			core::ExpiryState::Passed => CardExpiryState::Passed,
		},
		print: CardPrint {
			last_four: card.printed.last_four,
			name_on_card: card.printed.name_on_card,
		},
		envelope_id: card.envelope.map(|id| id.to_string()),
		envelope_works: card.envelope_works,
		follows_purchases: card.follows_purchases,
		put_away: card.put_away.map(|put_away| CardPutAway {
			on: put_away.on.map(date),
			with_money: put_away.with_money,
		}),
		offer_put_away: card.offer_put_away,
		can_remove: card.can_remove,
	}
}

/// How a card looks. A picture replaces the design. The core cleans it and
/// keeps only the image. `Debug` never prints its bytes.
#[derive(Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardLook {
	pub design: String,
	pub colorway: u32,
	pub picture: Option<Vec<u8>>,
}

impl std::fmt::Debug for CardLook {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		f.debug_struct("CardLook")
			.field("design", &self.design)
			.field("colorway", &self.colorway)
			.field("has_picture", &self.picture.is_some())
			.finish()
	}
}

/// Where a gift or transit card's budget waits (GC-2.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum WalletEnvelope {
	/// The budget stays in To Budget.
	None,
	Existing {
		category_id: String,
	},
	/// The shared "Gift cards" envelope, made when there is none.
	GiftCards,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CardPayee {
	Existing { payee_id: String },
	Named { name: String },
}

/// Money put on a card. `amount` is above 0, or 0 for a new card with nothing
/// on it yet.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardLoad {
	pub amount: i64,
	pub date: String,
	pub source: CardLoadSource,
	pub payee: Option<CardPayee>,
	pub notes: Option<String>,
}

/// GC-3: where the value came from.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum CardLoadSource {
	/// Only for a card being added.
	AlreadyHad,
	/// A gift, an employer, a promotion.
	Income { category_id: String },
	Bought {
		paid_from: String,
		/// GC-3.2. An expense on the paying account, never 0.
		fee: Option<CardFee>,
		/// Where the budget comes from. `None` when the person hasn't chosen,
		/// which `cardLoadSource` can answer for most cards.
		budget_from: Option<BudgetPlace>,
	},
	/// In the original purchase's envelope.
	Refund { category_id: String },
	/// Rewards, or value above what was paid. The card's own envelope when
	/// `None`.
	Rewards { category_id: Option<String> },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardFee {
	pub amount: i64,
	pub category_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum NewCard {
	/// A gift card, or a transit card whose balance is tracked: a new account.
	StoredValue {
		kind: CardKind,
		name: String,
		/// Nothing on it yet when `None`.
		load: Option<CardLoad>,
		envelope: WalletEnvelope,
		follows_purchases: bool,
	},
	/// WAL-5.3. The account keeps its name, which has to fit a card's.
	ExistingAccount {
		kind: CardKind,
		account_id: String,
		envelope: WalletEnvelope,
		follows_purchases: bool,
	},
	/// TR-2: a transit card counted when it's loaded, with its usual envelope.
	Counted {
		name: String,
		envelope: WalletEnvelope,
	},
	/// A credit or debit card on an account that is already there.
	Face {
		kind: CardKind,
		name: String,
		account_id: String,
		print: CardPrint,
	},
}

/// Everything the edit form holds. What a card's kind doesn't have is left
/// empty, and is refused otherwise.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardEdit {
	pub name: String,
	pub look: CardLook,
	pub expiry: Option<String>,
	pub print: CardPrint,
	pub envelope: WalletEnvelope,
	pub follows_purchases: bool,
}

/// A purchase or a ride. `amount` is the whole of it, above 0.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardPurchase {
	/// A UUID the form chose, so a second press is refused.
	pub id: String,
	pub amount: i64,
	pub date: String,
	pub payee: Option<CardPayee>,
	pub category_id: Option<String>,
	pub notes: Option<String>,
	/// GC-4.2: the part another account paid, as a row of its own.
	pub rest: Option<PaidAnotherWay>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct PaidAnotherWay {
	pub id: String,
	pub account_id: String,
	pub amount: i64,
}

/// TR-2.2: a reload of a card counted when it's loaded.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardReload {
	pub id: String,
	pub amount: i64,
	pub date: String,
	pub paid_from: String,
	/// The card's usual envelope when `None`.
	pub category_id: Option<String>,
	pub payee: Option<CardPayee>,
	pub notes: Option<String>,
}

/// Everything a person can do in the Wallet, each one undo step. `cardId` and
/// `rowId` in one that writes something new are UUIDs the form chose, so a
/// second press of its button is refused.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum WalletCommand {
	AddCard {
		card_id: String,
		look: CardLook,
		expiry: Option<String>,
		card: NewCard,
	},
	EditCard {
		card_id: String,
		edit: CardEdit,
	},
	ChangeDesign {
		card_id: String,
		look: CardLook,
	},
	/// To the end of its kind when `beforeCardId` is `None`.
	MoveCard {
		card_id: String,
		before_card_id: Option<String>,
	},
	AddMoney {
		card_id: String,
		row_id: String,
		load: CardLoad,
	},
	RecordPurchase {
		card_id: String,
		purchase: CardPurchase,
	},
	/// A purchase on a transit card, under its own name in the Edit menu.
	RecordRide {
		card_id: String,
		purchase: CardPurchase,
	},
	Reload {
		card_id: String,
		reload: CardReload,
	},
	/// GC-4.6. `seen` is the balance the form showed.
	UpdateBalance {
		card_id: String,
		row_id: String,
		says: i64,
		seen: i64,
		category_id: Option<String>,
	},
	PutAway {
		card_id: String,
	},
	BringBack {
		card_id: String,
	},
	RemoveCard {
		card_id: String,
	},
	/// TR-3.5. What the card says stops counting as spent, in `category_id` or
	/// the card's envelope when that is `None`.
	StartTracking {
		card_id: String,
		says: i64,
		envelope: WalletEnvelope,
		follows_purchases: bool,
		category_id: Option<String>,
	},
	StopTracking {
		card_id: String,
		row_id: String,
		seen: i64,
		category_id: Option<String>,
	},
}

impl WalletCommand {
	/// Its undo step's name before a budget is looked at.
	pub(crate) fn usual_name(&self) -> UndoName {
		self.core()
			.ok()
			.and_then(|command| command.undo_name(&BudgetData::empty(BudgetType::Envelope)))
			.unwrap_or(UndoName::EditCard)
	}

	pub(crate) fn core(&self) -> Result<core::WalletCommand, CoreError> {
		Ok(match self {
			WalletCommand::AddCard {
				card_id,
				look,
				expiry,
				card,
			} => core::WalletCommand::AddCard(new_card(card_id, look, expiry.as_deref(), card)?),
			WalletCommand::EditCard { card_id, edit } => core::WalletCommand::EditCard {
				card: card_of(card_id),
				edit: core::CardEdit {
					name: edit.name.clone(),
					look: look_of(&edit.look),
					expiry: expiry_of(edit.expiry.as_deref())?,
					printed: (&edit.print).into(),
					envelope: envelope_of(&edit.envelope),
					follows_purchases: edit.follows_purchases,
				},
			},
			WalletCommand::ChangeDesign { card_id, look } => core::WalletCommand::ChangeDesign {
				card: card_of(card_id),
				look: look_of(look),
			},
			WalletCommand::MoveCard {
				card_id,
				before_card_id,
			} => core::WalletCommand::MoveCard {
				card: card_of(card_id),
				before: before_card_id.as_deref().map(card_of),
			},
			WalletCommand::AddMoney {
				card_id,
				row_id,
				load,
			} => core::WalletCommand::AddMoney {
				card: card_of(card_id),
				row: row_of(row_id),
				load: load_of(load)?,
			},
			WalletCommand::RecordPurchase { card_id, purchase } => {
				core::WalletCommand::RecordPurchase {
					card: card_of(card_id),
					purchase: purchase_of(purchase)?,
				}
			}
			WalletCommand::RecordRide { card_id, purchase } => core::WalletCommand::RecordRide {
				card: card_of(card_id),
				purchase: purchase_of(purchase)?,
			},
			WalletCommand::Reload { card_id, reload } => core::WalletCommand::Reload {
				card: card_of(card_id),
				reload: core::CountedReload {
					id: row_of(&reload.id),
					amount: money(reload.amount),
					date: civil_date(&reload.date)?,
					paid_from: account_of(&reload.paid_from),
					category: category_of(&reload.category_id),
					payee: payee_of(&reload.payee),
					notes: reload.notes.clone(),
				},
			},
			WalletCommand::UpdateBalance {
				card_id,
				row_id,
				says,
				seen,
				category_id,
			} => core::WalletCommand::UpdateBalance {
				card: card_of(card_id),
				row: row_of(row_id),
				says: money(*says),
				seen: money(*seen),
				category: category_of(category_id),
			},
			WalletCommand::PutAway { card_id } => core::WalletCommand::PutAway {
				card: card_of(card_id),
			},
			WalletCommand::BringBack { card_id } => core::WalletCommand::BringBack {
				card: card_of(card_id),
			},
			WalletCommand::RemoveCard { card_id } => core::WalletCommand::RemoveCard {
				card: card_of(card_id),
			},
			WalletCommand::StartTracking {
				card_id,
				says,
				envelope,
				follows_purchases,
				category_id,
			} => core::WalletCommand::StartTracking {
				card: card_of(card_id),
				says: money(*says),
				envelope: envelope_of(envelope),
				follows_purchases: *follows_purchases,
				category: category_of(category_id),
			},
			WalletCommand::StopTracking {
				card_id,
				row_id,
				seen,
				category_id,
			} => core::WalletCommand::StopTracking {
				card: card_of(card_id),
				row: row_of(row_id),
				seen: money(*seen),
				category: category_of(category_id),
			},
		})
	}
}

fn new_card(
	id: &str,
	look: &CardLook,
	expiry: Option<&str>,
	card: &NewCard,
) -> Result<core::NewCard, CoreError> {
	let (name, body) = match card {
		NewCard::StoredValue {
			kind,
			name,
			load,
			envelope,
			follows_purchases,
		} => (
			name.clone(),
			core::NewCardBody::StoredValue {
				kind: (*kind).into(),
				load: load.as_ref().map(load_of).transpose()?,
				envelope: envelope_of(envelope),
				follows_purchases: *follows_purchases,
			},
		),
		NewCard::ExistingAccount {
			kind,
			account_id,
			envelope,
			follows_purchases,
		} => (
			String::new(),
			core::NewCardBody::ExistingAccount {
				kind: (*kind).into(),
				account: account_of(account_id),
				envelope: envelope_of(envelope),
				follows_purchases: *follows_purchases,
			},
		),
		NewCard::Counted { name, envelope } => (
			name.clone(),
			core::NewCardBody::Counted {
				envelope: envelope_of(envelope),
			},
		),
		NewCard::Face {
			kind,
			name,
			account_id,
			print,
		} => (
			name.clone(),
			core::NewCardBody::Face {
				kind: (*kind).into(),
				account: account_of(account_id),
				printed: print.into(),
			},
		),
	};
	Ok(core::NewCard {
		id: card_of(id),
		name,
		look: look_of(look),
		expiry: expiry_of(expiry)?,
		body,
	})
}

fn card_of(id: &str) -> CardId {
	CardId::new(id)
}

fn row_of(id: &str) -> TransactionId {
	TransactionId::new(id)
}

fn account_of(id: &str) -> AccountId {
	AccountId::new(id)
}

fn category_of(id: &Option<String>) -> Option<CategoryId> {
	id.as_deref().map(CategoryId::new)
}

fn payee_of(payee: &Option<CardPayee>) -> Option<core::CardPayee> {
	payee.as_ref().map(|payee| match payee {
		CardPayee::Existing { payee_id } => {
			core::CardPayee::Existing(PayeeId::new(payee_id.as_str()))
		}
		CardPayee::Named { name } => core::CardPayee::Named(name.clone()),
	})
}

fn look_of(look: &CardLook) -> core::CardLook {
	core::CardLook {
		design: look.design.clone(),
		colorway: look.colorway,
		picture: look.picture.clone(),
	}
}

fn expiry_of(text: Option<&str>) -> Result<Option<CardExpiry>, CoreError> {
	text.map(|text| {
		CardExpiry::from_stored(text)
			.ok_or_else(|| CoreError::Invalid(format!("{text} isn't a date.")))
	})
	.transpose()
}

fn envelope_of(envelope: &WalletEnvelope) -> core::CardEnvelope {
	match envelope {
		WalletEnvelope::None => core::CardEnvelope::None,
		WalletEnvelope::Existing { category_id } => {
			core::CardEnvelope::Existing(CategoryId::new(category_id.as_str()))
		}
		WalletEnvelope::GiftCards => core::CardEnvelope::GiftCards,
	}
}

fn load_of(load: &CardLoad) -> Result<core::Load, CoreError> {
	Ok(core::Load {
		amount: money(load.amount),
		date: civil_date(&load.date)?,
		source: match &load.source {
			CardLoadSource::AlreadyHad => core::LoadSource::AlreadyHad,
			CardLoadSource::Income { category_id } => core::LoadSource::Income {
				category: CategoryId::new(category_id.as_str()),
			},
			CardLoadSource::Bought {
				paid_from,
				fee,
				budget_from,
			} => core::LoadSource::Bought {
				paid_from: account_of(paid_from),
				fee: fee
					.as_ref()
					.map(|fee| (money(fee.amount), CategoryId::new(fee.category_id.as_str()))),
				budget_from: budget_from
					.as_ref()
					.map(|place| envelope(&place.category_id)),
			},
			CardLoadSource::Refund { category_id } => core::LoadSource::Refund {
				category: CategoryId::new(category_id.as_str()),
			},
			CardLoadSource::Rewards { category_id } => core::LoadSource::Rewards {
				category: category_of(category_id),
			},
		},
		payee: payee_of(&load.payee),
		notes: load.notes.clone(),
	})
}

fn purchase_of(purchase: &CardPurchase) -> Result<core::Purchase, CoreError> {
	Ok(core::Purchase {
		id: row_of(&purchase.id),
		amount: money(purchase.amount),
		date: civil_date(&purchase.date)?,
		payee: payee_of(&purchase.payee),
		category: category_of(&purchase.category_id),
		notes: purchase.notes.clone(),
		rest: purchase.rest.as_ref().map(|rest| core::PaidAnotherWay {
			id: row_of(&rest.id),
			account: account_of(&rest.account_id),
			amount: money(rest.amount),
		}),
	})
}

/// Budget that moved with a card row (GC-2.2). `amount` is 0 or more, and
/// above 0 on a register row.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardSetAside {
	pub month: Month,
	pub from: BudgetPlace,
	pub to: BudgetPlace,
	pub amount: i64,
}

pub(crate) fn moved_with(data: &BudgetData, id: &str) -> Option<CardSetAside> {
	core::moved_with(data, &row_of(id)).map(set_aside)
}

fn set_aside(moved: core::BudgetMoved) -> CardSetAside {
	CardSetAside {
		month: moved.month.into(),
		from: budget_place(moved.from),
		to: budget_place(moved.to),
		amount: moved.amount.minor(),
	}
}

/// What the last command did to cards beyond its own rows.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardEffects {
	/// One for each row that was asked to move budget, in order. One that
	/// moved nothing is here too, so the entry can say so.
	pub set_asides: Vec<CardEffect>,
	/// Accounts of the put-away cards it brought back (GC-7.5).
	pub brought_back: Vec<String>,
	/// Credit and debit cards it took off an account that moved off budget or
	/// became another type (WAL-1.3b). The same undo step puts them back.
	pub removed_faces: Vec<RemovedFace>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct RemovedFace {
	pub card_id: String,
	pub kind: CardKind,
	/// `None` for one that shows its account's name.
	pub name: Option<String>,
	pub account_id: String,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardEffect {
	pub transaction_id: String,
	pub moved: CardSetAside,
	/// An earlier move, taken back because its row changed or went away.
	pub taken_back: bool,
	/// The row's own amount, or the recorded amount of a move taken back. More
	/// than `moved.amount` when the envelope or the card had less to give, when
	/// the money only brought the card back up to 0, or when the card envelope
	/// already held it.
	pub asked: i64,
}

/// What a command would do to cards if it were saved now.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardPreview {
	pub effects: CardEffects,
	/// Every new row as the rules leave it, a split's lines in their parent.
	pub written: Vec<WrittenRow>,
	/// The month the budget would move in, or this month when none would.
	pub month: Month,
	/// To Budget in `month` after the save.
	pub to_budget: i64,
	/// Set when the save lowers To Budget and leaves it below 0 (GC-2.2).
	pub to_budget_short: Option<ToBudgetShort>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct WrittenRow {
	pub transaction_id: String,
	pub account_id: String,
	pub amount: i64,
	/// Each envelope it lands in, once, with `nil` for a part that has none.
	pub category_ids: Vec<Option<String>>,
}

/// The month from the move's through this one that the save leaves lowest.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct ToBudgetShort {
	pub month: Month,
	/// Below 0.
	pub to_budget: i64,
}

fn effects(effects: &core::CardEffects) -> CardEffects {
	CardEffects {
		set_asides: effects
			.set_asides
			.iter()
			.map(|moved| CardEffect {
				transaction_id: moved.transaction.to_string(),
				moved: CardSetAside {
					month: moved.month.into(),
					from: budget_place(moved.from.clone()),
					to: budget_place(moved.to.clone()),
					amount: moved.amount.minor(),
				},
				taken_back: moved.kind == core::SetAsideKind::TakenBack,
				asked: moved.asked.minor(),
			})
			.collect(),
		brought_back: effects
			.brought_back
			.iter()
			.map(|card| card.account.to_string())
			.collect(),
		removed_faces: effects
			.removed_faces
			.iter()
			.map(|face| RemovedFace {
				card_id: face.card.to_string(),
				kind: face.kind.into(),
				name: face.name.clone(),
				account_id: face.account.to_string(),
			})
			.collect(),
	}
}

/// Which envelope `WalletEnvelope.giftCards` means now (GC-2.1).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum GiftCardsEnvelope {
	Found {
		category_id: String,
	},
	/// It would be made.
	Missing,
	/// Several share the name, so the person picks.
	Several {
		category_ids: Vec<String>,
	},
}

/// What a card form's menus offer.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardChoices {
	pub gift_cards: GiftCardsEnvelope,
	/// The envelopes a card may keep its budget in, or file a purchase in.
	pub envelope_ids: Vec<String>,
	/// The accounts that can become a gift or transit card (WAL-5.3).
	pub can_become_card: Vec<String>,
	/// The accounts a credit or a debit card can be added to (WAL-1.3a).
	pub can_have_credit: Vec<String>,
	pub can_have_debit: Vec<String>,
}

fn choices(data: &BudgetData) -> CardChoices {
	let accounts = |fits: &dyn Fn(&AccountId) -> bool| {
		data.accounts
			.keys()
			.filter(|id| fits(id))
			.map(ToString::to_string)
			.collect()
	};
	CardChoices {
		gift_cards: match core::gift_cards_envelope(data) {
			core::GiftCardsEnvelope::Found(id) => GiftCardsEnvelope::Found {
				category_id: id.to_string(),
			},
			core::GiftCardsEnvelope::Missing => GiftCardsEnvelope::Missing,
			core::GiftCardsEnvelope::Several(ids) => GiftCardsEnvelope::Several {
				category_ids: ids.iter().map(ToString::to_string).collect(),
			},
		},
		envelope_ids: data
			.categories
			.keys()
			.filter(|id| core::is_pickable(data, id))
			.map(ToString::to_string)
			.collect(),
		can_become_card: accounts(&|id| core::can_hold_value(data, id)),
		can_have_credit: accounts(&|id| {
			core::can_have_face(data, id, veritas_domain::CardKind::Credit)
		}),
		can_have_debit: accounts(&|id| {
			core::can_have_face(data, id, veritas_domain::CardKind::Debit)
		}),
	}
}

/// A set-aside an import left out, because its card row was deleted, split or
/// moved off its card in Actual (docs/finance/import-export.md EXP-6.4).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DroppedSetAside {
	pub account_id: String,
	pub set_aside: CardSetAside,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CardDetailField {
	Number,
	Pin,
}

impl From<CardDetailField> for CardField {
	fn from(field: CardDetailField) -> Self {
		match field {
			CardDetailField::Number => CardField::Number,
			CardDetailField::Pin => CardField::Pin,
		}
	}
}

/// What to do with a number or PIN while its card is saved. It has no `Debug`,
/// so it can't reach a log.
#[derive(uniffi::Enum)]
pub enum CardDetailEdit {
	Keep,
	Save { text: String },
	Erase,
}

impl From<CardDetailEdit> for core::FieldEdit {
	fn from(edit: CardDetailEdit) -> Self {
		match edit {
			CardDetailEdit::Keep => core::FieldEdit::Keep,
			CardDetailEdit::Save { text } => core::FieldEdit::Save(Secret::new(text)),
			CardDetailEdit::Erase => core::FieldEdit::Erase,
		}
	}
}

/// What is known about numbers and PINs without opening one.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CardDetails {
	pub has_password: bool,
	pub unlocked: bool,
	/// When the numbers lock if nobody uses one before then, in epoch
	/// milliseconds. `None` while they are locked. Every number read or saved
	/// moves it, so read it again after each.
	pub locks_at: Option<i64>,
	pub saved: Vec<SavedCardDetail>,
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct SavedCardDetail {
	pub card_id: String,
	pub field: CardDetailField,
}

/// Why a number, a PIN or the card password didn't work. contracts/errors.md
/// says what the app shows for each.
#[derive(Debug, thiserror::Error, uniffi::Error)]
pub enum CardDetailsError {
	#[error("the card numbers are locked")]
	Locked,
	#[error("the budget has no card password")]
	NoPassword,
	#[error("wrong card password")]
	WrongPassword,
	#[error("the card password changed meanwhile")]
	PasswordChanged,
	#[error("nothing is saved there")]
	NothingSaved,
	#[error("the saved number or PIN is damaged")]
	Damaged,
	#[error("the saved card password is damaged")]
	PasswordDamaged,
	#[error("the password is empty")]
	EmptyPassword,
	/// A new password under `least` characters.
	#[error("the new password is too short")]
	PasswordTooShort { least: u32 },
	#[error("the text is too long")]
	TooLong,
	#[error("a newer Veritas encrypted the card numbers")]
	Unsupported,
	#[error("the system had no memory or random numbers to give")]
	System,
	#[error("{error}")]
	Budget { error: FfiError },
}

impl From<core::CardDetailsError> for CardDetailsError {
	fn from(error: core::CardDetailsError) -> Self {
		match error {
			core::CardDetailsError::Locked => CardDetailsError::Locked,
			core::CardDetailsError::NoPassword => CardDetailsError::NoPassword,
			core::CardDetailsError::WrongPassword => CardDetailsError::WrongPassword,
			core::CardDetailsError::PasswordChanged => CardDetailsError::PasswordChanged,
			core::CardDetailsError::NothingSaved => CardDetailsError::NothingSaved,
			core::CardDetailsError::Damaged => CardDetailsError::Damaged,
			core::CardDetailsError::PasswordDamaged => CardDetailsError::PasswordDamaged,
			core::CardDetailsError::EmptyPassword => CardDetailsError::EmptyPassword,
			core::CardDetailsError::PasswordTooShort => CardDetailsError::PasswordTooShort {
				least: core::SHORTEST_PASSWORD as u32,
			},
			core::CardDetailsError::TooLong => CardDetailsError::TooLong,
			core::CardDetailsError::Unsupported => CardDetailsError::Unsupported,
			core::CardDetailsError::System => CardDetailsError::System,
			core::CardDetailsError::Budget(error) => FfiError::from(error).into(),
		}
	}
}

impl From<FfiError> for CardDetailsError {
	fn from(error: FfiError) -> Self {
		CardDetailsError::Budget { error }
	}
}

impl<B: Backend> Core<B> {
	fn details<T>(
		&self,
		call: impl FnOnce(&mut CoreSession<B>) -> Result<T, core::CardDetailsError>,
	) -> Result<T, CardDetailsError> {
		Ok(self.call(|session| Ok(call(session)))??)
	}

	fn set_card_password(
		&self,
		password: &Secret,
		cancel: &CoreCancel,
	) -> Result<Change, CardDetailsError> {
		let new = core::new_card_password(password, Cost::STANDARD)?;
		go_on(cancel)?;
		self.details(|session| session.set_card_password(new))
			.map(|changes| Change::from(&changes))
	}

	fn unlock_cards(&self, password: &Secret, cancel: &CoreCancel) -> Result<(), CardDetailsError> {
		let check = self.details(|session| session.check_card_password())?;
		let checked = check.check(password)?;
		go_on(cancel)?;
		self.details(|session| session.unlock_cards(checked))
	}

	fn change_card_password(
		&self,
		old: &Secret,
		new: &Secret,
		cancel: &CoreCancel,
	) -> Result<Change, CardDetailsError> {
		let check = self.details(|session| session.check_card_password())?;
		let changed = check.change(old, new, Cost::STANDARD)?;
		go_on(cancel)?;
		self.details(|session| session.change_card_password(changed))
			.map(|changes| Change::from(&changes))
	}
}

/// A dialog that closed while its password was checked leaves nothing done.
fn go_on(cancel: &CoreCancel) -> Result<(), CardDetailsError> {
	if cancel.is_cancelled() {
		Err(FfiError::Cancelled.into())
	} else {
		Ok(())
	}
}

#[uniffi::export]
impl Session {
	/// v81. The Wallet as of `today`.
	pub fn wallet(&self, today: String) -> Result<WalletPage, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			session.with_classification(|data, classification| {
				core::wallet_page(data, classification, today).map(page)
			})
		})
	}

	/// v81. A card's own picture, read apart so the page stays small.
	pub fn wallet_picture(&self, card_id: String) -> Result<Option<Vec<u8>>, FfiError> {
		self.core
			.call(|session| Ok(core::card_picture(session.data()?, &card_of(&card_id))))
	}

	/// v81. What the card forms' menus offer.
	pub fn card_choices(&self) -> Result<CardChoices, FfiError> {
		self.core.call(|session| Ok(choices(session.data()?)))
	}

	/// v81. The account this card was last bought or reloaded from.
	pub fn card_last_paid_from(&self, card_id: String) -> Result<Option<String>, FfiError> {
		self.core.call(|session| {
			Ok(core::last_paid_from(session.data()?, &card_of(&card_id)).map(|id| id.to_string()))
		})
	}

	/// v81. Where the budget for a load from the person's own money comes from
	/// when it can be chosen for them (GC-2.4, TR-3.1). `nil` asks them.
	/// `card_id` is the card being loaded, or `nil` for one being added.
	pub fn card_load_source(
		&self,
		card_id: Option<String>,
		kind: CardKind,
		envelope_id: Option<String>,
		amount: i64,
		date: String,
		today: String,
	) -> Result<Option<BudgetPlace>, FfiError> {
		self.core.call(|session| {
			let date = civil_date(&date)?;
			session.with_sheet(civil_date(&today)?, |data, sheet| {
				let account = card_id
					.as_deref()
					.and_then(|id| data.cards.get(&card_of(id))?.account.as_ref());
				let source = core::default_load_source(
					data,
					sheet,
					kind.into(),
					account,
					category_of(&envelope_id).as_ref(),
					money(amount),
					date,
				)?;
				Ok(source.map(budget_place))
			})
		})
	}

	/// v81. How much more a purchase of `amount` is than the card holds, 0
	/// when it covers it (GC-4.5).
	pub fn card_shortfall(
		&self,
		card_id: String,
		amount: i64,
		today: String,
	) -> Result<i64, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			core::shortfall(session.data()?, &card_of(&card_id), money(amount), today)
				.map(Money::minor)
		})
	}

	/// v81. What `updateBalance` would write for a card that says `says`: below
	/// 0 is spending, above 0 lowers spending, and 0 writes nothing (GC-4.6).
	pub fn card_balance_difference(
		&self,
		card_id: String,
		says: i64,
		today: String,
	) -> Result<i64, FfiError> {
		self.core.call(|session| {
			let today = civil_date(&today)?;
			core::balance_difference(session.data()?, &card_of(&card_id), money(says), today)
				.map(Money::minor)
		})
	}

	/// v81. The budget that would move with the card to another envelope, or to
	/// To Budget for `nil` (GC-2.8).
	pub fn card_envelope_change(
		&self,
		card_id: String,
		envelope_id: Option<String>,
		today: String,
	) -> Result<i64, FfiError> {
		self.core.call(|session| {
			session.with_sheet(civil_date(&today)?, |data, sheet| {
				core::envelope_change_amount(
					data,
					sheet,
					&card_of(&card_id),
					category_of(&envelope_id).as_ref(),
				)
				.map(Money::minor)
			})
		})
	}

	/// v85. What `command` would do to cards and to To Budget, planned by the
	/// same code as the save and refused as the save would be. Writes nothing
	/// and leaves the card lock's five minutes alone.
	pub fn card_preview(
		&self,
		command: WalletCommand,
		today: String,
	) -> Result<CardPreview, FfiError> {
		self.core.call(|session| {
			let day = civil_date(&today)?;
			let preview = session.card_preview(&Command::Wallet { command, today }, day)?;
			Ok(CardPreview {
				effects: effects(&preview.effects),
				written: preview
					.written
					.iter()
					.map(|row| WrittenRow {
						transaction_id: row.transaction.to_string(),
						account_id: row.account.to_string(),
						amount: row.amount.minor(),
						category_ids: row
							.envelopes
							.iter()
							.map(|envelope| envelope.as_ref().map(ToString::to_string))
							.collect(),
					})
					.collect(),
				month: preview.month.into(),
				to_budget: preview.to_budget.minor(),
				to_budget_short: preview.to_budget_short.map(|short| ToBudgetShort {
					month: short.month.into(),
					to_budget: short.to_budget.minor(),
				}),
			})
		})
	}

	/// v81. What the last command did to cards beyond its own rows, for the
	/// line that says what moved.
	pub fn card_effects(&self) -> Result<CardEffects, FfiError> {
		self.core
			.call(|session| Ok(effects(session.card_effects())))
	}

	/// v81. The set-asides the import that made this budget left out, for its
	/// summary. Empty once the budget has been opened again.
	pub fn dropped_set_asides(&self) -> Result<Vec<DroppedSetAside>, FfiError> {
		self.core.call(|session| {
			let data = session.data()?;
			session
				.dropped_set_asides()
				.iter()
				.filter_map(|record| {
					let moved = core::budget_moved(data, record).transpose()?;
					Some(moved.map(|moved| DroppedSetAside {
						account_id: record.account.to_string(),
						set_aside: set_aside(moved),
					}))
				})
				.collect()
		})
	}

	/// v81. Whether there is a card password, whether the numbers are unlocked,
	/// and which cards have one saved.
	pub fn card_details(&self) -> Result<CardDetails, FfiError> {
		self.core.call(|session| {
			let state = session.card_details()?;
			Ok(CardDetails {
				has_password: state.has_password,
				unlocked: state.unlocked(),
				locks_at: state.locks_at.map(|at| at.timestamp_millis()),
				saved: state
					.saved
					.into_iter()
					.map(|(card, field)| SavedCardDetail {
						card_id: card.to_string(),
						field: match field {
							CardField::Number => CardDetailField::Number,
							CardField::Pin => CardDetailField::Pin,
						},
					})
					.collect(),
			})
		})
	}

	/// v81. The budget's first card password, which leaves the numbers
	/// unlocked. Not an undo step. `password` is in Unicode normalization form
	/// C, here and in the two calls below.
	pub async fn set_card_password(
		&self,
		password: String,
		cancel: Arc<CancelToken>,
	) -> Result<Change, CardDetailsError> {
		let (core, password) = (self.core.clone(), Secret::new(password));
		run(&cancel, move |cancel| {
			Ok(core.set_card_password(&password, cancel))
		})
		.await?
	}

	/// v81. Unlocks the numbers until five minutes after one was last used.
	pub async fn unlock_cards(
		&self,
		password: String,
		cancel: Arc<CancelToken>,
	) -> Result<(), CardDetailsError> {
		let (core, password) = (self.core.clone(), Secret::new(password));
		run(&cancel, move |cancel| {
			Ok(core.unlock_cards(&password, cancel))
		})
		.await?
	}

	/// v81. Encrypts every number and PIN again under `new` (WAL-6.5a). Not an
	/// undo step.
	pub async fn change_card_password(
		&self,
		old: String,
		new: String,
		cancel: Arc<CancelToken>,
	) -> Result<Change, CardDetailsError> {
		let core = self.core.clone();
		let (old, new) = (Secret::new(old), Secret::new(new));
		run(&cancel, move |cancel| {
			Ok(core.change_card_password(&old, &new, cancel))
		})
		.await?
	}

	/// v81. For a forgotten password: every number and PIN goes, and the
	/// password with them. Undo can't bring them back.
	pub fn erase_card_details(&self) -> Result<Change, FfiError> {
		self.core
			.call(CoreSession::erase_card_details)
			.map(|changes| Change::from(&changes))
	}

	/// v81. Call it for Lock Now, and when the computer is about to sleep, lock
	/// its screen or switch users.
	pub fn lock_cards(&self) -> Result<(), FfiError> {
		self.core.call(|session| {
			session.lock_cards();
			Ok(())
		})
	}

	/// v81. One number or PIN, to show or copy. Keep it no longer than it is on
	/// screen.
	pub fn card_detail(
		&self,
		card_id: String,
		field: CardDetailField,
	) -> Result<String, CardDetailsError> {
		self.core.details(|session| {
			session
				.card_detail(&card_of(&card_id), field.into())
				.map(|text| text.expose().to_owned())
		})
	}

	/// v81. `perform` for a form that also has a number and a PIN: they are
	/// saved or erased with the card, as one undo step. Only saving one needs
	/// the numbers unlocked.
	pub fn perform_with_details(
		&self,
		command: WalletCommand,
		number: CardDetailEdit,
		pin: CardDetailEdit,
		today: String,
	) -> Result<Change, CardDetailsError> {
		let edits = core::DetailEdits {
			number: number.into(),
			pin: pin.into(),
		};
		self.core
			.details(|session| {
				session.set_today(civil_date(&today)?);
				session.perform_with_details(&command.core()?, edits)
			})
			.map(|changes| Change::from(&changes))
	}
}
