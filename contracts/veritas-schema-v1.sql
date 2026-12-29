-- Veritas-only tables, version 1. They live in the same SQLite file as
-- Actual's tables, which Actual ignores. veritas-store creates any that are
-- missing when it adopts a budget, then records schema_version in veritas_meta.
-- No foreign keys (Actual's schema has none); the invariant audit checks references.
-- Amounts are minor units, like Actual. Dates are YYYYMMDD integers and months are
-- 'YYYY-MM' text, matching Actual's own encodings.

CREATE TABLE IF NOT EXISTS veritas_meta (
	key TEXT PRIMARY KEY,
	value TEXT NOT NULL
);

-- docs/finance/classification.md CLS-3. A category with no row, or a NULL kind,
-- defaults from Actual's is_income flag. Bucket ids are TAX-2's. archived_on is set by Archive (R-BUD-5), which
-- also sets categories.hidden, so reports can label archived vs merely hidden.
CREATE TABLE IF NOT EXISTS veritas_category_meta (
	category_id TEXT PRIMARY KEY,
	kind TEXT CHECK (kind IN ('income', 'expense', 'debt_principal', 'savings')),
	tax_bucket TEXT CHECK (tax_bucket IN ('w2_income', 'interest_income', 'business_income', 'business_expense', 'charitable', 'medical', 'education', 'hsa', 'retirement_contribution', 'taxes_withheld')),
	archived_on INTEGER
);

-- docs/finance/statements.md ST-2 (kind), ST-11.10 (label) and docs/finance/debt.md (loan fields, R-DEBT-1).
-- loan_rate_bps is only written by an export, for reading: today's rate in basis
-- points. veritas_account_rate has the rates (docs/finance/interest.md INT-13).
CREATE TABLE IF NOT EXISTS veritas_account_meta (
	account_id TEXT PRIMARY KEY,
	kind TEXT CHECK (kind IN ('asset', 'liability')),
	loan_rate_bps INTEGER CHECK (loan_rate_bps >= 0),
	loan_payment INTEGER CHECK (loan_payment >= 0),
	loan_payment_day INTEGER CHECK (loan_payment_day BETWEEN 1 AND 31),
	lender TEXT,
	label TEXT,
	-- docs/finance/valuations.md VAL-12.1. NULL is off.
	valuation_cadence TEXT CHECK (valuation_cadence IN ('off', 'monthly', 'quarterly', 'yearly'))
);

-- R-GOAL-*, docs/finance/debt.md DEBT-8. status moves forward, except an explicit Reopen (DEBT-8.2).
CREATE TABLE IF NOT EXISTS veritas_goal (
	id TEXT PRIMARY KEY,
	category_id TEXT NOT NULL UNIQUE,
	target_cents INTEGER NOT NULL CHECK (target_cents > 0),
	target_date INTEGER,
	icon TEXT,
	color TEXT,
	status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'reached', 'closed')),
	reached_month TEXT,
	closed_month TEXT,
	released_to_category_id TEXT,
	released_cents INTEGER,
	created_at INTEGER NOT NULL,
	-- docs/finance/debt.md GOAL-6 (D72): what the last dismiss of "new activity" saw.
	activity_seen_through TEXT,
	activity_seen_total INTEGER,
	close_month_dismissed_available INTEGER,
	-- docs/finance/import-export.md EXP-6: the category's own hidden flag, how many
	-- #goal lines its note had (2 is two or more) and the amount on a single readable
	-- one, as this file was exported.
	exported_hidden INTEGER,
	goal_line_count INTEGER,
	goal_line_cents INTEGER
);

-- docs/finance/classification.md CLS-5: reconciliation adjustments Veritas made.
CREATE TABLE IF NOT EXISTS veritas_transaction_meta (
	transaction_id TEXT PRIMARY KEY,
	adjustment INTEGER NOT NULL DEFAULT 0 CHECK (adjustment IN (0, 1)),
	needs_actual TEXT
);

-- D76, docs/finance/debt.md DEBT-3: which expense line of a loan payment the
-- wizard wrote as interest, escrow or fees. payment is the split's id, line
-- the expense child's; part is interest, escrow or fees, and a reader skips any
-- other value. Principal isn't stored: it is the transfer line.
CREATE TABLE IF NOT EXISTS veritas_loan_payment_part (
	id TEXT PRIMARY KEY,
	payment TEXT NOT NULL,
	line TEXT NOT NULL,
	part TEXT NOT NULL,
	tombstone INTEGER NOT NULL DEFAULT 0 CHECK (tombstone IN (0, 1)),
	loan_id TEXT,
	computed INTEGER
);

-- R-BILL-3: Pause and End are both Actual's Complete (completed = 1). paused only
-- picks the label the bill screen shows for a completed bill; it never changes what posts.
-- exported_name is the name the export gave a schedule that had none in Actual.
-- image is a PNG of at most 128 by 128 pixels. filed_as is where the person filed the
-- schedule: bill, paycheck or scheduled (docs/finance/bills.md BL-7). NULL, or a word a
-- reader doesn't know, is the default filing.
CREATE TABLE IF NOT EXISTS veritas_schedule_meta (
	schedule_id TEXT PRIMARY KEY,
	paused INTEGER NOT NULL DEFAULT 0 CHECK (paused IN (0, 1)),
	display_name TEXT,
	icon TEXT,
	image BLOB,
	filed_as TEXT,
	exported_name TEXT
);

-- R-ACC: what an account shows beside its name. A row holds an emoji, a bundled
-- bank logo id or a PNG of at most 128 by 128 pixels; no row shows the initials.
-- Actual ignores the table. The image travels with the budget file.
CREATE TABLE IF NOT EXISTS veritas_account_identity (
	account_id TEXT PRIMARY KEY,
	emoji TEXT,
	logo TEXT,
	image BLOB
);

-- A category's own emoji. A NULL emoji is a deliberate none; no row shows the
-- emoji the category's name suggests.
CREATE TABLE IF NOT EXISTS veritas_category_emoji (
	category_id TEXT PRIMARY KEY,
	emoji TEXT
);

-- docs/finance/migration.md MIG-3.4: an Actual dashboard widget Veritas shows
-- as a native card while the fingerprint still matches (MIG-3.6, MIG-3.8).
CREATE TABLE IF NOT EXISTS veritas_widget_override (
	widget_id TEXT PRIMARY KEY,
	native_type TEXT NOT NULL,
	native_meta TEXT,
	fingerprint TEXT NOT NULL,
	created_at TEXT
);

-- docs/finance/report-cards.md: Veritas's own dashboard cards, which Actual's
-- dashboard table never holds. The first dashboard has all five until a row
-- here moves, changes or removes one. Settings only, never a figure.
CREATE TABLE IF NOT EXISTS veritas_report_card (
	id TEXT PRIMARY KEY,
	page_id TEXT NOT NULL,
	kind TEXT NOT NULL,
	x INTEGER NOT NULL,
	y INTEGER NOT NULL,
	width INTEGER NOT NULL,
	height INTEGER NOT NULL,
	name TEXT,
	period TEXT,
	removed INTEGER NOT NULL DEFAULT 0 CHECK (removed IN (0, 1))
);

-- The pages, notes and order of each statement year's packet, as the app's own
-- JSON. Nothing in it is a figure.
CREATE TABLE IF NOT EXISTS veritas_statement_packet (
	year INTEGER PRIMARY KEY,
	content TEXT NOT NULL
);

-- What is pinned to the sidebar: report:<report>, account:<id> or goal:<id>.
CREATE TABLE IF NOT EXISTS veritas_pin (
	pin TEXT PRIMARY KEY,
	position INTEGER NOT NULL
);

-- MIG-7.1: what each upgraded item's Revert restores.
CREATE TABLE IF NOT EXISTS veritas_migration_applied (
	item_key TEXT PRIMARY KEY,
	prior TEXT,
	applied_at TEXT
);

-- docs/finance/tax-buckets.md TAX-1: which Actual tags mean which bucket. tag_id is
-- the live tag's id as this file was exported, so a tag renamed in Actual keeps its
-- bucket (EXP-6.3).
CREATE TABLE IF NOT EXISTS veritas_tax_tag (
	tag TEXT PRIMARY KEY,
	bucket TEXT NOT NULL CHECK (bucket IN ('w2_income', 'interest_income', 'business_income', 'business_expense', 'charitable', 'medical', 'education', 'hsa', 'retirement_contribution', 'taxes_withheld', 'none')),
	tag_id TEXT
);

-- R-FC-2. Scenarios only ever write these two tables.
CREATE TABLE IF NOT EXISTS veritas_scenario (
	id TEXT PRIMARY KEY,
	name TEXT NOT NULL,
	sort_order REAL NOT NULL DEFAULT 0,
	created_at INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS veritas_scenario_event (
	id TEXT PRIMARY KEY,
	scenario_id TEXT NOT NULL,
	kind TEXT NOT NULL CHECK (kind IN ('one_time', 'recurring', 'category_percent', 'income_change', 'goal_contribution')),
	account_id TEXT,
	category_id TEXT,
	goal_id TEXT,
	amount INTEGER,
	percent_bp INTEGER,
	on_date INTEGER,
	start_month TEXT NOT NULL,
	end_month TEXT,
	every_months INTEGER CHECK (every_months > 0),
	every_weeks INTEGER CHECK (every_weeks > 0),
	CHECK (every_months IS NULL OR every_weeks IS NULL)
);

-- D86 section 3: where each imported transaction came from, so a re-import of
-- an overlapping file skips it. Actual ignores the table. A row outlives its
-- transaction's deletion on purpose, so a row the user deleted stays deleted.
CREATE TABLE IF NOT EXISTS veritas_import_source (
	transaction_id TEXT PRIMARY KEY,
	provider TEXT NOT NULL,
	account_id TEXT NOT NULL,
	external_id TEXT,
	fingerprint TEXT,
	batch_id TEXT NOT NULL
);

-- D88, docs/finance/valuations.md VAL-11: every value stated for an asset, so a
-- re-import restores the history. Each valuation whose change is not zero is
-- also a transaction with the note 'Veritas value update' (VAL-11.2), whose id is
-- exported_id: the valuation's own id until release is raised (VAL-11.5).
-- needs_review and previous_value carry VAL-11.4's flag and the value Veritas had.
CREATE TABLE IF NOT EXISTS veritas_asset_valuation (
	id TEXT PRIMARY KEY,
	account_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	value INTEGER NOT NULL,
	source TEXT NOT NULL CHECK (source IN ('manual', 'statement', 'import')),
	note TEXT,
	needs_review INTEGER NOT NULL DEFAULT 0 CHECK (needs_review IN (0, 1)),
	previous_value INTEGER,
	release INTEGER NOT NULL DEFAULT 0 CHECK (release >= 0),
	exported_id TEXT NOT NULL,
	created_at INTEGER NOT NULL
);

-- D87 section 2: the AI proposal inbox. Each proposal is kept as received, and
-- a decision row's absence means the change is still pending. Actual ignores
-- both tables.
CREATE TABLE IF NOT EXISTS veritas_ai_proposal (
	id TEXT PRIMARY KEY,
	source TEXT NOT NULL,
	received_at INTEGER NOT NULL,
	text TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS veritas_ai_proposal_decision (
	proposal_id TEXT NOT NULL,
	change_id TEXT NOT NULL,
	decision TEXT NOT NULL,
	PRIMARY KEY (proposal_id, change_id)
);

-- docs/export-audit.md 4.3: the one line an export adds to a note, exactly as
-- written, and what the note was before it: missing, null or text. declined is a
-- note whose line was edited or deleted in Actual, which no export writes again.
CREATE TABLE IF NOT EXISTS veritas_export_note (
	note_id TEXT PRIMARY KEY,
	line TEXT,
	before TEXT CHECK (before IN ('missing', 'null', 'text')),
	declined INTEGER NOT NULL DEFAULT 0 CHECK (declined IN (0, 1))
);

-- docs/finance/loans.md LN-5: one date of a bill with figures of its own, signed as
-- the bill's amount is. paid_from is the least that pays the date in full.
CREATE TABLE IF NOT EXISTS veritas_bill_occurrence (
	schedule_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	amount INTEGER NOT NULL CHECK (amount <> 0),
	paid_from INTEGER NOT NULL,
	PRIMARY KEY (schedule_id, date)
);

-- LN-5: which date of which bill a transaction pays. The amount is the transaction's.
-- undivided is 1 for a loan's payment left whole though it may hold interest or escrow.
CREATE TABLE IF NOT EXISTS veritas_bill_payment (
	transaction_id TEXT PRIMARY KEY,
	schedule_id TEXT NOT NULL,
	date INTEGER NOT NULL,
	through INTEGER,
	undivided INTEGER NOT NULL DEFAULT 0
);

-- docs/finance/interest.md INT-11: how each account's interest is worked out. A loan
-- has a loan_method. No interest that has only built up is stored.
CREATE TABLE IF NOT EXISTS veritas_account_interest (
	account_id TEXT PRIMARY KEY,
	active INTEGER NOT NULL,
	posting TEXT NOT NULL,
	interest_day INTEGER NOT NULL,
	paid_every TEXT NOT NULL,
	compounding TEXT NOT NULL,
	loan_method TEXT,
	category_id TEXT,
	accrue_from INTEGER NOT NULL,
	periods_from INTEGER NOT NULL,
	unpaid_at_start INTEGER,
	unpaid_asked_on INTEGER,
	rate_check_months INTEGER,
	rate_confirmed_on INTEGER,
	remind_on INTEGER,
	known_balance INTEGER,
	known_balance_on INTEGER,
	earlier_balance INTEGER,
	earlier_balance_on INTEGER,
	left_unpaid INTEGER,
	left_unpaid_on INTEGER,
	last_paid_on INTEGER,
	first_due_on INTEGER,
	interest_included_through INTEGER,
	set_up_paid_on INTEGER
);

-- rate_e8 is the yearly rate times 100,000,000. effective_from 0 is from the beginning.
CREATE TABLE IF NOT EXISTS veritas_account_rate (
	account_id TEXT NOT NULL,
	effective_from INTEGER NOT NULL,
	rate_e8 INTEGER NOT NULL,
	basis TEXT NOT NULL,
	waives_unpaid INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (account_id, effective_from)
);

-- The days a loan's interest is added to its balance (INT-4.1a), both ends included.
CREATE TABLE IF NOT EXISTS veritas_interest_span (
	account_id TEXT NOT NULL,
	starts INTEGER NOT NULL,
	until INTEGER,
	capitalizes_on INTEGER,
	reason TEXT NOT NULL,
	asked_paying INTEGER NOT NULL DEFAULT 0,
	PRIMARY KEY (account_id, starts)
);

-- INT-6.3: what became of each period's interest. computed is Veritas's own figure,
-- NULL when the person entered or kept theirs. holds_from and holds_through are the
-- first and last day a loan's figure holds. took_unpaid is how much of what the
-- person typed as unpaid went into it, NULL when nothing did.
CREATE TABLE IF NOT EXISTS veritas_interest_period (
	account_id TEXT NOT NULL,
	period_end INTEGER NOT NULL,
	period_start INTEGER NOT NULL,
	status TEXT NOT NULL,
	transaction_id TEXT,
	computed INTEGER,
	holds_from INTEGER,
	holds_through INTEGER,
	took_unpaid INTEGER,
	PRIMARY KEY (account_id, period_end)
);

-- docs/finance/interest.md INT-11.1: all the interest a person says was unpaid
-- on a loan just after a day. status is 'booked', 'rejected' or 'held'.
-- transaction_id is its entry, NULL while computed is 0. computed is Veritas's
-- own amount for the entry, NULL once the amount is the person's.
CREATE TABLE IF NOT EXISTS veritas_unpaid_figure (
	id TEXT PRIMARY KEY,
	account_id TEXT NOT NULL,
	never_paid INTEGER NOT NULL,
	day INTEGER NOT NULL,
	figure INTEGER NOT NULL,
	status TEXT NOT NULL,
	computed INTEGER,
	transaction_id TEXT
);

-- docs/finance/wallet.md WAL-5.1: the Wallet's cards. A card's number and PIN
-- are never here, not even encrypted (WAL-6.3).
CREATE TABLE IF NOT EXISTS veritas_card (
	id TEXT PRIMARY KEY,
	kind TEXT NOT NULL CHECK (kind IN ('gift', 'transit', 'credit', 'debit')),
	account_id TEXT CHECK (account_id IS NOT NULL OR kind = 'transit'),
	name TEXT,
	design TEXT NOT NULL,
	colorway INTEGER NOT NULL DEFAULT 0 CHECK (colorway >= 0),
	picture BLOB,
	expiry TEXT,
	sort_order REAL NOT NULL DEFAULT 0,
	category_id TEXT,
	follows_purchases INTEGER NOT NULL DEFAULT 1 CHECK (follows_purchases IN (0, 1)),
	last_four TEXT CHECK (last_four IS NULL OR (kind IN ('credit', 'debit') AND last_four GLOB '[0-9][0-9][0-9][0-9]')),
	name_on_card TEXT CHECK (name_on_card IS NULL OR kind IN ('credit', 'debit')),
	put_away_on INTEGER
);

-- GC-2.6: the budget that moved with one card row, 0 included, so an edit can
-- take back exactly that. A NULL other_category_id is To Budget. owed is the
-- part of money arriving that only brought the card back up to 0.
CREATE TABLE IF NOT EXISTS veritas_card_move (
	transaction_id TEXT PRIMARY KEY,
	account_id TEXT NOT NULL,
	other_account_id TEXT,
	category_id TEXT NOT NULL,
	other_category_id TEXT,
	month TEXT NOT NULL,
	amount INTEGER NOT NULL,
	owed INTEGER NOT NULL DEFAULT 0
);
