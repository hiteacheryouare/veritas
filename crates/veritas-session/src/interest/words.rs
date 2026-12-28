//! What a refused interest command tells the person.

use veritas_domain::{CivilDate, FormatPrefs, Money};
use veritas_engine::currency_text;

pub const NOT_TRACKED: &str = "Turn on interest for this account first.";
pub const NOT_WAITING: &str = "That interest isn't waiting anymore.";
pub const OLDEST_FIRST: &str = "Answer the oldest month first.";
pub const NOT_ABOVE_ZERO: &str = "Enter an amount above 0.";
pub const DATE_OUTSIDE: &str =
	"Choose a date from the first day this interest covers through today.";
pub const NO_CHANGE: &str = "That interest hasn't changed.";
pub const NOT_INTEREST: &str = "That transaction can't be this account's interest.";
pub const ANSWER_FIRST: &str = "Choose whether each of these rows is the interest first.";
pub const NOT_IN_STRETCH: &str =
	"This loan's interest comes from its payments, so this would count it twice.";
pub const CLOSED: &str = "This account is closed.";
pub const BUDGET_LOAN: &str = "Move this loan off budget first.";
pub const VALUED: &str =
	"This account takes its balance from its value, so it can't earn interest.";
pub const TRACKED: &str =
	"This account takes its balance from its transactions and interest, so it can't have a value.";
pub const CARD: &str = "Cards don't keep track of interest.";
pub const ADDED_STAYS_OFF: &str = "This loan has interest we added to it, so it stays off budget.";
pub const NOT_SAVINGS: &str = "This account is a loan, so set its interest in Loan details.";
pub const NOT_LOAN: &str = "This account isn't a loan.";
pub const RATE_RANGE: &str = "The interest rate is a percentage from 0 to 100.";
pub const RATE_FIRST: &str = "Enter a rate first.";
pub const NO_SUCH_RATE: &str = "That rate no longer exists.";
pub const INCOME_ENVELOPE: &str = "Choose an income envelope for the interest.";
pub const DATE_AHEAD: &str = "Choose a date that isn't in the future.";
pub const FIRST_PAYMENT: &str = "Enter the date of the first payment.";
pub const FIRST_PAYMENT_EARLY: &str = "Choose a first payment after the day you stopped paying.";
pub const STRETCH_OVERLAPS: &str = "These days overlap another time this loan wasn't being paid.";
pub const STRETCH_BACKWARD: &str = "Choose an end date after the start date.";
pub const NO_SUCH_STRETCH: &str = "That time without payments no longer exists.";
pub const INTEREST_PAID_INSIDE: &str =
	"A payment in these days already has interest, so choose a later date.";
pub const CHARGED_FROM_EARLY: &str = "Choose a date after the day we start adding interest.";
pub const UNPAID_BELOW_ZERO: &str = "Unpaid interest can't be negative.";
pub const NOT_FINDING: &str = "Enter the balance now first.";
pub const MONTHLY_ONLY: &str = "We can only work out a rate for interest that arrives every month.";
pub const LATER_BALANCE: &str = "Choose a date after the last balance.";
pub const ASK_LATER: &str = "Choose a later date to be asked on.";
pub const NOTHING_LOST: &str = "Net Profit already counts the interest added to your loans.";
pub const NO_PRINCIPAL: &str =
	"This payment has no principal to move the interest to, so edit it instead.";

/// Under a loan behind on payments, on the balance sheet (INT-10.2).
pub fn unpaid_caption(amount: Money, prefs: &FormatPrefs) -> String {
	format!(
		"Plus about {} of unpaid interest",
		currency_text(amount, prefs)
	)
}

pub fn cleared(date: CivilDate) -> String {
	format!(
		"The interest added on {} is cleared, so this stretch can't leave it out.",
		crate::valuations::date_text(date)
	)
}

/// The name of the payee on every row we add.
pub const PAYEE: &str = "Interest";
