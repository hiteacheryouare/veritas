-- Migration 9 (D93): Veritas's own dashboard cards. The first dashboard has
-- all five until a row here moves, changes or removes one, so a budget nobody
-- has rearranged holds none. Settings only, never a figure
-- (docs/finance/report-cards.md RC-11). y can be below zero, above the first
-- row of Actual's cards.

CREATE TABLE report_cards (
	id TEXT NOT NULL PRIMARY KEY,
	page_id TEXT NOT NULL,
	kind TEXT NOT NULL CHECK (kind IN ('money-went', 'net-profit', 'debt-paydown', 'bills', 'goals')),
	x INTEGER NOT NULL,
	y INTEGER NOT NULL,
	width INTEGER NOT NULL,
	height INTEGER NOT NULL,
	name TEXT,
	period TEXT,
	removed INTEGER NOT NULL CHECK (removed IN (0, 1))
) STRICT;
