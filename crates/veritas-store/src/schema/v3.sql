-- Migration 3 (D85 Phase C): goals. One goal per category and a target above
-- zero, as Veritas has always required, now held by the table itself.

CREATE TABLE goals_v3 (
	id TEXT NOT NULL PRIMARY KEY,
	category_id TEXT NOT NULL UNIQUE,
	target INTEGER NOT NULL CHECK (target > 0),
	target_date INTEGER,
	icon TEXT,
	color TEXT,
	status TEXT NOT NULL CHECK (status IN ('active', 'reached', 'closed')),
	reached_month INTEGER,
	closed_month INTEGER,
	released_to_category_id TEXT,
	released INTEGER,
	activity_seen_through INTEGER,
	activity_seen_total INTEGER,
	close_month_dismissed_available INTEGER
) STRICT;

INSERT INTO goals_v3 SELECT * FROM goals;
DROP TABLE goals;
ALTER TABLE goals_v3 RENAME TO goals;
