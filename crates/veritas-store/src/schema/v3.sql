-- Migration 3 (D85 Phase C): account treatment and type. Veritas's view of an
-- account (its kind, label and value cadence) and a loan's terms get tables
-- of their own; Actual's read-only account type is named as Actual's.

CREATE TABLE account_treatment (
	account_id TEXT NOT NULL PRIMARY KEY,
	kind TEXT CHECK (kind IN ('asset', 'liability')),
	label TEXT,
	valuation_cadence TEXT NOT NULL CHECK (valuation_cadence IN ('off', 'monthly', 'quarterly', 'yearly'))
) STRICT;

CREATE TABLE loan_terms (
	account_id TEXT NOT NULL PRIMARY KEY,
	rate_bps INTEGER,
	payment INTEGER,
	payment_day INTEGER CHECK (payment_day BETWEEN 0 AND 255),
	lender TEXT,
	CHECK (rate_bps IS NOT NULL OR payment IS NOT NULL OR payment_day IS NOT NULL OR lender IS NOT NULL)
) STRICT;

INSERT INTO account_treatment (account_id, kind, label, valuation_cadence)
	SELECT account_id, kind, label, 'off' FROM account_meta;

INSERT INTO loan_terms (account_id, rate_bps, payment, payment_day, lender)
	SELECT account_id, loan_rate_bps, loan_payment, loan_payment_day, lender FROM account_meta
	WHERE loan_rate_bps IS NOT NULL OR loan_payment IS NOT NULL OR loan_payment_day IS NOT NULL OR lender IS NOT NULL;

DROP TABLE account_meta;

ALTER TABLE account_types RENAME TO actual_account_types;
