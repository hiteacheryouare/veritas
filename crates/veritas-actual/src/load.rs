use std::collections::BTreeMap;

use rusqlite::types::ValueRef;
use rusqlite::{Connection, OptionalExtension, Row};
use veritas_domain::SettingKey;
use veritas_domain::{
	Account, AccountGroup, AccountGroupId, AccountId, AccountIdentity, AccountKind, AccountMeta,
	AiProposal, AiProposalDecision, BudgetCell, BudgetData, BudgetType, Cadence, Category,
	CategoryEmoji, CategoryGroup, CategoryGroupId, CategoryId, CategoryKind, CategoryMeta,
	CategoryTemplates, CivilDate, ConditionsOp, CoreError, CustomReportId, CustomReportRow,
	DashboardPage, DashboardPageId, Filing, FormatPrefs, Goal, GoalId, GoalStatus, ImportSource,
	IncomeDelta, LoanPart, LoanPaymentPart, LoanPaymentPartId, MigrationApplied, Money, Payee,
	PayeeId, ProposalChangeKey, ProposalDecision, ProposalId, ProposalSource, Rule, RuleId,
	RuleStage, Scenario, ScenarioChange, ScenarioEvent, ScenarioEventId, ScenarioId, Schedule,
	ScheduleId, ScheduleJsonPaths, ScheduleMeta, SplitRole, Tag, TagId, Transaction, TransactionId,
	TransactionMeta, Widget, WidgetId, WidgetOverride, YearMonth,
};
use veritas_domain::{
	AccountInterest, AccountRate, HeldDays, InterestColumns, InterestPeriod, InterestSpan,
	PeriodStatus, RateBasis, SpanReason, UnpaidFigure, UnpaidFigureId,
};
use veritas_domain::{
	AssetValuation, BillOccurrence, BillPayment, ValuationCadence, ValuationId, ValuationSource,
};
use veritas_domain::{Card, CardExpiry, CardId, CardKind, CardMove, clean_card_picture};
use veritas_domain::{ReportCard, ReportCardId, ReportCardKind};

use crate::cells::{
	Cell, date, date_from_int, db_month, flag, integer, is_zero, json_text, money, required_text,
	sort_order, text, text_month, tombstone, transaction_tombstone,
};
use crate::connection::storage;

/// A row Veritas couldn't represent. It stays in the file untouched; the
/// invariant audit reports it. Carries no amounts, names or notes.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SkippedRow {
	pub table: &'static str,
	pub id: Option<String>,
	pub reason: &'static str,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct LoadReport {
	pub skipped: Vec<SkippedRow>,
	/// Whether the file has `veritas_asset_valuation`. Without it, value
	/// updates are recovered from their rows on import (VAL-11.3).
	pub valuation_table: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub struct Loaded {
	pub data: BudgetData,
	pub report: LoadReport,
}

pub(crate) const DUPLICATE_BUDGET_CELL: &str =
	"a later row for the same month and category replaces it";

/// Budget rows are matched by (month, category), never by id, because Actual
/// wrote two id formats over the years. When a corrupt file repeats a pair,
/// the last row counts, as in Actual's sheet. The loader and the writer both
/// pick with this ordering, so an edit lands in the row that is read back.
pub(crate) const BUDGET_CELL_PICK: &str = "rowid DESC";

/// Of several `schedules_next_date` rows for one schedule, the first live one
/// counts. Shared by the loader and the writer, like [`BUDGET_CELL_PICK`].
pub(crate) const NEXT_DATE_PICK: &str = "CASE WHEN tombstone = 0 THEN 0 ELSE 1 END, rowid";

fn at<'r>(row: &'r Row<'_>, index: usize) -> Cell<ValueRef<'r>> {
	row.get_ref(index).map_err(|_| "a column is missing")
}

fn blob(value: ValueRef<'_>) -> Cell<Option<Vec<u8>>> {
	match value {
		ValueRef::Null => Ok(None),
		ValueRef::Blob(bytes) => Ok(Some(bytes.to_vec())),
		_ => Err("an image column holds text or a number"),
	}
}

fn each_row(
	conn: &Connection,
	table: &'static str,
	sql: &str,
	skipped: &mut Vec<SkippedRow>,
	mut read: impl FnMut(&Row<'_>) -> Cell<()>,
) -> Result<(), CoreError> {
	let mut statement = conn.prepare(sql).map_err(storage)?;
	let mut rows = statement.query([]).map_err(storage)?;
	while let Some(row) = rows.next().map_err(storage)? {
		if let Err(reason) = read(row) {
			let id = match row.get_ref(0) {
				Ok(ValueRef::Text(bytes)) => Some(String::from_utf8_lossy(bytes).into_owned()),
				_ => None,
			};
			skipped.push(SkippedRow { table, id, reason });
		}
	}
	Ok(())
}

pub(crate) fn table_exists(conn: &Connection, table: &str) -> Result<bool, CoreError> {
	conn.query_row(
		"SELECT EXISTS (SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?1)",
		[table],
		|row| row.get(0),
	)
	.map_err(storage)
}

/// Actual treats a file as tracking only when `budgetType` is exactly
/// `'tracking'`; a missing row or any other value is envelope.
pub(crate) fn budget_type(conn: &Connection) -> Result<BudgetType, CoreError> {
	if !table_exists(conn, "preferences")? {
		return Ok(BudgetType::Envelope);
	}
	let value: Option<Option<String>> = conn
		.query_row(
			"SELECT CAST(value AS TEXT) FROM preferences WHERE id = 'budgetType'",
			[],
			|row| row.get(0),
		)
		.optional()
		.map_err(storage)?;
	Ok(match value.flatten().as_deref() {
		Some("tracking") => BudgetType::Tracking,
		_ => BudgetType::Envelope,
	})
}

/// The column, or `NULL` when a table from an earlier build lacks it. A
/// read-only open can't add the column, so it reads the default instead.
pub(crate) fn column_or_null(
	conn: &Connection,
	table: &str,
	column: &str,
) -> Result<String, CoreError> {
	let present: bool = conn
		.query_row(
			&format!("SELECT EXISTS (SELECT 1 FROM pragma_table_info('{table}') WHERE name = ?1)"),
			[column],
			|row| row.get(0),
		)
		.map_err(storage)?;
	Ok(if present {
		column.to_owned()
	} else {
		"NULL".to_owned()
	})
}

/// Actual's number-format preferences. `hideFraction` is on only when it is
/// the text `true`, as Actual's useFormat reads it. An empty value is read as
/// not set.
fn format_prefs(conn: &Connection) -> Result<FormatPrefs, CoreError> {
	let mut prefs = FormatPrefs::default();
	if !table_exists(conn, "preferences")? {
		return Ok(prefs);
	}
	let mut statement = conn
		.prepare(
			"SELECT id, CAST(value AS TEXT) FROM preferences \
			 WHERE id IN ('numberFormat', 'hideFraction', 'defaultCurrencyCode', \
			 'currencySymbolPosition', 'currencySpaceBetweenAmountAndSymbol')",
		)
		.map_err(storage)?;
	let mut rows = statement.query([]).map_err(storage)?;
	while let Some(row) = rows.next().map_err(storage)? {
		let id: String = row.get(0).map_err(storage)?;
		let value: Option<String> = row.get(1).map_err(storage)?;
		match id.as_str() {
			"numberFormat" => prefs.number_format = value,
			"hideFraction" => {
				prefs.hide_fraction = value.as_deref() == Some("true");
				prefs.hide_fraction_pref = value;
			}
			"defaultCurrencyCode" => prefs.currency_code = value,
			"currencySymbolPosition" => prefs.symbol_position = value.filter(|v| !v.is_empty()),
			_ => prefs.symbol_space = value.filter(|v| !v.is_empty()),
		}
	}
	Ok(prefs)
}

fn id(row: &Row<'_>, index: usize) -> Cell<String> {
	required_text(at(row, index)?, "the row has no id")
}

/// Every table is read inside one read transaction, so a load sees a single
/// committed state even while another process writes. Called inside a
/// transaction already, it reads within that one.
pub fn load(conn: &Connection) -> Result<Loaded, CoreError> {
	if !conn.is_autocommit() {
		return load_tables(conn);
	}
	conn.execute_batch("BEGIN DEFERRED").map_err(storage)?;
	let loaded = load_tables(conn);
	// A read transaction has nothing to keep, so it ends the same way after a
	// failed read; the read's own error is the one worth reporting.
	let ended = conn.execute_batch("COMMIT").map_err(storage);
	let loaded = loaded?;
	ended?;
	Ok(loaded)
}

fn load_tables(conn: &Connection) -> Result<Loaded, CoreError> {
	let mut data = BudgetData::empty(budget_type(conn)?);
	data.format = format_prefs(conn)?;
	let mut skipped = Vec::new();

	each_row(
		conn,
		"accounts",
		&format!(
			"SELECT id, name, offbudget, closed, account_group_id, sort_order, tombstone, last_reconciled, {} FROM accounts",
			column_or_null(conn, "accounts", "type")?,
		),
		&mut skipped,
		|row| {
			let id = AccountId::new(id(row, 0)?);
			let account = Account {
				id: id.clone(),
				name: text(at(row, 1)?)?.unwrap_or_default(),
				off_budget: flag(at(row, 2)?),
				closed: flag(at(row, 3)?),
				group: text(at(row, 4)?)?.map(AccountGroupId::new),
				sort_order: sort_order(at(row, 5)?)?,
				tombstone: tombstone(at(row, 6)?),
				last_reconciled: match at(row, 7)? {
					ValueRef::Text(bytes) => Some(String::from_utf8_lossy(bytes).into_owned()),
					ValueRef::Integer(ms) => Some(ms.to_string()),
					// The column is TEXT, so SQLite stores numbers as text;
					// a file whose column lost that affinity still loads.
					ValueRef::Real(ms) if ms.fract() == 0.0 && ms.abs() < 9.0e15 => {
						Some(format!("{}", ms as i64))
					}
					ValueRef::Real(ms) => Some(ms.to_string()),
					_ => None,
				},
			};
			if let Some(kind) = text(at(row, 8)?)? {
				data.account_types.insert(id.clone(), kind);
			}
			data.accounts.insert(id, account);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"account_groups",
		"SELECT id, name, sort_order, tombstone FROM account_groups",
		&mut skipped,
		|row| {
			let id = AccountGroupId::new(id(row, 0)?);
			let group = AccountGroup {
				id: id.clone(),
				name: text(at(row, 1)?)?.unwrap_or_default(),
				sort_order: sort_order(at(row, 2)?)?,
				tombstone: tombstone(at(row, 3)?),
			};
			data.account_groups.insert(id, group);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"category_groups",
		"SELECT id, name, is_income, hidden, sort_order, tombstone FROM category_groups",
		&mut skipped,
		|row| {
			let id = CategoryGroupId::new(id(row, 0)?);
			let group = CategoryGroup {
				id: id.clone(),
				name: text(at(row, 1)?)?.unwrap_or_default(),
				is_income: flag(at(row, 2)?),
				hidden: flag(at(row, 3)?),
				sort_order: sort_order(at(row, 4)?)?,
				tombstone: tombstone(at(row, 5)?),
			};
			data.category_groups.insert(id, group);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"categories",
		&format!(
			"SELECT id, name, cat_group, is_income, hidden, sort_order, tombstone, {}, {} FROM categories",
			column_or_null(conn, "categories", "goal_def")?,
			column_or_null(conn, "categories", "template_settings")?,
		),
		&mut skipped,
		|row| {
			let id = CategoryId::new(id(row, 0)?);
			let category = Category {
				id: id.clone(),
				name: text(at(row, 1)?)?.unwrap_or_default(),
				group: CategoryGroupId::new(required_text(
					at(row, 2)?,
					"the category has no group",
				)?),
				is_income: flag(at(row, 3)?),
				hidden: flag(at(row, 4)?),
				sort_order: sort_order(at(row, 5)?)?,
				tombstone: tombstone(at(row, 6)?),
			};
			let templates = CategoryTemplates {
				goal_def: text(at(row, 7)?)?,
				template_settings: text(at(row, 8)?)?,
			};
			if templates.goal_def.is_some() {
				data.category_templates.insert(id.clone(), templates);
			}
			data.categories.insert(id, category);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"payees",
		"SELECT id, name, transfer_acct, favorite, learn_categories, tombstone FROM payees",
		&mut skipped,
		|row| {
			let id = PayeeId::new(id(row, 0)?);
			let payee = Payee {
				id: id.clone(),
				name: text(at(row, 1)?)?.unwrap_or_default(),
				transfer_account: text(at(row, 2)?)?.map(AccountId::new),
				favorite: flag(at(row, 3)?),
				learn_categories: flag(at(row, 4)?),
				tombstone: tombstone(at(row, 5)?),
			};
			data.payees.insert(id, payee);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"transactions",
		"SELECT id, acct, date, amount, description, category, notes, cleared, reconciled, \
		 isParent, isChild, parent_id, transferred_id, schedule, starting_balance_flag, \
		 sort_order, tombstone, imported_description, \
		 CASE WHEN isChild = 1 THEN (SELECT p.tombstone IS NULL FROM transactions p \
		 WHERE p.id = t.parent_id) END, error FROM transactions t",
		&mut skipped,
		|row| {
			let transaction = transaction(row)?;
			data.transactions
				.insert(transaction.id.clone(), transaction);
			Ok(())
		},
	)?;

	let budget_table = match data.budget_type {
		BudgetType::Envelope => "zero_budgets",
		BudgetType::Tracking => "reflect_budgets",
	};
	each_row(
		conn,
		budget_table,
		&format!(
			"SELECT id, month, category, amount, carryover, goal, long_goal, \
			 row_number() OVER (PARTITION BY month, category ORDER BY {BUDGET_CELL_PICK}) \
			 FROM {budget_table} ORDER BY rowid"
		),
		&mut skipped,
		|row| {
			let cell = BudgetCell {
				month: db_month(at(row, 1)?)?.ok_or("the budget row has no month")?,
				category: CategoryId::new(required_text(
					at(row, 2)?,
					"the budget row has no category",
				)?),
				budgeted: money(at(row, 3)?)?.unwrap_or(Money::ZERO),
				carryover: flag(at(row, 4)?),
				goal: money(at(row, 5)?)?,
				long_goal: flag(at(row, 6)?),
			};
			if integer(at(row, 7)?)? != Some(1) {
				return Err(DUPLICATE_BUDGET_CELL);
			}
			data.budget_cells
				.insert((cell.month, cell.category.clone()), cell);
			Ok(())
		},
	)?;

	// Holds are an envelope feature; Actual doesn't read them for tracking
	// budgets.
	if data.budget_type == BudgetType::Envelope {
		each_row(
			conn,
			"zero_budget_months",
			"SELECT id, buffered FROM zero_budget_months",
			&mut skipped,
			|row| {
				let month = text_month(at(row, 0)?)?.ok_or("the row has no id")?;
				let held = money(at(row, 1)?)?;
				data.holds.insert(month, held);
				Ok(())
			},
		)?;
	}

	each_row(
		conn,
		"rules",
		"SELECT id, stage, conditions_op, conditions, actions, tombstone FROM rules",
		&mut skipped,
		|row| {
			let id = RuleId::new(id(row, 0)?);
			let rule = Rule {
				id: id.clone(),
				stage: match text(at(row, 1)?)?.as_deref() {
					// Actual's loadRules still reads two retired stage names as pre.
					Some("pre" | "cleanup" | "modify") => RuleStage::Pre,
					Some("post") => RuleStage::Post,
					_ => RuleStage::Default,
				},
				conditions_op: match text(at(row, 2)?)?.as_deref() {
					Some("or") => ConditionsOp::Or,
					_ => ConditionsOp::And,
				},
				conditions_json: required_text(at(row, 3)?, "the rule has no conditions")?,
				actions_json: required_text(at(row, 4)?, "the rule has no actions")?,
				tombstone: tombstone(at(row, 5)?),
			};
			data.rules.insert(id, rule);
			Ok(())
		},
	)?;

	let next_dates = next_dates(conn, &mut skipped)?;
	each_row(
		conn,
		"schedules",
		"SELECT id, name, rule, posts_transaction, completed, tombstone FROM schedules",
		&mut skipped,
		|row| {
			let id = ScheduleId::new(id(row, 0)?);
			let schedule = Schedule {
				next_date: next_dates.get(&id).copied().flatten(),
				id: id.clone(),
				name: text(at(row, 1)?)?,
				rule: RuleId::new(required_text(at(row, 2)?, "the schedule has no rule")?),
				posts_transaction: flag(at(row, 3)?),
				completed: flag(at(row, 4)?),
				tombstone: tombstone(at(row, 5)?),
			};
			data.schedules.insert(id, schedule);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"schedules_json_paths",
		"SELECT schedule_id, payee, account, amount, date FROM schedules_json_paths",
		&mut skipped,
		|row| {
			let schedule =
				ScheduleId::new(required_text(at(row, 0)?, "the row names no schedule")?);
			let paths = ScheduleJsonPaths {
				payee: text(at(row, 1)?)?,
				account: text(at(row, 2)?)?,
				amount: text(at(row, 3)?)?,
				date: text(at(row, 4)?)?,
			};
			data.schedule_json_paths.insert(schedule, paths);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"tags",
		"SELECT id, tag, color, description, hidden, tombstone FROM tags",
		&mut skipped,
		|row| {
			let id = TagId::new(id(row, 0)?);
			let tag = Tag {
				id: id.clone(),
				name: required_text(at(row, 1)?, "the tag has no text")?,
				color: text(at(row, 2)?)?,
				description: text(at(row, 3)?)?,
				hidden: flag(at(row, 4)?),
				tombstone: tombstone(at(row, 5)?),
			};
			data.tags.insert(id, tag);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"notes",
		"SELECT id, note FROM notes",
		&mut skipped,
		|row| {
			let id = id(row, 0)?;
			data.notes.insert(id, text(at(row, 1)?)?);
			Ok(())
		},
	)?;

	each_row(
		conn,
		"category_mapping",
		"SELECT id, transferId FROM category_mapping",
		&mut skipped,
		|row| {
			let from = CategoryId::new(id(row, 0)?);
			let to = required_text(at(row, 1)?, "the mapping has no target")?;
			data.category_mapping.insert(from, CategoryId::new(to));
			Ok(())
		},
	)?;

	each_row(
		conn,
		"payee_mapping",
		"SELECT id, targetId FROM payee_mapping",
		&mut skipped,
		|row| {
			let from = PayeeId::new(id(row, 0)?);
			let to = required_text(at(row, 1)?, "the mapping has no target")?;
			data.payee_mapping.insert(from, PayeeId::new(to));
			Ok(())
		},
	)?;

	load_reports(conn, &mut data, &mut skipped)?;
	let valuation_table = load_veritas_tables(conn, &mut data, &mut skipped)?;

	Ok(Loaded {
		data,
		report: LoadReport {
			skipped,
			valuation_table,
		},
	})
}

fn transaction(row: &Row<'_>) -> Cell<Transaction> {
	let id = TransactionId::new(id(row, 0)?);
	let is_parent = flag(at(row, 9)?);
	// Actual's views keep a row only when isChild = 0, or when it is 1 and
	// its parent is alive, so any other value never reaches a total.
	let is_child = match at(row, 10)? {
		ValueRef::Null => return Err("the split-child flag is NULL"),
		value if flag(value) => true,
		value if is_zero(value) => false,
		_ => return Err("the split-child flag isn't 0 or 1"),
	};
	let split = match (is_parent, is_child) {
		(true, true) => return Err("the row is marked both split parent and split child"),
		// Actual's alive view keeps a child only when t2.tombstone = 0, so a
		// NULL parent tombstone, which IFNULL keeps alive, still drops it.
		(_, true) if flag(at(row, 18)?) => {
			return Err("the split parent's tombstone is NULL, which drops this child in Actual");
		}
		(_, true) => SplitRole::Child {
			parent: TransactionId::new(required_text(
				at(row, 11)?,
				"the split child has no parent",
			)?),
		},
		(true, false) => SplitRole::Parent,
		(false, false) => SplitRole::None,
	};
	Ok(Transaction {
		id,
		account: AccountId::new(required_text(
			at(row, 1)?,
			"the transaction has no account",
		)?),
		date: date(at(row, 2)?)?.ok_or("the transaction has no date")?,
		amount: money(at(row, 3)?)?.unwrap_or(Money::ZERO),
		payee: text(at(row, 4)?)?.map(PayeeId::new),
		imported_payee: text(at(row, 17)?)?,
		// Actual always reads a split parent's category as NULL.
		category: if is_parent {
			None
		} else {
			text(at(row, 5)?)?.map(CategoryId::new)
		},
		notes: text(at(row, 6)?)?,
		cleared: flag(at(row, 7)?),
		reconciled: flag(at(row, 8)?),
		split,
		transfer: text(at(row, 12)?)?.map(TransactionId::new),
		schedule: text(at(row, 13)?)?.map(ScheduleId::new),
		starting_balance: flag(at(row, 14)?),
		sort_order: sort_order(at(row, 15)?)?,
		tombstone: transaction_tombstone(at(row, 16)?),
		split_error: json_text(at(row, 19)?),
	})
}

/// `v_schedules.next_date`: the local date when both timestamps are set and
/// equal, otherwise the base date.
fn next_dates(
	conn: &Connection,
	skipped: &mut Vec<SkippedRow>,
) -> Result<BTreeMap<ScheduleId, Option<CivilDate>>, CoreError> {
	let mut dates = BTreeMap::new();
	each_row(
		conn,
		"schedules_next_date",
		&format!(
			"SELECT id, schedule_id, local_next_date, local_next_date_ts, base_next_date, \
			 base_next_date_ts FROM (SELECT *, row_number() OVER \
			 (PARTITION BY schedule_id ORDER BY {NEXT_DATE_PICK}) AS pick FROM schedules_next_date) \
			 WHERE pick = 1"
		),
		skipped,
		|row| {
			let schedule =
				ScheduleId::new(required_text(at(row, 1)?, "the row names no schedule")?);
			let local_ts = integer(at(row, 3)?)?;
			let base_ts = integer(at(row, 5)?)?;
			let chosen = if local_ts.is_some() && local_ts == base_ts {
				at(row, 2)?
			} else {
				at(row, 4)?
			};
			dates.insert(schedule, integer(chosen)?.map(date_from_int).transpose()?);
			Ok(())
		},
	)?;
	Ok(dates)
}

fn load_reports(
	conn: &Connection,
	data: &mut BudgetData,
	skipped: &mut Vec<SkippedRow>,
) -> Result<(), CoreError> {
	each_row(
		conn,
		"custom_reports",
		"SELECT id, name, start_date, end_date, date_static, date_range, mode, group_by, \
		 balance_type, show_empty, show_offbudget, show_hidden, show_uncategorized, \
		 selected_categories, graph_type, conditions, conditions_op, metadata, interval, \
		 color_scheme, tombstone, include_current, sort_by, trim_intervals, show_trend_lines \
		 FROM custom_reports",
		skipped,
		|row| {
			let t = |index| text(at(row, index)?);
			let n = |index| integer(at(row, index)?);
			let id = CustomReportId::new(id(row, 0)?);
			let report = CustomReportRow {
				id: id.clone(),
				name: t(1)?,
				start_date: t(2)?,
				end_date: t(3)?,
				date_static: n(4)?,
				date_range: t(5)?,
				mode: t(6)?,
				group_by: t(7)?,
				balance_type: t(8)?,
				show_empty: n(9)?,
				show_offbudget: n(10)?,
				show_hidden: n(11)?,
				show_uncategorized: n(12)?,
				selected_categories: t(13)?,
				graph_type: t(14)?,
				conditions: t(15)?,
				conditions_op: t(16)?,
				metadata: t(17)?,
				interval: t(18)?,
				color_scheme: t(19)?,
				tombstone: tombstone(at(row, 20)?),
				include_current: n(21)?,
				sort_by: t(22)?,
				trim_intervals: n(23)?,
				show_trend_lines: n(24)?,
			};
			data.custom_reports.insert(id, report);
			Ok(())
		},
	)?;
	each_row(
		conn,
		"dashboard_pages",
		"SELECT id, name, tombstone, sort_order FROM dashboard_pages",
		skipped,
		|row| {
			let id = DashboardPageId::new(id(row, 0)?);
			let page = DashboardPage {
				id: id.clone(),
				name: text(at(row, 1)?)?,
				tombstone: tombstone(at(row, 2)?),
				sort_order: sort_order(at(row, 3)?)?,
			};
			data.dashboard_pages.insert(id, page);
			Ok(())
		},
	)?;
	each_row(
		conn,
		"dashboard",
		"SELECT id, type, width, height, x, y, meta, tombstone, dashboard_page_id FROM dashboard",
		skipped,
		|row| {
			let id = WidgetId::new(id(row, 0)?);
			let widget = Widget {
				id: id.clone(),
				kind: text(at(row, 1)?)?,
				width: integer(at(row, 2)?)?,
				height: integer(at(row, 3)?)?,
				x: integer(at(row, 4)?)?,
				y: integer(at(row, 5)?)?,
				meta: text(at(row, 6)?)?,
				tombstone: tombstone(at(row, 7)?),
				page: text(at(row, 8)?)?.map(DashboardPageId::new),
			};
			data.widgets.insert(id, widget);
			Ok(())
		},
	)?;
	Ok(())
}

fn category_kind(text: &str) -> Cell<CategoryKind> {
	match text {
		"income" => Ok(CategoryKind::Income),
		"expense" => Ok(CategoryKind::Expense),
		"debt_principal" => Ok(CategoryKind::DebtPrincipal),
		"savings" => Ok(CategoryKind::Savings),
		_ => Err("unknown category kind"),
	}
}

fn read_interest(
	conn: &Connection,
	data: &mut BudgetData,
	skipped: &mut Vec<SkippedRow>,
) -> Result<(), CoreError> {
	if table_exists(conn, "veritas_account_interest")? {
		let set_up_paid = column_or_null(conn, "veritas_account_interest", "set_up_paid_on")?;
		each_row(
			conn,
			"veritas_account_interest",
			&format!(
				"SELECT account_id, active, posting, interest_day, paid_every, compounding, loan_method, category_id, \
			 accrue_from, periods_from, unpaid_at_start, unpaid_asked_on, rate_check_months, rate_confirmed_on, \
			 remind_on, known_balance, known_balance_on, earlier_balance, earlier_balance_on, \
			 left_unpaid, left_unpaid_on, last_paid_on, first_due_on, \
			 interest_included_through, {set_up_paid} \
			 FROM veritas_account_interest"
			),
			skipped,
			|row| {
				let small = |column| -> Cell<Option<u8>> {
					integer(at(row, column)?)?
						.map(|n| u8::try_from(n).map_err(|_| "a small number is out of range"))
						.transpose()
				};
				let balance = |column| -> Cell<Option<(CivilDate, Money)>> {
					Ok(date(at(row, column + 1)?)?.zip(money(at(row, column)?)?))
				};
				let settings = AccountInterest {
					account: AccountId::new(id(row, 0)?),
					active: flag(at(row, 1)?),
					kind: InterestColumns {
						posting: &id(row, 2)?,
						paid_every: &id(row, 4)?,
						compounding: &id(row, 5)?,
						loan_method: text(at(row, 6)?)?.as_deref(),
						category: text(at(row, 7)?)?.as_deref(),
					}
					.kind()?,
					interest_day: small(3)?.ok_or("an interest day is missing")?,
					accrue_from: date(at(row, 8)?)?.ok_or("a date is missing")?,
					periods_from: date(at(row, 9)?)?.ok_or("a date is missing")?,
					unpaid_at_start: money(at(row, 10)?)?,
					unpaid_asked_on: date(at(row, 11)?)?,
					rate_check_months: small(12)?,
					rate_confirmed_on: date(at(row, 13)?)?,
					remind_on: date(at(row, 14)?)?,
					known_balance: balance(15)?,
					earlier_balance: balance(17)?,
					last_paid: date(at(row, 21)?)?,
					first_due: date(at(row, 22)?)?,
					included_through: date(at(row, 23)?)?,
					set_up_paid: date(at(row, 24)?)?,
					left_unpaid: balance(19)?,
				};
				if let Some(problem) = settings.problem() {
					return Err(problem);
				}
				data.account_interest
					.insert(settings.account.clone(), settings);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_account_rate")? {
		each_row(
			conn,
			"veritas_account_rate",
			"SELECT account_id, effective_from, rate_e8, basis, waives_unpaid FROM veritas_account_rate",
			skipped,
			|row| {
				let from = integer(at(row, 1)?)?.ok_or("a date is missing")?;
				let account = AccountId::new(id(row, 0)?);
				let most = data.max_rate_of(&account);
				let rate = AccountRate {
					account,
					from: (from != 0).then(|| date_from_int(from)).transpose()?,
					rate_e8: integer(at(row, 2)?)?
						.filter(|rate| (0..=most).contains(rate))
						.ok_or("a rate is out of range")?,
					basis: RateBasis::from_stored(&id(row, 3)?).ok_or("unknown rate basis")?,
					waives_unpaid: flag(at(row, 4)?),
				};
				data.account_rates
					.insert((rate.account.clone(), rate.from), rate);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_interest_span")? {
		each_row(
			conn,
			"veritas_interest_span",
			"SELECT account_id, starts, until, capitalizes_on, reason, asked_paying FROM veritas_interest_span",
			skipped,
			|row| {
				let span = InterestSpan {
					account: AccountId::new(id(row, 0)?),
					from: date(at(row, 1)?)?.ok_or("a date is missing")?,
					until: date(at(row, 2)?)?,
					capitalizes_on: date(at(row, 3)?)?,
					reason: SpanReason::from_stored(&id(row, 4)?).ok_or("unknown reason")?,
					asked_paying: flag(at(row, 5)?),
				};
				if let Some(problem) = span.problem() {
					return Err(problem);
				}
				data.interest_spans
					.insert((span.account.clone(), span.from), span);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_interest_period")? {
		let holds_from = column_or_null(conn, "veritas_interest_period", "holds_from")?;
		let holds_through = column_or_null(conn, "veritas_interest_period", "holds_through")?;
		let took_unpaid = column_or_null(conn, "veritas_interest_period", "took_unpaid")?;
		each_row(
			conn,
			"veritas_interest_period",
			&format!(
				"SELECT account_id, period_end, period_start, status, transaction_id, computed, \
			 {holds_from}, {holds_through}, {took_unpaid} FROM veritas_interest_period"
			),
			skipped,
			|row| {
				let period = InterestPeriod {
					account: AccountId::new(id(row, 0)?),
					end: date(at(row, 1)?)?.ok_or("a date is missing")?,
					start: date(at(row, 2)?)?.ok_or("a date is missing")?,
					status: PeriodStatus::from_stored(&id(row, 3)?).ok_or("unknown status")?,
					transaction: text(at(row, 4)?)?.map(TransactionId::new),
					computed: money(at(row, 5)?)?,
					holds: match (date(at(row, 6)?)?, date(at(row, 7)?)?) {
						(Some(from), Some(through)) => Some(HeldDays { from, through }),
						_ => None,
					},
					took_unpaid: money(at(row, 8)?)?,
				};
				if let Some(problem) = period.problem() {
					return Err(problem);
				}
				data.interest_periods
					.insert((period.account.clone(), period.end), period);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_unpaid_figure")? {
		each_row(
			conn,
			"veritas_unpaid_figure",
			"SELECT id, account_id, never_paid, day, figure, status, computed, transaction_id \
			 FROM veritas_unpaid_figure",
			skipped,
			|row| {
				let figure = UnpaidFigure {
					id: UnpaidFigureId::new(id(row, 0)?),
					account: AccountId::new(id(row, 1)?),
					never_paid: flag(at(row, 2)?),
					day: date(at(row, 3)?)?.ok_or("a date is missing")?,
					figure: money(at(row, 4)?)?.ok_or("an amount is missing")?,
					status: PeriodStatus::from_stored(&id(row, 5)?).ok_or("unknown status")?,
					computed: money(at(row, 6)?)?,
					transaction: text(at(row, 7)?)?.map(TransactionId::new),
				};
				if let Some(problem) = figure.problem() {
					return Err(problem);
				}
				data.unpaid_figures
					.insert((figure.account.clone(), figure.id.clone()), figure);
				Ok(())
			},
		)?;
	}
	Ok(())
}

/// Returns whether the file has `veritas_asset_valuation`.
fn load_veritas_tables(
	conn: &Connection,
	data: &mut BudgetData,
	skipped: &mut Vec<SkippedRow>,
) -> Result<bool, CoreError> {
	if table_exists(conn, "veritas_category_meta")? {
		each_row(
			conn,
			"veritas_category_meta",
			"SELECT category_id, kind, tax_bucket, archived_on FROM veritas_category_meta",
			skipped,
			|row| {
				let category = CategoryId::new(id(row, 0)?);
				let meta = CategoryMeta {
					kind: text(at(row, 1)?)?
						.map(|kind| category_kind(&kind))
						.transpose()?,
					tax_bucket: text(at(row, 2)?)?,
					archived_on: date(at(row, 3)?)?,
				};
				data.category_meta.insert(category, meta);
				Ok(())
			},
		)?;
	}

	let mut old_rates: Vec<(AccountId, Option<i64>)> = Vec::new();
	if table_exists(conn, "veritas_account_meta")? {
		let cadence = column_or_null(conn, "veritas_account_meta", "valuation_cadence")?;
		each_row(
			conn,
			"veritas_account_meta",
			&format!(
				"SELECT account_id, kind, loan_rate_bps, loan_payment, loan_payment_day, lender, label, {cadence} \
				 FROM veritas_account_meta"
			),
			skipped,
			|row| {
				let account = AccountId::new(id(row, 0)?);
				let meta = AccountMeta {
					kind: match text(at(row, 1)?)?.as_deref() {
						None => None,
						Some("asset") => Some(AccountKind::Asset),
						Some("liability") => Some(AccountKind::Liability),
						Some(_) => return Err("unknown account kind"),
					},
					loan_payment: money(at(row, 3)?)?,
					loan_payment_day: integer(at(row, 4)?)?
						.map(|day| {
							u8::try_from(day)
								.ok()
								.filter(|day| (1..=31).contains(day))
								.ok_or("the loan payment day isn't 1 to 31")
						})
						.transpose()?,
					lender: text(at(row, 5)?)?,
					label: text(at(row, 6)?)?,
					valuation_cadence: match text(at(row, 7)?)?.as_deref() {
						None => ValuationCadence::Off,
						Some(stored) => {
							ValuationCadence::from_stored(stored).ok_or("unknown value cadence")?
						}
					},
				};
				if let Some(bps) = integer(at(row, 2)?)? {
					let known = Some(bps).filter(|bps| (0..=10_000).contains(bps));
					old_rates.push((account.clone(), known));
				}
				data.account_meta.insert(account, meta);
				Ok(())
			},
		)?;
	}
	read_interest(conn, data, skipped)?;
	for (account, bps) in old_rates {
		let has_rates = data.rates_of(&account).next().is_some();
		if let Some(meta) = data.account_meta.get_mut(&account) {
			meta.kind.get_or_insert(AccountKind::Liability);
		}
		if let Some(bps) = bps.filter(|_| !has_rates) {
			let rate = AccountRate::first(account.clone(), bps * 10_000);
			data.account_rates.insert((account, None), rate);
		}
	}

	let valuation_table = table_exists(conn, "veritas_asset_valuation")?;
	if valuation_table {
		each_row(
			conn,
			"veritas_asset_valuation",
			"SELECT id, account_id, date, value, source, note, needs_review, previous_value, release, created_at \
			 FROM veritas_asset_valuation",
			skipped,
			|row| {
				let valuation = AssetValuation {
					id: ValuationId::new(id(row, 0)?),
					account: AccountId::new(id(row, 1)?),
					date: date(at(row, 2)?)?.ok_or("a date is missing")?,
					value: money(at(row, 3)?)?.ok_or("a value is missing")?,
					source: ValuationSource::from_stored(&required_text(
						at(row, 4)?,
						"a source is missing",
					)?)
					.ok_or("unknown value source")?,
					note: text(at(row, 5)?)?,
					needs_review: flag(at(row, 6)?),
					previous_value: money(at(row, 7)?)?,
					release: integer(at(row, 8)?)?
						.map(u32::try_from)
						.transpose()
						.map_err(|_| "the release isn't a count")?
						.unwrap_or(0),
					created_at: integer(at(row, 9)?)?.ok_or("a creation time is missing")?,
				};
				data.asset_valuations
					.insert(valuation.id.clone(), valuation);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_card")? {
		each_row(
			conn,
			"veritas_card",
			"SELECT id, kind, account_id, name, design, colorway, picture, expiry, sort_order, category_id, \
			 follows_purchases, last_four, name_on_card, put_away_on FROM veritas_card",
			skipped,
			|row| {
				let card = Card {
					id: CardId::new(id(row, 0)?),
					kind: CardKind::from_stored(&required_text(at(row, 1)?, "a kind is missing")?)
						.ok_or("unknown card kind")?,
					account: text(at(row, 2)?)?.map(AccountId::new),
					name: text(at(row, 3)?)?,
					design: required_text(at(row, 4)?, "a design is missing")?,
					colorway: integer(at(row, 5)?)?
						.and_then(|index| u32::try_from(index).ok())
						.unwrap_or(0),
					picture: blob(at(row, 6)?)?.and_then(|bytes| clean_card_picture(&bytes).ok()),
					expiry: text(at(row, 7)?)?
						.as_deref()
						.and_then(CardExpiry::from_stored),
					sort_order: sort_order(at(row, 8)?)?,
					envelope: text(at(row, 9)?)?.map(CategoryId::new),
					follows_purchases: flag(at(row, 10)?),
					last_four: text(at(row, 11)?)?,
					name_on_card: text(at(row, 12)?)?,
					put_away_on: date(at(row, 13)?)?,
				};
				if let Some(problem) = card.problem() {
					return Err(problem);
				}
				data.cards.insert(card.id.clone(), card);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_card_move")? {
		each_row(
			conn,
			"veritas_card_move",
			"SELECT transaction_id, account_id, other_account_id, category_id, other_category_id, month, amount, owed \
			 FROM veritas_card_move",
			skipped,
			|row| {
				let transaction = TransactionId::new(id(row, 0)?);
				data.card_moves.insert(
					transaction.clone(),
					CardMove {
						transaction,
						account: AccountId::new(id(row, 1)?),
						other_account: text(at(row, 2)?)?.map(AccountId::new),
						envelope: CategoryId::new(id(row, 3)?),
						other: text(at(row, 4)?)?.map(CategoryId::new),
						month: text_month(at(row, 5)?)?.ok_or("a month is missing")?,
						amount: money(at(row, 6)?)?.ok_or("an amount is missing")?,
						owed: money(at(row, 7)?)?.unwrap_or(Money::ZERO),
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_account_identity")? {
		each_row(
			conn,
			"veritas_account_identity",
			"SELECT account_id, emoji, logo, image FROM veritas_account_identity",
			skipped,
			|row| {
				let account = AccountId::new(id(row, 0)?);
				let image = blob(at(row, 3)?)?;
				data.account_identities.insert(
					account,
					AccountIdentity {
						emoji: text(at(row, 1)?)?,
						logo: text(at(row, 2)?)?,
						image,
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_import_source")? {
		each_row(
			conn,
			"veritas_import_source",
			"SELECT transaction_id, provider, account_id, external_id, fingerprint, batch_id FROM veritas_import_source",
			skipped,
			|row| {
				let transaction = TransactionId::new(id(row, 0)?);
				data.import_sources.insert(
					transaction,
					ImportSource {
						provider: required_text(at(row, 1)?, "a provider is missing")?,
						account: AccountId::new(id(row, 2)?),
						external_id: text(at(row, 3)?)?,
						fingerprint: text(at(row, 4)?)?,
						batch: required_text(at(row, 5)?, "a batch is missing")?,
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_ai_proposal")? {
		each_row(
			conn,
			"veritas_ai_proposal",
			"SELECT id, source, received_at, text FROM veritas_ai_proposal",
			skipped,
			|row| {
				let proposal = ProposalId::new(id(row, 0)?);
				let source = required_text(at(row, 1)?, "a source is missing")?;
				data.ai_proposals.insert(
					proposal.clone(),
					AiProposal {
						id: proposal,
						source: ProposalSource::from_id(&source).ok_or("a source isn't known")?,
						received_at: integer(at(row, 2)?)?.ok_or("a receive time is missing")?,
						text: required_text(at(row, 3)?, "the proposal text is missing")?,
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_ai_proposal_decision")? {
		each_row(
			conn,
			"veritas_ai_proposal_decision",
			"SELECT proposal_id, change_id, decision FROM veritas_ai_proposal_decision",
			skipped,
			|row| {
				let key = ProposalChangeKey {
					proposal: ProposalId::new(id(row, 0)?),
					change: required_text(at(row, 1)?, "a change id is missing")?,
				};
				let decision = required_text(at(row, 2)?, "a decision is missing")?;
				data.ai_decisions.insert(
					key.clone(),
					AiProposalDecision {
						key,
						decision: ProposalDecision::from_id(&decision)
							.ok_or("a decision isn't known")?,
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_category_emoji")? {
		each_row(
			conn,
			"veritas_category_emoji",
			"SELECT category_id, emoji FROM veritas_category_emoji",
			skipped,
			|row| {
				let category = CategoryId::new(id(row, 0)?);
				data.category_emoji.insert(
					category,
					CategoryEmoji {
						emoji: text(at(row, 1)?)?,
					},
				);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_transaction_meta")? {
		each_row(
			conn,
			"veritas_transaction_meta",
			&format!(
				"SELECT transaction_id, adjustment, {} FROM veritas_transaction_meta",
				column_or_null(conn, "veritas_transaction_meta", "needs_actual")?
			),
			skipped,
			|row| {
				let transaction = TransactionId::new(id(row, 0)?);
				let meta = TransactionMeta {
					adjustment: flag(at(row, 1)?),
					needs_actual: text(at(row, 2)?)?,
				};
				data.transaction_meta.insert(transaction, meta);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_loan_payment_part")? {
		each_row(
			conn,
			"veritas_loan_payment_part",
			&format!(
				"SELECT id, payment, line, part, tombstone, {}, {} FROM veritas_loan_payment_part",
				column_or_null(conn, "veritas_loan_payment_part", "loan_id")?,
				column_or_null(conn, "veritas_loan_payment_part", "computed")?
			),
			skipped,
			|row| {
				let part_text = id(row, 3)?;
				let Some(part) = LoanPart::from_stored(&part_text) else {
					return Ok(());
				};
				let part = LoanPaymentPart {
					id: LoanPaymentPartId::new(id(row, 0)?),
					payment: TransactionId::new(id(row, 1)?),
					line: TransactionId::new(id(row, 2)?),
					part,
					loan: text(at(row, 5)?)?.map(AccountId::new),
					computed: money(at(row, 6)?)?,
					tombstone: flag(at(row, 4)?),
				};
				data.loan_payment_parts.insert(part.id.clone(), part);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_bill_occurrence")? {
		each_row(
			conn,
			"veritas_bill_occurrence",
			"SELECT schedule_id, date, amount, paid_from FROM veritas_bill_occurrence",
			skipped,
			|row| {
				let occurrence = BillOccurrence {
					bill: ScheduleId::new(id(row, 0)?),
					date: date(at(row, 1)?)?.ok_or("a date is missing")?,
					amount: money(at(row, 2)?)?.ok_or("an amount is missing")?,
					paid_from: money(at(row, 3)?)?.ok_or("an amount is missing")?,
				};
				if let Some(problem) = occurrence.problem() {
					return Err(problem);
				}
				data.bill_occurrences
					.insert((occurrence.bill.clone(), occurrence.date), occurrence);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_bill_payment")? {
		each_row(
			conn,
			"veritas_bill_payment",
			&format!(
				"SELECT transaction_id, schedule_id, date, through, {} FROM veritas_bill_payment",
				column_or_null(conn, "veritas_bill_payment", "undivided")?
			),
			skipped,
			|row| {
				let payment = BillPayment {
					transaction: TransactionId::new(id(row, 0)?),
					bill: ScheduleId::new(id(row, 1)?),
					date: date(at(row, 2)?)?.ok_or("a date is missing")?,
					through: date(at(row, 3)?)?,
					undivided: flag(at(row, 4)?),
				};
				data.bill_payments
					.insert(payment.transaction.clone(), payment);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_schedule_meta")? {
		each_row(
			conn,
			"veritas_schedule_meta",
			&format!(
				"SELECT schedule_id, paused, {}, {}, {}, {} FROM veritas_schedule_meta",
				column_or_null(conn, "veritas_schedule_meta", "display_name")?,
				column_or_null(conn, "veritas_schedule_meta", "icon")?,
				column_or_null(conn, "veritas_schedule_meta", "image")?,
				column_or_null(conn, "veritas_schedule_meta", "filed_as")?,
			),
			skipped,
			|row| {
				let schedule = ScheduleId::new(id(row, 0)?);
				let meta = ScheduleMeta {
					paused: flag(at(row, 1)?),
					display_name: text(at(row, 2)?)?,
					icon: text(at(row, 3)?)?,
					image: blob(at(row, 4)?)?,
					filed_as: text(at(row, 5)?)?.as_deref().and_then(Filing::from_stored),
				};
				data.schedule_meta.insert(schedule, meta);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_tax_tag")? {
		each_row(
			conn,
			"veritas_tax_tag",
			"SELECT tag, bucket FROM veritas_tax_tag",
			skipped,
			|row| {
				let tag = required_text(at(row, 0)?, "the row has no tag")?;
				let bucket = required_text(at(row, 1)?, "the tag has no bucket")?;
				data.tax_tags.insert(tag, bucket);
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_meta")? {
		each_row(
			conn,
			"veritas_meta",
			"SELECT key, value FROM veritas_meta",
			skipped,
			|row| {
				let key = required_text(at(row, 0)?, "the row has no key")?;
				if let Some(key) = SettingKey::parse(&key) {
					let value = required_text(at(row, 1)?, "the setting has no value")?;
					data.settings.insert(key, value);
				}
				Ok(())
			},
		)?;
	}

	if table_exists(conn, "veritas_goal")? {
		each_row(
			conn,
			"veritas_goal",
			&format!(
				"SELECT id, category_id, target_cents, target_date, icon, color, status, \
				 reached_month, closed_month, released_to_category_id, released_cents, \
				 {}, {}, {} FROM veritas_goal",
				column_or_null(conn, "veritas_goal", "activity_seen_through")?,
				column_or_null(conn, "veritas_goal", "activity_seen_total")?,
				column_or_null(conn, "veritas_goal", "close_month_dismissed_available")?,
			),
			skipped,
			|row| {
				let id = GoalId::new(id(row, 0)?);
				let goal = Goal {
					id: id.clone(),
					category: CategoryId::new(required_text(
						at(row, 1)?,
						"the goal has no category",
					)?),
					target: money(at(row, 2)?)?.ok_or("the goal has no target")?,
					target_date: date(at(row, 3)?)?,
					icon: text(at(row, 4)?)?,
					color: text(at(row, 5)?)?,
					status: match required_text(at(row, 6)?, "the goal has no status")?.as_str() {
						"active" => GoalStatus::Active,
						"reached" => GoalStatus::Reached,
						"closed" => GoalStatus::Closed,
						_ => return Err("unknown goal status"),
					},
					reached_month: text_month(at(row, 7)?)?,
					closed_month: text_month(at(row, 8)?)?,
					released_to: text(at(row, 9)?)?.map(CategoryId::new),
					released: money(at(row, 10)?)?,
					activity_seen_through: text_month(at(row, 11)?)?,
					activity_seen_total: money(at(row, 12)?)?,
					close_month_dismissed_available: money(at(row, 13)?)?,
				};
				data.goals.insert(id, goal);
				Ok(())
			},
		)?;
	}
	if table_exists(conn, "veritas_widget_override")? {
		each_row(
			conn,
			"veritas_widget_override",
			"SELECT widget_id, native_type, native_meta, fingerprint FROM veritas_widget_override",
			skipped,
			|row| {
				let widget = WidgetId::new(id(row, 0)?);
				let row = WidgetOverride {
					widget: widget.clone(),
					native_type: required_text(at(row, 1)?, "the override has no card type")?,
					native_meta: text(at(row, 2)?)?.unwrap_or_default(),
					fingerprint: required_text(at(row, 3)?, "the override has no fingerprint")?,
				};
				data.widget_overrides.insert(widget, row);
				Ok(())
			},
		)?;
	}
	if table_exists(conn, "veritas_report_card")? {
		each_row(
			conn,
			"veritas_report_card",
			"SELECT id, page_id, kind, x, y, width, height, name, period, removed
			 FROM veritas_report_card",
			skipped,
			|row| {
				let kind = required_text(at(row, 2)?, "the card has no kind")?;
				let card = ReportCard {
					id: ReportCardId::new(id(row, 0)?),
					page: DashboardPageId::new(id(row, 1)?),
					kind: ReportCardKind::from_stored(&kind).ok_or("unknown report card")?,
					x: integer(at(row, 3)?)?.ok_or("the card has no place")?,
					y: integer(at(row, 4)?)?.ok_or("the card has no place")?,
					width: integer(at(row, 5)?)?.ok_or("the card has no size")?,
					height: integer(at(row, 6)?)?.ok_or("the card has no size")?,
					name: text(at(row, 7)?)?,
					period: text(at(row, 8)?)?,
					tombstone: flag(at(row, 9)?),
				};
				data.report_cards.insert(card.id.clone(), card);
				Ok(())
			},
		)?;
	}
	if table_exists(conn, "veritas_statement_packet")? {
		each_row(
			conn,
			"veritas_statement_packet",
			"SELECT year, content FROM veritas_statement_packet",
			skipped,
			|row| {
				let year = integer(at(row, 0)?)?
					.and_then(|year| i32::try_from(year).ok())
					.ok_or("the packet has no year")?;
				let content = required_text(at(row, 1)?, "the packet is empty")?;
				data.statement_packets.insert(year, content);
				Ok(())
			},
		)?;
	}
	if table_exists(conn, "veritas_pin")? {
		each_row(
			conn,
			"veritas_pin",
			"SELECT pin, position FROM veritas_pin",
			skipped,
			|row| {
				let position = integer(at(row, 1)?)?.ok_or("the pin has no place")?;
				data.pins.insert(id(row, 0)?, position);
				Ok(())
			},
		)?;
	}
	if table_exists(conn, "veritas_migration_applied")? {
		each_row(
			conn,
			"veritas_migration_applied",
			"SELECT item_key, prior FROM veritas_migration_applied",
			skipped,
			|row| {
				let key = required_text(at(row, 0)?, "the row has no item key")?;
				let row = MigrationApplied {
					key: key.clone(),
					prior: text(at(row, 1)?)?.unwrap_or_else(|| "null".to_owned()),
				};
				data.migration_applied.insert(key, row);
				Ok(())
			},
		)?;
	}
	load_scenarios(conn, data, skipped)?;
	Ok(valuation_table)
}

/// D50: scenarios and their events. An event row that doesn't describe one
/// change, or names a scenario that doesn't exist, is skipped and reported.
fn load_scenarios(
	conn: &Connection,
	data: &mut BudgetData,
	skipped: &mut Vec<SkippedRow>,
) -> Result<(), CoreError> {
	if !table_exists(conn, "veritas_scenario")? {
		return Ok(());
	}
	each_row(
		conn,
		"veritas_scenario",
		"SELECT id, name, sort_order, created_at FROM veritas_scenario",
		skipped,
		|row| {
			let id = ScenarioId::new(id(row, 0)?);
			let scenario = Scenario {
				id: id.clone(),
				name: required_text(at(row, 1)?, "the scenario has no name")?,
				sort_order: sort_order(at(row, 2)?)?,
				created_at: integer(at(row, 3)?)?.ok_or("the scenario has no created_at")?,
				events: Vec::new(),
			};
			data.scenarios.insert(id, scenario);
			Ok(())
		},
	)?;
	if !table_exists(conn, "veritas_scenario_event")? {
		return Ok(());
	}
	each_row(
		conn,
		"veritas_scenario_event",
		"SELECT id, scenario_id, kind, account_id, category_id, goal_id, amount, percent_bp, \
		 on_date, start_month, end_month, every_months, every_weeks \
		 FROM veritas_scenario_event ORDER BY id",
		skipped,
		|row| {
			let event = ScenarioEventId::new(id(row, 0)?);
			let scenario =
				ScenarioId::new(required_text(at(row, 1)?, "the event has no scenario")?);
			let change = scenario_change(row)?;
			let found = data
				.scenarios
				.get_mut(&scenario)
				.ok_or("the event's scenario doesn't exist")?;
			found.events.push(ScenarioEvent { id: event, change });
			Ok(())
		},
	)
}

fn scenario_change(row: &Row<'_>) -> Cell<ScenarioChange> {
	let account = text(at(row, 3)?)?.map(AccountId::new);
	let category = text(at(row, 4)?)?.map(CategoryId::new);
	let goal = text(at(row, 5)?)?.map(GoalId::new);
	let amount = money(at(row, 6)?)?;
	let percent_bp = integer(at(row, 7)?)?;
	let on_date = date(at(row, 8)?)?;
	let start_month =
		YearMonth::parse(&required_text(at(row, 9)?, "the event has no start month")?)
			.map_err(|_| "a month isn't YYYY-MM")?;
	let end_month = text_month(at(row, 10)?)?;
	let every = |value: Option<i64>| -> Cell<Option<u32>> {
		value
			.map(|n| {
				u32::try_from(n)
					.ok()
					.filter(|n| *n > 0)
					.ok_or("a cadence isn't a positive count")
			})
			.transpose()
	};
	let (every_months, every_weeks) = (
		every(integer(at(row, 11)?)?)?,
		every(integer(at(row, 12)?)?)?,
	);
	let kind = required_text(at(row, 2)?, "the event has no kind")?;
	Ok(match kind.as_str() {
		"one_time" => ScenarioChange::OneTime {
			date: on_date.ok_or("a one-time event has no date")?,
			account: account.ok_or("a one-time event has no account")?,
			category,
			amount: amount.ok_or("a one-time event has no amount")?,
		},
		"recurring" => ScenarioChange::Recurring {
			start: on_date.ok_or("a recurring event has no start date")?,
			end_month,
			cadence: match (every_months, every_weeks) {
				(Some(n), None) => Cadence::EveryMonths(n),
				(None, Some(n)) => Cadence::EveryWeeks(n),
				_ => return Err("a recurring event needs exactly one cadence"),
			},
			account: account.ok_or("a recurring event has no account")?,
			category,
			amount: amount.ok_or("a recurring event has no amount")?,
		},
		"category_percent" => ScenarioChange::CategoryPercent {
			category: category.ok_or("a percent change has no category")?,
			percent_bp: percent_bp.ok_or("a percent change has no percent")?,
			start_month,
			end_month,
		},
		"income_change" => ScenarioChange::IncomeChange {
			account: account.ok_or("an income change has no account")?,
			category,
			change: match (amount, percent_bp) {
				(Some(amount), None) => IncomeDelta::Amount(amount),
				(None, Some(bp)) => IncomeDelta::Percent(bp),
				_ => return Err("an income change needs an amount or a percent"),
			},
			start_month,
			end_month,
		},
		"goal_contribution" => ScenarioChange::GoalContribution {
			goal: goal.ok_or("a goal contribution has no goal")?,
			amount: amount.ok_or("a goal contribution has no amount")?,
			start_month,
			end_month,
		},
		_ => return Err("unknown scenario event kind"),
	})
}
