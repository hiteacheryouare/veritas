//! Every native table's encoding, written and read side by side. Each table
//! holds one `BudgetData` map, keyed as the map is keyed.

use std::collections::BTreeMap;

use rusqlite::types::FromSql;
use rusqlite::{Connection, Row, ToSql, params};
use veritas_domain::{
	Account, AccountGroup, AccountGroupId, AccountId, AccountIdentity, AccountInterest,
	AccountMeta, AccountRate, AiProposal, AiProposalDecision, AssetValuation, BillOccurrence,
	BillPayment, BudgetCell, BudgetData, BudgetType, Cadence, Card, CardExpiry, CardId, CardMove,
	Category, CategoryEmoji, CategoryGroup, CategoryGroupId, CategoryId, CategoryMeta,
	CategoryTemplates, CivilDate, CoreError, CustomReportId, CustomReportRow, DashboardPage,
	DashboardPageId, Filing, FormatPrefs, Goal, GoalId, HeldDays, ImportSource, IncomeDelta,
	InterestColumns, InterestPeriod, InterestSpan, LoanPaymentPart, LoanPaymentPartId,
	MigrationApplied, Money, Payee, PayeeId, PeriodStatus, ProposalChangeKey, ProposalDecision,
	ProposalId, ProposalSource, RateBasis, ReportCard, ReportCardId, ReportCardKind, Rule, RuleId,
	Scenario, ScenarioChange, ScenarioEvent, ScenarioEventId, ScenarioId, Schedule, ScheduleId,
	ScheduleJsonPaths, ScheduleMeta, SettingKey, SpanReason, SplitRole, Tag, TagId, Transaction,
	TransactionId, TransactionMeta, UnpaidFigure, UnpaidFigureId, ValuationCadence, ValuationId,
	ValuationSource, Widget, WidgetId, WidgetOverride, YearMonth,
};

use crate::codec::{self, Decoded};
use crate::storage;

pub(crate) struct Table {
	pub(crate) name: &'static str,
	key: &'static [&'static str],
	columns: &'static [&'static str],
}

impl Table {
	#[cfg(test)]
	const fn width(&self) -> usize {
		self.key.len() + self.columns.len()
	}

	fn all_columns(&self) -> impl Iterator<Item = &&'static str> {
		self.key.iter().chain(self.columns)
	}

	fn upsert_sql(&self) -> String {
		let names: Vec<&str> = self.all_columns().copied().collect();
		let slots: Vec<String> = (1..=names.len()).map(|n| format!("?{n}")).collect();
		let update = if self.columns.is_empty() {
			"NOTHING".to_owned()
		} else {
			let sets: Vec<String> = self
				.columns
				.iter()
				.map(|column| format!("{column} = excluded.{column}"))
				.collect();
			format!("UPDATE SET {}", sets.join(", "))
		};
		format!(
			"INSERT INTO {} ({}) VALUES ({}) ON CONFLICT ({}) DO {update}",
			self.name,
			names.join(", "),
			slots.join(", "),
			self.key.join(", ")
		)
	}

	fn select_sql(&self) -> String {
		let names: Vec<&str> = self.all_columns().copied().collect();
		format!(
			"SELECT {} FROM {} ORDER BY {}",
			names.join(", "),
			self.name,
			self.key.join(", ")
		)
	}

	pub(crate) fn upsert(&self, conn: &Connection, values: &[&dyn ToSql]) -> Result<(), CoreError> {
		conn.prepare_cached(&self.upsert_sql())
			.and_then(|mut statement| statement.execute(values))
			.map(|_| ())
			.map_err(storage)
	}

	pub(crate) fn delete(&self, conn: &Connection, key: &[&dyn ToSql]) -> Result<(), CoreError> {
		let filter: Vec<String> = self
			.key
			.iter()
			.enumerate()
			.map(|(index, column)| format!("{column} = ?{}", index + 1))
			.collect();
		let sql = format!("DELETE FROM {} WHERE {}", self.name, filter.join(" AND "));
		conn.prepare_cached(&sql)
			.and_then(|mut statement| statement.execute(key))
			.map(|_| ())
			.map_err(storage)
	}

	/// Reads every row in key order. A row that doesn't decode stops the read
	/// and is named: the native file is Veritas's own, so a bad row is damage.
	fn read(
		&self,
		conn: &Connection,
		mut each: impl FnMut(&Row<'_>) -> Decoded<()>,
	) -> Result<(), CoreError> {
		let mut statement = conn.prepare(&self.select_sql()).map_err(storage)?;
		let mut rows = statement.query([]).map_err(storage)?;
		while let Some(row) = rows.next().map_err(storage)? {
			each(row).map_err(|reason| {
				let key: Option<String> = row.get(0).ok();
				CoreError::Storage(format!(
					"a {} row ({}) can't be read: {reason}",
					self.name,
					key.unwrap_or_else(|| "no text key".to_owned())
				))
			})?;
		}
		Ok(())
	}
}

fn col<T: FromSql>(row: &Row<'_>, index: usize) -> Decoded<T> {
	row.get(index).map_err(|error| error.to_string())
}

fn flag(row: &Row<'_>, index: usize) -> Decoded<bool> {
	codec::flag_of(col(row, index)?)
}

fn opt_date(row: &Row<'_>, index: usize) -> Decoded<Option<veritas_domain::CivilDate>> {
	col::<Option<i64>>(row, index)?
		.map(codec::date_of)
		.transpose()
}

fn opt_month(row: &Row<'_>, index: usize) -> Decoded<Option<YearMonth>> {
	col::<Option<i64>>(row, index)?
		.map(codec::month_of)
		.transpose()
}

fn opt_money(row: &Row<'_>, index: usize) -> Decoded<Option<Money>> {
	Ok(col::<Option<i64>>(row, index)?.map(codec::money_of))
}

fn date_value(date: Option<veritas_domain::CivilDate>) -> Option<i64> {
	date.map(codec::date)
}

fn month_value(month: Option<YearMonth>) -> Option<i64> {
	month.map(codec::month)
}

fn money_value(money: Option<Money>) -> Option<i64> {
	money.map(codec::money)
}

/// The key a change names must be the one its row carries, or memory and
/// the file would file the row under different keys.
pub(crate) fn same_key<K: PartialEq + std::fmt::Debug>(
	table: &str,
	key: &K,
	carried: &K,
) -> Result<(), CoreError> {
	if key == carried {
		Ok(())
	} else {
		Err(CoreError::Internal(format!(
			"a {table} change names {key:?} but its row is {carried:?}"
		)))
	}
}

// ---- budget (one row: budget type and number format) ----

pub(crate) const BUDGET: Table = Table {
	name: "budget",
	key: &["id"],
	columns: &[
		"budget_type",
		"number_format",
		"hide_fraction",
		"hide_fraction_pref",
		"currency_code",
		"symbol_position",
		"symbol_space",
	],
};

pub(crate) fn put_budget_type(conn: &Connection, budget_type: BudgetType) -> Result<(), CoreError> {
	conn.prepare_cached(
		"INSERT INTO budget (id, budget_type, hide_fraction) VALUES (1, ?1, 0) \
		 ON CONFLICT (id) DO UPDATE SET budget_type = excluded.budget_type",
	)
	.and_then(|mut statement| statement.execute([codec::budget_type(budget_type)]))
	.map(|_| ())
	.map_err(storage)
}

/// The number format lives in the budget row, which [`put_budget_type`]
/// creates first.
pub(crate) fn put_format(conn: &Connection, format: &FormatPrefs) -> Result<(), CoreError> {
	let changed = conn
		.prepare_cached(
			"UPDATE budget SET number_format = ?1, hide_fraction = ?2, hide_fraction_pref = ?3, \
			 currency_code = ?4, symbol_position = ?5, symbol_space = ?6 WHERE id = 1",
		)
		.and_then(|mut statement| {
			statement.execute(params![
				format.number_format,
				format.hide_fraction,
				format.hide_fraction_pref,
				format.currency_code,
				format.symbol_position,
				format.symbol_space,
			])
		})
		.map_err(storage)?;
	if changed == 1 {
		Ok(())
	} else {
		Err(CoreError::Storage(
			"the native file has no budget row".to_owned(),
		))
	}
}

fn read_budget_row(
	conn: &Connection,
	budget_type: &mut BudgetType,
	format: &mut FormatPrefs,
) -> Result<(), CoreError> {
	let mut found = false;
	BUDGET.read(conn, |row| {
		found = true;
		*budget_type = codec::budget_type_of(&col::<String>(row, 1)?)?;
		*format = FormatPrefs {
			number_format: col(row, 2)?,
			hide_fraction: flag(row, 3)?,
			hide_fraction_pref: col(row, 4)?,
			currency_code: col(row, 5)?,
			symbol_position: col(row, 6)?,
			symbol_space: col(row, 7)?,
		};
		Ok(())
	})?;
	if found {
		Ok(())
	} else {
		Err(CoreError::Storage(
			"the native file has no budget row".to_owned(),
		))
	}
}

// ---- accounts ----

pub(crate) const ACCOUNTS: Table = Table {
	name: "accounts",
	key: &["id"],
	columns: &[
		"name",
		"off_budget",
		"closed",
		"group_id",
		"sort_order",
		"tombstone",
		"last_reconciled",
	],
};

pub(crate) fn put_account(conn: &Connection, row: &Account) -> Result<(), CoreError> {
	ACCOUNTS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.off_budget,
			row.closed,
			row.group.as_ref().map(AccountGroupId::as_str),
			row.sort_order,
			row.tombstone,
			row.last_reconciled,
		],
	)
}

fn read_accounts(
	conn: &Connection,
	accounts: &mut BTreeMap<AccountId, Account>,
) -> Result<(), CoreError> {
	ACCOUNTS.read(conn, |row| {
		let account = Account {
			id: AccountId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			off_budget: flag(row, 2)?,
			closed: flag(row, 3)?,
			group: col::<Option<String>>(row, 4)?.map(AccountGroupId::new),
			sort_order: col(row, 5)?,
			tombstone: flag(row, 6)?,
			last_reconciled: col(row, 7)?,
		};
		accounts.insert(account.id.clone(), account);
		Ok(())
	})
}

// ---- account_groups ----

pub(crate) const ACCOUNT_GROUPS: Table = Table {
	name: "account_groups",
	key: &["id"],
	columns: &["name", "sort_order", "tombstone"],
};

pub(crate) fn put_account_group(conn: &Connection, row: &AccountGroup) -> Result<(), CoreError> {
	ACCOUNT_GROUPS.upsert(
		conn,
		params![row.id.as_str(), row.name, row.sort_order, row.tombstone],
	)
}

fn read_account_groups(
	conn: &Connection,
	account_groups: &mut BTreeMap<AccountGroupId, AccountGroup>,
) -> Result<(), CoreError> {
	ACCOUNT_GROUPS.read(conn, |row| {
		let group = AccountGroup {
			id: AccountGroupId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			sort_order: col(row, 2)?,
			tombstone: flag(row, 3)?,
		};
		account_groups.insert(group.id.clone(), group);
		Ok(())
	})
}

// ---- category_groups ----

pub(crate) const CATEGORY_GROUPS: Table = Table {
	name: "category_groups",
	key: &["id"],
	columns: &["name", "is_income", "hidden", "sort_order", "tombstone"],
};

pub(crate) fn put_category_group(conn: &Connection, row: &CategoryGroup) -> Result<(), CoreError> {
	CATEGORY_GROUPS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.is_income,
			row.hidden,
			row.sort_order,
			row.tombstone,
		],
	)
}

fn read_category_groups(
	conn: &Connection,
	category_groups: &mut BTreeMap<CategoryGroupId, CategoryGroup>,
) -> Result<(), CoreError> {
	CATEGORY_GROUPS.read(conn, |row| {
		let group = CategoryGroup {
			id: CategoryGroupId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			is_income: flag(row, 2)?,
			hidden: flag(row, 3)?,
			sort_order: col(row, 4)?,
			tombstone: flag(row, 5)?,
		};
		category_groups.insert(group.id.clone(), group);
		Ok(())
	})
}

// ---- categories ----

pub(crate) const CATEGORIES: Table = Table {
	name: "categories",
	key: &["id"],
	columns: &[
		"name",
		"group_id",
		"is_income",
		"hidden",
		"sort_order",
		"tombstone",
	],
};

pub(crate) fn put_category(conn: &Connection, row: &Category) -> Result<(), CoreError> {
	CATEGORIES.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.group.as_str(),
			row.is_income,
			row.hidden,
			row.sort_order,
			row.tombstone,
		],
	)
}

fn read_categories(
	conn: &Connection,
	categories: &mut BTreeMap<CategoryId, Category>,
) -> Result<(), CoreError> {
	CATEGORIES.read(conn, |row| {
		let category = Category {
			id: CategoryId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			group: CategoryGroupId::new(col::<String>(row, 2)?),
			is_income: flag(row, 3)?,
			hidden: flag(row, 4)?,
			sort_order: col(row, 5)?,
			tombstone: flag(row, 6)?,
		};
		categories.insert(category.id.clone(), category);
		Ok(())
	})
}

// ---- payees ----

pub(crate) const PAYEES: Table = Table {
	name: "payees",
	key: &["id"],
	columns: &[
		"name",
		"transfer_account_id",
		"favorite",
		"learn_categories",
		"tombstone",
	],
};

pub(crate) fn put_payee(conn: &Connection, row: &Payee) -> Result<(), CoreError> {
	PAYEES.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.transfer_account.as_ref().map(AccountId::as_str),
			row.favorite,
			row.learn_categories,
			row.tombstone,
		],
	)
}

fn read_payees(conn: &Connection, payees: &mut BTreeMap<PayeeId, Payee>) -> Result<(), CoreError> {
	PAYEES.read(conn, |row| {
		let payee = Payee {
			id: PayeeId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			transfer_account: col::<Option<String>>(row, 2)?.map(AccountId::new),
			favorite: flag(row, 3)?,
			learn_categories: flag(row, 4)?,
			tombstone: flag(row, 5)?,
		};
		payees.insert(payee.id.clone(), payee);
		Ok(())
	})
}

// ---- transactions ----

pub(crate) const TRANSACTIONS: Table = Table {
	name: "transactions",
	key: &["id"],
	columns: &[
		"account_id",
		"date",
		"amount",
		"payee_id",
		"imported_payee",
		"category_id",
		"notes",
		"cleared",
		"reconciled",
		"split",
		"parent_id",
		"transfer_id",
		"schedule_id",
		"starting_balance",
		"sort_order",
		"tombstone",
		"split_error",
	],
};

pub(crate) fn put_transaction(conn: &Connection, row: &Transaction) -> Result<(), CoreError> {
	let (split, parent) = match &row.split {
		SplitRole::None => ("none", None),
		SplitRole::Parent => ("parent", None),
		SplitRole::Child { parent } => ("child", Some(parent.as_str())),
	};
	TRANSACTIONS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.account.as_str(),
			codec::date(row.date),
			codec::money(row.amount),
			row.payee.as_ref().map(PayeeId::as_str),
			row.imported_payee,
			row.category.as_ref().map(CategoryId::as_str),
			row.notes,
			row.cleared,
			row.reconciled,
			split,
			parent,
			row.transfer.as_ref().map(TransactionId::as_str),
			row.schedule.as_ref().map(ScheduleId::as_str),
			row.starting_balance,
			row.sort_order,
			row.tombstone,
			row.split_error,
		],
	)
}

fn read_transactions(
	conn: &Connection,
	transactions: &mut BTreeMap<TransactionId, Transaction>,
) -> Result<(), CoreError> {
	TRANSACTIONS.read(conn, |row| {
		let split = match (
			col::<String>(row, 10)?.as_str(),
			col::<Option<String>>(row, 11)?,
		) {
			("none", None) => SplitRole::None,
			("parent", None) => SplitRole::Parent,
			("child", Some(parent)) => SplitRole::Child {
				parent: TransactionId::new(parent),
			},
			(other, _) => return Err(format!("{other:?} with that parent isn't a split role")),
		};
		let transaction = Transaction {
			id: TransactionId::new(col::<String>(row, 0)?),
			account: AccountId::new(col::<String>(row, 1)?),
			date: codec::date_of(col(row, 2)?)?,
			amount: codec::money_of(col(row, 3)?),
			payee: col::<Option<String>>(row, 4)?.map(PayeeId::new),
			imported_payee: col(row, 5)?,
			category: col::<Option<String>>(row, 6)?.map(CategoryId::new),
			notes: col(row, 7)?,
			cleared: flag(row, 8)?,
			reconciled: flag(row, 9)?,
			split,
			transfer: col::<Option<String>>(row, 12)?.map(TransactionId::new),
			schedule: col::<Option<String>>(row, 13)?.map(ScheduleId::new),
			starting_balance: flag(row, 14)?,
			sort_order: col(row, 15)?,
			tombstone: flag(row, 16)?,
			split_error: col(row, 17)?,
		};
		transactions.insert(transaction.id.clone(), transaction);
		Ok(())
	})
}

// ---- budget_cells ----

pub(crate) const BUDGET_CELLS: Table = Table {
	name: "budget_cells",
	key: &["month", "category_id"],
	columns: &["budgeted", "carryover", "goal", "long_goal"],
};

pub(crate) fn put_budget_cell(conn: &Connection, row: &BudgetCell) -> Result<(), CoreError> {
	BUDGET_CELLS.upsert(
		conn,
		params![
			codec::month(row.month),
			row.category.as_str(),
			codec::money(row.budgeted),
			row.carryover,
			money_value(row.goal),
			row.long_goal,
		],
	)
}

pub(crate) fn delete_budget_cell(
	conn: &Connection,
	(month, category): &(YearMonth, CategoryId),
) -> Result<(), CoreError> {
	BUDGET_CELLS.delete(conn, params![codec::month(*month), category.as_str()])
}

fn read_budget_cells(
	conn: &Connection,
	budget_cells: &mut BTreeMap<(YearMonth, CategoryId), BudgetCell>,
) -> Result<(), CoreError> {
	BUDGET_CELLS.read(conn, |row| {
		let cell = BudgetCell {
			month: codec::month_of(col(row, 0)?)?,
			category: CategoryId::new(col::<String>(row, 1)?),
			budgeted: codec::money_of(col(row, 2)?),
			carryover: flag(row, 3)?,
			goal: opt_money(row, 4)?,
			long_goal: flag(row, 5)?,
		};
		budget_cells.insert((cell.month, cell.category.clone()), cell);
		Ok(())
	})
}

// ---- holds ----

pub(crate) const HOLDS: Table = Table {
	name: "holds",
	key: &["month"],
	columns: &["amount"],
};

pub(crate) fn put_hold(
	conn: &Connection,
	month: YearMonth,
	amount: Option<Money>,
) -> Result<(), CoreError> {
	HOLDS.upsert(conn, params![codec::month(month), money_value(amount)])
}

fn read_holds(
	conn: &Connection,
	holds: &mut BTreeMap<YearMonth, Option<Money>>,
) -> Result<(), CoreError> {
	HOLDS.read(conn, |row| {
		holds.insert(codec::month_of(col(row, 0)?)?, opt_money(row, 1)?);
		Ok(())
	})
}

// ---- rules ----

pub(crate) const RULES: Table = Table {
	name: "rules",
	key: &["id"],
	columns: &[
		"stage",
		"conditions_op",
		"conditions",
		"actions",
		"tombstone",
	],
};

pub(crate) fn put_rule(conn: &Connection, row: &Rule) -> Result<(), CoreError> {
	RULES.upsert(
		conn,
		params![
			row.id.as_str(),
			codec::rule_stage(row.stage),
			codec::conditions_op(row.conditions_op),
			row.conditions_json,
			row.actions_json,
			row.tombstone,
		],
	)
}

fn read_rules(conn: &Connection, rules: &mut BTreeMap<RuleId, Rule>) -> Result<(), CoreError> {
	RULES.read(conn, |row| {
		let rule = Rule {
			id: RuleId::new(col::<String>(row, 0)?),
			stage: codec::rule_stage_of(&col::<String>(row, 1)?)?,
			conditions_op: codec::conditions_op_of(&col::<String>(row, 2)?)?,
			conditions_json: col(row, 3)?,
			actions_json: col(row, 4)?,
			tombstone: flag(row, 5)?,
		};
		rules.insert(rule.id.clone(), rule);
		Ok(())
	})
}

// ---- schedules ----

pub(crate) const SCHEDULES: Table = Table {
	name: "schedules",
	key: &["id"],
	columns: &[
		"name",
		"rule_id",
		"posts_transaction",
		"completed",
		"next_date",
		"tombstone",
	],
};

pub(crate) fn put_schedule(conn: &Connection, row: &Schedule) -> Result<(), CoreError> {
	SCHEDULES.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.rule.as_str(),
			row.posts_transaction,
			row.completed,
			date_value(row.next_date),
			row.tombstone,
		],
	)
}

/// `NextDateReset` changes only the date, as `Record::write` does, and only
/// on a schedule that exists.
pub(crate) fn put_schedule_next_date(
	conn: &Connection,
	schedule: &ScheduleId,
	next_date: Option<veritas_domain::CivilDate>,
) -> Result<(), CoreError> {
	conn.prepare_cached("UPDATE schedules SET next_date = ?1 WHERE id = ?2")
		.and_then(|mut statement| {
			statement.execute(params![date_value(next_date), schedule.as_str()])
		})
		.map(|_| ())
		.map_err(storage)
}

fn read_schedules(
	conn: &Connection,
	schedules: &mut BTreeMap<ScheduleId, Schedule>,
) -> Result<(), CoreError> {
	SCHEDULES.read(conn, |row| {
		let schedule = Schedule {
			id: ScheduleId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			rule: RuleId::new(col::<String>(row, 2)?),
			posts_transaction: flag(row, 3)?,
			completed: flag(row, 4)?,
			next_date: opt_date(row, 5)?,
			tombstone: flag(row, 6)?,
		};
		schedules.insert(schedule.id.clone(), schedule);
		Ok(())
	})
}

// ---- schedule_date_writes ----

/// Which of Actual's two next-date writes a schedule date change was. State
/// alone can't tell a reset from a local write, and export replays them in
/// order (D85 section 3), so the working copy logs each one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum DateWriteKind {
	Local,
	Reset,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ScheduleDateWrite {
	pub schedule: ScheduleId,
	pub kind: DateWriteKind,
	pub next_date: Option<veritas_domain::CivilDate>,
}

pub(crate) fn log_date_write(
	conn: &Connection,
	write: &ScheduleDateWrite,
) -> Result<(), CoreError> {
	let kind = match write.kind {
		DateWriteKind::Local => "local",
		DateWriteKind::Reset => "reset",
	};
	conn.prepare_cached(
		"INSERT INTO schedule_date_writes (schedule_id, kind, next_date) VALUES (?1, ?2, ?3)",
	)
	.and_then(|mut statement| {
		statement.execute(params![
			write.schedule.as_str(),
			kind,
			date_value(write.next_date)
		])
	})
	.map(|_| ())
	.map_err(storage)
}

pub(crate) fn read_date_writes(conn: &Connection) -> Result<Vec<ScheduleDateWrite>, CoreError> {
	let table = Table {
		name: "schedule_date_writes",
		key: &["seq"],
		columns: &["schedule_id", "kind", "next_date"],
	};
	let mut out = Vec::new();
	table.read(conn, |row| {
		let kind = match col::<String>(row, 2)?.as_str() {
			"local" => DateWriteKind::Local,
			"reset" => DateWriteKind::Reset,
			other => return Err(format!("{other:?} isn't a date write kind")),
		};
		out.push(ScheduleDateWrite {
			schedule: ScheduleId::new(col::<String>(row, 1)?),
			kind,
			next_date: opt_date(row, 3)?,
		});
		Ok(())
	})?;
	Ok(out)
}

// ---- schedule_json_paths ----

pub(crate) const SCHEDULE_JSON_PATHS: Table = Table {
	name: "schedule_json_paths",
	key: &["schedule_id"],
	columns: &["payee", "account", "amount", "date"],
};

pub(crate) fn put_schedule_json_paths(
	conn: &Connection,
	schedule: &ScheduleId,
	paths: &ScheduleJsonPaths,
) -> Result<(), CoreError> {
	SCHEDULE_JSON_PATHS.upsert(
		conn,
		params![
			schedule.as_str(),
			paths.payee,
			paths.account,
			paths.amount,
			paths.date,
		],
	)
}

fn read_schedule_json_paths(
	conn: &Connection,
	schedule_json_paths: &mut BTreeMap<ScheduleId, ScheduleJsonPaths>,
) -> Result<(), CoreError> {
	SCHEDULE_JSON_PATHS.read(conn, |row| {
		schedule_json_paths.insert(
			ScheduleId::new(col::<String>(row, 0)?),
			ScheduleJsonPaths {
				payee: col(row, 1)?,
				account: col(row, 2)?,
				amount: col(row, 3)?,
				date: col(row, 4)?,
			},
		);
		Ok(())
	})
}

// ---- schedule_meta ----

pub(crate) const SCHEDULE_META: Table = Table {
	name: "bills",
	key: &["schedule_id"],
	columns: &["paused", "display_name", "icon", "image", "filed_as"],
};

pub(crate) fn put_schedule_meta(
	conn: &Connection,
	schedule: &ScheduleId,
	meta: &ScheduleMeta,
) -> Result<(), CoreError> {
	SCHEDULE_META.upsert(
		conn,
		params![
			schedule.as_str(),
			meta.paused,
			meta.display_name,
			meta.icon,
			meta.image,
			meta.filed_as.map(Filing::stored)
		],
	)
}

fn read_schedule_meta(
	conn: &Connection,
	schedule_meta: &mut BTreeMap<ScheduleId, ScheduleMeta>,
) -> Result<(), CoreError> {
	SCHEDULE_META.read(conn, |row| {
		schedule_meta.insert(
			ScheduleId::new(col::<String>(row, 0)?),
			ScheduleMeta {
				paused: flag(row, 1)?,
				display_name: col(row, 2)?,
				icon: col(row, 3)?,
				image: col(row, 4)?,
				filed_as: col::<Option<String>>(row, 5)?
					.as_deref()
					.and_then(Filing::from_stored),
			},
		);
		Ok(())
	})
}

// ---- tags ----

pub(crate) const TAGS: Table = Table {
	name: "tags",
	key: &["id"],
	columns: &["name", "color", "description", "hidden", "tombstone"],
};

pub(crate) fn put_tag(conn: &Connection, row: &Tag) -> Result<(), CoreError> {
	TAGS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.color,
			row.description,
			row.hidden,
			row.tombstone,
		],
	)
}

fn read_tags(conn: &Connection, tags: &mut BTreeMap<TagId, Tag>) -> Result<(), CoreError> {
	TAGS.read(conn, |row| {
		let tag = Tag {
			id: TagId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			color: col(row, 2)?,
			description: col(row, 3)?,
			hidden: flag(row, 4)?,
			tombstone: flag(row, 5)?,
		};
		tags.insert(tag.id.clone(), tag);
		Ok(())
	})
}

// ---- notes ----

pub(crate) const NOTES: Table = Table {
	name: "notes",
	key: &["id"],
	columns: &["note"],
};

pub(crate) fn put_note(conn: &Connection, id: &str, note: Option<&str>) -> Result<(), CoreError> {
	NOTES.upsert(conn, params![id, note])
}

fn read_notes(
	conn: &Connection,
	notes: &mut BTreeMap<String, Option<String>>,
) -> Result<(), CoreError> {
	NOTES.read(conn, |row| {
		notes.insert(col(row, 0)?, col(row, 1)?);
		Ok(())
	})
}

// ---- category_mapping and payee_mapping ----

pub(crate) const CATEGORY_MAPPING: Table = Table {
	name: "category_mapping",
	key: &["id"],
	columns: &["target_id"],
};

pub(crate) const PAYEE_MAPPING: Table = Table {
	name: "payee_mapping",
	key: &["id"],
	columns: &["target_id"],
};

pub(crate) fn put_mapping(
	conn: &Connection,
	table: &Table,
	from: &str,
	to: &str,
) -> Result<(), CoreError> {
	table.upsert(conn, params![from, to])
}

fn read_mappings(
	conn: &Connection,
	category_mapping: &mut BTreeMap<CategoryId, CategoryId>,
	payee_mapping: &mut BTreeMap<PayeeId, PayeeId>,
) -> Result<(), CoreError> {
	CATEGORY_MAPPING.read(conn, |row| {
		category_mapping.insert(
			CategoryId::new(col::<String>(row, 0)?),
			CategoryId::new(col::<String>(row, 1)?),
		);
		Ok(())
	})?;
	PAYEE_MAPPING.read(conn, |row| {
		payee_mapping.insert(
			PayeeId::new(col::<String>(row, 0)?),
			PayeeId::new(col::<String>(row, 1)?),
		);
		Ok(())
	})
}

// ---- category_meta ----

pub(crate) const CATEGORY_META: Table = Table {
	name: "category_meta",
	key: &["category_id"],
	columns: &["kind", "tax_bucket", "archived_on"],
};

pub(crate) fn put_category_meta(
	conn: &Connection,
	category: &CategoryId,
	meta: &CategoryMeta,
) -> Result<(), CoreError> {
	CATEGORY_META.upsert(
		conn,
		params![
			category.as_str(),
			meta.kind.map(codec::category_kind),
			meta.tax_bucket,
			date_value(meta.archived_on),
		],
	)
}

fn read_category_meta(
	conn: &Connection,
	category_meta: &mut BTreeMap<CategoryId, CategoryMeta>,
) -> Result<(), CoreError> {
	CATEGORY_META.read(conn, |row| {
		category_meta.insert(
			CategoryId::new(col::<String>(row, 0)?),
			CategoryMeta {
				kind: col::<Option<String>>(row, 1)?
					.map(|kind| codec::category_kind_of(&kind))
					.transpose()?,
				tax_bucket: col(row, 2)?,
				archived_on: opt_date(row, 3)?,
			},
		);
		Ok(())
	})
}

// ---- account_meta ----

pub(crate) const ACCOUNT_TREATMENT: Table = Table {
	name: "account_treatment",
	key: &["account_id"],
	columns: &["kind", "label", "valuation_cadence"],
};

pub(crate) const LOAN_TERMS: Table = Table {
	name: "loan_terms",
	key: &["account_id"],
	columns: &["payment", "payment_day", "lender"],
};

/// One `AccountMeta` is a treatment row, and a loan terms row when it has
/// any loan field.
pub(crate) fn put_account_meta(
	conn: &Connection,
	account: &AccountId,
	meta: &AccountMeta,
) -> Result<(), CoreError> {
	ACCOUNT_TREATMENT.upsert(
		conn,
		params![
			account.as_str(),
			meta.kind.map(codec::account_kind),
			meta.label,
			meta.valuation_cadence.stored(),
		],
	)?;
	let has_loan =
		meta.loan_payment.is_some() || meta.loan_payment_day.is_some() || meta.lender.is_some();
	if has_loan {
		LOAN_TERMS.upsert(
			conn,
			params![
				account.as_str(),
				money_value(meta.loan_payment),
				meta.loan_payment_day,
				meta.lender,
			],
		)
	} else {
		LOAN_TERMS.delete(conn, params![account.as_str()])
	}
}

pub(crate) fn delete_account_meta(conn: &Connection, account: &AccountId) -> Result<(), CoreError> {
	ACCOUNT_TREATMENT.delete(conn, params![account.as_str()])?;
	LOAN_TERMS.delete(conn, params![account.as_str()])
}

fn read_account_meta(
	conn: &Connection,
	account_meta: &mut BTreeMap<AccountId, AccountMeta>,
) -> Result<(), CoreError> {
	ACCOUNT_TREATMENT.read(conn, |row| {
		let cadence: String = col(row, 3)?;
		account_meta.insert(
			AccountId::new(col::<String>(row, 0)?),
			AccountMeta {
				kind: col::<Option<String>>(row, 1)?
					.map(|kind| codec::account_kind_of(&kind))
					.transpose()?,
				label: col(row, 2)?,
				valuation_cadence: ValuationCadence::from_stored(&cadence)
					.ok_or_else(|| format!("unknown cadence {cadence}"))?,
				..AccountMeta::default()
			},
		);
		Ok(())
	})?;
	LOAN_TERMS.read(conn, |row| {
		let meta = account_meta
			.entry(AccountId::new(col::<String>(row, 0)?))
			.or_default();
		meta.loan_payment = opt_money(row, 1)?;
		meta.loan_payment_day = col(row, 2)?;
		meta.lender = col(row, 3)?;
		Ok(())
	})
}

// ---- transaction_meta ----

pub(crate) const TRANSACTION_META: Table = Table {
	name: "transaction_meta",
	key: &["transaction_id"],
	columns: &["adjustment", "needs_actual"],
};

pub(crate) fn put_transaction_meta(
	conn: &Connection,
	transaction: &TransactionId,
	meta: &TransactionMeta,
) -> Result<(), CoreError> {
	TRANSACTION_META.upsert(
		conn,
		params![transaction.as_str(), meta.adjustment, meta.needs_actual],
	)
}

fn read_transaction_meta(
	conn: &Connection,
	transaction_meta: &mut BTreeMap<TransactionId, TransactionMeta>,
) -> Result<(), CoreError> {
	TRANSACTION_META.read(conn, |row| {
		transaction_meta.insert(
			TransactionId::new(col::<String>(row, 0)?),
			TransactionMeta {
				adjustment: flag(row, 1)?,
				needs_actual: col(row, 2)?,
			},
		);
		Ok(())
	})
}

// ---- loan_payment_parts ----

pub(crate) const LOAN_PAYMENT_PARTS: Table = Table {
	name: "loan_payment_parts",
	key: &["id"],
	columns: &[
		"payment_id",
		"line_id",
		"part",
		"tombstone",
		"loan_id",
		"computed",
	],
};

pub(crate) fn put_loan_payment_part(
	conn: &Connection,
	row: &LoanPaymentPart,
) -> Result<(), CoreError> {
	let loan = row.loan.as_ref().map(AccountId::as_str);
	let part = codec::loan_part(row.part);
	LOAN_PAYMENT_PARTS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.payment.as_str(),
			row.line.as_str(),
			part,
			row.tombstone,
			loan,
			money_value(row.computed),
		],
	)
}

fn read_loan_payment_parts(
	conn: &Connection,
	loan_payment_parts: &mut BTreeMap<LoanPaymentPartId, LoanPaymentPart>,
) -> Result<(), CoreError> {
	LOAN_PAYMENT_PARTS.read(conn, |row| {
		let part = LoanPaymentPart {
			id: LoanPaymentPartId::new(col::<String>(row, 0)?),
			payment: TransactionId::new(col::<String>(row, 1)?),
			line: TransactionId::new(col::<String>(row, 2)?),
			part: codec::loan_part_of(&col::<String>(row, 3)?)?,
			loan: col::<Option<String>>(row, 5)?.map(AccountId::new),
			computed: opt_money(row, 6)?,
			tombstone: flag(row, 4)?,
		};
		loan_payment_parts.insert(part.id.clone(), part);
		Ok(())
	})
}

// ---- tax_tags ----

pub(crate) const TAX_TAGS: Table = Table {
	name: "tax_tags",
	key: &["tag"],
	columns: &["bucket"],
};

fn read_tax_tags(
	conn: &Connection,
	tax_tags: &mut BTreeMap<String, String>,
) -> Result<(), CoreError> {
	TAX_TAGS.read(conn, |row| {
		tax_tags.insert(col(row, 0)?, col(row, 1)?);
		Ok(())
	})
}

// ---- settings ----

pub(crate) const SETTINGS: Table = Table {
	name: "settings",
	key: &["key"],
	columns: &["value"],
};

fn read_settings(
	conn: &Connection,
	settings: &mut BTreeMap<SettingKey, String>,
) -> Result<(), CoreError> {
	SETTINGS.read(conn, |row| {
		let key: String = col(row, 0)?;
		if SettingKey::RETIRED.contains(&key.as_str()) {
			return Ok(());
		}
		let key = SettingKey::parse(&key).ok_or_else(|| format!("{key:?} isn't a setting"))?;
		settings.insert(key, col(row, 1)?);
		Ok(())
	})
}

// ---- goals ----

pub(crate) const GOALS: Table = Table {
	name: "goals",
	key: &["id"],
	columns: &[
		"category_id",
		"target",
		"target_date",
		"icon",
		"color",
		"status",
		"reached_month",
		"closed_month",
		"released_to_category_id",
		"released",
		"activity_seen_through",
		"activity_seen_total",
		"close_month_dismissed_available",
	],
};

pub(crate) fn put_goal(conn: &Connection, row: &Goal) -> Result<(), CoreError> {
	GOALS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.category.as_str(),
			codec::money(row.target),
			date_value(row.target_date),
			row.icon,
			row.color,
			codec::goal_status(row.status),
			month_value(row.reached_month),
			month_value(row.closed_month),
			row.released_to.as_ref().map(CategoryId::as_str),
			money_value(row.released),
			month_value(row.activity_seen_through),
			money_value(row.activity_seen_total),
			money_value(row.close_month_dismissed_available),
		],
	)
}

fn read_goals(conn: &Connection, goals: &mut BTreeMap<GoalId, Goal>) -> Result<(), CoreError> {
	GOALS.read(conn, |row| {
		let goal = Goal {
			id: GoalId::new(col::<String>(row, 0)?),
			category: CategoryId::new(col::<String>(row, 1)?),
			target: codec::money_of(col(row, 2)?),
			target_date: opt_date(row, 3)?,
			icon: col(row, 4)?,
			color: col(row, 5)?,
			status: codec::goal_status_of(&col::<String>(row, 6)?)?,
			reached_month: opt_month(row, 7)?,
			closed_month: opt_month(row, 8)?,
			released_to: col::<Option<String>>(row, 9)?.map(CategoryId::new),
			released: opt_money(row, 10)?,
			activity_seen_through: opt_month(row, 11)?,
			activity_seen_total: opt_money(row, 12)?,
			close_month_dismissed_available: opt_money(row, 13)?,
		};
		goals.insert(goal.id.clone(), goal);
		Ok(())
	})
}

// ---- custom_reports ----

pub(crate) const CUSTOM_REPORTS: Table = Table {
	name: "custom_reports",
	key: &["id"],
	columns: &[
		"name",
		"start_date",
		"end_date",
		"date_static",
		"date_range",
		"mode",
		"group_by",
		"balance_type",
		"show_empty",
		"show_offbudget",
		"show_hidden",
		"show_uncategorized",
		"selected_categories",
		"graph_type",
		"conditions",
		"conditions_op",
		"metadata",
		"interval",
		"color_scheme",
		"tombstone",
		"include_current",
		"sort_by",
		"trim_intervals",
		"show_trend_lines",
	],
};

pub(crate) fn put_custom_report(conn: &Connection, row: &CustomReportRow) -> Result<(), CoreError> {
	CUSTOM_REPORTS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.name,
			row.start_date,
			row.end_date,
			row.date_static,
			row.date_range,
			row.mode,
			row.group_by,
			row.balance_type,
			row.show_empty,
			row.show_offbudget,
			row.show_hidden,
			row.show_uncategorized,
			row.selected_categories,
			row.graph_type,
			row.conditions,
			row.conditions_op,
			row.metadata,
			row.interval,
			row.color_scheme,
			row.tombstone,
			row.include_current,
			row.sort_by,
			row.trim_intervals,
			row.show_trend_lines,
		],
	)
}

fn read_custom_reports(
	conn: &Connection,
	custom_reports: &mut BTreeMap<CustomReportId, CustomReportRow>,
) -> Result<(), CoreError> {
	CUSTOM_REPORTS.read(conn, |row| {
		let report = CustomReportRow {
			id: CustomReportId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			start_date: col(row, 2)?,
			end_date: col(row, 3)?,
			date_static: col(row, 4)?,
			date_range: col(row, 5)?,
			mode: col(row, 6)?,
			group_by: col(row, 7)?,
			balance_type: col(row, 8)?,
			show_empty: col(row, 9)?,
			show_offbudget: col(row, 10)?,
			show_hidden: col(row, 11)?,
			show_uncategorized: col(row, 12)?,
			selected_categories: col(row, 13)?,
			graph_type: col(row, 14)?,
			conditions: col(row, 15)?,
			conditions_op: col(row, 16)?,
			metadata: col(row, 17)?,
			interval: col(row, 18)?,
			color_scheme: col(row, 19)?,
			tombstone: flag(row, 20)?,
			include_current: col(row, 21)?,
			sort_by: col(row, 22)?,
			trim_intervals: col(row, 23)?,
			show_trend_lines: col(row, 24)?,
		};
		custom_reports.insert(report.id.clone(), report);
		Ok(())
	})
}

// ---- dashboard_pages ----

pub(crate) const DASHBOARD_PAGES: Table = Table {
	name: "dashboard_pages",
	key: &["id"],
	columns: &["name", "tombstone", "sort_order"],
};

pub(crate) fn put_dashboard_page(conn: &Connection, row: &DashboardPage) -> Result<(), CoreError> {
	DASHBOARD_PAGES.upsert(
		conn,
		params![row.id.as_str(), row.name, row.tombstone, row.sort_order],
	)
}

fn read_dashboard_pages(
	conn: &Connection,
	dashboard_pages: &mut BTreeMap<DashboardPageId, DashboardPage>,
) -> Result<(), CoreError> {
	DASHBOARD_PAGES.read(conn, |row| {
		let page = DashboardPage {
			id: DashboardPageId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			tombstone: flag(row, 2)?,
			sort_order: col(row, 3)?,
		};
		dashboard_pages.insert(page.id.clone(), page);
		Ok(())
	})
}

// ---- widgets ----

pub(crate) const WIDGETS: Table = Table {
	name: "widgets",
	key: &["id"],
	columns: &[
		"kind",
		"width",
		"height",
		"x",
		"y",
		"meta",
		"page_id",
		"tombstone",
	],
};

pub(crate) fn put_widget(conn: &Connection, row: &Widget) -> Result<(), CoreError> {
	WIDGETS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.kind,
			row.width,
			row.height,
			row.x,
			row.y,
			row.meta,
			row.page.as_ref().map(DashboardPageId::as_str),
			row.tombstone,
		],
	)
}

fn read_widgets(
	conn: &Connection,
	widgets: &mut BTreeMap<WidgetId, Widget>,
) -> Result<(), CoreError> {
	WIDGETS.read(conn, |row| {
		let widget = Widget {
			id: WidgetId::new(col::<String>(row, 0)?),
			kind: col(row, 1)?,
			width: col(row, 2)?,
			height: col(row, 3)?,
			x: col(row, 4)?,
			y: col(row, 5)?,
			meta: col(row, 6)?,
			page: col::<Option<String>>(row, 7)?.map(DashboardPageId::new),
			tombstone: flag(row, 8)?,
		};
		widgets.insert(widget.id.clone(), widget);
		Ok(())
	})
}

// ---- scenarios and scenario_events ----

pub(crate) const SCENARIOS: Table = Table {
	name: "scenarios",
	key: &["id"],
	columns: &["name", "sort_order", "created_at"],
};

const SCENARIO_EVENTS: Table = Table {
	name: "scenario_events",
	key: &["scenario_id", "position"],
	columns: &[
		"id",
		"kind",
		"on_date",
		"account_id",
		"category_id",
		"goal_id",
		"amount",
		"percent_bp",
		"start_month",
		"end_month",
		"every_months",
		"every_weeks",
	],
};

/// One `scenario_events` row's payload, every column but the key, id and kind.
#[derive(Default)]
struct EventColumns<'a> {
	on_date: Option<i64>,
	account: Option<&'a str>,
	category: Option<&'a str>,
	goal: Option<&'a str>,
	amount: Option<i64>,
	percent_bp: Option<i64>,
	start_month: Option<i64>,
	end_month: Option<i64>,
	every_months: Option<u32>,
	every_weeks: Option<u32>,
}

fn event_columns(change: &ScenarioChange) -> Result<EventColumns<'_>, CoreError> {
	let cadence = |cadence: &Cadence| match cadence {
		Cadence::EveryMonths(n) => (Some(*n), None),
		Cadence::EveryWeeks(n) => (None, Some(*n)),
	};
	Ok(match change {
		ScenarioChange::OneTime {
			date,
			account,
			category,
			amount,
		} => EventColumns {
			on_date: Some(codec::date(*date)),
			account: Some(account.as_str()),
			category: category.as_ref().map(CategoryId::as_str),
			amount: Some(codec::money(*amount)),
			..EventColumns::default()
		},
		ScenarioChange::OneTimeTransfer { .. } => {
			return Err(CoreError::Invalid(
				"a one-time transfer what-if can't be stored until schema v2 (D50)".to_owned(),
			));
		}
		ScenarioChange::Recurring {
			start,
			end_month,
			cadence: every,
			account,
			category,
			amount,
		} => {
			let (every_months, every_weeks) = cadence(every);
			EventColumns {
				on_date: Some(codec::date(*start)),
				account: Some(account.as_str()),
				category: category.as_ref().map(CategoryId::as_str),
				amount: Some(codec::money(*amount)),
				end_month: month_value(*end_month),
				every_months,
				every_weeks,
				..EventColumns::default()
			}
		}
		ScenarioChange::CategoryPercent {
			category,
			percent_bp,
			start_month,
			end_month,
		} => EventColumns {
			category: Some(category.as_str()),
			percent_bp: Some(*percent_bp),
			start_month: Some(codec::month(*start_month)),
			end_month: month_value(*end_month),
			..EventColumns::default()
		},
		ScenarioChange::IncomeChange {
			account,
			category,
			change,
			start_month,
			end_month,
		} => {
			let (amount, percent_bp) = match change {
				IncomeDelta::Amount(amount) => (Some(codec::money(*amount)), None),
				IncomeDelta::Percent(bp) => (None, Some(*bp)),
			};
			EventColumns {
				account: Some(account.as_str()),
				category: category.as_ref().map(CategoryId::as_str),
				amount,
				percent_bp,
				start_month: Some(codec::month(*start_month)),
				end_month: month_value(*end_month),
				..EventColumns::default()
			}
		}
		ScenarioChange::GoalContribution {
			goal,
			amount,
			start_month,
			end_month,
		} => EventColumns {
			goal: Some(goal.as_str()),
			amount: Some(codec::money(*amount)),
			start_month: Some(codec::month(*start_month)),
			end_month: month_value(*end_month),
			..EventColumns::default()
		},
	})
}

/// Writes the scenario row and replaces its events, which keep their order.
pub(crate) fn put_scenario(conn: &Connection, scenario: &Scenario) -> Result<(), CoreError> {
	let events = scenario
		.events
		.iter()
		.map(|event| Ok((event, event_columns(&event.change)?)))
		.collect::<Result<Vec<_>, CoreError>>()?;
	SCENARIOS.upsert(
		conn,
		params![
			scenario.id.as_str(),
			scenario.name,
			scenario.sort_order,
			scenario.created_at,
		],
	)?;
	conn.prepare_cached("DELETE FROM scenario_events WHERE scenario_id = ?1")
		.and_then(|mut statement| statement.execute([scenario.id.as_str()]))
		.map_err(storage)?;
	for (position, (event, columns)) in events.iter().enumerate() {
		SCENARIO_EVENTS.upsert(
			conn,
			params![
				scenario.id.as_str(),
				position as i64,
				event.id.as_str(),
				event.change.kind(),
				columns.on_date,
				columns.account,
				columns.category,
				columns.goal,
				columns.amount,
				columns.percent_bp,
				columns.start_month,
				columns.end_month,
				columns.every_months,
				columns.every_weeks,
			],
		)?;
	}
	Ok(())
}

fn read_event(row: &Row<'_>) -> Decoded<(ScenarioId, ScenarioEvent)> {
	let scenario = ScenarioId::new(col::<String>(row, 0)?);
	let id = ScenarioEventId::new(col::<String>(row, 2)?);
	let kind: String = col(row, 3)?;
	let required = |value: Option<i64>, name: &str| {
		value.ok_or_else(|| format!("a {kind} event has no {name}"))
	};
	let account = || -> Decoded<AccountId> {
		col::<Option<String>>(row, 5)?
			.map(AccountId::new)
			.ok_or_else(|| format!("a {kind} event has no account"))
	};
	let category = || Ok::<_, String>(col::<Option<String>>(row, 6)?.map(CategoryId::new));
	let on_date: Option<i64> = col(row, 4)?;
	let amount: Option<i64> = col(row, 8)?;
	let percent_bp: Option<i64> = col(row, 9)?;
	let start_month: Option<i64> = col(row, 10)?;
	let end_month = opt_month(row, 11)?;
	let change = match kind.as_str() {
		"one_time" => ScenarioChange::OneTime {
			date: codec::date_of(required(on_date, "date")?)?,
			account: account()?,
			category: category()?,
			amount: codec::money_of(required(amount, "amount")?),
		},
		"recurring" => {
			let cadence = match (col::<Option<u32>>(row, 12)?, col::<Option<u32>>(row, 13)?) {
				(Some(months), None) => Cadence::EveryMonths(months),
				(None, Some(weeks)) => Cadence::EveryWeeks(weeks),
				_ => return Err("a recurring event needs exactly one cadence".to_owned()),
			};
			ScenarioChange::Recurring {
				start: codec::date_of(required(on_date, "start")?)?,
				end_month,
				cadence,
				account: account()?,
				category: category()?,
				amount: codec::money_of(required(amount, "amount")?),
			}
		}
		"category_percent" => ScenarioChange::CategoryPercent {
			category: category()?.ok_or("a category_percent event has no category")?,
			percent_bp: required(percent_bp, "percent")?,
			start_month: codec::month_of(required(start_month, "start month")?)?,
			end_month,
		},
		"income_change" => ScenarioChange::IncomeChange {
			account: account()?,
			category: category()?,
			change: match (amount, percent_bp) {
				(Some(amount), None) => IncomeDelta::Amount(codec::money_of(amount)),
				(None, Some(bp)) => IncomeDelta::Percent(bp),
				_ => return Err("an income_change event needs an amount or a percent".to_owned()),
			},
			start_month: codec::month_of(required(start_month, "start month")?)?,
			end_month,
		},
		"goal_contribution" => ScenarioChange::GoalContribution {
			goal: col::<Option<String>>(row, 7)?
				.map(GoalId::new)
				.ok_or("a goal_contribution event has no goal")?,
			amount: codec::money_of(required(amount, "amount")?),
			start_month: codec::month_of(required(start_month, "start month")?)?,
			end_month,
		},
		other => return Err(format!("{other:?} isn't a scenario event kind")),
	};
	Ok((scenario, ScenarioEvent { id, change }))
}

fn read_scenarios(
	conn: &Connection,
	scenarios: &mut BTreeMap<ScenarioId, Scenario>,
) -> Result<(), CoreError> {
	SCENARIOS.read(conn, |row| {
		let scenario = Scenario {
			id: ScenarioId::new(col::<String>(row, 0)?),
			name: col(row, 1)?,
			sort_order: col(row, 2)?,
			created_at: col(row, 3)?,
			events: Vec::new(),
		};
		scenarios.insert(scenario.id.clone(), scenario);
		Ok(())
	})?;
	let scenarios = &mut *scenarios;
	SCENARIO_EVENTS.read(conn, |row| {
		let (scenario, event) = read_event(row)?;
		scenarios
			.get_mut(&scenario)
			.ok_or("the event's scenario is missing")?
			.events
			.push(event);
		Ok(())
	})
}

// ---- widget_overrides ----

pub(crate) const WIDGET_OVERRIDES: Table = Table {
	name: "widget_overrides",
	key: &["widget_id"],
	columns: &["native_type", "native_meta", "fingerprint"],
};

pub(crate) fn put_widget_override(
	conn: &Connection,
	row: &WidgetOverride,
) -> Result<(), CoreError> {
	WIDGET_OVERRIDES.upsert(
		conn,
		params![
			row.widget.as_str(),
			row.native_type,
			row.native_meta,
			row.fingerprint,
		],
	)
}

fn read_widget_overrides(
	conn: &Connection,
	widget_overrides: &mut BTreeMap<WidgetId, WidgetOverride>,
) -> Result<(), CoreError> {
	WIDGET_OVERRIDES.read(conn, |row| {
		let value = WidgetOverride {
			widget: WidgetId::new(col::<String>(row, 0)?),
			native_type: col(row, 1)?,
			native_meta: col(row, 2)?,
			fingerprint: col(row, 3)?,
		};
		widget_overrides.insert(value.widget.clone(), value);
		Ok(())
	})
}

// ---- migration_applied ----

pub(crate) const MIGRATION_APPLIED: Table = Table {
	name: "migration_applied",
	key: &["item_key"],
	columns: &["prior"],
};

pub(crate) fn put_migration_applied(
	conn: &Connection,
	row: &MigrationApplied,
) -> Result<(), CoreError> {
	MIGRATION_APPLIED.upsert(conn, params![row.key, row.prior])
}

fn read_migration_applied(
	conn: &Connection,
	migration_applied: &mut BTreeMap<String, MigrationApplied>,
) -> Result<(), CoreError> {
	MIGRATION_APPLIED.read(conn, |row| {
		let value = MigrationApplied {
			key: col(row, 0)?,
			prior: col(row, 1)?,
		};
		migration_applied.insert(value.key.clone(), value);
		Ok(())
	})
}

// ---- account_types and category_templates (Actual's, read only) ----

const ACCOUNT_TYPES: Table = Table {
	name: "actual_account_types",
	key: &["account_id"],
	columns: &["type"],
};

const CATEGORY_TEMPLATES: Table = Table {
	name: "category_templates",
	key: &["category_id"],
	columns: &["goal_def", "template_settings"],
};

fn read_account_types(
	conn: &Connection,
	account_types: &mut BTreeMap<AccountId, String>,
) -> Result<(), CoreError> {
	ACCOUNT_TYPES.read(conn, |row| {
		account_types.insert(AccountId::new(col::<String>(row, 0)?), col(row, 1)?);
		Ok(())
	})
}

fn read_category_templates(
	conn: &Connection,
	category_templates: &mut BTreeMap<CategoryId, CategoryTemplates>,
) -> Result<(), CoreError> {
	CATEGORY_TEMPLATES.read(conn, |row| {
		category_templates.insert(
			CategoryId::new(col::<String>(row, 0)?),
			CategoryTemplates {
				goal_def: col(row, 1)?,
				template_settings: col(row, 2)?,
			},
		);
		Ok(())
	})
}

// ---- account_identities ----

pub(crate) const ACCOUNT_IDENTITIES: Table = Table {
	name: "account_identities",
	key: &["account_id"],
	columns: &["emoji", "logo", "image"],
};

pub(crate) fn put_account_identity(
	conn: &Connection,
	account: &AccountId,
	identity: &AccountIdentity,
) -> Result<(), CoreError> {
	ACCOUNT_IDENTITIES.upsert(
		conn,
		params![
			account.as_str(),
			identity.emoji,
			identity.logo,
			identity.image
		],
	)
}

fn read_account_identities(
	conn: &Connection,
	account_identities: &mut BTreeMap<AccountId, AccountIdentity>,
) -> Result<(), CoreError> {
	ACCOUNT_IDENTITIES.read(conn, |row| {
		account_identities.insert(
			AccountId::new(col::<String>(row, 0)?),
			AccountIdentity {
				emoji: col(row, 1)?,
				logo: col(row, 2)?,
				image: col(row, 3)?,
			},
		);
		Ok(())
	})
}

// ---- category_emoji ----

pub(crate) const CATEGORY_EMOJI: Table = Table {
	name: "category_emoji",
	key: &["category_id"],
	columns: &["emoji"],
};

pub(crate) fn put_category_emoji(
	conn: &Connection,
	category: &CategoryId,
	emoji: &CategoryEmoji,
) -> Result<(), CoreError> {
	CATEGORY_EMOJI.upsert(conn, params![category.as_str(), emoji.emoji])
}

fn read_category_emoji(
	conn: &Connection,
	category_emoji: &mut BTreeMap<CategoryId, CategoryEmoji>,
) -> Result<(), CoreError> {
	CATEGORY_EMOJI.read(conn, |row| {
		category_emoji.insert(
			CategoryId::new(col::<String>(row, 0)?),
			CategoryEmoji {
				emoji: col(row, 1)?,
			},
		);
		Ok(())
	})
}

// ---- import_sources ----

pub(crate) const IMPORT_SOURCES: Table = Table {
	name: "import_sources",
	key: &["transaction_id"],
	columns: &[
		"provider",
		"account_id",
		"external_id",
		"fingerprint",
		"batch_id",
	],
};

pub(crate) fn put_import_source(
	conn: &Connection,
	transaction: &TransactionId,
	source: &ImportSource,
) -> Result<(), CoreError> {
	IMPORT_SOURCES.upsert(
		conn,
		params![
			transaction.as_str(),
			source.provider,
			source.account.as_str(),
			source.external_id,
			source.fingerprint,
			source.batch,
		],
	)
}

fn read_import_sources(
	conn: &Connection,
	import_sources: &mut BTreeMap<TransactionId, ImportSource>,
) -> Result<(), CoreError> {
	IMPORT_SOURCES.read(conn, |row| {
		import_sources.insert(
			TransactionId::new(col::<String>(row, 0)?),
			ImportSource {
				provider: col(row, 1)?,
				account: AccountId::new(col::<String>(row, 2)?),
				external_id: col(row, 3)?,
				fingerprint: col(row, 4)?,
				batch: col(row, 5)?,
			},
		);
		Ok(())
	})
}

// ---- asset_valuations ----

pub(crate) const ASSET_VALUATIONS: Table = Table {
	name: "asset_valuations",
	key: &["id"],
	columns: &[
		"account_id",
		"date",
		"value",
		"source",
		"note",
		"needs_review",
		"previous_value",
		"release",
		"created_at",
	],
};

pub(crate) fn put_asset_valuation(
	conn: &Connection,
	row: &AssetValuation,
) -> Result<(), CoreError> {
	ASSET_VALUATIONS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.account.as_str(),
			codec::date(row.date),
			codec::money(row.value),
			row.source.stored(),
			row.note,
			row.needs_review,
			money_value(row.previous_value),
			row.release,
			row.created_at,
		],
	)
}

// ---- report_cards ----

pub(crate) const REPORT_CARDS: Table = Table {
	name: "report_cards",
	key: &["id"],
	columns: &[
		"page_id", "kind", "x", "y", "width", "height", "name", "period", "removed",
	],
};

pub(crate) fn put_report_card(conn: &Connection, row: &ReportCard) -> Result<(), CoreError> {
	REPORT_CARDS.upsert(
		conn,
		params![
			row.id.as_str(),
			row.page.as_str(),
			row.kind.stored(),
			row.x,
			row.y,
			row.width,
			row.height,
			row.name,
			row.period,
			row.tombstone,
		],
	)
}

fn read_report_cards(
	conn: &Connection,
	report_cards: &mut BTreeMap<ReportCardId, ReportCard>,
) -> Result<(), CoreError> {
	REPORT_CARDS.read(conn, |row| {
		let kind: String = col(row, 2)?;
		let card = ReportCard {
			id: ReportCardId::new(col::<String>(row, 0)?),
			page: DashboardPageId::new(col::<String>(row, 1)?),
			kind: ReportCardKind::from_stored(&kind)
				.ok_or_else(|| format!("unknown card {kind}"))?,
			x: col(row, 3)?,
			y: col(row, 4)?,
			width: col(row, 5)?,
			height: col(row, 6)?,
			name: col(row, 7)?,
			period: col(row, 8)?,
			tombstone: flag(row, 9)?,
		};
		report_cards.insert(card.id.clone(), card);
		Ok(())
	})
}

// ---- statement_packets ----

pub(crate) const STATEMENT_PACKETS: Table = Table {
	name: "statement_packets",
	key: &["year"],
	columns: &["content"],
};

pub(crate) fn put_statement_packet(
	conn: &Connection,
	year: i32,
	content: &str,
) -> Result<(), CoreError> {
	STATEMENT_PACKETS.upsert(conn, params![year, content])
}

fn read_statement_packets(
	conn: &Connection,
	packets: &mut BTreeMap<i32, String>,
) -> Result<(), CoreError> {
	STATEMENT_PACKETS.read(conn, |row| {
		packets.insert(col(row, 0)?, col(row, 1)?);
		Ok(())
	})
}

// ---- budget_pins ----

pub(crate) const BUDGET_PINS: Table = Table {
	name: "budget_pins",
	key: &["pin"],
	columns: &["position"],
};

pub(crate) fn put_pin(conn: &Connection, pin: &str, position: i64) -> Result<(), CoreError> {
	BUDGET_PINS.upsert(conn, params![pin, position])
}

fn read_pins(conn: &Connection, pins: &mut BTreeMap<String, i64>) -> Result<(), CoreError> {
	BUDGET_PINS.read(conn, |row| {
		pins.insert(col(row, 0)?, col(row, 1)?);
		Ok(())
	})
}

// ---- ai_proposals ----

pub(crate) const AI_PROPOSALS: Table = Table {
	name: "ai_proposals",
	key: &["id"],
	columns: &["source", "received_at", "text"],
};

pub(crate) fn put_ai_proposal(conn: &Connection, proposal: &AiProposal) -> Result<(), CoreError> {
	AI_PROPOSALS.upsert(
		conn,
		params![
			proposal.id.as_str(),
			proposal.source.id(),
			proposal.received_at,
			proposal.text,
		],
	)
}

fn read_asset_valuations(
	conn: &Connection,
	valuations: &mut BTreeMap<ValuationId, AssetValuation>,
) -> Result<(), CoreError> {
	ASSET_VALUATIONS.read(conn, |row| {
		let source: String = col(row, 4)?;
		let valuation = AssetValuation {
			id: ValuationId::new(col::<String>(row, 0)?),
			account: AccountId::new(col::<String>(row, 1)?),
			date: codec::date_of(col(row, 2)?)?,
			value: codec::money_of(col(row, 3)?),
			source: ValuationSource::from_stored(&source)
				.ok_or_else(|| format!("unknown source {source}"))?,
			note: col(row, 5)?,
			needs_review: flag(row, 6)?,
			previous_value: opt_money(row, 7)?,
			release: col(row, 8)?,
			created_at: col(row, 9)?,
		};
		valuations.insert(valuation.id.clone(), valuation);
		Ok(())
	})
}

fn read_ai_proposals(
	conn: &Connection,
	ai_proposals: &mut BTreeMap<ProposalId, AiProposal>,
) -> Result<(), CoreError> {
	AI_PROPOSALS.read(conn, |row| {
		let id = ProposalId::new(col::<String>(row, 0)?);
		let source: String = col(row, 1)?;
		ai_proposals.insert(
			id.clone(),
			AiProposal {
				id,
				source: ProposalSource::from_id(&source)
					.ok_or_else(|| format!("{source:?} isn\'t a proposal source"))?,
				received_at: col(row, 2)?,
				text: col(row, 3)?,
			},
		);
		Ok(())
	})
}

// ---- ai_proposal_decisions ----

pub(crate) const AI_PROPOSAL_DECISIONS: Table = Table {
	name: "ai_proposal_decisions",
	key: &["proposal_id", "change_id"],
	columns: &["decision"],
};

pub(crate) fn put_ai_decision(
	conn: &Connection,
	decision: &AiProposalDecision,
) -> Result<(), CoreError> {
	AI_PROPOSAL_DECISIONS.upsert(
		conn,
		params![
			decision.key.proposal.as_str(),
			decision.key.change,
			decision.decision.id(),
		],
	)
}

fn read_ai_decisions(
	conn: &Connection,
	ai_decisions: &mut BTreeMap<ProposalChangeKey, AiProposalDecision>,
) -> Result<(), CoreError> {
	AI_PROPOSAL_DECISIONS.read(conn, |row| {
		let key = ProposalChangeKey {
			proposal: ProposalId::new(col::<String>(row, 0)?),
			change: col(row, 1)?,
		};
		let decision: String = col(row, 2)?;
		ai_decisions.insert(
			key.clone(),
			AiProposalDecision {
				key,
				decision: ProposalDecision::from_id(&decision)
					.ok_or_else(|| format!("{decision:?} isn\'t a proposal decision"))?,
			},
		);
		Ok(())
	})
}

// ---- bill_occurrences ----

pub(crate) const BILL_OCCURRENCES: Table = Table {
	name: "bill_occurrences",
	key: &["bill_id", "date"],
	columns: &["amount", "paid_from"],
};

pub(crate) fn put_bill_occurrence(
	conn: &Connection,
	row: &BillOccurrence,
) -> Result<(), CoreError> {
	if let Some(problem) = row.problem() {
		return Err(CoreError::Internal(format!(
			"{} of bill {}: {problem}",
			row.date, row.bill
		)));
	}
	BILL_OCCURRENCES.upsert(
		conn,
		params![
			row.bill.as_str(),
			codec::date(row.date),
			codec::money(row.amount),
			codec::money(row.paid_from),
		],
	)
}

fn read_bill_occurrences(
	conn: &Connection,
	occurrences: &mut BTreeMap<(ScheduleId, CivilDate), BillOccurrence>,
) -> Result<(), CoreError> {
	BILL_OCCURRENCES.read(conn, |row| {
		let occurrence = BillOccurrence {
			bill: ScheduleId::new(col::<String>(row, 0)?),
			date: codec::date_of(col(row, 1)?)?,
			amount: codec::money_of(col(row, 2)?),
			paid_from: codec::money_of(col(row, 3)?),
		};
		if let Some(problem) = occurrence.problem() {
			return Err(problem.to_owned());
		}
		occurrences.insert((occurrence.bill.clone(), occurrence.date), occurrence);
		Ok(())
	})
}

// ---- bill_payments ----

pub(crate) const BILL_PAYMENTS: Table = Table {
	name: "bill_payments",
	key: &["transaction_id"],
	columns: &["bill_id", "date", "through", "undivided"],
};

pub(crate) fn put_bill_payment(conn: &Connection, row: &BillPayment) -> Result<(), CoreError> {
	BILL_PAYMENTS.upsert(
		conn,
		params![
			row.transaction.as_str(),
			row.bill.as_str(),
			codec::date(row.date),
			row.through.map(codec::date),
			row.undivided,
		],
	)
}

fn read_bill_payments(
	conn: &Connection,
	payments: &mut BTreeMap<TransactionId, BillPayment>,
) -> Result<(), CoreError> {
	BILL_PAYMENTS.read(conn, |row| {
		let payment = BillPayment {
			transaction: TransactionId::new(col::<String>(row, 0)?),
			bill: ScheduleId::new(col::<String>(row, 1)?),
			date: codec::date_of(col(row, 2)?)?,
			through: col::<Option<i64>>(row, 3)?
				.map(codec::date_of)
				.transpose()?,
			undivided: col(row, 4)?,
		};
		payments.insert(payment.transaction.clone(), payment);
		Ok(())
	})
}

// ---- account_interest ----

pub(crate) const ACCOUNT_INTEREST: Table = Table {
	name: "account_interest",
	key: &["account_id"],
	columns: &[
		"active",
		"posting",
		"interest_day",
		"paid_every",
		"compounding",
		"loan_method",
		"category_id",
		"accrue_from",
		"periods_from",
		"unpaid_at_start",
		"unpaid_asked_on",
		"rate_check_months",
		"rate_confirmed_on",
		"remind_on",
		"known_balance",
		"known_balance_on",
		"earlier_balance",
		"earlier_balance_on",
		"left_unpaid",
		"left_unpaid_on",
		"last_paid_on",
		"first_due_on",
		"interest_included_through",
		"set_up_paid_on",
	],
};

pub(crate) fn put_account_interest(
	conn: &Connection,
	row: &AccountInterest,
) -> Result<(), CoreError> {
	if let Some(problem) = row.problem() {
		return Err(CoreError::Internal(format!(
			"interest on {}: {problem}",
			row.account
		)));
	}
	let kind = InterestColumns::of(&row.kind);
	let (known, known_on) = split_balance(row.known_balance);
	let (earlier, earlier_on) = split_balance(row.earlier_balance);
	let (left, left_on) = split_balance(row.left_unpaid);
	ACCOUNT_INTEREST.upsert(
		conn,
		params![
			row.account.as_str(),
			row.active,
			kind.posting,
			row.interest_day,
			kind.paid_every,
			kind.compounding,
			kind.loan_method,
			kind.category,
			codec::date(row.accrue_from),
			codec::date(row.periods_from),
			money_value(row.unpaid_at_start),
			row.unpaid_asked_on.map(codec::date),
			row.rate_check_months,
			row.rate_confirmed_on.map(codec::date),
			row.remind_on.map(codec::date),
			known,
			known_on,
			earlier,
			earlier_on,
			left,
			left_on,
			row.last_paid.map(codec::date),
			row.first_due.map(codec::date),
			row.included_through.map(codec::date),
			row.set_up_paid.map(codec::date),
		],
	)
}

fn split_balance(known: Option<(CivilDate, Money)>) -> (Option<i64>, Option<i64>) {
	(
		known.map(|(_, amount)| codec::money(amount)),
		known.map(|(on, _)| codec::date(on)),
	)
}

fn read_account_interest(
	conn: &Connection,
	interest: &mut BTreeMap<AccountId, AccountInterest>,
) -> Result<(), CoreError> {
	ACCOUNT_INTEREST.read(conn, |row| {
		let day = |at| -> Result<Option<CivilDate>, String> {
			col::<Option<i64>>(row, at)?.map(codec::date_of).transpose()
		};
		let balance = |at| -> Result<Option<(CivilDate, Money)>, String> {
			Ok(day(at + 1)?.zip(opt_money(row, at)?))
		};
		let settings = AccountInterest {
			account: AccountId::new(col::<String>(row, 0)?),
			active: flag(row, 1)?,
			kind: InterestColumns {
				posting: &col::<String>(row, 2)?,
				paid_every: &col::<String>(row, 4)?,
				compounding: &col::<String>(row, 5)?,
				loan_method: col::<Option<String>>(row, 6)?.as_deref(),
				category: col::<Option<String>>(row, 7)?.as_deref(),
			}
			.kind()?,
			interest_day: col(row, 3)?,
			accrue_from: codec::date_of(col(row, 8)?)?,
			periods_from: codec::date_of(col(row, 9)?)?,
			unpaid_at_start: opt_money(row, 10)?,
			unpaid_asked_on: day(11)?,
			rate_check_months: col(row, 12)?,
			rate_confirmed_on: day(13)?,
			remind_on: day(14)?,
			known_balance: balance(15)?,
			earlier_balance: balance(17)?,
			last_paid: day(21)?,
			first_due: day(22)?,
			included_through: day(23)?,
			set_up_paid: day(24)?,
			left_unpaid: balance(19)?,
		};
		if let Some(problem) = settings.problem() {
			return Err(problem.to_owned());
		}
		interest.insert(settings.account.clone(), settings);
		Ok(())
	})
}

// ---- account_rates ----

pub(crate) const ACCOUNT_RATES: Table = Table {
	name: "account_rates",
	key: &["account_id", "effective_from"],
	columns: &["rate_e8", "basis", "waives_unpaid"],
};

/// 0 is from the beginning.
pub(crate) fn rate_start(from: Option<CivilDate>) -> i64 {
	from.map_or(0, codec::date)
}

pub(crate) fn put_account_rate(conn: &Connection, row: &AccountRate) -> Result<(), CoreError> {
	ACCOUNT_RATES.upsert(
		conn,
		params![
			row.account.as_str(),
			rate_start(row.from),
			row.rate_e8,
			row.basis.stored(),
			row.waives_unpaid,
		],
	)
}

fn read_account_rates(
	conn: &Connection,
	rates: &mut BTreeMap<(AccountId, Option<CivilDate>), AccountRate>,
) -> Result<(), CoreError> {
	ACCOUNT_RATES.read(conn, |row| {
		let from: i64 = col(row, 1)?;
		let rate = AccountRate {
			account: AccountId::new(col::<String>(row, 0)?),
			from: (from != 0).then(|| codec::date_of(from)).transpose()?,
			rate_e8: col(row, 2)?,
			basis: RateBasis::from_stored(&col::<String>(row, 3)?).ok_or("unknown rate basis")?,
			waives_unpaid: flag(row, 4)?,
		};
		rates.insert((rate.account.clone(), rate.from), rate);
		Ok(())
	})
}

// ---- interest_spans ----

pub(crate) const INTEREST_SPANS: Table = Table {
	name: "interest_spans",
	key: &["account_id", "starts"],
	columns: &["until", "capitalizes_on", "reason", "asked_paying"],
};

pub(crate) fn put_interest_span(conn: &Connection, row: &InterestSpan) -> Result<(), CoreError> {
	INTEREST_SPANS.upsert(
		conn,
		params![
			row.account.as_str(),
			codec::date(row.from),
			row.until.map(codec::date),
			row.capitalizes_on.map(codec::date),
			row.reason.stored(),
			row.asked_paying,
		],
	)
}

fn read_interest_spans(
	conn: &Connection,
	spans: &mut BTreeMap<(AccountId, CivilDate), InterestSpan>,
) -> Result<(), CoreError> {
	INTEREST_SPANS.read(conn, |row| {
		let day = |at| -> Result<Option<CivilDate>, String> {
			col::<Option<i64>>(row, at)?.map(codec::date_of).transpose()
		};
		let span = InterestSpan {
			account: AccountId::new(col::<String>(row, 0)?),
			from: codec::date_of(col(row, 1)?)?,
			until: day(2)?,
			capitalizes_on: day(3)?,
			reason: SpanReason::from_stored(&col::<String>(row, 4)?).ok_or("unknown reason")?,
			asked_paying: flag(row, 5)?,
		};
		spans.insert((span.account.clone(), span.from), span);
		Ok(())
	})
}

// ---- interest_periods ----

pub(crate) const INTEREST_PERIODS: Table = Table {
	name: "interest_periods",
	key: &["account_id", "period_end"],
	columns: &[
		"period_start",
		"status",
		"transaction_id",
		"computed",
		"holds_from",
		"holds_through",
		"took_unpaid",
	],
};

pub(crate) fn put_interest_period(
	conn: &Connection,
	row: &InterestPeriod,
) -> Result<(), CoreError> {
	if let Some(problem) = row.problem() {
		return Err(CoreError::Internal(format!(
			"interest through {} on {}: {problem}",
			row.end, row.account
		)));
	}
	INTEREST_PERIODS.upsert(
		conn,
		params![
			row.account.as_str(),
			codec::date(row.end),
			codec::date(row.start),
			row.status.stored(),
			row.transaction.as_ref().map(TransactionId::as_str),
			money_value(row.computed),
			row.holds.map(|days| codec::date(days.from)),
			row.holds.map(|days| codec::date(days.through)),
			money_value(row.took_unpaid),
		],
	)
}

fn read_interest_periods(
	conn: &Connection,
	periods: &mut BTreeMap<(AccountId, CivilDate), InterestPeriod>,
) -> Result<(), CoreError> {
	INTEREST_PERIODS.read(conn, |row| {
		let period = InterestPeriod {
			account: AccountId::new(col::<String>(row, 0)?),
			end: codec::date_of(col(row, 1)?)?,
			start: codec::date_of(col(row, 2)?)?,
			status: PeriodStatus::from_stored(&col::<String>(row, 3)?).ok_or("unknown status")?,
			transaction: col::<Option<String>>(row, 4)?.map(TransactionId::new),
			computed: opt_money(row, 5)?,
			holds: match (opt_date(row, 6)?, opt_date(row, 7)?) {
				(Some(from), Some(through)) => Some(HeldDays { from, through }),
				_ => None,
			},
			took_unpaid: opt_money(row, 8)?,
		};
		if let Some(problem) = period.problem() {
			return Err(problem.to_owned());
		}
		periods.insert((period.account.clone(), period.end), period);
		Ok(())
	})
}

// ---- account_unpaid_figures ----

pub(crate) const UNPAID_FIGURES: Table = Table {
	name: "account_unpaid_figures",
	key: &["id"],
	columns: &[
		"account_id",
		"never_paid",
		"day",
		"figure",
		"status",
		"computed",
		"transaction_id",
	],
};

pub(crate) fn put_unpaid_figure(conn: &Connection, row: &UnpaidFigure) -> Result<(), CoreError> {
	if let Some(problem) = row.problem() {
		return Err(CoreError::Internal(format!(
			"unpaid interest {} on {}: {problem}",
			row.id, row.account
		)));
	}
	UNPAID_FIGURES.upsert(
		conn,
		params![
			row.id.as_str(),
			row.account.as_str(),
			row.never_paid,
			codec::date(row.day),
			money_value(Some(row.figure)),
			row.status.stored(),
			money_value(row.computed),
			row.transaction.as_ref().map(TransactionId::as_str),
		],
	)
}

fn read_unpaid_figures(
	conn: &Connection,
	figures: &mut BTreeMap<(AccountId, UnpaidFigureId), UnpaidFigure>,
) -> Result<(), CoreError> {
	UNPAID_FIGURES.read(conn, |row| {
		let figure = UnpaidFigure {
			id: UnpaidFigureId::new(col::<String>(row, 0)?),
			account: AccountId::new(col::<String>(row, 1)?),
			never_paid: flag(row, 2)?,
			day: codec::date_of(col(row, 3)?)?,
			figure: opt_money(row, 4)?.ok_or("an amount is missing")?,
			status: PeriodStatus::from_stored(&col::<String>(row, 5)?).ok_or("unknown status")?,
			computed: opt_money(row, 6)?,
			transaction: col::<Option<String>>(row, 7)?.map(TransactionId::new),
		};
		if let Some(problem) = figure.problem() {
			return Err(problem.to_owned());
		}
		figures.insert((figure.account.clone(), figure.id.clone()), figure);
		Ok(())
	})
}

// ---- cards ----

pub(crate) const CARDS: Table = Table {
	name: "cards",
	key: &["id"],
	columns: &[
		"kind",
		"account_id",
		"name",
		"design",
		"colorway",
		"picture",
		"expiry",
		"sort_order",
		"category_id",
		"follows_purchases",
		"last_four",
		"name_on_card",
		"put_away_on",
	],
};

pub(crate) fn put_card(conn: &Connection, card: &Card) -> Result<(), CoreError> {
	if let Some(problem) = card.problem() {
		return Err(CoreError::Internal(format!("card {}: {problem}", card.id)));
	}
	CARDS.upsert(
		conn,
		params![
			card.id.as_str(),
			codec::card_kind(card.kind),
			card.account.as_ref().map(AccountId::as_str),
			card.name,
			card.design,
			card.colorway,
			card.picture,
			card.expiry.map(CardExpiry::stored),
			card.sort_order,
			card.envelope.as_ref().map(CategoryId::as_str),
			card.follows_purchases,
			card.last_four,
			card.name_on_card,
			date_value(card.put_away_on),
		],
	)
}

fn read_cards(conn: &Connection, cards: &mut BTreeMap<CardId, Card>) -> Result<(), CoreError> {
	CARDS.read(conn, |row| {
		let card = Card {
			id: CardId::new(col::<String>(row, 0)?),
			kind: codec::card_kind_of(&col::<String>(row, 1)?)?,
			account: col::<Option<String>>(row, 2)?.map(AccountId::new),
			name: col(row, 3)?,
			design: col(row, 4)?,
			colorway: col(row, 5)?,
			picture: col(row, 6)?,
			expiry: col::<Option<String>>(row, 7)?
				.map(|text| CardExpiry::from_stored(&text).ok_or("its expiry isn't a date"))
				.transpose()?,
			sort_order: col(row, 8)?,
			envelope: col::<Option<String>>(row, 9)?.map(CategoryId::new),
			follows_purchases: flag(row, 10)?,
			last_four: col(row, 11)?,
			name_on_card: col(row, 12)?,
			put_away_on: opt_date(row, 13)?,
		};
		match card.problem() {
			Some(problem) => Err(problem.to_owned()),
			None => {
				cards.insert(card.id.clone(), card);
				Ok(())
			}
		}
	})
}

// ---- card_moves ----

pub(crate) const CARD_MOVES: Table = Table {
	name: "card_moves",
	key: &["transaction_id"],
	columns: &[
		"account_id",
		"other_account_id",
		"category_id",
		"other_category_id",
		"month",
		"amount",
		"owed",
	],
};

pub(crate) fn put_card_move(conn: &Connection, row: &CardMove) -> Result<(), CoreError> {
	CARD_MOVES.upsert(
		conn,
		params![
			row.transaction.as_str(),
			row.account.as_str(),
			row.other_account.as_ref().map(AccountId::as_str),
			row.envelope.as_str(),
			row.other.as_ref().map(CategoryId::as_str),
			codec::month(row.month),
			codec::money(row.amount),
			codec::money(row.owed),
		],
	)
}

fn read_card_moves(
	conn: &Connection,
	moves: &mut BTreeMap<TransactionId, CardMove>,
) -> Result<(), CoreError> {
	CARD_MOVES.read(conn, |row| {
		let transaction = TransactionId::new(col::<String>(row, 0)?);
		moves.insert(
			transaction.clone(),
			CardMove {
				transaction,
				account: AccountId::new(col::<String>(row, 1)?),
				other_account: col::<Option<String>>(row, 2)?.map(AccountId::new),
				envelope: CategoryId::new(col::<String>(row, 3)?),
				other: col::<Option<String>>(row, 4)?.map(CategoryId::new),
				month: codec::month_of(col(row, 5)?)?,
				amount: codec::money_of(col(row, 6)?),
				owed: codec::money_of(col(row, 7)?),
			},
		);
		Ok(())
	})
}

// ---- the whole budget ----

/// Writes every map of `data` into empty native tables. The caller holds
/// the transaction.
pub(crate) fn write_budget(conn: &Connection, data: &BudgetData) -> Result<(), CoreError> {
	let BudgetData {
		budget_type,
		accounts,
		account_groups,
		category_groups,
		categories,
		payees,
		transactions,
		budget_cells,
		holds,
		rules,
		schedules,
		tags,
		notes,
		category_mapping,
		payee_mapping,
		category_meta,
		account_meta,
		transaction_meta,
		loan_payment_parts,
		bill_occurrences,
		bill_payments,
		account_interest,
		account_rates,
		interest_spans,
		interest_periods,
		unpaid_figures,
		tax_tags,
		settings,
		schedule_json_paths,
		schedule_meta,
		format,
		goals,
		custom_reports,
		dashboard_pages,
		widgets,
		scenarios,
		widget_overrides,
		migration_applied,
		account_types,
		category_templates,
		account_identities,
		category_emoji,
		import_sources,
		asset_valuations,
		report_cards,
		statement_packets,
		pins,
		value_updates,
		local_time: _,
		ai_proposals,
		ai_decisions,
		cards,
		card_moves,
	} = data;
	put_budget_type(conn, *budget_type)?;
	put_format(conn, format)?;
	macro_rules! each {
		($($field:ident => $put:expr),* $(,)?) => {$(
			for (key, value) in $field {
				$put(key, value)?;
			}
		)*};
	}
	each!(
		accounts => |key, row: &Account| { same_key("account", key, &row.id)?; put_account(conn, row) },
		account_groups => |key, row: &AccountGroup| { same_key("account group", key, &row.id)?; put_account_group(conn, row) },
		category_groups => |key, row: &CategoryGroup| { same_key("category group", key, &row.id)?; put_category_group(conn, row) },
		categories => |key, row: &Category| { same_key("category", key, &row.id)?; put_category(conn, row) },
		payees => |key, row: &Payee| { same_key("payee", key, &row.id)?; put_payee(conn, row) },
		transactions => |key, row: &Transaction| {
			same_key("transaction", key, &row.id)?;
			if value_updates.contains_key(key) { Ok(()) } else { put_transaction(conn, row) }
		},
		budget_cells => |key: &(YearMonth, CategoryId), row: &BudgetCell| {
			same_key("budget cell", key, &(row.month, row.category.clone()))?;
			put_budget_cell(conn, row)
		},
		holds => |month: &YearMonth, amount: &Option<Money>| put_hold(conn, *month, *amount),
		rules => |key, row: &Rule| { same_key("rule", key, &row.id)?; put_rule(conn, row) },
		schedules => |key, row: &Schedule| { same_key("schedule", key, &row.id)?; put_schedule(conn, row) },
		tags => |key, row: &Tag| { same_key("tag", key, &row.id)?; put_tag(conn, row) },
		notes => |id: &String, note: &Option<String>| put_note(conn, id, note.as_deref()),
		category_mapping => |from: &CategoryId, to: &CategoryId| put_mapping(conn, &CATEGORY_MAPPING, from.as_str(), to.as_str()),
		payee_mapping => |from: &PayeeId, to: &PayeeId| put_mapping(conn, &PAYEE_MAPPING, from.as_str(), to.as_str()),
		category_meta => |key, meta| put_category_meta(conn, key, meta),
		account_meta => |key, meta| put_account_meta(conn, key, meta),
		transaction_meta => |key, meta| put_transaction_meta(conn, key, meta),
		loan_payment_parts => |key, row: &LoanPaymentPart| { same_key("loan payment part", key, &row.id)?; put_loan_payment_part(conn, row) },
		tax_tags => |tag: &String, bucket: &String| TAX_TAGS.upsert(conn, params![tag, bucket]),
		settings => |key: &SettingKey, value: &String| SETTINGS.upsert(conn, params![key.id(), value]),
		schedule_json_paths => |key, paths| put_schedule_json_paths(conn, key, paths),
		schedule_meta => |key, meta| put_schedule_meta(conn, key, meta),
		bill_occurrences => |_key, row| put_bill_occurrence(conn, row),
		bill_payments => |key, row: &BillPayment| { same_key("bill payment", key, &row.transaction)?; put_bill_payment(conn, row) },
		account_interest => |key, row: &AccountInterest| { same_key("account interest", key, &row.account)?; put_account_interest(conn, row) },
		account_rates => |_key, row| put_account_rate(conn, row),
		interest_spans => |_key, row| put_interest_span(conn, row),
		interest_periods => |_key, row| put_interest_period(conn, row),
		unpaid_figures => |_key, row| put_unpaid_figure(conn, row),
		goals => |key, row: &Goal| { same_key("goal", key, &row.id)?; put_goal(conn, row) },
		custom_reports => |key, row: &CustomReportRow| { same_key("custom report", key, &row.id)?; put_custom_report(conn, row) },
		dashboard_pages => |key, row: &DashboardPage| { same_key("dashboard page", key, &row.id)?; put_dashboard_page(conn, row) },
		widgets => |key, row: &Widget| { same_key("widget", key, &row.id)?; put_widget(conn, row) },
		scenarios => |key, row: &Scenario| { same_key("scenario", key, &row.id)?; put_scenario(conn, row) },
		widget_overrides => |key, row: &WidgetOverride| { same_key("widget override", key, &row.widget)?; put_widget_override(conn, row) },
		migration_applied => |key, row: &MigrationApplied| { same_key("migration record", key, &row.key)?; put_migration_applied(conn, row) },
		account_types => |key: &AccountId, kind: &String| ACCOUNT_TYPES.upsert(conn, params![key.as_str(), kind]),
		category_templates => |key: &CategoryId, templates: &CategoryTemplates| {
			CATEGORY_TEMPLATES.upsert(conn, params![key.as_str(), templates.goal_def, templates.template_settings])
		},
		account_identities => |key, identity| put_account_identity(conn, key, identity),
		category_emoji => |key, emoji| put_category_emoji(conn, key, emoji),
		import_sources => |key, source| put_import_source(conn, key, source),
		statement_packets => |key: &i32, content: &String| put_statement_packet(conn, *key, content),
		pins => |key: &String, position: &i64| put_pin(conn, key, *position),
		report_cards => |key, row: &ReportCard| { same_key("report card", key, &row.id)?; put_report_card(conn, row) },
		asset_valuations => |key, row: &AssetValuation| { same_key("asset valuation", key, &row.id)?; put_asset_valuation(conn, row) },
		ai_proposals => |key, row: &AiProposal| { same_key("AI proposal", key, &row.id)?; put_ai_proposal(conn, row) },
		ai_decisions => |key, row: &AiProposalDecision| { same_key("AI proposal decision", key, &row.key)?; put_ai_decision(conn, row) },
		cards => |key, row: &Card| { same_key("card", key, &row.id)?; put_card(conn, row) },
		card_moves => |key, row: &CardMove| { same_key("card set-aside", key, &row.transaction)?; put_card_move(conn, row) },
	);
	Ok(())
}

/// Reads every table back into a `BudgetData`.
pub(crate) fn read_budget(conn: &Connection) -> Result<BudgetData, CoreError> {
	let mut data = BudgetData::empty(BudgetType::Envelope);
	let BudgetData {
		budget_type,
		accounts,
		account_groups,
		category_groups,
		categories,
		payees,
		transactions,
		budget_cells,
		holds,
		rules,
		schedules,
		tags,
		notes,
		category_mapping,
		payee_mapping,
		category_meta,
		account_meta,
		transaction_meta,
		loan_payment_parts,
		bill_occurrences,
		bill_payments,
		account_interest,
		account_rates,
		interest_spans,
		interest_periods,
		unpaid_figures,
		tax_tags,
		settings,
		schedule_json_paths,
		schedule_meta,
		format,
		goals,
		custom_reports,
		dashboard_pages,
		widgets,
		scenarios,
		widget_overrides,
		migration_applied,
		account_types,
		category_templates,
		account_identities,
		category_emoji,
		import_sources,
		asset_valuations,
		report_cards,
		statement_packets,
		pins,
		value_updates: _,
		local_time: _,
		ai_proposals,
		ai_decisions,
		cards,
		card_moves,
	} = &mut data;
	read_budget_row(conn, budget_type, format)?;
	read_accounts(conn, accounts)?;
	read_account_groups(conn, account_groups)?;
	read_category_groups(conn, category_groups)?;
	read_categories(conn, categories)?;
	read_payees(conn, payees)?;
	read_transactions(conn, transactions)?;
	read_budget_cells(conn, budget_cells)?;
	read_holds(conn, holds)?;
	read_rules(conn, rules)?;
	read_schedules(conn, schedules)?;
	read_tags(conn, tags)?;
	read_notes(conn, notes)?;
	read_mappings(conn, category_mapping, payee_mapping)?;
	read_category_meta(conn, category_meta)?;
	read_account_meta(conn, account_meta)?;
	read_transaction_meta(conn, transaction_meta)?;
	read_loan_payment_parts(conn, loan_payment_parts)?;
	read_tax_tags(conn, tax_tags)?;
	read_settings(conn, settings)?;
	read_schedule_json_paths(conn, schedule_json_paths)?;
	read_schedule_meta(conn, schedule_meta)?;
	read_bill_occurrences(conn, bill_occurrences)?;
	read_bill_payments(conn, bill_payments)?;
	read_account_interest(conn, account_interest)?;
	read_account_rates(conn, account_rates)?;
	read_interest_spans(conn, interest_spans)?;
	read_interest_periods(conn, interest_periods)?;
	read_unpaid_figures(conn, unpaid_figures)?;
	read_goals(conn, goals)?;
	read_custom_reports(conn, custom_reports)?;
	read_dashboard_pages(conn, dashboard_pages)?;
	read_widgets(conn, widgets)?;
	read_scenarios(conn, scenarios)?;
	read_widget_overrides(conn, widget_overrides)?;
	read_migration_applied(conn, migration_applied)?;
	read_account_types(conn, account_types)?;
	read_category_templates(conn, category_templates)?;
	read_account_identities(conn, account_identities)?;
	read_category_emoji(conn, category_emoji)?;
	read_import_sources(conn, import_sources)?;
	read_asset_valuations(conn, asset_valuations)?;
	read_report_cards(conn, report_cards)?;
	read_statement_packets(conn, statement_packets)?;
	read_pins(conn, pins)?;
	read_ai_proposals(conn, ai_proposals)?;
	read_ai_decisions(conn, ai_decisions)?;
	read_cards(conn, cards)?;
	read_card_moves(conn, card_moves)?;
	Ok(data)
}

/// Every table that mirrors a `BudgetData` map, for the docs test.
#[cfg(test)]
pub(crate) fn mirrored_tables() -> BTreeMap<&'static str, usize> {
	[
		&BUDGET,
		&ACCOUNTS,
		&ACCOUNT_GROUPS,
		&CATEGORY_GROUPS,
		&CATEGORIES,
		&PAYEES,
		&TRANSACTIONS,
		&BUDGET_CELLS,
		&HOLDS,
		&RULES,
		&SCHEDULES,
		&SCHEDULE_JSON_PATHS,
		&SCHEDULE_META,
		&TAGS,
		&NOTES,
		&CATEGORY_MAPPING,
		&PAYEE_MAPPING,
		&CATEGORY_META,
		&ACCOUNT_TREATMENT,
		&LOAN_TERMS,
		&TRANSACTION_META,
		&LOAN_PAYMENT_PARTS,
		&TAX_TAGS,
		&SETTINGS,
		&GOALS,
		&CUSTOM_REPORTS,
		&DASHBOARD_PAGES,
		&WIDGETS,
		&SCENARIOS,
		&SCENARIO_EVENTS,
		&WIDGET_OVERRIDES,
		&MIGRATION_APPLIED,
		&ACCOUNT_TYPES,
		&CATEGORY_TEMPLATES,
		&ACCOUNT_IDENTITIES,
		&CATEGORY_EMOJI,
		&IMPORT_SOURCES,
		&ASSET_VALUATIONS,
		&REPORT_CARDS,
		&STATEMENT_PACKETS,
		&BUDGET_PINS,
		&AI_PROPOSALS,
		&AI_PROPOSAL_DECISIONS,
		&BILL_OCCURRENCES,
		&BILL_PAYMENTS,
		&CARDS,
		&CARD_MOVES,
	]
	.into_iter()
	.map(|table| (table.name, table.width()))
	.collect()
}
