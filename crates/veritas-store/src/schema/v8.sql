-- Migration 8 (D93): a bill's picture and where the person filed it
-- (docs/finance/bills.md BL-7). A NULL filed_as is the default filing.

ALTER TABLE bills ADD COLUMN image BLOB;
ALTER TABLE bills ADD COLUMN filed_as TEXT CHECK (filed_as IN ('bill', 'paycheck', 'scheduled'));
