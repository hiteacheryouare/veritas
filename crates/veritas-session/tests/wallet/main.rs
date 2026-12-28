//! docs/finance/wallet.md WAL-10 and WAL-11 on a real session.

#![allow(
	clippy::unwrap_used,
	clippy::expect_used,
	clippy::panic,
	reason = "each test fails by panicking"
)]

mod actual;
mod arrivals;
mod bills;
mod books;
mod details;
mod edited_in_actual;
mod figures;
mod gift_examples;
mod linking;
mod pictures;
mod refusals;
mod rule;
#[path = "../support/mod.rs"]
mod support;
mod transfers;
mod transit_examples;
