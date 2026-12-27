-- Migration 11: what a person wrote and arranged outside the numbers, kept in
-- the budget instead of on one Mac. A statement packet is the app's own JSON,
-- and a pin is report:<report>, account:<id> or goal:<id>.

CREATE TABLE statement_packets (
	year INTEGER NOT NULL PRIMARY KEY,
	content TEXT NOT NULL
) STRICT;

CREATE TABLE budget_pins (
	pin TEXT NOT NULL PRIMARY KEY,
	position INTEGER NOT NULL
) STRICT;
