-- Migration 4 (D85 Phase C): tags, with their colors and hidden state. A tag
-- is found by its exact name, so no two rows share one, deleted rows included.

CREATE TABLE tags_v4 (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL UNIQUE,
	color TEXT,
	description TEXT,
	hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)),
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

INSERT INTO tags_v4 SELECT * FROM tags;
DROP TABLE tags;
ALTER TABLE tags_v4 RENAME TO tags;
