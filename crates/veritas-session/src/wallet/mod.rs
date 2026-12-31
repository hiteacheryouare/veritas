//! The Wallet (docs/finance/wallet.md).

mod cards;
mod command;
mod details;
mod edited_in_actual;
mod faces;
mod money;
mod page;
mod set_asides;
mod words;

pub use cards::{
	CardEdit, CardEnvelope, CardLook, GiftCardsEnvelope, NewCard, NewCardBody, Printed,
	RemovedFace, can_have_face, can_hold_value, envelope_change, gift_cards_envelope, is_pickable,
};
pub(crate) use cards::{bring_back, card_name as check_name, put_away, without_faces};
pub use command::WalletCommand;
pub(crate) use command::now_ms;
pub(crate) use details::OpenKey;
pub use details::{
	CardDetailsError, CardDetailsState, ChangedPassword, CheckedPassword, DetailEdits, FieldEdit,
	LOCKS_AFTER, NewCardPassword, PasswordCheck, SHORTEST_PASSWORD, new_card_password,
};
pub(crate) use edited_in_actual::card_row_edits;
pub use edited_in_actual::{CardRowChange, CardRowEdit};
pub(crate) use faces::ordered as ordered_cards;
pub use money::{
	CardPayee, CountedReload, Load, LoadSource, PaidAnotherWay, Purchase, balance_difference,
	default_load_source, shortfall,
};
pub use page::{
	BudgetMoved, CardAccount, CardView, ExpiryState, PutAway, WalletPage, budget_moved,
	card_picture, last_paid_from, moved_with, wallet_page,
};
pub use set_asides::{
	BroughtBack, CardEffects, CardPreview, SetAside, SetAsideKind, ToBudgetShort, WrittenRow,
};
pub use veritas_vault::{Cost, Secret};
pub use words::{BALANCE_UPDATED, GIFT_CARDS};
pub(crate) use words::{NO_ADJUSTMENT, NO_LOAN_DETAILS, NO_TYPE_CHANGE, STAYS_ON_BUDGET};

/// WAL-5.2: what a gift or tracked transit card's account never does.
pub(crate) fn refuse_card(
	data: &veritas_domain::BudgetData,
	account: &veritas_domain::AccountId,
	why: &str,
) -> Result<(), veritas_domain::CoreError> {
	match data.stored_value_card(account) {
		Some(_) => Err(veritas_domain::CoreError::Invalid(why.to_owned())),
		None => Ok(()),
	}
}
pub(crate) use set_asides::{Origin, add_card_effects, given_to_principal, written_rows};
