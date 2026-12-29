//! The bridge's read model (D87 section 3): `ai-view.sqlite` in
//! `<shared folder>/bridge/<budget id>/`, written by the app and read by
//! the helper. Each version is a new rollback-journal file, fsynced, then
//! renamed over the old one and never touched again, so the helper opens it
//! `immutable=1` and needs nothing beside it.

use std::fs::File;
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};

use rusqlite::{Connection, OpenFlags, params};

pub const VIEW_FILE: &str = "ai-view.sqlite";
pub const INBOX: &str = "inbox";
pub const REFUSED: &str = "refused";
pub const ACCESS_LOG: &str = "access.log";
/// The app holds a lock on this file while the budget is open, so the
/// helper can tell when its data may be stale.
pub const PRESENCE: &str = "app.lock";

pub const FORMAT: &str = "veritas.ai-view";
pub const VERSION: i64 = 1;

/// The most transaction rows one `transactions` call returns.
pub const MAX_ROWS_PER_CALL: usize = 200;

#[derive(Debug)]
pub struct ViewError(pub String);

impl std::fmt::Display for ViewError {
	fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
		f.write_str(&self.0)
	}
}

impl std::error::Error for ViewError {}

impl From<rusqlite::Error> for ViewError {
	fn from(error: rusqlite::Error) -> Self {
		ViewError(format!("the read model: {error}"))
	}
}

impl From<std::io::Error> for ViewError {
	fn from(error: std::io::Error) -> Self {
		ViewError(format!(
			"we couldn't update the folder AI apps read this budget from, because {}",
			veritas_domain::file_reason(&error)
		))
	}
}

/// One listed transaction: the columns a filter needs, and the row as the
/// snapshot's JSON writes it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ViewRow {
	pub id: String,
	pub date: String,
	pub account_id: String,
	/// The row's category, or each split line's.
	pub category_ids: Vec<String>,
	/// Lowercase payee and notes text, for the text filter.
	pub search: String,
	pub json: String,
}

/// One proposal the helper may ask about.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct StatusRow {
	pub id: String,
	pub source: String,
	pub title: String,
	/// `pending`, `approved`, `rejected` or `refused`.
	pub state: String,
	pub received_at: String,
	pub reason: Option<String>,
	/// `[{"id": "c1", "state": "pending"}]`.
	pub changes: String,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct View {
	pub budget_id: String,
	pub as_of: String,
	/// The snapshot's JSON without its transaction rows.
	pub snapshot: String,
	pub rows: Vec<ViewRow>,
	pub statuses: Vec<StatusRow>,
	pub pending_from_bridge: u32,
	/// SNAP-0.10's notices as JSON, which the helper adds to its answers.
	pub notices: String,
}

const SCHEMA: &str = "
	PRAGMA journal_mode = DELETE;
	CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
	CREATE TABLE snapshot (json TEXT NOT NULL);
	CREATE TABLE transactions (
		position INTEGER PRIMARY KEY,
		id TEXT NOT NULL,
		date TEXT NOT NULL,
		account_id TEXT NOT NULL,
		categories TEXT NOT NULL,
		search TEXT NOT NULL,
		json TEXT NOT NULL
	);
	CREATE TABLE proposal_status (
		id TEXT PRIMARY KEY,
		source TEXT NOT NULL,
		title TEXT NOT NULL,
		state TEXT NOT NULL,
		received_at TEXT NOT NULL,
		reason TEXT,
		changes TEXT NOT NULL
	);
";

fn sync_dir(dir: &Path) -> Result<(), ViewError> {
	File::open(dir)?.sync_all()?;
	Ok(())
}

/// Each write gets its own temp file, so two writers never share one.
fn temp_name() -> String {
	static NEXT: AtomicU64 = AtomicU64::new(0);
	format!(
		".{VIEW_FILE}.{}.{}.tmp",
		std::process::id(),
		NEXT.fetch_add(1, Ordering::Relaxed)
	)
}

/// The bridge folder exists only while the bridge is on (taking presence
/// makes it), so a write never makes it again after it was turned off.
fn bridge_is_on(folder: &Path) -> Result<(), ViewError> {
	if folder.is_dir() {
		Ok(())
	} else {
		Err(ViewError(
			"AI apps can't read this budget because access is off.".to_owned(),
		))
	}
}

/// Writes a new version of the read model into `folder` and renames it over
/// the old one.
pub fn write(folder: &Path, view: &View) -> Result<(), ViewError> {
	bridge_is_on(folder)?;
	let temp = folder.join(temp_name());
	let written = write_temp(&temp, view).and_then(|()| {
		std::fs::rename(&temp, folder.join(VIEW_FILE))?;
		sync_dir(folder)
	});
	if written.is_err() {
		let _ = std::fs::remove_file(&temp);
	}
	written
}

fn write_temp(temp: &Path, view: &View) -> Result<(), ViewError> {
	{
		let mut db = Connection::open(temp)?;
		db.execute_batch(SCHEMA)?;
		db.pragma_update(None, "user_version", VERSION)?;
		let tx = db.transaction()?;
		for (key, value) in [
			("format", FORMAT.to_owned()),
			("version", VERSION.to_string()),
			("budgetId", view.budget_id.clone()),
			("asOf", view.as_of.clone()),
			("pendingFromBridge", view.pending_from_bridge.to_string()),
			("notices", view.notices.clone()),
		] {
			tx.execute(
				"INSERT INTO meta (key, value) VALUES (?1, ?2)",
				params![key, value],
			)?;
		}
		tx.execute(
			"INSERT INTO snapshot (json) VALUES (?1)",
			params![view.snapshot],
		)?;
		for (position, row) in view.rows.iter().enumerate() {
			let categories = format!("|{}|", row.category_ids.join("|"));
			tx.execute(
				"INSERT INTO transactions (position, id, date, account_id, categories, search, json)
				 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
				params![
					i64::try_from(position).unwrap_or(i64::MAX),
					row.id,
					row.date,
					row.account_id,
					categories,
					row.search,
					row.json
				],
			)?;
		}
		for status in &view.statuses {
			tx.execute(
				"INSERT OR REPLACE INTO proposal_status (id, source, title, state, received_at, reason, changes)
				 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)",
				params![
					status.id,
					status.source,
					status.title,
					status.state,
					status.received_at,
					status.reason,
					status.changes
				],
			)?;
		}
		tx.commit()?;
		db.close().map_err(|(_, error)| ViewError::from(error))?;
	}
	File::open(temp)?.sync_all()?;
	Ok(())
}

/// Filters for the `transactions` tool. Dates are `YYYY-MM-DD`, inclusive.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Filter {
	pub account_id: Option<String>,
	pub category_id: Option<String>,
	pub from: Option<String>,
	pub to: Option<String>,
	pub text: Option<String>,
	pub offset: usize,
	pub limit: usize,
}

/// A page of listed transactions, newest first.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Page {
	pub total: usize,
	pub rows: Vec<String>,
}

pub struct Reader {
	db: Connection,
	path: PathBuf,
}

fn uri(path: &Path) -> String {
	let mut text = String::from("file:");
	for byte in path.to_string_lossy().bytes() {
		match byte {
			b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'/' | b'-' | b'_' | b'.' | b'~' => {
				text.push(char::from(byte));
			}
			other => text.push_str(&format!("%{other:02X}")),
		}
	}
	text.push_str("?mode=ro&immutable=1");
	text
}

impl Reader {
	/// Opens the current version read-only. A version is never modified
	/// after its rename, so `immutable=1` is safe and creates no files.
	pub fn open(folder: &Path) -> Result<Self, ViewError> {
		let path = folder.join(VIEW_FILE);
		if !path.is_file() {
			return Err(ViewError("The read model isn't there.".to_owned()));
		}
		let db = Connection::open_with_flags(
			uri(&path),
			OpenFlags::SQLITE_OPEN_READ_ONLY | OpenFlags::SQLITE_OPEN_URI,
		)?;
		let reader = Reader { db, path };
		if reader.meta("format")?.as_deref() != Some(FORMAT) {
			return Err(ViewError(
				"The read model isn't one Veritas wrote.".to_owned(),
			));
		}
		Ok(reader)
	}

	pub fn path(&self) -> &Path {
		&self.path
	}

	pub fn meta(&self, key: &str) -> Result<Option<String>, ViewError> {
		let mut statement = self.db.prepare("SELECT value FROM meta WHERE key = ?1")?;
		let mut rows = statement.query(params![key])?;
		Ok(match rows.next()? {
			Some(row) => Some(row.get(0)?),
			None => None,
		})
	}

	pub fn snapshot(&self) -> Result<String, ViewError> {
		Ok(self
			.db
			.query_row("SELECT json FROM snapshot LIMIT 1", [], |row| row.get(0))?)
	}

	pub fn transactions(&self, filter: &Filter) -> Result<Page, ViewError> {
		let text = filter.text.as_deref().map(str::to_lowercase);
		let category = filter.category_id.as_ref().map(|id| format!("|{id}|"));
		let where_clause = "(?1 IS NULL OR account_id = ?1)
			AND (?2 IS NULL OR instr(categories, ?2) > 0)
			AND (?3 IS NULL OR date >= ?3)
			AND (?4 IS NULL OR date <= ?4)
			AND (?5 IS NULL OR instr(search, ?5) > 0)";
		let args = params![filter.account_id, category, filter.from, filter.to, text,];
		let total: i64 = self.db.query_row(
			&format!("SELECT count(*) FROM transactions WHERE {where_clause}"),
			args,
			|row| row.get(0),
		)?;
		let limit = filter.limit.clamp(1, MAX_ROWS_PER_CALL);
		let mut statement = self.db.prepare(&format!(
			"SELECT json FROM transactions WHERE {where_clause} ORDER BY position LIMIT ?6 OFFSET ?7"
		))?;
		let rows = statement
			.query_map(
				params![
					filter.account_id,
					category,
					filter.from,
					filter.to,
					text,
					i64::try_from(limit).unwrap_or(i64::MAX),
					i64::try_from(filter.offset).unwrap_or(i64::MAX),
				],
				|row| row.get::<_, String>(0),
			)?
			.collect::<Result<Vec<_>, _>>()?;
		Ok(Page {
			total: usize::try_from(total).unwrap_or(0),
			rows,
		})
	}

	/// Every listed transaction, for references a proposal makes.
	pub fn all_transactions(&self) -> Result<Vec<String>, ViewError> {
		let mut statement = self
			.db
			.prepare("SELECT json FROM transactions ORDER BY position")?;
		let rows = statement
			.query_map([], |row| row.get::<_, String>(0))?
			.collect::<Result<Vec<_>, _>>()?;
		Ok(rows)
	}

	pub fn statuses(&self, id: Option<&str>) -> Result<Vec<StatusRow>, ViewError> {
		let mut statement = self.db.prepare(
			"SELECT id, source, title, state, received_at, reason, changes FROM proposal_status
			 WHERE ?1 IS NULL OR id = ?1 ORDER BY received_at DESC, id",
		)?;
		let rows = statement
			.query_map(params![id], |row| {
				Ok(StatusRow {
					id: row.get(0)?,
					source: row.get(1)?,
					title: row.get(2)?,
					state: row.get(3)?,
					received_at: row.get(4)?,
					reason: row.get(5)?,
					changes: row.get(6)?,
				})
			})?
			.collect::<Result<Vec<_>, _>>()?;
		Ok(rows)
	}
}

/// The helper's half of the inbox: the proposal's JSON, written by temp file
/// and rename so the app never reads half a file.
pub fn drop_in_inbox(folder: &Path, id: &str, json: &str) -> Result<PathBuf, ViewError> {
	bridge_is_on(folder)?;
	let inbox = folder.join(INBOX);
	make_inside(&inbox)?;
	let temp = inbox.join(format!(".{id}.json.tmp"));
	let target = inbox.join(format!("{id}.json"));
	{
		let mut file = File::create(&temp)?;
		file.write_all(json.as_bytes())?;
		file.sync_all()?;
	}
	std::fs::rename(&temp, &target)?;
	sync_dir(&inbox)?;
	Ok(target)
}

/// Makes `inbox/` or `refused/` inside a bridge folder that exists, and
/// never the bridge folder itself.
pub fn make_inside(dir: &Path) -> Result<(), ViewError> {
	match std::fs::create_dir(dir) {
		Ok(()) => Ok(()),
		Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => Ok(()),
		Err(error) if error.kind() == std::io::ErrorKind::NotFound => Err(ViewError(
			"AI apps can't read this budget because access is off.".to_owned(),
		)),
		Err(error) => Err(error.into()),
	}
}

/// A budget id as the bridge accepts it, so it is safe as a folder name.
pub fn is_budget_id(text: &str) -> bool {
	(1..=64).contains(&text.len())
		&& text
			.bytes()
			.all(|byte| byte.is_ascii_alphanumeric() || byte == b'-')
}

#[cfg(test)]
mod tests {
	use super::*;

	fn scratch(label: &str) -> PathBuf {
		let path = std::env::temp_dir().join(format!(
			"veritas-bridge-view-{label}-{}",
			std::process::id()
		));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		path
	}

	fn small_view(as_of: &str) -> View {
		View {
			budget_id: "b-1".to_owned(),
			as_of: as_of.to_owned(),
			snapshot: "{}".to_owned(),
			rows: (0..200)
				.map(|n| row(&format!("t{n}"), "2026-12-01", "a1", "c1", "x"))
				.collect(),
			statuses: Vec::new(),
			pending_from_bridge: 0,
			notices: "{}".to_owned(),
		}
	}

	#[test]
	fn a_bridge_turned_off_is_never_made_again_by_a_write_or_a_proposal() {
		let folder = scratch("off");
		std::fs::remove_dir_all(&folder).unwrap();
		assert!(write(&folder, &small_view("a")).is_err());
		assert!(drop_in_inbox(&folder, "p1", "{}").is_err());
		assert!(!folder.exists());
	}

	#[test]
	fn two_writers_at_once_never_share_a_temp_file() {
		let folder = scratch("parallel");
		std::thread::scope(|scope| {
			for writer in 0..4 {
				let folder = &folder;
				scope.spawn(move || {
					for n in 0..15 {
						write(folder, &small_view(&format!("{writer}-{n}"))).unwrap();
					}
				});
			}
			scope.spawn(|| {
				for _ in 0..60 {
					if let Ok(reader) = Reader::open(&folder) {
						assert_eq!(reader.all_transactions().unwrap().len(), 200);
					}
				}
			});
		});
		let left: Vec<_> = std::fs::read_dir(&folder)
			.unwrap()
			.flatten()
			.map(|entry| entry.file_name())
			.collect();
		assert_eq!(left, [std::ffi::OsString::from(VIEW_FILE)]);
	}

	fn row(id: &str, date: &str, account: &str, category: &str, search: &str) -> ViewRow {
		ViewRow {
			id: id.to_owned(),
			date: date.to_owned(),
			account_id: account.to_owned(),
			category_ids: vec![category.to_owned()],
			search: search.to_owned(),
			json: format!("{{\"id\":\"{id}\"}}"),
		}
	}

	#[test]
	fn a_written_view_reads_back_immutably_and_leaves_nothing_beside_it() {
		let folder = scratch("roundtrip");
		let view = View {
			budget_id: "b-1".to_owned(),
			as_of: "2026-12-05T14:02:11Z".to_owned(),
			snapshot: "{\"format\":\"veritas.snapshot\"}".to_owned(),
			rows: vec![
				row("t3", "2026-12-03", "a1", "c1", "corner cafe"),
				row("t2", "2026-12-02", "a2", "c2", "rent"),
				row("t1", "2026-11-30", "a1", "c2", "cafe again"),
			],
			statuses: vec![StatusRow {
				id: "p1".to_owned(),
				source: "bridge".to_owned(),
				title: "Tidy".to_owned(),
				state: "pending".to_owned(),
				received_at: "2026-12-05T14:00:00Z".to_owned(),
				reason: None,
				changes: "[]".to_owned(),
			}],
			pending_from_bridge: 1,
			notices: "{}".to_owned(),
		};
		write(&folder, &view).unwrap();
		write(&folder, &view).unwrap();
		let reader = Reader::open(&folder).unwrap();
		assert_eq!(reader.meta("budgetId").unwrap().as_deref(), Some("b-1"));
		assert_eq!(
			reader.meta("pendingFromBridge").unwrap().as_deref(),
			Some("1")
		);
		assert_eq!(reader.snapshot().unwrap(), view.snapshot);
		let cafe = reader
			.transactions(&Filter {
				text: Some("CAFE".to_owned()),
				limit: 10,
				..Filter::default()
			})
			.unwrap();
		assert_eq!(cafe.total, 2);
		assert_eq!(cafe.rows[0], "{\"id\":\"t3\"}");
		let ranged = reader
			.transactions(&Filter {
				category_id: Some("c2".to_owned()),
				from: Some("2026-12-01".to_owned()),
				limit: 10,
				..Filter::default()
			})
			.unwrap();
		assert_eq!(ranged.rows, vec!["{\"id\":\"t2\"}".to_owned()]);
		assert_eq!(reader.statuses(Some("p1")).unwrap().len(), 1);
		drop(reader);
		let mut names: Vec<String> = std::fs::read_dir(&folder)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		names.sort();
		assert_eq!(
			names,
			vec![VIEW_FILE.to_owned()],
			"no journal, wal or temp file"
		);
		let _ = std::fs::remove_dir_all(&folder);
	}

	#[test]
	fn a_call_returns_at_most_200_rows() {
		let folder = scratch("cap");
		let view = View {
			budget_id: "b".to_owned(),
			snapshot: "{}".to_owned(),
			rows: (0..250)
				.map(|n| row(&format!("t{n}"), "2026-12-01", "a", "c", ""))
				.collect(),
			..View::default()
		};
		write(&folder, &view).unwrap();
		let page = Reader::open(&folder)
			.unwrap()
			.transactions(&Filter {
				limit: 10_000,
				..Filter::default()
			})
			.unwrap();
		assert_eq!((page.total, page.rows.len()), (250, MAX_ROWS_PER_CALL));
		let _ = std::fs::remove_dir_all(&folder);
	}

	#[test]
	fn the_inbox_never_holds_half_a_file() {
		let folder = scratch("inbox");
		let path = drop_in_inbox(&folder, "p-1", "{\"a\":1}").unwrap();
		assert_eq!(std::fs::read_to_string(path).unwrap(), "{\"a\":1}");
		let names: Vec<String> = std::fs::read_dir(folder.join(INBOX))
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		assert_eq!(names, vec!["p-1.json".to_owned()]);
		let _ = std::fs::remove_dir_all(&folder);
	}

	#[test]
	fn budget_ids_are_safe_folder_names() {
		assert!(is_budget_id("4b9c3f1e-0000-4000-8000-000000000001"));
		assert!(is_budget_id("My-Finances-0e3a2b1"));
		for bad in ["", "../x", "a/b", "a b", ".", &"a".repeat(65)] {
			assert!(!is_budget_id(bad), "{bad}");
		}
	}
}
