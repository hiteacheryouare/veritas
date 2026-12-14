-- Veritas native schema, migration 1 (D85 Phase B). One table per BudgetData
-- map, documented in docs/native-format.md.

CREATE TABLE document (
	id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
	budget_id TEXT NOT NULL,
	generation TEXT NOT NULL,
	lineage TEXT NOT NULL CHECK (json_valid(lineage) AND json_type(lineage) = 'array'),
	saved_by TEXT,
	saved_at INTEGER
) STRICT;

CREATE TABLE origin (
	sha256 TEXT NOT NULL PRIMARY KEY CHECK (length(sha256) = 64 AND sha256 NOT GLOB '*[^0-9a-f]*'),
	file TEXT NOT NULL UNIQUE CHECK (file IN ('db.sqlite', 'metadata.json')),
	bytes BLOB NOT NULL
) STRICT;

CREATE TABLE budget (
	id INTEGER NOT NULL PRIMARY KEY CHECK (id = 1),
	budget_type TEXT NOT NULL CHECK (budget_type IN ('envelope', 'tracking')),
	number_format TEXT,
	hide_fraction INTEGER NOT NULL CHECK (hide_fraction IN (0, 1)),
	hide_fraction_pref TEXT,
	currency_code TEXT,
	symbol_position TEXT,
	symbol_space TEXT
) STRICT;

CREATE TABLE accounts (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	off_budget INTEGER NOT NULL CHECK (off_budget IN (0, 1)),
	closed INTEGER NOT NULL CHECK (closed IN (0, 1)),
	group_id TEXT,
	sort_order REAL NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1)),
	last_reconciled TEXT
) STRICT;

CREATE TABLE account_groups (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	sort_order REAL NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE category_groups (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	is_income INTEGER NOT NULL CHECK (is_income IN (0, 1)),
	hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)),
	sort_order REAL NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE categories (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	group_id TEXT NOT NULL,
	is_income INTEGER NOT NULL CHECK (is_income IN (0, 1)),
	hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)),
	sort_order REAL NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE payees (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	transfer_account_id TEXT,
	favorite INTEGER NOT NULL CHECK (favorite IN (0, 1)),
	learn_categories INTEGER NOT NULL CHECK (learn_categories IN (0, 1)),
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE transactions (
	id TEXT NOT NULL PRIMARY KEY,
	account_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	amount INTEGER NOT NULL,
	payee_id TEXT,
	imported_payee TEXT,
	category_id TEXT,
	notes TEXT,
	cleared INTEGER NOT NULL CHECK (cleared IN (0, 1)),
	reconciled INTEGER NOT NULL CHECK (reconciled IN (0, 1)),
	split TEXT NOT NULL CHECK (split IN ('none', 'parent', 'child')),
	parent_id TEXT,
	transfer_id TEXT,
	schedule_id TEXT,
	starting_balance INTEGER NOT NULL CHECK (starting_balance IN (0, 1)),
	sort_order REAL NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1)),
	split_error TEXT,
	CHECK ((split = 'child') = (parent_id IS NOT NULL))
) STRICT;

CREATE TABLE budget_cells (
	month INTEGER NOT NULL,
	category_id TEXT NOT NULL,
	budgeted INTEGER NOT NULL,
	carryover INTEGER NOT NULL CHECK (carryover IN (0, 1)),
	goal INTEGER,
	long_goal INTEGER NOT NULL CHECK (long_goal IN (0, 1)),
	PRIMARY KEY (month, category_id)
) STRICT;

CREATE TABLE holds (
	month INTEGER NOT NULL PRIMARY KEY,
	amount INTEGER
) STRICT;

CREATE TABLE rules (
	id TEXT NOT NULL PRIMARY KEY,
	stage TEXT NOT NULL CHECK (stage IN ('pre', 'default', 'post')),
	conditions_op TEXT NOT NULL CHECK (conditions_op IN ('and', 'or')),
	conditions TEXT NOT NULL,
	actions TEXT NOT NULL,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE schedules (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT,
	rule_id TEXT NOT NULL,
	posts_transaction INTEGER NOT NULL CHECK (posts_transaction IN (0, 1)),
	completed INTEGER NOT NULL CHECK (completed IN (0, 1)),
	next_date INTEGER,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE schedule_date_writes (
	seq INTEGER NOT NULL PRIMARY KEY,
	schedule_id TEXT NOT NULL,
	kind TEXT NOT NULL CHECK (kind IN ('local', 'reset')),
	next_date INTEGER
) STRICT;

CREATE TABLE schedule_json_paths (
	schedule_id TEXT NOT NULL PRIMARY KEY,
	payee TEXT,
	account TEXT,
	amount TEXT,
	date TEXT
) STRICT;

CREATE TABLE schedule_meta (
	schedule_id TEXT NOT NULL PRIMARY KEY,
	paused INTEGER NOT NULL CHECK (paused IN (0, 1)),
	display_name TEXT,
	icon TEXT
) STRICT;

CREATE TABLE tags (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	color TEXT,
	description TEXT,
	hidden INTEGER NOT NULL CHECK (hidden IN (0, 1)),
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE notes (
	id TEXT NOT NULL PRIMARY KEY,
	note TEXT
) STRICT;

CREATE TABLE category_mapping (
	id TEXT NOT NULL PRIMARY KEY,
	target_id TEXT NOT NULL
) STRICT;

CREATE TABLE payee_mapping (
	id TEXT NOT NULL PRIMARY KEY,
	target_id TEXT NOT NULL
) STRICT;

CREATE TABLE category_meta (
	category_id TEXT NOT NULL PRIMARY KEY,
	kind TEXT CHECK (kind IN ('income', 'expense', 'debt_principal', 'savings')),
	tax_bucket TEXT,
	archived_on INTEGER
) STRICT;

CREATE TABLE account_meta (
	account_id TEXT NOT NULL PRIMARY KEY,
	kind TEXT CHECK (kind IN ('asset', 'liability')),
	loan_rate_bps INTEGER,
	loan_payment INTEGER,
	loan_payment_day INTEGER CHECK (loan_payment_day BETWEEN 0 AND 255),
	lender TEXT,
	label TEXT
) STRICT;

CREATE TABLE transaction_meta (
	transaction_id TEXT NOT NULL PRIMARY KEY,
	adjustment INTEGER NOT NULL CHECK (adjustment IN (0, 1)),
	needs_actual TEXT
) STRICT;

CREATE TABLE loan_payment_parts (
	id TEXT NOT NULL PRIMARY KEY,
	payment_id TEXT NOT NULL,
	line_id TEXT NOT NULL,
	part TEXT NOT NULL CHECK (part IN ('interest', 'escrow', 'fees')),
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE tax_tags (
	tag TEXT NOT NULL PRIMARY KEY,
	bucket TEXT NOT NULL
) STRICT;

CREATE TABLE settings (
	key TEXT NOT NULL PRIMARY KEY CHECK (key IN ('entity_name', 'migration.offered', 'migration.dismissed', 'amount_scale', 'paycheck.typical_deposit', 'import.csv.mappings')),
	value TEXT NOT NULL
) STRICT;

CREATE TABLE goals (
	id TEXT NOT NULL PRIMARY KEY,
	category_id TEXT NOT NULL,
	target INTEGER NOT NULL,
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

CREATE TABLE custom_reports (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT,
	start_date TEXT,
	end_date TEXT,
	date_static INTEGER,
	date_range TEXT,
	mode TEXT,
	group_by TEXT,
	balance_type TEXT,
	show_empty INTEGER,
	show_offbudget INTEGER,
	show_hidden INTEGER,
	show_uncategorized INTEGER,
	selected_categories TEXT,
	graph_type TEXT,
	conditions TEXT,
	conditions_op TEXT,
	metadata TEXT,
	interval TEXT,
	color_scheme TEXT,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1)),
	include_current INTEGER,
	sort_by TEXT,
	trim_intervals INTEGER,
	show_trend_lines INTEGER
) STRICT;

CREATE TABLE dashboard_pages (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1)),
	sort_order REAL NOT NULL
) STRICT;

CREATE TABLE widgets (
	id TEXT NOT NULL PRIMARY KEY,
	kind TEXT,
	width INTEGER,
	height INTEGER,
	x INTEGER,
	y INTEGER,
	meta TEXT,
	page_id TEXT,
	tombstone INTEGER NOT NULL CHECK (tombstone IN (0, 1))
) STRICT;

CREATE TABLE scenarios (
	id TEXT NOT NULL PRIMARY KEY,
	name TEXT NOT NULL,
	sort_order REAL NOT NULL,
	created_at INTEGER NOT NULL
) STRICT;

CREATE TABLE scenario_events (
	scenario_id TEXT NOT NULL REFERENCES scenarios (id) ON DELETE CASCADE,
	position INTEGER NOT NULL,
	id TEXT NOT NULL,
	kind TEXT NOT NULL CHECK (kind IN ('one_time', 'recurring', 'category_percent', 'income_change', 'goal_contribution')),
	on_date INTEGER,
	account_id TEXT,
	category_id TEXT,
	goal_id TEXT,
	amount INTEGER,
	percent_bp INTEGER,
	start_month INTEGER,
	end_month INTEGER,
	every_months INTEGER CHECK (every_months BETWEEN 0 AND 4294967295),
	every_weeks INTEGER CHECK (every_weeks BETWEEN 0 AND 4294967295),
	PRIMARY KEY (scenario_id, position),
	CHECK (kind <> 'one_time' OR (on_date IS NOT NULL AND account_id IS NOT NULL AND amount IS NOT NULL)),
	CHECK (kind <> 'recurring' OR (on_date IS NOT NULL AND account_id IS NOT NULL AND amount IS NOT NULL AND (every_months IS NULL) <> (every_weeks IS NULL))),
	CHECK (kind <> 'category_percent' OR (category_id IS NOT NULL AND percent_bp IS NOT NULL AND start_month IS NOT NULL)),
	CHECK (kind <> 'income_change' OR (account_id IS NOT NULL AND (amount IS NULL) <> (percent_bp IS NULL) AND start_month IS NOT NULL)),
	CHECK (kind <> 'goal_contribution' OR (goal_id IS NOT NULL AND amount IS NOT NULL AND start_month IS NOT NULL))
) STRICT;

CREATE TABLE widget_overrides (
	widget_id TEXT NOT NULL PRIMARY KEY,
	native_type TEXT NOT NULL,
	native_meta TEXT NOT NULL,
	fingerprint TEXT NOT NULL
) STRICT;

CREATE TABLE migration_applied (
	item_key TEXT NOT NULL PRIMARY KEY,
	prior TEXT NOT NULL
) STRICT;

CREATE TABLE account_types (
	account_id TEXT NOT NULL PRIMARY KEY,
	type TEXT NOT NULL
) STRICT;

CREATE TABLE category_templates (
	category_id TEXT NOT NULL PRIMARY KEY,
	goal_def TEXT,
	template_settings TEXT
) STRICT;

CREATE TABLE account_identities (
	account_id TEXT NOT NULL PRIMARY KEY,
	emoji TEXT,
	logo TEXT,
	image BLOB
) STRICT;

CREATE TABLE category_emoji (
	category_id TEXT NOT NULL PRIMARY KEY,
	emoji TEXT
) STRICT;

CREATE TABLE import_sources (
	transaction_id TEXT NOT NULL PRIMARY KEY,
	provider TEXT NOT NULL,
	account_id TEXT NOT NULL,
	external_id TEXT,
	fingerprint TEXT,
	batch_id TEXT NOT NULL
) STRICT;
