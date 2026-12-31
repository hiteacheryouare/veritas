use std::path::{Path, PathBuf};
use std::process::{Command, Output, Stdio};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{PoisonError, RwLock};

use veritas_session::CancelToken;

use crate::session::Core;

pub(crate) struct Scratch(PathBuf);

impl Scratch {
	pub(crate) fn new(label: &str) -> Self {
		static NEXT: AtomicUsize = AtomicUsize::new(0);
		let path = Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../target/tmp")
			.join(format!(
				"ffi-{label}-{}-{}",
				std::process::id(),
				NEXT.fetch_add(1, Ordering::Relaxed)
			));
		let _ = std::fs::remove_dir_all(&path);
		std::fs::create_dir_all(&path).unwrap();
		Scratch(path)
	}

	pub(crate) fn root(&self) -> &Path {
		&self.0
	}

	pub(crate) fn budget(&self) -> String {
		self.0.join("budget").display().to_string()
	}
}

impl Drop for Scratch {
	fn drop(&mut self) {
		let _ = std::fs::remove_dir_all(&self.0);
	}
}

/// A fresh copy of `fixtures/synthetic/{fixture}.zip`, open.
pub(crate) fn imported(fixture: &str) -> (Scratch, Core<crate::session::NativeStore>) {
	let scratch = Scratch::new(fixture);
	let zip = Path::new(env!("CARGO_MANIFEST_DIR"))
		.join(format!("../../fixtures/synthetic/{fixture}.zip"))
		.display()
		.to_string();
	let core = Core::<crate::session::NativeStore>::import_actual_zip(
		&zip,
		&scratch.budget(),
		"2026-11-18",
		&CancelToken::default(),
	)
	.unwrap();
	(scratch, core)
}

/// From fork to exec a child process holds a copy of every file this process
/// has open, and a budget's lock isn't released until every copy closes. So
/// children start under the read side, and a test that closes a budget and
/// needs its lock back holds the write side across both. Every test that
/// reopens a budget it needs to write must reopen it through
/// `while_no_child_starts` or `reopened`, and every child must start through
/// `output`. `tests/support/children.rs` holds the same rule for the
/// integration tests.
static STARTING_CHILDREN: RwLock<()> = RwLock::new(());

/// `command.output()`, started where `while_no_child_starts` waits for it.
pub(crate) fn output(command: &mut Command) -> std::io::Result<Output> {
	let child = {
		let _starting = STARTING_CHILDREN
			.read()
			.unwrap_or_else(PoisonError::into_inner);
		command
			.stdin(Stdio::null())
			.stdout(Stdio::piped())
			.stderr(Stdio::piped())
			.spawn()?
	};
	child.wait_with_output()
}

/// Runs `work` while no child process is starting, so no other test's child
/// holds a lock that `work` releases and takes again.
pub(crate) fn while_no_child_starts<T>(work: impl FnOnce() -> T) -> T {
	let _quiet = STARTING_CHILDREN
		.write()
		.unwrap_or_else(PoisonError::into_inner);
	work()
}

/// Closes `core` and opens its budget again, as the only writer.
pub(crate) fn reopened(
	core: Core<crate::session::NativeStore>,
	scratch: &Scratch,
) -> Core<crate::session::NativeStore> {
	while_no_child_starts(|| {
		drop(core);
		Core::<crate::session::NativeStore>::open(
			&scratch.budget(),
			"2026-11-18",
			&CancelToken::default(),
		)
		.unwrap()
	})
}

fn unpacked(zip: &Path, folder: &Path) -> PathBuf {
	let _ = std::fs::remove_dir_all(folder);
	match veritas_actual::import_actual_zip(zip, folder).unwrap() {
		veritas_actual::ImportOutcome::Imported(budget) => budget.db_path,
		veritas_actual::ImportOutcome::Refused(report) => {
			panic!("the export didn't unpack as an Actual budget: {report:?}")
		}
	}
}

/// The Actual file `core`'s budget exports to, unpacked into the scratch
/// folder and open for reading. The budget's own `db.sqlite` is native.
pub(crate) fn exported_actual_db(
	scratch: &Path,
	core: &Core<crate::session::NativeStore>,
) -> rusqlite::Connection {
	let zip = scratch.join("actual-view.zip");
	core.export_actual_zip(
		&zip.display().to_string(),
		crate::ActualExportOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	rusqlite::Connection::open(unpacked(&zip, &scratch.join("actual-view"))).unwrap()
}

/// Closes `core` and brings its budget back in through an Actual zip with
/// `sql` run on it, so the rows arrive as an older Actual file holds them.
pub(crate) fn reimported_with(
	scratch: &Path,
	core: &Core<crate::session::NativeStore>,
	sql: &str,
) -> Core<crate::session::NativeStore> {
	let zip = scratch.join("reimport.zip");
	let folder = scratch.join("reimport");
	let budget = scratch.join("budget");
	core.export_actual_zip(
		&zip.display().to_string(),
		crate::ActualExportOptions::default(),
		&CancelToken::default(),
	)
	.unwrap();
	core.close().unwrap();
	let db = unpacked(&zip, &folder);
	rusqlite::Connection::open(&db)
		.unwrap()
		.execute_batch(sql)
		.unwrap();
	let store = veritas_actual::open_budget(&db).unwrap();
	veritas_actual::export_actual_zip(&store, &folder.join("metadata.json"), &zip).unwrap();
	drop(store);
	std::fs::remove_dir_all(&budget).unwrap();
	while_no_child_starts(|| {
		Core::<crate::session::NativeStore>::import_actual_zip(
			&zip.display().to_string(),
			&budget.display().to_string(),
			"2026-11-18",
			&CancelToken::default(),
		)
		.unwrap()
	})
}
