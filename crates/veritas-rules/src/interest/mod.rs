//! The interest a loan or a savings account builds (docs/finance/interest.md),
//! worked out from its rows, rates and settings each time.

mod balance;
mod book;
mod likeness;
mod loan;
#[cfg(test)]
mod loan_tests;
mod periods;
mod savings;
#[cfg(test)]
mod savings_tests;

pub(crate) use balance::{Adds, Balances, LoanRow, first_owed};
pub use book::{
	Answered, Entry, InterestBook, LoanQuestion, Overlap, RateStretch, Revised, behind_on_payments,
	can_be_interest, paid_added_interest,
};
pub use likeness::{Likeness, Line, in_window, is_adjustment};
#[cfg(test)]
pub(crate) use loan::Figure;
pub use loan::{
	Before, LaterInterest, LeftUnpaid, NoPrefill, Unpaid, adds_interest, day_share, month_rated_on,
};
pub(crate) use loan::{BillDate, LoanInterest, LoanPayment, StillAdded};
pub use periods::{Tile, TileState};
pub(crate) use savings::SavingsInterest;
