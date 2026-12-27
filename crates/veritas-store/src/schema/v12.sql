-- Migration 12: what a payment did to one date of a bill or paycheck
-- (docs/finance/loans.md LN-5). A bill with no part payments and no changed
-- date has no row in bill_occurrences.

CREATE TABLE IF NOT EXISTS bill_occurrences (
	bill_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	amount INTEGER NOT NULL CHECK (amount <> 0),
	paid_from INTEGER NOT NULL,
	PRIMARY KEY (bill_id, date)
) STRICT;

CREATE TABLE IF NOT EXISTS bill_payments (
	transaction_id TEXT NOT NULL PRIMARY KEY,
	bill_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	through INTEGER
) STRICT;
