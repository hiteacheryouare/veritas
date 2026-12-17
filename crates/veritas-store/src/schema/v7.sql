-- Migration 7 (D85 Phase C, D88): asset valuations. The stated values are the
-- record; their adjustment rows are derived and stored nowhere.

CREATE TABLE asset_valuations (
	id TEXT NOT NULL PRIMARY KEY,
	account_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	value INTEGER NOT NULL,
	source TEXT NOT NULL CHECK (source IN ('manual', 'statement', 'import')),
	note TEXT,
	needs_review INTEGER NOT NULL CHECK (needs_review IN (0, 1)),
	previous_value INTEGER,
	release INTEGER NOT NULL CHECK (release >= 0),
	created_at INTEGER NOT NULL,
	UNIQUE (account_id, date)
) STRICT;
