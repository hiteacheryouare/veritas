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
-- The interest figure we filled in, when it was saved unchanged
-- (docs/finance/interest.md INT-3.3).
ALTER TABLE loan_payment_parts ADD COLUMN computed INTEGER;

-- INT-11. How each account's interest is worked out. A loan has a loan_method.
-- No interest that has only built up is stored anywhere.
CREATE TABLE account_interest (
	account_id TEXT NOT NULL PRIMARY KEY,
	active INTEGER NOT NULL CHECK (active IN (0, 1)),
	posting TEXT NOT NULL CHECK (posting IN ('ask', 'auto')),
	interest_day INTEGER NOT NULL CHECK (interest_day BETWEEN 1 AND 31),
	paid_every TEXT NOT NULL CHECK (paid_every IN ('monthly', 'quarterly')),
	compounding TEXT NOT NULL CHECK (compounding IN ('daily', 'when_paid', 'simple', 'capitalizing')),
	loan_method TEXT CHECK (loan_method IN ('monthly', 'daily_365', 'daily_36525')),
	category_id TEXT,
	accrue_from INTEGER NOT NULL,
	periods_from INTEGER NOT NULL,
	unpaid_at_start INTEGER CHECK (unpaid_at_start >= 0),
	unpaid_asked_on INTEGER,
	rate_check_months INTEGER CHECK (rate_check_months IN (1, 3, 6, 12)),
	rate_confirmed_on INTEGER,
	remind_on INTEGER,
	known_balance INTEGER,
	known_balance_on INTEGER,
	earlier_balance INTEGER,
	earlier_balance_on INTEGER,
	left_unpaid INTEGER CHECK (left_unpaid >= 0),
	left_unpaid_on INTEGER,
	last_paid_on INTEGER,
	first_due_on INTEGER,
	interest_included_through INTEGER,
	set_up_paid_on INTEGER,
	CHECK ((loan_method IS NULL) = (compounding IN ('daily', 'when_paid'))),
	CHECK ((known_balance IS NULL) = (known_balance_on IS NULL)),
	CHECK ((earlier_balance IS NULL) = (earlier_balance_on IS NULL)),
	CHECK ((left_unpaid IS NULL) = (left_unpaid_on IS NULL))
) STRICT;

-- rate_e8 is the yearly rate times 100,000,000. effective_from 0 is from the
-- beginning.
CREATE TABLE account_rates (
	account_id TEXT NOT NULL,
	effective_from INTEGER NOT NULL,
	rate_e8 INTEGER NOT NULL CHECK (rate_e8 BETWEEN 0 AND 1000000000),
	basis TEXT NOT NULL CHECK (basis IN ('nominal', 'apy')),
	waives_unpaid INTEGER NOT NULL DEFAULT 0 CHECK (waives_unpaid IN (0, 1)),
	PRIMARY KEY (account_id, effective_from)
) STRICT;

CREATE TABLE interest_spans (
	account_id TEXT NOT NULL,
	starts INTEGER NOT NULL,
	until INTEGER CHECK (until >= starts),
	capitalizes_on INTEGER,
	reason TEXT NOT NULL CHECK (reason IN ('not_paying', 'whole_transfers')),
	asked_paying INTEGER NOT NULL DEFAULT 0 CHECK (asked_paying IN (0, 1)),
	PRIMARY KEY (account_id, starts)
) STRICT;

CREATE TABLE interest_periods (
	account_id TEXT NOT NULL,
	period_end INTEGER NOT NULL,
	period_start INTEGER NOT NULL CHECK (period_start <= period_end),
	status TEXT NOT NULL CHECK (status IN ('booked', 'rejected', 'held')),
	transaction_id TEXT,
	computed INTEGER,
	holds_from INTEGER,
	holds_through INTEGER CHECK (holds_through >= holds_from),
	took_unpaid INTEGER CHECK (took_unpaid > 0),
	PRIMARY KEY (account_id, period_end),
	CHECK ((holds_from IS NULL) = (holds_through IS NULL)),
	CHECK ((status = 'booked') = (transaction_id IS NOT NULL))
) STRICT;

-- INT-11.1: all the interest a person says was unpaid on a loan just after a
-- day, and the entry for the part of it that wasn't in the books. Booked
-- without a transaction is worked out at 0.
CREATE TABLE account_unpaid_figures (
	id TEXT NOT NULL PRIMARY KEY,
	account_id TEXT NOT NULL,
	never_paid INTEGER NOT NULL CHECK (never_paid IN (0, 1)),
	day INTEGER NOT NULL,
	figure INTEGER NOT NULL CHECK (figure >= 0),
	status TEXT NOT NULL CHECK (status IN ('booked', 'rejected', 'held')),
	computed INTEGER CHECK (computed <= 0),
	transaction_id TEXT,
	CHECK (transaction_id IS NULL OR status = 'booked')
) STRICT;

-- INT-2.3: a loan's one rate, in basis points, becomes its first.
INSERT INTO account_rates (account_id, effective_from, rate_e8, basis)
	SELECT account_id, 0, rate_bps * 10000, 'nominal' FROM loan_terms
	WHERE rate_bps BETWEEN 0 AND 10000;

UPDATE account_treatment SET kind = 'liability'
	WHERE kind IS NULL AND account_id IN (SELECT account_id FROM loan_terms WHERE rate_bps IS NOT NULL);

CREATE TABLE loan_terms_12 (
	account_id TEXT NOT NULL PRIMARY KEY,
	payment INTEGER,
	payment_day INTEGER CHECK (payment_day BETWEEN 0 AND 255),
	lender TEXT,
	CHECK (payment IS NOT NULL OR payment_day IS NOT NULL OR lender IS NOT NULL)
) STRICT;

INSERT INTO loan_terms_12 (account_id, payment, payment_day, lender)
	SELECT account_id, payment, payment_day, lender FROM loan_terms
	WHERE payment IS NOT NULL OR payment_day IS NOT NULL OR lender IS NOT NULL;

DROP TABLE loan_terms;
ALTER TABLE loan_terms_12 RENAME TO loan_terms;
