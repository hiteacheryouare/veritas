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

pub(crate) use balance::{Balances, LoanRow, first_owed};
pub use book::{
	Entry, InterestBook, LoanQuestion, Overlap, RateStretch, Revised, behind_on_payments,
	can_be_interest, paid_added_interest,
};
pub use likeness::{Likeness, Line, in_window, is_adjustment};
pub(crate) use loan::{BillDate, LoanInterest, LoanPayment};
pub use loan::{LaterInterest, LeftUnpaid, NoPrefill, Unpaid, day_share, month_rated_on};
pub use periods::{Tile, TileState};
pub(crate) use savings::SavingsInterest;
