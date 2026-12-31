//! Every line the Wallet's core can show a person.

pub const GIFT_CARDS: &str = "Gift cards";
/// GC-4.6 names this note, and an export carries it.
pub const BALANCE_UPDATED: &str = "Card balance updated";

pub(crate) const NO_CARD: &str = "That card is no longer in the Wallet.";
pub(crate) const ALREADY_SAVED: &str = "This card is already in the Wallet.";
pub(crate) const ALREADY_RECORDED: &str = "This was already recorded.";
pub(crate) const RULE_DELETES_IT: &str = "One of your rules deletes every transaction it matches, and it matches this one, so there's nothing to save. Change what that rule matches on the Rules page, or remove its delete transaction action.";
pub(crate) const NAME_NEEDED: &str = "Enter a name for the card.";
pub(crate) const NAME_HAS_NUMBER: &str =
	"8 or more digits in a row could be a card number, so take them out of the name.";
pub(crate) const FOUR_DIGITS: &str = "Enter only the last four digits, or leave this empty.";
pub(crate) const PICTURE_NOT_READ: &str = "We couldn't open that picture. Try another one.";
pub(crate) const PICTURE_TOO_BIG: &str =
	"That picture is too big to put on a card. Try another one.";
pub(crate) const NOT_FOR_THIS_KIND: &str = "This kind of card can't do that.";

pub(crate) const DETAIL_EMPTY: &str =
	"To stop saving a number or PIN, erase it instead of leaving it blank.";

pub(crate) const BELOW_ZERO: &str = "What's on the card can't be below 0.";
pub(crate) const AMOUNT_NEEDED: &str = "Enter an amount above 0.";
pub(crate) const REST_TOO_BIG: &str =
	"The part paid from the other account has to be more than 0 and less than the whole purchase.";
pub(crate) const PICK_PAYING_ACCOUNT: &str =
	"Pay from an open, on-budget account other than this card.";
pub(crate) const PICK_INCOME: &str = "Choose an income envelope.";
pub(crate) const PICK_ENVELOPE: &str =
	"Choose an envelope that isn't hidden, archived or for income.";
pub(crate) const PICK_SOURCE: &str =
	"To Budget doesn't have this much, so choose where the budget for it comes from.";
pub(crate) const PICK_GIFT_CARDS: &str =
	"More than one envelope is named Gift cards, so choose the one to use.";
pub(crate) const NO_GROUP: &str = "No group can take a new Gift cards envelope, so choose another envelope, add a group, or bring back a hidden or archived Gift cards envelope if you have one.";
pub(crate) const BALANCE_CHANGED: &str =
	"The card's balance changed after you opened this. Check the new balance and try again.";
pub(crate) const ALREADY_HAD_IS_FOR_NEW: &str =
	"\"Already had it\" is only for a card you're adding, so choose where this money came from.";

pub(crate) const PUT_AWAY_NOT_ZERO: &str = "Only a card at 0 can be put away. Spend or move what's left, or use Update Balance if the card is already empty.";
pub(crate) const FUTURE_ROWS: &str = "This card can't change how its money is counted while it has transactions dated after today. Delete them or change their dates, or come back once those dates pass.";
pub(crate) const ALREADY_PUT_AWAY: &str = "This card is already put away.";
pub(crate) const NOT_PUT_AWAY: &str = "This card isn't put away.";
pub(crate) const HAS_HISTORY: &str = "This card has transactions, so it can't be removed, but you can put it away once it reaches 0.";
pub(crate) const LAST_CREDIT_FACE: &str = "A credit card account always keeps one card in the Wallet, so close the account to take this one out.";

pub(crate) const CANT_BE_STORED_VALUE: &str = "A gift or transit card can only be made from an open, on-budget account at 0 or more with no loan details, value history or card already on it.";
pub(crate) const CANT_BE_CREDIT: &str = "A credit card goes on an account you owe on, so choose an open, on-budget credit card or line of credit account with no loan details or value history.";
pub(crate) const CANT_BE_DEBIT: &str = "A debit card goes on an account that holds your money, so choose an open one, like checking or savings, that isn't a gift or transit card and has no loan details or value history.";

pub(crate) const STAYS_ON_BUDGET: &str =
	"A gift or transit card stays on budget, so what you buy with it comes out of your envelopes.";
pub(crate) const NO_LOAN_DETAILS: &str = "A gift or transit card can't have loan details.";
pub(crate) const NO_TYPE_CHANGE: &str = "A gift or transit card's account type can't be changed.";
pub(crate) const NO_ADJUSTMENT: &str =
	"Fix a difference on a gift or transit card with Update Balance.";
