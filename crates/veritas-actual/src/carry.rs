//! What an Actual export adds for a person to read in Actual, and what it
//! records so an edit made there can be told apart when the file comes back
//! (docs/export-audit.md 4 and 7, docs/finance/import-export.md EXP-6).

use std::collections::{BTreeMap, BTreeSet};

use rusqlite::types::Value;
use rusqlite::{Connection, OptionalExtension, params};
use veritas_domain::{
	AccountId, BudgetData, CoreError, GoalId, GoalNote, ImportSource, LOAN_INTEREST_NOTE, Money,
	ScheduleId, TagId, TransactionId, goal_note, note_template_names, stored_template_names,
};

use crate::connection::storage;
use crate::load::{column_or_null, table_exists};

/// What an export writes into Actual's own fields, where Actual has nothing.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ActualAdditions {
	/// The `Veritas:` line for each note, by note id (EXA-8, EXA-9).
	pub note_lines: BTreeMap<String, String>,
	/// Names for schedules that have none (EXA 7.3).
	pub schedule_names: BTreeMap<ScheduleId, String>,
	pub budget_name: Option<String>,
	/// Actual's `dateFormat` and `firstDayOfWeekIdx`.
	pub date_format: Option<String>,
	pub first_day_of_week: Option<String>,
	/// Each loan's rate today in basis points, only for reading (INT-13).
	pub loan_rates_bps: BTreeMap<AccountId, i64>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct GoalMark {
	/// The category's own `hidden` flag at export.
	pub hidden: Option<bool>,
	/// `#goal` lines in the envelope's note at export.
	pub lines: Option<i64>,
	/// The amount on the note's one readable `#goal` line at export.
	pub line: Option<Money>,
}

/// What the file says its export recorded. A file from before a mark existed
/// has none, and comes back as it was.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ExportMarks {
	pub goals: BTreeMap<GoalId, GoalMark>,
	pub tag_ids: BTreeMap<String, TagId>,
	/// Names the export gave to schedules that had none.
	pub schedule_names: BTreeMap<ScheduleId, String>,
}

struct ExportedNote {
	line: Option<String>,
	before: Option<String>,
	declined: bool,
}

const MISSING: &str = "missing";
const NULL: &str = "null";
const TEXT: &str = "text";

fn composed(text: &str, line: &str) -> String {
	if text.is_empty() {
		line.to_owned()
	} else {
		format!("{text}\n\n{line}")
	}
}

/// Actual's note editor can end a line with `\r\n`.
fn is_line(written: &str, line: &str) -> bool {
	written.strip_suffix('\r').unwrap_or(written) == line
}

fn has_line(note: Option<&str>, line: &str) -> bool {
	note.is_some_and(|text| text.split('\n').any(|written| is_line(written, line)))
}

/// `note` without the export's line: the text it was built from when nothing
/// around it changed, else the text without that line and the blank one before it.
fn without_line(note: &str, line: &str) -> String {
	if is_line(note, line) {
		return String::new();
	}
	if let Some(text) = note
		.strip_suffix(line)
		.and_then(|rest| rest.strip_suffix("\n\n"))
	{
		return text.to_owned();
	}
	let mut lines: Vec<&str> = note.split('\n').collect();
	if let Some(at) = lines.iter().rposition(|written| is_line(written, line)) {
		lines.remove(at);
		if at > 0 && lines[at - 1].trim().is_empty() {
			lines.remove(at - 1);
		}
		if at >= lines.len()
			&& let Some(last) = lines.last_mut()
		{
			*last = last.strip_suffix('\r').unwrap_or(last);
		}
	}
	lines.join("\n")
}

/// A note before the export added its line.
enum Original {
	Missing,
	Text(Option<String>),
}

impl ExportedNote {
	/// `None` when the note has no line to take out, or it's the person's now.
	fn original(&self, note: Option<&str>) -> Option<Original> {
		let line = self.line.as_deref().filter(|_| !self.declined)?;
		let note = note.filter(|note| has_line(Some(note), line))?;
		let text = without_line(note, line);
		Some(match self.before.as_deref() {
			Some(MISSING) if text.is_empty() => Original::Missing,
			Some(NULL) if text.is_empty() => Original::Text(None),
			_ => Original::Text(Some(text)),
		})
	}
}

fn note_text(conn: &Connection, id: &str) -> Result<Option<String>, CoreError> {
	Ok(conn
		.query_row("SELECT note FROM notes WHERE id = ?1", [id], |row| {
			row.get(0)
		})
		.optional()
		.map_err(storage)?
		.flatten())
}

fn exported_notes(conn: &Connection) -> Result<BTreeMap<String, ExportedNote>, CoreError> {
	if !table_exists(conn, "veritas_export_note")? {
		return Ok(BTreeMap::new());
	}
	conn.prepare("SELECT note_id, line, before, declined FROM veritas_export_note")
		.and_then(|mut statement| {
			statement
				.query_map([], |row| {
					Ok((
						row.get(0)?,
						ExportedNote {
							line: row.get(1)?,
							before: row.get(2)?,
							declined: row.get::<_, Option<i64>>(3)?.unwrap_or(0) != 0,
						},
					))
				})?
				.collect()
		})
		.map_err(storage)
}

/// The notes whose line was edited or deleted in Actual. It's theirs now, so
/// no export writes one there again (EXA-11).
pub(crate) fn declined_notes(conn: &Connection) -> Result<BTreeSet<String>, CoreError> {
	let mut declined = BTreeSet::new();
	for (id, exported) in exported_notes(conn)? {
		let note = note_text(conn, &id)?;
		let is_there = exported
			.line
			.is_some_and(|line| has_line(note.as_deref(), &line));
		if exported.declined || !is_there {
			declined.insert(id);
		}
	}
	Ok(declined)
}

impl ExportMarks {
	pub(crate) fn read(conn: &Connection) -> Result<Self, CoreError> {
		let mut marks = ExportMarks::default();
		if table_exists(conn, "veritas_goal")? {
			let column = |name| column_or_null(conn, "veritas_goal", name);
			let sql = format!(
				"SELECT id, {}, {}, {} FROM veritas_goal",
				column("exported_hidden")?,
				column("goal_line_count")?,
				column("goal_line_cents")?
			);
			marks.goals = conn
				.prepare(&sql)
				.and_then(|mut statement| {
					statement
						.query_map([], |row| {
							Ok((
								GoalId::new(row.get::<_, String>(0)?),
								GoalMark {
									hidden: row.get::<_, Option<i64>>(1)?.map(|hidden| hidden != 0),
									lines: row.get(2)?,
									line: row.get::<_, Option<i64>>(3)?.map(Money::from_minor),
								},
							))
						})?
						.collect()
				})
				.map_err(storage)?;
		}
		if table_exists(conn, "veritas_tax_tag")? {
			let id = column_or_null(conn, "veritas_tax_tag", "tag_id")?;
			for (tag, id) in pairs(
				conn,
				&format!("SELECT tag, {id} FROM veritas_tax_tag WHERE {id} IS NOT NULL"),
			)? {
				marks.tag_ids.insert(tag, TagId::new(id));
			}
		}
		if table_exists(conn, "veritas_schedule_meta")? {
			let name = column_or_null(conn, "veritas_schedule_meta", "exported_name")?;
			for (id, name) in pairs(
				conn,
				&format!(
					"SELECT schedule_id, {name} FROM veritas_schedule_meta WHERE {name} IS NOT NULL"
				),
			)? {
				marks.schedule_names.insert(ScheduleId::new(id), name);
			}
		}
		Ok(marks)
	}
}

/// The note an export gives the interest we added to a loan, so the row is
/// still known if the file loses its record (INT-13).
fn marked(note: Option<&str>) -> String {
	match note {
		None => LOAN_INTEREST_NOTE.to_owned(),
		Some(note) => format!("{note} {LOAN_INTEREST_NOTE}"),
	}
}

/// `None` when the note has no mark.
fn unmarked(note: Option<&str>) -> Option<Option<String>> {
	let before = note?.strip_suffix(LOAN_INTEREST_NOTE)?;
	if before.is_empty() {
		return Some(None);
	}
	Some(Some(before.strip_suffix(' ')?.to_owned()))
}

fn loan_interest_rows(data: &BudgetData) -> Vec<TransactionId> {
	data.added_interest_rows()
		.filter(|entry| {
			data.account_interest
				.get(&entry.row.account)
				.is_some_and(|settings| settings.is_loan())
		})
		.map(|entry| entry.row.id.clone())
		.collect()
}

fn write_interest_notes(conn: &Connection, budget: &BudgetData) -> Result<(), CoreError> {
	for id in loan_interest_rows(budget) {
		let note = budget.transactions[&id].notes.as_deref();
		conn.execute(
			"UPDATE transactions SET notes = ?2 WHERE id = ?1",
			[id.as_str(), &marked(note)],
		)
		.map_err(storage)?;
	}
	Ok(())
}

fn remove_interest_notes(conn: &Connection) -> Result<(), CoreError> {
	if !table_exists(conn, "veritas_account_interest")? {
		return Ok(());
	}
	for table in ["veritas_interest_period", "veritas_unpaid_figure"] {
		if !table_exists(conn, table)? {
			continue;
		}
		let notes = pairs(
			conn,
			&format!(
				"SELECT t.id, t.notes FROM transactions t
				 JOIN {table} p ON p.transaction_id = t.id
				 JOIN veritas_account_interest a ON a.account_id = p.account_id
				 WHERE a.loan_method IS NOT NULL AND typeof(t.notes) = 'text'"
			),
		)?;
		for (id, note) in notes {
			if let Some(note) = unmarked(Some(&note)) {
				conn.execute(
					"UPDATE transactions SET notes = ?2 WHERE id = ?1",
					params![id, note],
				)
				.map_err(storage)?;
			}
		}
	}
	Ok(())
}

fn pairs(conn: &Connection, sql: &str) -> Result<Vec<(String, String)>, CoreError> {
	conn.prepare(sql)
		.and_then(|mut statement| {
			statement
				.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))?
				.collect()
		})
		.map_err(storage)
}

/// Takes what the export added back out of what was read from its file, so
/// an untouched file reads as the budget it came from.
pub(crate) fn remove_additions(
	conn: &Connection,
	marks: &ExportMarks,
	data: &mut BudgetData,
) -> Result<(), CoreError> {
	for (id, exported) in exported_notes(conn)? {
		let note = data.notes.get(&id).and_then(Option::as_deref);
		match exported.original(note) {
			Some(Original::Missing) => {
				data.notes.remove(&id);
			}
			Some(Original::Text(text)) => {
				data.notes.insert(id, text);
			}
			None => {}
		}
	}
	for (id, exported) in &marks.schedule_names {
		// A template written in Actual finds the bill by this name.
		if template_names(conn, exported)? {
			continue;
		}
		if let Some(schedule) = data.schedules.get_mut(id)
			&& schedule.name.as_ref() == Some(exported)
		{
			schedule.name = None;
		}
	}
	for id in loan_interest_rows(data) {
		if let Some(row) = data.transactions.get_mut(&id)
			&& let Some(note) = unmarked(row.notes.as_deref())
		{
			row.notes = note;
		}
	}
	Ok(())
}

/// The same in the file itself, before a replay onto it: a note the last
/// export made is a row the budget never had, and a replay deletes none.
pub(crate) fn remove_additions_from_file(conn: &mut Connection) -> Result<(), CoreError> {
	let notes = exported_notes(conn)?;
	let names = ExportMarks::read(conn)?.schedule_names;
	let tx = conn.transaction().map_err(storage)?;
	for (id, exported) in notes {
		match exported.original(note_text(&tx, &id)?.as_deref()) {
			Some(Original::Missing) => tx.execute("DELETE FROM notes WHERE id = ?1", [&id]),
			Some(Original::Text(text)) => tx.execute(
				"UPDATE notes SET note = ?2 WHERE id = ?1",
				params![id, text],
			),
			None => continue,
		}
		.map_err(storage)?;
	}
	for (id, name) in names {
		if template_names(&tx, &name)? {
			continue;
		}
		tx.execute(
			"UPDATE schedules SET name = NULL WHERE id = ?1 AND name = ?2",
			[id.as_str(), &name],
		)
		.map_err(storage)?;
	}
	remove_interest_notes(&tx)?;
	tx.commit().map_err(storage)
}

fn template_names(conn: &Connection, name: &str) -> Result<bool, CoreError> {
	let texts = |sql| -> Result<Vec<String>, CoreError> {
		conn.prepare(sql)
			.and_then(|mut statement| statement.query_map([], |row| row.get(0))?.collect())
			.map_err(storage)
	};
	Ok(texts("SELECT note FROM notes WHERE typeof(note) = 'text'")?
		.iter()
		.any(|note| note_template_names(note, name))
		|| texts("SELECT goal_def FROM categories WHERE typeof(goal_def) = 'text'")?
			.iter()
			.any(|stored| stored_template_names(stored, name)))
}

/// Bank ids Actual has for rows no Veritas import brought in, so importing
/// that bank file here skips them (EXA 7.2). Actual matches live rows only,
/// and never a split's parts.
pub(crate) fn add_bank_ids(conn: &Connection, data: &mut BudgetData) -> Result<(), CoreError> {
	let ids = pairs(
		conn,
		"SELECT id, financial_id FROM transactions
		 WHERE typeof(financial_id) = 'text' AND financial_id <> ''
		   AND tombstone = 0 AND isChild = 0",
	)?;
	for (id, bank_id) in ids {
		let id = TransactionId::new(id);
		let Some(row) = data.transactions.get(&id) else {
			continue;
		};
		let account = row.account.clone();
		data.import_sources
			.entry(id)
			.or_insert_with(|| ImportSource {
				provider: ImportSource::ACTUAL.to_owned(),
				account,
				external_id: Some(bank_id),
				fingerprint: None,
				batch: ImportSource::ACTUAL.to_owned(),
			});
	}
	Ok(())
}

/// Writes the additions and the marks into the replayed file. `declined` is
/// what [`declined_notes`] found in the origin before the replay.
pub(crate) fn write(
	conn: &mut Connection,
	budget: &BudgetData,
	additions: &ActualAdditions,
	declined: &BTreeSet<String>,
) -> Result<(), CoreError> {
	let tx = conn.transaction().map_err(storage)?;
	write_notes(&tx, budget, additions, declined)?;
	write_goal_marks(&tx, budget)?;
	write_tag_ids(&tx, budget)?;
	write_schedule_names(&tx, budget, additions)?;
	write_bank_ids(&tx, budget)?;
	write_loan_rates(&tx, additions)?;
	write_interest_notes(&tx, budget)?;
	let has_preferences = table_exists(&tx, "preferences")?;
	for (id, value) in [
		("dateFormat", &additions.date_format),
		("firstDayOfWeekIdx", &additions.first_day_of_week),
	] {
		if let Some(value) = value.as_ref().filter(|_| has_preferences) {
			tx.execute(
				"INSERT INTO preferences (id, value) VALUES (?1, ?2)
				 ON CONFLICT (id) DO UPDATE SET value = excluded.value WHERE preferences.value IS NULL",
				[id, value],
			)
			.map_err(storage)?;
		}
	}
	tx.commit().map_err(storage)
}

fn write_notes(
	conn: &Connection,
	budget: &BudgetData,
	additions: &ActualAdditions,
	declined: &BTreeSet<String>,
) -> Result<(), CoreError> {
	conn.execute("DELETE FROM veritas_export_note", [])
		.map_err(storage)?;
	for id in declined {
		conn.execute(
			"INSERT INTO veritas_export_note (note_id, declined) VALUES (?1, 1)",
			[id],
		)
		.map_err(storage)?;
	}
	for (id, line) in &additions.note_lines {
		if declined.contains(id) {
			continue;
		}
		if line.contains(['#', '\n', '\r']) {
			return Err(CoreError::Internal(format!(
				"the Veritas line for note {id} can't go into a note"
			)));
		}
		let note = budget.notes.get(id);
		let (before, text) = match note {
			None => (MISSING, ""),
			Some(None) => (NULL, ""),
			Some(Some(text)) => (TEXT, text.as_str()),
		};
		conn.execute(
			"INSERT INTO notes (id, note) VALUES (?1, ?2)
			 ON CONFLICT (id) DO UPDATE SET note = excluded.note",
			[id, &composed(text, line)],
		)
		.map_err(storage)?;
		conn.execute(
			"INSERT INTO veritas_export_note (note_id, line, before, declined) VALUES (?1, ?2, ?3, 0)",
			[id.as_str(), line, before],
		)
		.map_err(storage)?;
	}
	Ok(())
}

fn write_goal_marks(conn: &Connection, budget: &BudgetData) -> Result<(), CoreError> {
	for goal in budget.goals.values() {
		let hidden = budget
			.categories
			.get(&goal.category)
			.map(|category| i64::from(category.hidden));
		let note = budget
			.notes
			.get(goal.category.as_str())
			.and_then(Option::as_deref);
		let (count, cents) = match goal_note(note) {
			GoalNote::None => (0, Value::Null),
			GoalNote::Amount(amount) => (1, Value::Integer(amount.minor())),
			GoalNote::Unreadable => (1, Value::Null),
			GoalNote::Several => (2, Value::Null),
		};
		conn.execute(
			"UPDATE veritas_goal SET exported_hidden = ?2, goal_line_count = ?3, goal_line_cents = ?4
			 WHERE id = ?1",
			params![goal.id.as_str(), hidden, count, cents],
		)
		.map_err(storage)?;
	}
	Ok(())
}

fn write_tag_ids(conn: &Connection, budget: &BudgetData) -> Result<(), CoreError> {
	for tag in budget.tax_tags.keys() {
		let id = budget
			.tags
			.values()
			.find(|row| !row.tombstone && row.name == *tag)
			.map(|row| row.id.as_str());
		conn.execute(
			"UPDATE veritas_tax_tag SET tag_id = ?2 WHERE tag = ?1",
			params![tag, id],
		)
		.map_err(storage)?;
	}
	Ok(())
}

fn write_schedule_names(
	conn: &Connection,
	budget: &BudgetData,
	additions: &ActualAdditions,
) -> Result<(), CoreError> {
	conn.execute("UPDATE veritas_schedule_meta SET exported_name = NULL", [])
		.map_err(storage)?;
	for (id, name) in &additions.schedule_names {
		let is_empty = budget
			.schedules
			.get(id)
			.is_some_and(|schedule| !schedule.tombstone && schedule.name.is_none());
		if !is_empty || !budget.schedule_meta.contains_key(id) {
			continue;
		}
		conn.execute(
			"UPDATE schedules SET name = ?2 WHERE id = ?1",
			[id.as_str(), name],
		)
		.map_err(storage)?;
		conn.execute(
			"UPDATE veritas_schedule_meta SET exported_name = ?2 WHERE schedule_id = ?1",
			[id.as_str(), name],
		)
		.map_err(storage)?;
	}
	Ok(())
}

fn write_loan_rates(conn: &Connection, additions: &ActualAdditions) -> Result<(), CoreError> {
	for (account, bps) in &additions.loan_rates_bps {
		conn.execute(
			"UPDATE veritas_account_meta SET loan_rate_bps = ?2 WHERE account_id = ?1",
			params![account.as_str(), bps],
		)
		.map_err(storage)?;
	}
	Ok(())
}

/// Actual looks for the same `FITID` when it imports an OFX file
/// (`lc/server/transactions/import/parse-file.ts:284`), in the row's own account.
fn write_bank_ids(conn: &Connection, budget: &BudgetData) -> Result<(), CoreError> {
	let mut statement = conn
		.prepare(
			"UPDATE transactions SET financial_id = ?2
			 WHERE id = ?1 AND acct = ?3 AND financial_id IS NULL AND tombstone = 0 AND isChild = 0",
		)
		.map_err(storage)?;
	for (transaction, source) in &budget.import_sources {
		if source.provider == ImportSource::OFX
			&& let Some(id) = &source.external_id
		{
			statement
				.execute([transaction.as_str(), id, source.account.as_str()])
				.map_err(storage)?;
		}
	}
	Ok(())
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_line_comes_out_of_whatever_was_written_around_it() {
		let line = "Veritas: goal date June 2028";
		for text in ["", "tent", "tent\n", "tent\n\n", "\n", "#template 20\ntent"] {
			assert_eq!(without_line(&composed(text, line), line), text, "{text:?}");
		}
		assert_eq!(
			without_line(&format!("tent, stove\n\n{line}\nbook the site"), line),
			"tent, stove\nbook the site"
		);
		assert_eq!(without_line(&format!("{line}\nstove"), line), "stove");
	}

	#[test]
	fn an_interest_mark_comes_off_the_note_it_was_put_on() {
		for note in [
			None,
			Some(""),
			Some("June"),
			Some("June "),
			Some(LOAN_INTEREST_NOTE),
		] {
			let text = marked(note);
			assert_eq!(
				unmarked(Some(&text)),
				Some(note.map(str::to_owned)),
				"{note:?}"
			);
		}
		assert_eq!(unmarked(None), None);
		assert_eq!(unmarked(Some("June")), None);
		assert_eq!(unmarked(Some("NotVeritas loan interest")), None);
	}

	#[test]
	fn an_edited_line_is_not_ours() {
		let line = "Veritas: goal date June 2028";
		assert!(has_line(Some("tent\n\nVeritas: goal date June 2028"), line));
		assert!(!has_line(
			Some("tent\n\nVeritas: goal date June 2029"),
			line
		));
		assert!(!has_line(
			Some("tent\n\nVeritas: goal date June 2028!"),
			line
		));
		assert!(!has_line(None, line));
	}
}
