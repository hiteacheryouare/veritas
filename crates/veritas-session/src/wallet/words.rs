//! Every line the Wallet's core can show a person.

pub const GIFT_CARDS: &str = "Gift cards";
/// GC-4.6 names this note, and an export carries it.
pub const BALANCE_UPDATED: &str = "Card balance updated";

pub(crate) const NO_CARD: &str = "[That card isn't there any more.]";
pub(crate) const ALREADY_SAVED: &str = "[This card was already added.]";
pub(crate) const ALREADY_RECORDED: &str = "[This was already recorded.]";
pub(crate) const NAME_NEEDED: &str = "[Enter a name for the card.]";
pub(crate) const NAME_HAS_NUMBER: &str =
	"[A card's name can't hold 8 or more digits in a row. Put the number in its own field.]";
pub(crate) const FOUR_DIGITS: &str = "[Enter exactly the last four digits, or leave it empty.]";
pub(crate) const PICTURE_NOT_READ: &str = "[We can't read that picture.]";
pub(crate) const PICTURE_TOO_BIG: &str = "[That picture is too big.]";
pub(crate) const NOT_FOR_THIS_KIND: &str = "[This kind of card doesn't do that.]";

pub(crate) const DETAIL_EMPTY: &str = "[Enter a number or PIN, or erase it.]";

pub(crate) const BELOW_ZERO: &str = "[Enter 0 or more.]";
pub(crate) const AMOUNT_NEEDED: &str = "[Enter an amount above 0.]";
pub(crate) const REST_TOO_BIG: &str =
	"[The part paid another way has to be above 0 and less than the whole purchase.]";
pub(crate) const PICK_PAYING_ACCOUNT: &str =
	"[Choose an open account in your budget, other than this card, to pay from.]";
pub(crate) const PICK_INCOME: &str = "[Choose an income envelope.]";
pub(crate) const PICK_ENVELOPE: &str =
	"[Choose an envelope that isn't income, hidden or archived.]";
pub(crate) const PICK_SOURCE: &str =
	"[To Budget doesn't hold this much. Choose where the budget for it comes from.]";
pub(crate) const PICK_GIFT_CARDS: &str =
	"[More than one envelope is called Gift cards. Choose which one to use.]";
pub(crate) const NO_GROUP: &str = "[Add a group to your budget first, or choose another envelope.]";
pub(crate) const BALANCE_CHANGED: &str =
	"[The balance changed while this was open. Check it and try again.]";
pub(crate) const ALREADY_HAD_IS_FOR_NEW: &str =
	"[Money you already had is only for a card you are adding.]";

pub(crate) const PUT_AWAY_NOT_ZERO: &str =
	"[This card isn't at 0. Spend it, move it or update its balance first.]";
pub(crate) const ALREADY_PUT_AWAY: &str = "[This card is already put away.]";
pub(crate) const NOT_PUT_AWAY: &str = "[This card isn't put away.]";
pub(crate) const HAS_HISTORY: &str = "[This card has transactions. Put it away instead.]";
pub(crate) const LAST_CREDIT_FACE: &str =
	"[A credit card account always has a card. Close the account to take it out of the Wallet.]";

pub(crate) const CANT_BE_STORED_VALUE: &str = "[Only an open account in your budget with 0 or more in it, and no loan details, values or card of its own, can be a gift or transit card.]";
pub(crate) const CANT_BE_CREDIT: &str = "[Only an open account in your budget with no loan details, that isn't a gift, transit or debit card, can have a credit card.]";
pub(crate) const CANT_BE_DEBIT: &str = "[Only an open account that isn't a loan, a credit card, or a gift or transit card can have a debit card.]";

pub(crate) const STAYS_ON_BUDGET: &str = "[A gift or transit card stays in the budget.]";
pub(crate) const NO_LOAN_DETAILS: &str = "[A gift or transit card has no loan details.]";
pub(crate) const NO_TYPE_CHANGE: &str = "[A gift or transit card's account type can't be changed.]";
pub(crate) const NO_ADJUSTMENT: &str =
	"[Update a gift or transit card's balance instead of reconciling it.]";
