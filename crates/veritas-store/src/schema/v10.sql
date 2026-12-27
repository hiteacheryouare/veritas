-- Migration 10: the Wallet (docs/finance/wallet.md WAL-5).

CREATE TABLE cards (
	id TEXT NOT NULL PRIMARY KEY,
	kind TEXT NOT NULL CHECK (kind IN ('gift', 'transit', 'credit', 'debit')),
	account_id TEXT CHECK (account_id IS NOT NULL OR kind = 'transit'),
	name TEXT,
	design TEXT NOT NULL,
	colorway INTEGER NOT NULL CHECK (colorway >= 0),
	picture BLOB,
	expiry TEXT,
	sort_order REAL NOT NULL,
	category_id TEXT,
	follows_purchases INTEGER NOT NULL CHECK (follows_purchases IN (0, 1)),
	last_four TEXT CHECK (last_four IS NULL OR (kind IN ('credit', 'debit') AND last_four GLOB '[0-9][0-9][0-9][0-9]')),
	name_on_card TEXT CHECK (name_on_card IS NULL OR kind IN ('credit', 'debit')),
	put_away_on INTEGER
) STRICT;

CREATE TABLE card_moves (
	transaction_id TEXT NOT NULL PRIMARY KEY,
	account_id TEXT NOT NULL,
	other_account_id TEXT,
	category_id TEXT NOT NULL,
	other_category_id TEXT,
	month INTEGER NOT NULL,
	amount INTEGER NOT NULL,
	owed INTEGER NOT NULL
) STRICT;

-- A gift or transit card's number and PIN, encrypted (WAL-6.2). These two
-- tables are native only: neither has a veritas_* twin and nothing that builds
-- an export, a snapshot or the bridge's data reads them (WAL-5.1a).
CREATE TABLE card_secrets (
	card_id TEXT NOT NULL,
	field TEXT NOT NULL CHECK (field IN ('number', 'pin')),
	nonce BLOB NOT NULL,
	ciphertext BLOB NOT NULL,
	PRIMARY KEY (card_id, field)
) STRICT;

CREATE TABLE card_vault (
	id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
	version INTEGER NOT NULL,
	salt BLOB NOT NULL,
	memory_kib INTEGER NOT NULL,
	passes INTEGER NOT NULL,
	lanes INTEGER NOT NULL,
	nonce BLOB NOT NULL,
	wrapped_key BLOB NOT NULL
) STRICT;
