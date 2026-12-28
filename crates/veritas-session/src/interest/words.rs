//! What a refused interest command tells the person.

pub const NOT_TRACKED: &str = "Turn on interest for this account first.";
pub const NOT_WAITING: &str = "That interest isn't waiting anymore.";
pub const OLDEST_FIRST: &str = "Answer the oldest month first.";
pub const NOT_ABOVE_ZERO: &str = "Enter an amount above 0.";
pub const DATE_OUTSIDE: &str =
	"Choose a date from the first day this interest covers through today.";
pub const NO_CHANGE: &str = "That interest hasn't changed.";
pub const NOT_INTEREST: &str = "That transaction can't be this account's interest.";
pub const NOT_IN_STRETCH: &str =
	"This loan's interest comes from its payments, so this would count it twice.";
pub const CLOSED: &str = "This account is closed.";
pub const BUDGET_LOAN: &str = "Move this loan off budget first.";
pub const VALUED: &str =
	"This account takes its balance from its value, so it can't earn interest.";
pub const CARD: &str = "Cards don't keep track of interest.";
pub const NOT_SAVINGS: &str = "This account is a loan, so set its interest in Loan details.";
pub const NOT_LOAN: &str = "This account isn't a loan.";
pub const RATE_RANGE: &str = "The interest rate is a percentage from 0 to 100.";
pub const RATE_FIRST: &str = "Enter a rate first.";
pub const NO_SUCH_RATE: &str = "That rate no longer exists.";
pub const INCOME_ENVELOPE: &str = "Choose an income envelope for the interest.";
pub const DATE_AHEAD: &str = "Choose a date that isn't in the future.";
/// The name of the payee on every row we add.
pub const PAYEE: &str = "Interest";
