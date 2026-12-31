use veritas_domain::{
	BudgetData, CardId, CardKind, CategoryId, CoreError, Money, Row, TransactionId,
};
use veritas_engine::{Envelope, EnvelopeSheet};

use super::cards::{self, CardEdit, CardEnvelope, CardLook, NewCard, NewCardBody};
use super::money::{self, CountedReload, Load, Purchase};
use crate::bus::Command;
use crate::undo_name::UndoName;

/// Everything a person can do in the Wallet, each one undo step. What budget
/// moves with a row is worked out when the session runs it (GC-2.5).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum WalletCommand {
	AddCard(NewCard),
	EditCard {
		card: CardId,
		edit: CardEdit,
	},
	ChangeDesign {
		card: CardId,
		look: CardLook,
	},
	MoveCard {
		card: CardId,
		before: Option<CardId>,
	},
	AddMoney {
		card: CardId,
		/// Chosen by the form, so a second press of its button is refused.
		row: TransactionId,
		load: Load,
	},
	RecordPurchase {
		card: CardId,
		purchase: Purchase,
	},
	/// A purchase on a transit card, under its own name in the Edit menu.
	RecordRide {
		card: CardId,
		purchase: Purchase,
	},
	Reload {
		card: CardId,
		reload: CountedReload,
	},
	UpdateBalance {
		card: CardId,
		/// The id of the row it may write.
		row: TransactionId,
		says: Money,
		seen: Money,
		category: Option<CategoryId>,
	},
	PutAway {
		card: CardId,
	},
	BringBack {
		card: CardId,
	},
	RemoveCard {
		card: CardId,
	},
	StartTracking {
		card: CardId,
		says: Money,
		envelope: CardEnvelope,
		follows_purchases: bool,
		/// Where what the card says stops counting as spent. The card's
		/// envelope when `None`.
		category: Option<CategoryId>,
	},
	StopTracking {
		card: CardId,
		row: TransactionId,
		seen: Money,
		category: Option<CategoryId>,
	},
}

pub(crate) fn now_ms() -> f64 {
	std::time::SystemTime::now()
		.duration_since(std::time::UNIX_EPOCH)
		.map_or(0.0, |elapsed| elapsed.as_millis() as f64)
}

impl Command for WalletCommand {
	fn plan(&self, _: &BudgetData) -> Result<Vec<Row>, CoreError> {
		Err(CoreError::Internal(
			"a Wallet command needs the envelope sheet".to_owned(),
		))
	}

	fn reads_sheet(&self) -> bool {
		true
	}

	fn plan_with_sheet(
		&self,
		data: &BudgetData,
		sheet: &EnvelopeSheet,
	) -> Result<Vec<Row>, CoreError> {
		let today = sheet.today();
		match self {
			WalletCommand::AddCard(new) => cards::add(data, sheet, new, now_ms()),
			WalletCommand::EditCard { card, edit } => cards::edit(data, sheet, card, edit),
			WalletCommand::ChangeDesign { card, look } => cards::restyle(data, card, look),
			WalletCommand::MoveCard { card, before } => cards::reorder(data, card, before.as_ref()),
			WalletCommand::AddMoney { card, row, load } => {
				money::add_money(data, sheet, card, row, load, now_ms())
			}
			WalletCommand::RecordPurchase { card, purchase }
			| WalletCommand::RecordRide { card, purchase } => {
				money::purchase(data, card, purchase, today, now_ms())
			}
			WalletCommand::Reload { card, reload } => {
				money::counted_reload(data, card, reload, today, now_ms())
			}
			WalletCommand::UpdateBalance {
				card,
				row,
				says,
				seen,
				category,
			} => money::update_balance(
				data,
				card,
				Some(row),
				*says,
				*seen,
				category.as_ref(),
				today,
				now_ms(),
			),
			WalletCommand::PutAway { card } => cards::put_away(data, card, today),
			WalletCommand::BringBack { card } => cards::bring_back(data, card),
			WalletCommand::RemoveCard { card } => cards::remove(data, card),
			WalletCommand::StartTracking {
				card,
				says,
				envelope,
				follows_purchases,
				category,
			} => cards::start_tracking(
				data,
				card,
				*says,
				envelope,
				*follows_purchases,
				category.as_ref(),
				today,
				now_ms(),
			),
			WalletCommand::StopTracking {
				card,
				row,
				seen,
				category,
			} => cards::stop_tracking(data, card, row, *seen, category.as_ref(), today, now_ms()),
		}
	}

	fn load_source(&self) -> Option<Envelope> {
		match self {
			WalletCommand::AddCard(NewCard {
				body: NewCardBody::StoredValue {
					load: Some(load), ..
				},
				..
			})
			| WalletCommand::AddMoney { load, .. } => load.budget_from().cloned(),
			_ => None,
		}
	}

	fn undo_name(&self, data: &BudgetData) -> Option<UndoName> {
		Some(match self {
			WalletCommand::AddCard(_) => UndoName::AddCard,
			WalletCommand::EditCard { .. } => UndoName::EditCard,
			WalletCommand::ChangeDesign { .. } => UndoName::ChangeCardDesign,
			WalletCommand::MoveCard { .. } => UndoName::MoveCard,
			WalletCommand::AddMoney { card, .. } => match data.cards.get(card) {
				Some(card) if card.kind == CardKind::Transit => UndoName::ReloadCard,
				_ => UndoName::AddMoney,
			},
			WalletCommand::RecordPurchase { .. } => UndoName::RecordPurchase,
			WalletCommand::RecordRide { .. } => UndoName::RecordRide,
			WalletCommand::Reload { .. } => UndoName::ReloadCard,
			WalletCommand::UpdateBalance { .. } => UndoName::UpdateBalance,
			WalletCommand::PutAway { card } | WalletCommand::RemoveCard { card }
				if cards::goes_with_its_account(data, card) =>
			{
				UndoName::DeleteCard
			}
			WalletCommand::PutAway { .. } => UndoName::PutAwayCard,
			WalletCommand::BringBack { .. } => UndoName::BringBackCard,
			WalletCommand::RemoveCard { .. } => UndoName::RemoveCard,
			WalletCommand::StartTracking { .. } | WalletCommand::StopTracking { .. } => {
				UndoName::ChangeCardCounting
			}
		})
	}
}
