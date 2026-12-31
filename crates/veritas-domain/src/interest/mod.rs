//! Interest rates, and the interest a savings account or a loan builds
//! (docs/finance/interest.md). Settings, rates, stretches and answered periods
//! are stored. What has built up never is: it is worked out from the rows.

mod accrue;
mod apy;
mod days;
mod estimate;
mod rate;
mod record;
mod unit;
mod unpaid;

pub use accrue::{Built, DaysInYear, month_interest};
pub use apy::{apy_from_rate, inferred_apy, inferred_rate, rate_from_apy};
pub use days::{day_after, day_before, days_between, interest_day_from, interest_day_until};
pub use rate::{
	MAX_LOAN_RATE_E8, MAX_SAVINGS_RATE_E8, RateHistory, RateProblem, is_high_loan_rate, parse_rate,
	rate_text,
};
pub use record::{
	AccountInterest, AccountInterestRow, AccountRate, AccountRateRow, AddedInterest, HeldDays,
	InterestColumns, InterestKind, InterestPeriod, InterestPeriodRow, InterestSpan,
	InterestSpanRow, LoanMethod, PaidEvery, PeriodStatus, Posting, RateBasis, SavingsCompounding,
	SpanReason, UnpaidFigureRow,
};
pub use unit::SmallestUnit;
pub use unpaid::{AddedRow, UnpaidFigure};

/// The note an Actual export writes on interest added to a loan, so a file
/// that lost Veritas's tables can still be recognized (INT-13).
pub const LOAN_INTEREST_NOTE: &str = "Veritas loan interest";
