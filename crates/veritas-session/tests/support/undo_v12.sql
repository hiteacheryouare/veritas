DROP TABLE bill_occurrences;
DROP TABLE bill_payments;
ALTER TABLE loan_payment_parts DROP COLUMN loan_id;
ALTER TABLE loan_payment_parts DROP COLUMN computed;
CREATE TABLE loan_terms_3 (
	account_id TEXT NOT NULL PRIMARY KEY,
	rate_bps INTEGER,
	payment INTEGER,
	payment_day INTEGER CHECK (payment_day BETWEEN 0 AND 255),
	lender TEXT,
	CHECK (rate_bps IS NOT NULL OR payment IS NOT NULL OR payment_day IS NOT NULL OR lender IS NOT NULL)
) STRICT;
INSERT INTO loan_terms_3
	SELECT known.account_id, r.rate_e8 / 10000, t.payment, t.payment_day, t.lender
	FROM (SELECT account_id FROM loan_terms UNION SELECT account_id FROM account_rates WHERE effective_from = 0) known
	LEFT JOIN loan_terms t ON t.account_id = known.account_id
	LEFT JOIN account_rates r ON r.account_id = known.account_id AND r.effective_from = 0;
DROP TABLE loan_terms;
ALTER TABLE loan_terms_3 RENAME TO loan_terms;
DROP TABLE account_interest;
DROP TABLE account_rates;
DROP TABLE interest_spans;
DROP TABLE interest_periods;
DROP TABLE account_unpaid_figures;
