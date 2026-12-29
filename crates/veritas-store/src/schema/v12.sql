-- Migration 12: what a payment did to one date of a bill or paycheck
-- (docs/finance/loans.md LN-5). A bill with no part payments and no changed
-- date has no row in bill_occurrences.

CREATE TABLE bill_occurrences (
	bill_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	amount INTEGER NOT NULL CHECK (amount <> 0),
	paid_from INTEGER NOT NULL,
	PRIMARY KEY (bill_id, date)
) STRICT;

CREATE TABLE bill_payments (
	transaction_id TEXT NOT NULL PRIMARY KEY,
	bill_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	through INTEGER,
	undivided INTEGER NOT NULL DEFAULT 0 CHECK (undivided IN (0, 1))
) STRICT;

-- The loan a part went to, for a payment that pays several (LN-16).
ALTER TABLE loan_payment_parts ADD COLUMN loan_id TEXT;
