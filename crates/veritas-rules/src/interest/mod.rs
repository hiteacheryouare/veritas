//! The interest a loan or a savings account builds (docs/finance/interest.md),
//! worked out from its rows, rates and settings each time.

mod balance;
mod loan;
#[cfg(test)]
mod loan_tests;

pub(crate) use balance::{Balances, LoanRow};
pub(crate) use loan::{BillDate, LoanInterest, LoanPayment, NoPrefill};
pub use loan::{Tile, TileState, Unpaid};
