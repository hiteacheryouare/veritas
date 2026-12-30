//! What a refused interest command tells the person.

use veritas_domain::{CivilDate, FormatPrefs, Money};
use veritas_engine::currency_text;

pub const NOT_TRACKED: &str = "Add an interest rate to this account first.";
pub const NOT_WAITING: &str = "That interest isn't waiting anymore.";
pub const OLDEST_FIRST: &str = "Add or skip the oldest month's interest first.";
pub const NOT_ABOVE_ZERO: &str = "Enter an amount above 0.";
pub const DATE_OUTSIDE: &str =
	"Choose a date from the first day this interest covers through today.";
pub const NO_CHANGE: &str = "That interest hasn't changed.";
pub const NOT_INTEREST: &str = "That transaction can't be this account's interest.";
pub const ANSWER_FIRST: &str = "Answer \"Is this the interest?\" for each of these rows first.";
pub const NOT_IN_STRETCH: &str =
	"This loan's interest comes from its payments, so this would count it twice.";
pub const CLOSED: &str = "This account is closed.";
pub const BUDGET_LOAN: &str = "Move this loan off budget first.";
pub const VALUED: &str =
	"This account's balance comes from the values you enter, so it can't have interest.";
pub const TRACKED: &str =
	"This account keeps track of interest, so its balance can't come from values you enter.";
pub const CARD: &str = "Cards don't keep track of interest.";
pub const ADDED_STAYS_OFF: &str = "This loan has interest we added to it, so it stays off budget.";
pub const NOT_SAVINGS: &str = "This account is a loan, so set its interest rate in Loan details.";
pub const OWES: &str = "This account has no type and owes money, so it's listed under Credit, which doesn't keep track of interest. Set its type with Account Type…, or turn on interest once its balance is above 0.";
pub const NOT_LOAN: &str = "This account isn't a loan.";
pub const SAVINGS_RATE_RANGE: &str = "Enter a rate from 0% to 100%.";
pub const LOAN_RATE_RANGE: &str = "Enter a rate from 0% to 1,000%.";
pub const RATE_FIRST: &str = "Enter a rate first.";
pub const NO_SUCH_RATE: &str = "That rate no longer exists.";
pub const INCOME_ENVELOPE: &str = "Choose an income envelope for the interest.";
pub const DATE_AHEAD: &str = "Choose today or an earlier date.";
pub const FIRST_PAYMENT: &str = "Enter the date of the first payment.";
pub const FIRST_PAYMENT_EARLY: &str = "Choose a first payment after the day you stopped paying.";
pub const STRETCH_OVERLAPS: &str =
	"These dates overlap another stretch when this loan wasn't being paid.";
pub const STRETCH_BACKWARD: &str = "Choose an end date after the start date.";
pub const NO_SUCH_STRETCH: &str = "That stretch no longer exists.";
pub const INTEREST_PAID_INSIDE: &str =
	"A payment between these dates already has interest, so choose a later date.";
pub const LAST_PAYMENT_INSIDE: &str = "The last payment in Loan details may have covered interest for these days, so choose a start after it, or record that payment first.";

/// The last payment typed is before one the register has.
pub fn paid_since(date: CivilDate) -> String {
	format!(
		"The register has a payment on {}, so choose that date or a later one, or change or delete that payment first.",
		crate::valuations::date_text(date)
	)
}

pub const CHARGED_FROM_EARLY: &str = "Choose a date after the day you stopped paying.";
pub const UNPAID_BELOW_ZERO: &str = "Unpaid interest can't be negative.";
pub const PAID_BELOW_ZERO: &str = "Interest your bank paid can't be negative.";
pub const NOT_FINDING: &str = "We need an earlier balance before we can work out the rate.";
pub const MONTHLY_ONLY: &str = "We can only work out a rate when interest arrives every month, so enter the rate your bank shows instead.";
pub const LATER_BALANCE: &str = "Choose a date after the last balance.";
pub const ASK_LATER: &str = "Choose a later date for us to ask again.";
pub const NOTHING_LOST: &str = "Net profit already counts the interest added to your loans.";
pub const NO_PRINCIPAL: &str =
	"This payment has no principal to move the interest to, so edit it instead.";

pub const REMOVES_INTEREST: &str = "This payment day would change or remove interest we already added, so set it in Loan details, which shows you the changes before you save.";
pub const CHANGES_GONE: &str = "This loan changed while the list was open, so we saved nothing. Saving now won't change any interest already on it.";
pub const ADDS_MOVED_ON: &str = "This loan changed while Loan details was open, so we saved nothing. Check what saving adds now, then save again.";
pub const CHANGES_MOVED_ON: &str = "This loan changed while the list was open, so we saved nothing. The list now shows what happens if you go ahead.";

/// Under a loan behind on payments, on the balance sheet (INT-10.2).
pub fn unpaid_caption(amount: Money, prefs: &FormatPrefs) -> String {
	format!(
		"Plus about {} of unpaid interest",
		currency_text(amount, prefs)
	)
}

pub fn cleared(date: CivilDate) -> String {
	format!(
		"The interest added on {} is cleared, so this change can't leave it out.",
		crate::valuations::date_text(date)
	)
}

/// Loan details would change a cleared entry of unpaid interest the person
/// typed (INT-11.1).
pub fn unpaid_cleared(date: CivilDate) -> String {
	format!(
		"The unpaid interest entry on {} is cleared, so this figure can't change it. Mark it uncleared in the register first.",
		crate::valuations::date_text(date)
	)
}

pub fn unpaid_reconciled(date: CivilDate) -> String {
	format!(
		"The unpaid interest entry on {} is reconciled, so this figure can't change it.",
		crate::valuations::date_text(date)
	)
}

/// The same when it would only get another date.
pub fn unpaid_stays_put(date: CivilDate) -> String {
	format!(
		"The unpaid interest entry on {} is cleared, so it can't move. Mark it uncleared in the register first.",
		crate::valuations::date_text(date)
	)
}

/// The note on the row for unpaid interest the person typed.
pub const UNPAID_NOTE: &str = "Unpaid interest to match Loan details";
/// The name of the payee on every row we add.
pub const PAYEE: &str = "Interest";
