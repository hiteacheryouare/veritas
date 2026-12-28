//! ST-12.9: why net worth isn't what the open accounts add up to.

#![allow(clippy::unwrap_used)]

mod support;

use support::*;
use veritas_domain::{AccountId, Money, SplitRole};
use veritas_reports::{NetWorthGap, net_worth, net_worth_gap};

const TODAY: &str = "2026-11-15";

fn close(book: &mut Book, account: &str) {
	book.budget
		.accounts
		.get_mut(&AccountId::new(account))
		.unwrap()
		.closed = true;
}

fn delete(book: &mut Book, account: &str) {
	book.budget
		.accounts
		.get_mut(&AccountId::new(account))
		.unwrap()
		.tombstone = true;
}

fn open_accounts(book: &Book) -> Money {
	Money::checked_sum(
		book.budget
			.transactions
			.values()
			.filter(|row| row.split != SplitRole::Parent)
			.filter(|row| {
				let account = &book.budget.accounts[&row.account];
				!account.closed && !account.tombstone
			})
			.map(|row| row.amount),
	)
	.unwrap()
}

fn gap(book: &Book) -> Option<(i64, i64, i64)> {
	let classification = book.classify();
	let on = date(TODAY);
	let open = open_accounts(book);
	let gap = net_worth_gap(&book.budget, &classification, on, open).unwrap();
	let total = net_worth(&classification, on).unwrap();
	let NetWorthGap {
		closed,
		deleted,
		later,
	} = gap.unwrap_or(NetWorthGap {
		closed: Money::ZERO,
		deleted: Money::ZERO,
		later: Money::ZERO,
	});
	assert_eq!(
		total.minor(),
		open.minor() + closed.minor() + deleted.minor() - later.minor(),
		"the parts make up the whole difference"
	);
	gap.map(|_| (closed.minor(), deleted.minor(), later.minor()))
}

fn open_book() -> Book {
	let mut book = Book::new();
	book.account("CHK", false).account("BRK", true);
	book.row("pay", "CHK", "2026-11-01", 500_000);
	book.row("shares", "BRK", "2026-11-01", 900_000);
	book
}

#[test]
fn every_part_of_the_worked_example_is_exact() {
	let mut book = open_book();
	book.account("LOT", true).account("GONE", false);
	book.row("rent", "CHK", "2026-12-01", -7_100);
	book.row("lot", "LOT", "2026-10-01", 250_000);
	book.row("gone", "GONE", "2026-10-01", 777);
	close(&mut book, "LOT");
	delete(&mut book, "GONE");
	assert_eq!(open_accounts(&book).minor(), 1_392_900);
	assert_eq!(gap(&book), Some((250_000, 777, -7_100)));
	assert_eq!(
		net_worth(&book.classify(), date(TODAY)).unwrap().minor(),
		1_650_777
	);
}

#[test]
fn open_accounts_with_nothing_dated_later_have_no_gap() {
	assert_eq!(gap(&open_book()), None);
}

#[test]
fn a_later_transfer_between_open_accounts_has_no_gap() {
	let mut book = open_book();
	book.transfer("invest", "CHK", "BRK", "2026-12-01", -40_000);
	assert_eq!(gap(&book), None);
}

#[test]
fn a_closed_accounts_later_row_counts_in_both_parts() {
	let mut book = open_book();
	book.account("OLD", false);
	book.row("refund", "OLD", "2026-12-01", 1_000);
	book.row("left", "OLD", "2026-10-01", 300);
	close(&mut book, "OLD");
	assert_eq!(gap(&book), Some((1_300, 0, 1_000)));
}

#[test]
fn parts_that_cancel_have_no_gap() {
	let mut book = open_book();
	book.account("OLD", false);
	book.row("left", "OLD", "2026-10-01", 7_100);
	book.row("due", "CHK", "2026-12-01", 7_100);
	close(&mut book, "OLD");
	assert_eq!(gap(&book), None);
}
