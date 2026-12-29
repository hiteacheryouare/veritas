use std::collections::BTreeSet;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::time::{Duration, SystemTime};

use chrono::{DateTime, NaiveDate, TimeDelta, Utc};
use veritas_actual::ExportOutcome;
use veritas_actual::{Access as StoreAccess, AuditReport, LoadReport, Loaded};
use veritas_domain::{
	AccountId, BudgetData, BudgetType, CardField, CardId, CardVault, Change, CivilDate, CoreError,
	EntityRef, LocalTime, Money, NewBudget, ReadOnlyReason, Row, SealedField, SecretChange,
	Setting, SettingKey, Store, shown_name,
};

use veritas_engine::{EnvelopeSheet, MAX_SAFE_MINOR};
use veritas_reports::Classification;
use veritas_store::DocumentHeader;

use crate::background::{OpenCheck, Pending};
use crate::backup::{
	BACKUP_FOLDER_ID_FILE, BackupPlan, BackupProbe, BackupResult, Cadence, FolderRecord, VolumeIds,
	Volumes, clean_name,
};
use crate::bus::{
	ChangeListener, ChangeSet, Command, CommandBus, Listeners, Permit, PlannedRows, Subscription,
	Undo,
};
use crate::cancel::CancelToken;
use crate::classification::{ClassificationCache, ClassificationWhenAsked};
use crate::from_actual::{ActualEdit, FromActual};
use crate::fsio::{
	budget_error, io_error, reserve_partial, sweep_stale_folders, sweep_stale_partials, sync_dir,
	sync_folder,
};
use crate::lock::{Access, WriterLock, acquire};
use crate::native::ActualExportChoices;
use crate::overview::{Overview, account_groups};
use crate::retention::RetentionPolicy;
use crate::sheet::SheetCache;
use crate::snapshot::{
	SNAPSHOTS_DIR, Snapshot, SnapshotReason, list_snapshots, prune_snapshots, restore_snapshot,
	take_snapshot,
};
use crate::undo_name::UndoName;
use crate::wallet::{self, CardEffects, CardPreview, CardRowEdit, OpenKey, Origin, ToBudgetShort};

pub const DB_FILE: &str = "db.sqlite";
pub const METADATA_FILE: &str = "metadata.json";

const LOCK_ATTEMPTS: u32 = 5;
const LOCK_RETRY_DELAY: Duration = Duration::from_millis(20);
const SNAPSHOT_INTERVAL: TimeDelta = TimeDelta::hours(1);

/// What a session needs from durable storage beyond writing commands.
/// veritas-actual's working copy is the real one.
pub trait Backend: Store + Sized {
	/// A `ReadOnly` open writes nothing, not even the journal mode. The
	/// session opens every budget that way first, and reopens it `ReadWrite`
	/// only once it knows the budget may be written.
	fn open(db: &Path, access: StoreAccess) -> Result<Self, CoreError>;
	/// Why the file itself can't be written, read from a read-only open: an
	/// Actual file from a newer Actual, or a native one from a newer Veritas.
	fn read_only_reason(&self) -> Result<Option<ReadOnlyReason>, CoreError>;
	/// Whether opening the file for writing would migrate its schema, which
	/// the session snapshots first (D85 Phase C). An Actual file never does.
	fn needs_migration(_db: &Path) -> Result<bool, CoreError> {
		Ok(false)
	}
	/// What `PRAGMA quick_check` reports, fast enough to run while opening.
	/// Empty means the file looks sound.
	fn quick_problems(&self) -> Result<Vec<String>, CoreError>;
	/// The full `PRAGMA integrity_check` and, when the file is sound, the
	/// invariant audit, on a connection of its own. The session runs it on a
	/// background thread after opening.
	fn verify(db: &Path) -> Result<AuditReport, CoreError>;
	/// Creates the veritas_* tables. Only ever called on a writable budget.
	/// Tables from a newer Veritas return `ReadOnly(NewerVeritasSchema)`.
	fn adopt(&mut self) -> Result<(), CoreError>;
	fn load(&self) -> Result<Loaded, CoreError>;
	/// Writes an Actual zip of the budget to `to`, published only after the
	/// invariant audit. `snapshot`, when given, is a snapshot of the committed
	/// state taken just now, which the export clones instead of copying the
	/// database again.
	fn export_actual_zip(
		&self,
		snapshot: Option<&Path>,
		metadata: &Path,
		to: &Path,
		choices: &ActualExportChoices,
		today: CivilDate,
	) -> Result<ExportOutcome, CoreError>;
	/// The Actual file the budget came from, as a zip, for a JSON export.
	fn actual_origin(&self) -> Result<Option<Vec<u8>>, CoreError> {
		Ok(None)
	}
	/// The notes whose `Veritas:` line the person edited or deleted in Actual,
	/// so an export leaves them alone.
	fn declined_note_lines(&self) -> Result<BTreeSet<String>, CoreError> {
		Ok(BTreeSet::new())
	}
	/// Builds a complete new budget (db.sqlite and metadata.json) in `dir`,
	/// which exists and is empty. The session builds in a hidden folder and
	/// renames it into place, so this needn't be atomic itself.
	fn create(dir: &Path, budget: &NewBudget, today: CivilDate) -> Result<(), CoreError>;
	/// Builds a budget from an Actual export in `dir`, which doesn't exist
	/// yet, the same way. The zip is only read. A copy SQLite finds damaged
	/// is `AuditFailed`.
	fn import_actual_zip(zip: &Path, dir: &Path, today: CivilDate)
	-> Result<FromActual, CoreError>;
	/// Replays what a killed writer left in the journal, without switching the
	/// file's journal mode. Only called while holding the writer lock.
	fn recover_after_crash(db: &Path) -> Result<(), CoreError>;
	/// The native working copy's `document` row, which a restore from a
	/// snapshot must not take back. An Actual file has none.
	fn document_header(&self) -> Result<Option<DocumentHeader>, CoreError> {
		Ok(None)
	}
	/// Puts that row back after a restore.
	fn keep_document_row(&mut self, _kept: &DocumentHeader) -> Result<(), CoreError> {
		Ok(())
	}
	/// Writes the committed budget as a complete document at `dest`, which
	/// must not exist, for a backup. Reads only: the working copy's own
	/// generation is untouched. An Actual file has no document.
	fn write_document_copy(
		&self,
		_dest: &Path,
		_device: &str,
	) -> Result<Option<DocumentHeader>, CoreError> {
		Ok(None)
	}
	/// The password and encrypted numbers of the cards (WAL-5.1a), which only
	/// a Veritas document holds.
	fn card_vault(&self) -> Result<Option<CardVault>, CoreError> {
		Ok(None)
	}
	fn card_secret(
		&self,
		_card: &CardId,
		_field: CardField,
	) -> Result<Option<SealedField>, CoreError> {
		Ok(None)
	}
	fn saved_card_fields(&self) -> Result<BTreeSet<(CardId, CardField)>, CoreError> {
		Ok(BTreeSet::new())
	}
	/// Refuses when the budget holds anything but `expected`.
	fn replace_card_vault(
		&mut self,
		_expected: Option<&CardVault>,
		_new: &CardVault,
		_resealed: &[SecretChange],
	) -> Result<(), CoreError> {
		Err(CoreError::Internal(
			"this budget file keeps no card numbers".to_owned(),
		))
	}
	fn erase_card_vault(&mut self) -> Result<(), CoreError> {
		Ok(())
	}
	/// `false` when erased bytes are still in the write-ahead log because
	/// something was reading.
	fn empty_log(&self) -> Result<bool, CoreError> {
		Ok(true)
	}
}

pub type Clock = Arc<dyn Fn() -> DateTime<Utc> + Send + Sync>;

/// What the daily interest run couldn't add.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum InterestProblem {
	/// The run itself failed.
	Failed(String),
	/// An amount in this account is too large for its interest to be worked
	/// out. Another account can have the same problem.
	Skipped(AccountId),
}

#[derive(Clone)]
pub struct SessionOptions {
	pub retention: RetentionPolicy,
	pub clock: Clock,
	/// The person's own date. `None` is the clock's UTC date, which is already
	/// tomorrow on an American evening.
	pub today: Option<CivilDate>,
	/// A reason the person chose to open the budget read-only. The session
	/// takes no writer lock, takes no snapshot and refuses every write with
	/// this reason, unless the file has a stronger one of its own.
	pub forced_read_only: Option<ReadOnlyReason>,
	/// Runs before each wait for a closing writer's lock. Lets a test
	/// release the lock exactly between attempts.
	#[doc(hidden)]
	pub before_lock_retry: Option<Arc<dyn Fn() + Send + Sync>>,
}

impl Default for SessionOptions {
	fn default() -> Self {
		SessionOptions {
			retention: RetentionPolicy::default(),
			clock: Arc::new(|| DateTime::<Utc>::from(SystemTime::now())),
			today: None,
			forced_read_only: None,
			before_lock_retry: None,
		}
	}
}

impl SessionOptions {
	fn today(&self) -> CivilDate {
		self.today
			.unwrap_or_else(|| CivilDate::from((self.clock)().date_naive()))
	}
}

enum State<B: Backend> {
	Open(Box<CommandBus<B>>),
	/// A reopen failed. Subscribers wait here until `reload` succeeds.
	Closed(Listeners),
}

/// One open budget directory: its lock, its loaded data, the command bus and
/// its snapshots.
pub struct Session<B: Backend> {
	dir: PathBuf,
	db: PathBuf,
	snapshots: PathBuf,
	lock: Option<WriterLock>,
	options: SessionOptions,
	state: State<B>,
	load_report: LoadReport,
	dirty: bool,
	last_snapshot: Option<DateTime<Utc>>,
	open_check: Option<Pending>,
	prune_after_open: bool,
	snapshot_problem: Option<(SnapshotReason, CoreError)>,
	schedule_problem: Option<String>,
	interest_problem: Option<InterestProblem>,
	audit: Option<AuditReport>,
	backup_folder: Option<PathBuf>,
	volumes: Option<Volumes>,
	last_backup: Option<BackupResult>,
	sheet: SheetCache,
	register: Option<crate::register::Index>,
	classification: ClassificationCache,
	/// The local date the shell last read the budget as of. It decides the
	/// months the envelope sheet covers.
	today: CivilDate,
	local_time: LocalTime,
	from_actual: FromActual,
	card_effects: CardEffects,
	pub(crate) card_key: Option<OpenKey>,
	/// How often the numbers have been locked, for a password check that was
	/// running at the time.
	pub(crate) card_locks: u64,
	/// Erased card details may still be in the write-ahead log.
	log_holds_erased: bool,
}

impl<B: Backend> Session<B> {
	/// Opens a budget directory. Another writer, a file from a newer Actual, a
	/// failed quick check or a tracking budget all open read-only. The full
	/// integrity check, the audit and the open snapshot then run in the
	/// background. Commands are allowed meanwhile, because the quick check
	/// passed. If the full check fails, the budget turns read-only and
	/// subscribers are told to refetch.
	pub fn open(dir: &Path, options: SessionOptions) -> Result<Self, CoreError> {
		let mut session = Session::open_unchecked(dir, options)?;
		session.start_open_check();
		Ok(session)
	}

	/// `open` without the background check, for a caller that must finish
	/// something before the open snapshot can be taken.
	fn open_unchecked(dir: &Path, options: SessionOptions) -> Result<Self, CoreError> {
		let db = dir.join(DB_FILE);
		if !db.is_file() {
			return Err(CoreError::Io(
				"the copy of this budget we keep on this Mac is missing its data".to_owned(),
			));
		}
		let lock = match options.forced_read_only {
			Some(_) => None,
			None => acquire_with_retry(dir, options.before_lock_retry.as_deref())?,
		};
		let (bus, load_report) = open_bus(
			&db,
			lock.as_ref(),
			options.forced_read_only,
			Listeners::default(),
			&options.clock,
		)
		.map_err(|(error, _)| error)?;
		let today = options.today();
		let log_holds_erased = bus.read_only().is_none();
		Ok(Session {
			dir: dir.to_path_buf(),
			db,
			snapshots: dir.join(SNAPSHOTS_DIR),
			lock,
			options,
			state: State::Open(Box::new(bus)),
			load_report,
			dirty: false,
			last_snapshot: None,
			open_check: None,
			prune_after_open: false,
			snapshot_problem: None,
			schedule_problem: None,
			interest_problem: None,
			audit: None,
			backup_folder: None,
			volumes: None,
			last_backup: None,
			sheet: SheetCache::default(),
			register: None,
			classification: ClassificationCache::default(),
			today,
			local_time: LocalTime::default(),
			from_actual: FromActual::default(),
			card_effects: CardEffects::default(),
			card_key: None,
			card_locks: 0,
			// A crash can have left erased details in the log.
			log_holds_erased,
		})
	}

	fn start_open_check(&mut self) {
		self.open_check = Some(
			OpenCheck {
				db: self.db.clone(),
				snapshots: self.snapshots.clone(),
				clock: self.options.clock.clone(),
				take_snapshot: self.read_only().is_none(),
				verify: B::verify,
			}
			.start(),
		);
	}

	/// Starts a brand-new budget in `budget_dir`, which must not exist yet,
	/// from Veritas's pinned template, and opens it. No Actual export is
	/// needed (D52, D53).
	pub fn create_budget(
		budget_dir: &Path,
		budget: &NewBudget,
		options: SessionOptions,
	) -> Result<Self, CoreError> {
		Session::create_budget_until(budget_dir, budget, options, &CancelToken::default())
	}

	pub fn create_budget_until(
		budget_dir: &Path,
		budget: &NewBudget,
		options: SessionOptions,
		cancel: &CancelToken,
	) -> Result<Self, CoreError> {
		if budget.name.trim().is_empty() {
			return Err(CoreError::Invalid(
				"Enter a name for the budget.".to_owned(),
			));
		}
		let mut trimmed = NewBudget {
			name: budget.name.trim().to_owned(),
			..budget.clone()
		};
		for account in &mut trimmed.accounts {
			account.name = account.name.trim().to_owned();
			if account.name.is_empty() {
				return Err(CoreError::Invalid(
					"Enter a name for each account.".to_owned(),
				));
			}
			// Actual can't load an amount past its MAX_SAFE_NUMBER, 2^51 - 1
			// minor units (loot-core/src/shared/util.ts:426), and hangs on it.
			if account.starting_balance.minor().unsigned_abs() > MAX_SAFE_MINOR.unsigned_abs() {
				return Err(CoreError::Overflow);
			}
			account.opening_balance()?;
			account.loan = crate::accounts::loan_terms_for(account)?;
		}
		let today = options.today();
		build_aside(budget_dir, "creating", cancel, |inner| {
			std::fs::create_dir(inner).map_err(budget_error("create"))?;
			B::create(inner, &trimmed, today)
		})?;
		Session::open(budget_dir, options)
	}

	/// Copies an Actual export into `budget_dir`, which must not exist yet,
	/// and opens the copy.
	pub fn import_actual_zip(
		zip: &Path,
		budget_dir: &Path,
		options: SessionOptions,
	) -> Result<Self, CoreError> {
		Session::import_actual_zip_until(zip, budget_dir, options, &CancelToken::default())
	}

	/// `import_actual_zip`, built in a hidden folder and renamed into place,
	/// so a crash or a cancel never leaves half a budget at `budget_dir`.
	pub fn import_actual_zip_until(
		zip: &Path,
		budget_dir: &Path,
		options: SessionOptions,
		cancel: &CancelToken,
	) -> Result<Self, CoreError> {
		let today = options.today();
		let mut from_actual = FromActual::default();
		build_aside(budget_dir, "importing", cancel, |inner| {
			from_actual = B::import_actual_zip(zip, inner, today)?;
			Ok(())
		})?;
		let mut session = Session::open_unchecked(budget_dir, options)?;
		session.from_actual = from_actual;
		// R-REL-3: the budget as it arrived from Actual, before any edit. The
		// open check starts after it, so the open snapshot is always newer and
		// retention never counts it as replaced by this one.
		if session.read_only().is_none()
			&& let Err(problem) = session.snapshot(SnapshotReason::Import)
		{
			session.snapshot_failed(SnapshotReason::Import, problem);
		}
		// MIG-1.1 (#128): an Actual import makes the upgrade offer due, unless
		// the file already says so, such as a round trip that carries `1`.
		let marked = session
			.data()?
			.settings
			.contains_key(&SettingKey::MigrationOffered);
		if session.read_only().is_none() && !marked {
			session.write_outside_undo(crate::migration::offer_due_rows())?;
		}
		session.start_open_check();
		Ok(session)
	}

	/// What Actual changed in the file this session imported (EXP-6). Empty
	/// for a budget that was only opened.
	pub fn actual_edits(&self) -> &[ActualEdit] {
		&self.from_actual.edits
	}

	/// The budget to move by hand for card rows deleted, split or moved in the
	/// file this session imported. One line each in the summary (EXP-6.4).
	pub fn card_rows_edited_in_actual(&self) -> &[CardRowEdit] {
		&self.from_actual.card_rows
	}

	pub fn actual_origin(&self) -> Result<Option<Vec<u8>>, CoreError> {
		self.bus()?.store().actual_origin()
	}

	pub fn declined_note_lines(&self) -> Result<BTreeSet<String>, CoreError> {
		self.bus()?.store().declined_note_lines()
	}
	pub fn dir(&self) -> &Path {
		&self.dir
	}

	/// The local date the shell last read the budget as of.
	pub fn today(&self) -> CivilDate {
		self.today
	}

	/// Pins the shell's local date, so commands that date rows (a new
	/// account's starting balance) never use the UTC date the session
	/// opened with. Every call the shell makes with a local `today` sets it.
	pub fn set_today(&mut self, today: CivilDate) {
		self.today = today;
	}

	/// The person's time zone, for the day a moment in the budget was theirs.
	pub fn set_local_time(&mut self, time: LocalTime) {
		if let State::Open(bus) = &mut self.state {
			bus.set_local_time(time.clone());
		}
		self.local_time = time;
	}

	pub fn read_only(&self) -> Option<ReadOnlyReason> {
		match &self.state {
			State::Open(bus) => bus.read_only(),
			State::Closed(_) => None,
		}
	}

	/// Rows the loader couldn't represent. They stay in the file untouched.
	pub fn load_report(&self) -> &LoadReport {
		&self.load_report
	}

	pub fn data(&self) -> Result<&BudgetData, CoreError> {
		self.bus().map(CommandBus::data)
	}

	pub fn can_undo(&self) -> bool {
		self.bus().is_ok_and(CommandBus::can_undo)
	}

	pub fn can_redo(&self) -> bool {
		self.bus().is_ok_and(CommandBus::can_redo)
	}

	/// What the Edit menu's Undo names: the step `undo` would undo.
	pub fn undo_name(&self) -> Option<UndoName> {
		self.bus().ok().and_then(CommandBus::undo_name)
	}

	pub fn redo_name(&self) -> Option<UndoName> {
		self.bus().ok().and_then(CommandBus::redo_name)
	}

	/// Why a snapshot failed. A failed snapshot never stops the budget
	/// opening. An open or hourly snapshot's problem lasts until any later
	/// snapshot works, since each holds the budget as it is now. The import
	/// snapshot's lasts until another import snapshot works: no later copy
	/// holds the budget as it arrived.
	pub fn snapshot_problem(&self) -> Option<&CoreError> {
		self.snapshot_problem.as_ref().map(|(_, problem)| problem)
	}

	/// The kind of snapshot `snapshot_problem` is about.
	pub fn snapshot_problem_reason(&self) -> Option<SnapshotReason> {
		self.snapshot_problem.as_ref().map(|(reason, _)| *reason)
	}

	fn snapshot_failed(&mut self, reason: SnapshotReason, problem: CoreError) {
		let hides_an_operations_problem = reason.is_routine()
			&& self
				.snapshot_problem
				.as_ref()
				.is_some_and(|(failed, _)| !failed.is_routine());
		if !hides_an_operations_problem {
			self.snapshot_problem = Some((reason, problem));
		}
	}

	fn snapshot_worked(&mut self, reason: SnapshotReason) {
		if self
			.snapshot_problem
			.as_ref()
			.is_some_and(|(failed, _)| failed.is_routine() || *failed == reason)
		{
			self.snapshot_problem = None;
		}
	}

	/// Why the last run of the daily schedule service failed, until a later
	/// run works. A failed run never stops editing or the rest of `maintain`.
	pub fn schedule_problem(&self) -> Option<&str> {
		self.schedule_problem.as_deref()
	}

	/// What the last daily interest run left out, until one leaves out
	/// nothing.
	pub fn interest_problem(&self) -> Option<&InterestProblem> {
		self.interest_problem.as_ref()
	}

	/// What the background check found: SQLite's integrity check and the
	/// invariant audit. `None` until the check finishes, or when it couldn't
	/// run. Findings are reported and never fixed; only damage SQLite itself
	/// finds turns the budget read-only.
	pub fn audit_report(&self) -> Option<&AuditReport> {
		self.audit.as_ref()
	}

	/// True while the full integrity check and open snapshot still run.
	pub fn open_check_pending(&self) -> bool {
		self.open_check.is_some()
	}

	pub fn retention(&self) -> RetentionPolicy {
		self.options.retention
	}

	/// Takes effect at the next prune, the open snapshot's included when it's
	/// set before the first `snapshot_if_due`.
	pub fn set_retention(&mut self, retention: RetentionPolicy) {
		self.options.retention = retention;
	}

	/// Picks up the background open check if it has finished. Returns what
	/// subscribers were told when it turned the budget read-only.
	pub fn poll(&mut self) -> Option<ChangeSet> {
		self.lock_cards_if_idle();
		let changed = self.settle_open_check(false);
		self.scrub();
		changed
	}

	/// Waits for the background open check, for callers that need its verdict.
	pub fn wait_for_open_check(&mut self) -> Option<ChangeSet> {
		self.settle_open_check(true)
	}

	pub fn perform<C: Command + ?Sized>(&mut self, command: &C) -> Result<ChangeSet, CoreError> {
		self.perform_as(command, Undo::Step(None), Vec::new())
	}

	pub(crate) fn perform_as<C: Command + ?Sized>(
		&mut self,
		command: &C,
		undo: Undo,
		mut secrets: Vec<SecretChange>,
	) -> Result<ChangeSet, CoreError> {
		self.poll();
		// A read-only budget refuses before planning, so the banner's reason
		// wins over whatever the plan would have said.
		self.bus_mut()?.ensure_writable()?;
		if let Some(reason) = command.snapshot_first_in(self.data()?) {
			self.snapshot(reason)?;
		}
		let clears_schedule_run = command.clears_schedule_run(self.data()?, self.today);
		let undo = match undo {
			Undo::Outside => Undo::Outside,
			_ => match command.undo_name(self.data()?) {
				Some(name) if command.continues_last_step() => Undo::Continue(name),
				name => Undo::Step(name),
			},
		};
		let by_person = undo != Undo::Outside;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let Planned {
			rows,
			effects: card_effects,
			..
		} = planned(command, bus.data(), &mut self.sheet, self.today, by_person)?;
		self.card_effects = CardEffects::default();
		self.erase_with_their_cards(&rows, &mut secrets)?;
		let erases = secrets.iter().any(|change| change.before.is_some());
		let today = self.today;
		let State::Open(bus) = &mut self.state else {
			return Err(closed());
		};
		let sheet = &mut self.sheet;
		bus.set_today(today);
		let mut refreshed = false;
		let performed = bus.perform_with_secrets(undo, rows, secrets, |data, changed| {
			if !crate::goals::has_active_goals(data) {
				return Ok(Vec::new());
			}
			sheet.refresh(data, changed);
			refreshed = true;
			Ok(crate::goals::newly_reached(data, sheet.get(data, today)?))
		});
		let changed = match performed {
			Ok(changed) => changed,
			Err(error) => {
				if refreshed {
					self.sheet.clear();
				}
				return Err(error);
			}
		};
		self.card_effects = card_effects;
		if erases {
			self.log_holds_erased = true;
			self.scrub();
		}
		self.dirty |= !changed.is_empty();
		if !changed.is_empty() {
			self.register = None;
			if clears_schedule_run {
				self.write_schedule_run(None);
			}
		}
		if refreshed {
			self.classification.refresh(&changed);
		} else {
			self.after_change(&changed);
		}
		Ok(changed)
	}

	/// WAL-6.2: a card that goes takes its number and PIN with it.
	fn erase_with_their_cards(
		&self,
		rows: &[Row],
		secrets: &mut Vec<SecretChange>,
	) -> Result<(), CoreError> {
		let gone = rows.iter().filter_map(|row| match row {
			Row::Card(row) if row.value.is_none() => Some(&row.id),
			_ => None,
		});
		for card in gone {
			for field in CardField::ALL {
				if secrets
					.iter()
					.any(|change| change.card == *card && change.field == field)
				{
					continue;
				}
				let before = self.backend()?.card_secret(card, field)?;
				if before.is_some() {
					secrets.push(SecretChange {
						card: card.clone(),
						field,
						before,
						after: None,
					});
				}
			}
		}
		Ok(())
	}

	/// Clears erased details out of the write-ahead log. When something is
	/// reading it, `poll` tries again. The erase itself has committed, so a
	/// failure here is no reason to report it as failed.
	pub(crate) fn scrub(&mut self) {
		if self.log_holds_erased
			&& self
				.backend()
				.is_ok_and(|store| store.empty_log().unwrap_or(false))
		{
			self.log_holds_erased = false;
		}
	}

	fn scrub_after(&mut self, changed: &ChangeSet) {
		if changed
			.entities
			.iter()
			.any(|entity| matches!(entity, EntityRef::Card(_)))
		{
			self.log_holds_erased = true;
			self.scrub();
		}
	}

	pub(crate) fn erased_card_vault(&mut self) {
		self.log_holds_erased = true;
		self.scrub();
	}

	/// What the last command did to cards beyond its own rows, for the line
	/// that says what moved (docs/finance/wallet.md GC-2.2, GC-7.5).
	pub fn card_effects(&self) -> &CardEffects {
		&self.card_effects
	}

	/// What `command` would do to cards and to To Budget, planned as `perform`
	/// plans it and refused as it would refuse. Nothing is written, and the
	/// numbers' lock is left as it is.
	pub fn card_preview<C: Command + ?Sized>(
		&mut self,
		command: &C,
		today: CivilDate,
	) -> Result<CardPreview, CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		bus.ensure_writable()?;
		let data = bus.data();
		let Planned {
			rows,
			effects,
			worked_on,
		} = planned(command, data, &mut self.sheet, today, true)?;
		let mut after = worked_on.unwrap_or_else(|| data.clone());
		crate::writes::apply(&mut after, &rows);
		let written = wallet::written_rows(data, &after, &rows)?;
		let changed = ChangeSet {
			entities: rows
				.into_iter()
				.map(|row| Change::put(data, row).entity())
				.collect(),
			everything: false,
		};
		let mut sheet = self.sheet.clone();
		sheet.refresh(&after, &changed);
		let (before, after) = (self.sheet.get(data, today)?, sheet.get(&after, today)?);
		let to_budget = |sheet: &EnvelopeSheet, month| {
			sheet
				.summary(month)
				.map_or(Money::ZERO, |summary| summary.to_budget)
		};
		let this_month = today.year_month();
		let month = effects
			.set_asides
			.first()
			.map_or(this_month, |moved| moved.month);
		let mut to_budget_short = None;
		let mut next = month;
		while next <= month.max(this_month) {
			let left = to_budget(after, next);
			let lowest =
				to_budget_short.map_or(Money::ZERO, |short: ToBudgetShort| short.to_budget);
			if left < lowest && left < to_budget(before, next) {
				to_budget_short = Some(ToBudgetShort {
					month: next,
					to_budget: left,
				});
			}
			next = next.offset(1)?;
		}
		Ok(CardPreview {
			to_budget: to_budget(after, month),
			effects,
			written,
			month,
			to_budget_short,
		})
	}

	/// Actual's daily schedule service (`schedules/app.ts:858-881`): once a
	/// day, gated by `metadata.json`'s `lastScheduleRun`, post due and missed
	/// auto-post bills and move paid ones on, in one transaction that is not
	/// an undo step: Actual runs it in a mutator that isn't `undoable`
	/// (`schedules/app.ts:924`, `undo.ts:49`), so opening a budget never
	/// leaves something to undo. The day is marked done after the commit,
	/// outside SQLite, unless a bill was left to Actual (D60), so Actual's own
	/// service still runs it. The outcome is also kept for `schedule_problem`.
	pub fn run_schedules(&mut self, today: CivilDate) -> Result<ChangeSet, CoreError> {
		let ran = self.run_schedule_service(today);
		self.schedule_problem = ran.as_ref().err().map(ToString::to_string);
		ran
	}

	fn run_schedule_service(&mut self, today: CivilDate) -> Result<ChangeSet, CoreError> {
		self.poll();
		if self.read_only().is_some() {
			return Ok(ChangeSet::default());
		}
		let metadata = self.dir.join(METADATA_FILE);
		let day = today.to_string();
		if veritas_actual::last_schedule_run(&metadata)?.as_deref() == Some(day.as_str()) {
			return Ok(ChangeSet::default());
		}
		let now_ms = self.now().timestamp_millis() as f64;
		let planned = crate::bills::advance(self.data()?, today, now_ms)?;
		let rows = planned.rows;
		let changed = self.perform_as(
			&move |_: &BudgetData| Ok(rows.clone()),
			Undo::Outside,
			Vec::new(),
		)?;
		if let Some(crate::bills::ScheduleRun::Done(day)) = planned.schedule_run {
			self.write_schedule_run(Some(day));
		}
		Ok(changed)
	}

	/// The daily interest run (INT-6.1), after the bills. Its periods are
	/// written as waiting first, outside undo, so undoing what it added leaves
	/// them waiting (INT-6.9). Gives the last day of each it added, all of them
	/// one undo step. What it couldn't add is also kept for `interest_problem`.
	pub fn run_interest(
		&mut self,
		today: CivilDate,
	) -> Result<(ChangeSet, Vec<CivilDate>), CoreError> {
		self.interest_problem = None;
		let ran = self.add_due_interest(today);
		if let Err(error) = &ran {
			self.interest_problem = Some(InterestProblem::Failed(error.to_string()));
		}
		ran
	}

	fn add_due_interest(
		&mut self,
		today: CivilDate,
	) -> Result<(ChangeSet, Vec<CivilDate>), CoreError> {
		self.poll();
		if self.read_only().is_some() {
			return Ok((ChangeSet::default(), Vec::new()));
		}
		let now_ms = self.now().timestamp_millis() as f64;
		let run = crate::interest::daily(self.data()?, today, now_ms)?;
		let skipped = run.skipped.into_iter().next();
		self.interest_problem = skipped.map(InterestProblem::Skipped);
		if run.held.is_empty() {
			return Ok((ChangeSet::default(), Vec::new()));
		}
		let held = run.held;
		let mut changed = self.perform_as(
			&move |_: &BudgetData| Ok(held.clone()),
			Undo::Outside,
			Vec::new(),
		)?;
		if !run.added.is_empty() {
			let added = self.perform(&PlannedRows {
				name: UndoName::AddInterest,
				rows: run.booked,
			})?;
			changed.entities.extend(added.entities);
		}
		Ok((changed, run.added))
	}

	/// Best effort: the commit already stands, and a missed write only means
	/// a service run that finds nothing new to post (`app.ts:318-333`).
	fn write_schedule_run(&self, day: Option<CivilDate>) {
		let _ = veritas_actual::set_last_schedule_run(&self.dir.join(METADATA_FILE), day);
	}

	/// A page of the register, from the index kept since the last commit when
	/// the same scope, filter and sort were asked for (R-PERF-3).
	pub fn register_page(
		&mut self,
		scope: &crate::register::Scope,
		filter: &crate::register::Filter,
		sort: crate::register::Sort,
		offset: usize,
		limit: usize,
	) -> Result<crate::register::Page, CoreError> {
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let data = bus.data();
		let fresh = self
			.register
			.as_ref()
			.is_some_and(|index| index.answers(scope, filter, sort));
		if !fresh {
			self.register = Some(crate::register::index(data, scope, filter, sort)?);
		}
		match &self.register {
			Some(index) => index.page(data, offset, limit),
			None => Err(CoreError::Internal(
				"the register index went missing".to_owned(),
			)),
		}
	}

	/// A settings write that is not an undo step (MIG-1.8): only the upgrade
	/// sheet's `migration.offered` and `migration.dismissed`, and the
	/// old-scale notice's dismissal, which stamps `amount_scale` (CLS-12.20),
	/// the saved CSV mappings (CSV-6.4), and a proposal another AI app left
	/// in the inbox folder (D87 section 3), which arrives on its own and is
	/// no step of the user's.
	pub fn write_outside_undo(&mut self, rows: Vec<Row>) -> Result<ChangeSet, CoreError> {
		let allowed = |row: &Row| {
			matches!(
				row,
				Row::Setting(Setting {
					key: SettingKey::MigrationOffered
						| SettingKey::MigrationDismissed
						| SettingKey::AmountScale
						| SettingKey::CsvMappings,
					..
				}) | Row::AiProposal(veritas_domain::AiProposalRow { value: Some(_), .. })
			)
		};
		if !rows.iter().all(allowed) {
			return Err(CoreError::Invalid(
				"Only the upgrade sheet's offer and dismissals, the scale notice's dismissal, saved CSV mappings and proposals from other AI apps are written outside undo."
					.to_owned(),
			));
		}
		self.poll();
		let changed = self.bus_mut()?.perform_rows_outside_undo(rows)?;
		self.after_change(&changed);
		Ok(changed)
	}

	pub fn undo(&mut self) -> Result<ChangeSet, CoreError> {
		self.poll();
		let changed = self.bus_mut()?.undo()?;
		self.scrub_after(&changed);
		self.after_change(&changed);
		Ok(changed)
	}

	pub fn redo(&mut self) -> Result<ChangeSet, CoreError> {
		self.poll();
		let changed = self.bus_mut()?.redo()?;
		self.scrub_after(&changed);
		self.after_change(&changed);
		Ok(changed)
	}

	/// Runs `read` against the budget and its envelope sheet as of `today`,
	/// which the shell passes as its local date. The sheet is cached and kept
	/// up to date by every commit, so reads don't recompute it.
	pub fn with_sheet<T>(
		&mut self,
		today: CivilDate,
		read: impl FnOnce(&BudgetData, &EnvelopeSheet) -> Result<T, CoreError>,
	) -> Result<T, CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let sheet = self.sheet.get(bus.data(), today)?;
		read(bus.data(), sheet)
	}

	/// The Budget screen opened: Actual's `get-budget-bounds` creates the
	/// months up to three past the latest allocation, held to sixty months
	/// after today's, and keeps every month already created (PAR-1 rule 2).
	pub fn refresh_budget_range(&mut self, today: CivilDate) -> Result<(), CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		self.sheet.refresh_range(bus.data(), today)
	}

	/// Runs `read` against the budget and every row's classification, which
	/// is cached until a commit changes something it reads.
	pub fn with_classification<T>(
		&mut self,
		read: impl FnOnce(&BudgetData, &Classification) -> Result<T, CoreError>,
	) -> Result<T, CoreError> {
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		read(bus.data(), self.classification.get(bus.data()))
	}

	/// What `read` returns on the budget as it is and on a copy of it with
	/// `command` applied, both as of `today` and over the same months. The
	/// copy is dropped before this returns: nothing is written and no undo
	/// step is made. A command that refuses on the copy gives its own error
	/// as the second value.
	pub fn on_a_copy<C: Command + ?Sized, T>(
		&mut self,
		command: &C,
		today: CivilDate,
		read: impl Fn(&BudgetData, &EnvelopeSheet, &Classification) -> Result<T, CoreError>,
	) -> Result<(T, Result<T, CoreError>), CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let data = bus.data();
		let classification = self.classification.get(data);
		let before = read(data, self.sheet.get(data, today)?, classification)?;
		let planned = planned(command, data, &mut self.sheet, today, true);
		let sheet = self.sheet.get(data, today)?;
		let after = planned.and_then(|Planned { rows, .. }| {
			let copy = crate::writes::applied(data, &rows);
			let range = sheet
				.range()
				.union(veritas_engine::BudgetRange::of(&copy, today)?);
			let copy_sheet = EnvelopeSheet::compute_over(&copy, today, range)?;
			let only_transactions = rows.iter().all(|row| matches!(row, Row::Transaction(_)));
			let copy_classification = if only_transactions {
				let mut kept = classification.clone();
				let written = rows
					.iter()
					.filter_map(|row| match row {
						Row::Transaction(transaction) => Some(transaction.id.clone()),
						_ => None,
					})
					.collect();
				kept.reclassify(&copy, &written);
				kept
			} else {
				veritas_reports::classify(&copy)
			};
			read(&copy, &copy_sheet, &copy_classification)
		});
		Ok((before, after))
	}

	/// `with_sheet` and `with_classification` together, for a screen that
	/// shows envelope figures beside report figures (the Goals screen).
	pub fn with_sheet_and_classification<T>(
		&mut self,
		today: CivilDate,
		read: impl FnOnce(&BudgetData, &EnvelopeSheet, &Classification) -> Result<T, CoreError>,
	) -> Result<T, CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let data = bus.data();
		let sheet = self.sheet.get(data, today)?;
		read(data, sheet, self.classification.get(data))
	}

	/// `with_sheet_and_classification` for a page whose other parts can go
	/// ahead while the classification is worked out.
	pub fn with_sheet_and_classification_when_asked<T>(
		&mut self,
		today: CivilDate,
		read: impl FnOnce(&BudgetData, &EnvelopeSheet, &ClassificationWhenAsked) -> Result<T, CoreError>,
	) -> Result<T, CoreError> {
		self.today = today;
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let data = bus.data();
		let sheet = self.sheet.get(data, today)?;
		self.classification
			.lend(data, |classification| read(data, sheet, classification))
	}

	/// The budget, plus the envelope sheet as of `today` only when `sheet`
	/// asks for it.
	pub fn with_sheet_if<T>(
		&mut self,
		today: CivilDate,
		sheet: bool,
		read: impl FnOnce(&BudgetData, Option<&EnvelopeSheet>) -> Result<T, CoreError>,
	) -> Result<T, CoreError> {
		let State::Open(bus) = &self.state else {
			return Err(closed());
		};
		let data = bus.data();
		let envelopes = if sheet {
			self.today = today;
			Some(self.sheet.get(data, today)?)
		} else {
			None
		};
		read(data, envelopes)
	}

	fn after_change(&mut self, changed: &ChangeSet) {
		self.dirty |= !changed.is_empty();
		if !changed.is_empty() {
			self.register = None;
		}
		self.classification.refresh(changed);
		if let State::Open(bus) = &self.state {
			self.sheet.refresh(bus.data(), changed);
		}
	}

	pub fn subscribe(&mut self, listener: Arc<dyn ChangeListener>) -> Subscription {
		match &mut self.state {
			State::Open(bus) => bus.subscribe(listener),
			State::Closed(listeners) => listeners.subscribe(listener),
		}
	}

	pub fn unsubscribe(&mut self, subscription: Subscription) {
		match &mut self.state {
			State::Open(bus) => bus.unsubscribe(subscription),
			State::Closed(listeners) => listeners.unsubscribe(subscription),
		}
	}

	/// Takes the hourly snapshot when the budget changed and the last snapshot
	/// is an hour old. The app calls this on a timer.
	pub fn snapshot_if_due(&mut self) -> Result<Option<Snapshot>, CoreError> {
		self.poll();
		if self.open_check.is_some() {
			return Ok(None);
		}
		if std::mem::take(&mut self.prune_after_open)
			&& let Err(problem) =
				prune_snapshots(&self.snapshots, &self.options.retention, self.now())
		{
			self.snapshot_failed(SnapshotReason::Open, problem);
		}
		let due = self
			.last_snapshot
			.is_none_or(|last| self.now() - last >= SNAPSHOT_INTERVAL);
		if self.read_only().is_some() || !self.dirty || !due {
			return Ok(None);
		}
		match self.snapshot(SnapshotReason::Hourly) {
			Ok(snapshot) => Ok(Some(snapshot)),
			// R-REL-4: a safety failure alerts and never blocks, so the day's bills still post.
			Err(problem) => {
				self.snapshot_failed(SnapshotReason::Hourly, problem);
				Ok(None)
			}
		}
	}

	/// Snapshots the budget as it is now, then prunes old snapshots.
	pub fn snapshot(&mut self, reason: SnapshotReason) -> Result<Snapshot, CoreError> {
		self.ensure_writer()?;
		let now = self.now();
		let snapshot = take_snapshot(&self.db, &self.snapshots, reason, now)?;
		self.snapshot_worked(reason);
		self.dirty = false;
		self.last_snapshot = Some(now);
		prune_snapshots(&self.snapshots, &self.options.retention, now)?;
		Ok(snapshot)
	}

	pub fn snapshots(&self) -> Result<Vec<Snapshot>, CoreError> {
		list_snapshots(&self.snapshots)
	}

	/// The shell's first screen: the budget's name and its accounts in the
	/// sidebar groups (docs/finance/statements.md ST-9), balances as of today.
	pub fn overview(&mut self) -> Result<Overview, CoreError> {
		let today = self.today;
		let budget_name = self.budget_name()?;
		self.with_classification(|data, classification| {
			Ok(Overview {
				budget_name,
				number_format: Some(number_format(&data.format)),
				groups: account_groups(data, classification, today)?,
			})
		})
	}

	/// `budgetName` from metadata.json, as Actual's budget list shows it.
	pub fn budget_name(&self) -> Result<Option<String>, CoreError> {
		budget_name(&self.dir)
	}

	/// Writes an Actual zip of the budget to `to` (R-IO-2). A writable budget
	/// is snapshotted first, and the export is made from that snapshot. The
	/// invariant audit runs before anything is published: SQLite damage
	/// refuses the export, and other findings come back with it.
	pub fn export_actual_zip(&mut self, to: &Path) -> Result<AuditReport, CoreError> {
		self.export_actual_zip_until(to, &ActualExportChoices::default(), &CancelToken::default())
	}

	/// `export_actual_zip`, written beside `to` and renamed over it only if
	/// the export wasn't cancelled meanwhile.
	pub fn export_actual_zip_until(
		&mut self,
		to: &Path,
		choices: &ActualExportChoices,
		cancel: &CancelToken,
	) -> Result<AuditReport, CoreError> {
		self.poll();
		let today = self.today();
		let snapshot = if self.ensure_writer().is_ok() {
			Some(self.snapshot(SnapshotReason::Export)?.path)
		} else {
			None
		};
		// A prune can remove an Export snapshot dated before newer ones.
		let snapshot = snapshot.filter(|path| path.is_file());
		let metadata = self.dir.join(METADATA_FILE);
		let parent = to.parent().unwrap_or(Path::new("."));
		let name = to
			.file_name()
			.map(|name| name.to_string_lossy().into_owned())
			.ok_or_else(|| CoreError::Invalid("Choose a file to export to.".to_owned()))?;
		let (aside, reserved) = reserve_partial(parent, &name, budget_error("export"))?;
		drop(reserved);
		let exported = self
			.bus()
			.and_then(|bus| {
				bus.store().export_actual_zip(
					snapshot.as_deref(),
					&metadata,
					&aside,
					choices,
					today,
				)
			})
			.and_then(|outcome| match outcome {
				ExportOutcome::Exported(report) => Ok(report),
				ExportOutcome::Refused(report) => Err(CoreError::AuditFailed {
					violations: report.violations.len(),
				}),
			})
			.and_then(|report| cancel.check().map(|()| report))
			.and_then(|report| {
				std::fs::rename(&aside, to)
					.map(|()| report)
					.map_err(io_error("save the export as", to))
			});
		if exported.is_err() {
			let _ = std::fs::remove_file(&aside);
		}
		sync_dir(parent);
		exported
	}

	/// Where backups go. Swift holds the folder's security-scoped access and
	/// sets this each time it opens the budget.
	pub fn set_backup_folder(&mut self, folder: Option<PathBuf>) {
		self.backup_folder = folder;
	}

	/// How runs learn which volume the backup folder is on and whether it
	/// supports persistent IDs. Without both no folder is ever sure, so
	/// nothing is pruned or renamed.
	pub fn set_volume_ids(&mut self, volumes: Option<Arc<dyn VolumeIds>>) {
		self.volumes = volumes.map(Volumes);
	}

	pub fn backup_folder(&self) -> Option<&Path> {
		self.backup_folder.as_deref()
	}

	pub fn last_backup(&self) -> Option<&BackupResult> {
		self.last_backup.as_ref()
	}

	/// What the shell needs to ask whether a run is due, without holding this
	/// session while it reads the backup folder; `None` while no folder is set.
	pub fn backup_probe(&self) -> Result<Option<BackupProbe>, CoreError> {
		let Some(root) = &self.backup_folder else {
			return Ok(None);
		};
		let (name, budget_id) = self.backup_identity()?;
		Ok(Some(BackupProbe {
			root: root.clone(),
			name,
			budget_id,
			record: self.recorded_backup_folder(),
			volumes: self.volumes.clone(),
		}))
	}

	/// Whether a daily run is due on `day`, the shell's local date: a backup
	/// folder is set and its `.veritas` copy for `day` doesn't exist yet.
	pub fn backup_is_due(&self, day: NaiveDate) -> Result<bool, CoreError> {
		match self.backup_probe()? {
			Some(probe) => probe.is_due(day, Cadence::Daily),
			None => Ok(false),
		}
	}

	fn backup_identity(&self) -> Result<(String, String), CoreError> {
		let name = clean_name(self.budget_name()?.as_deref());
		let id = match self.bus()?.store().document_header()? {
			Some(header) => header.budget_id,
			None => self
				.dir
				.file_name()
				.map_or_else(String::new, |n| n.to_string_lossy().into_owned()),
		};
		Ok((name, id))
	}

	/// The part of a backup that needs the session: a complete copy of the
	/// committed budget, written into the working copy's own folder under a
	/// new generation. The rest of the run, `run_backup`, works from that
	/// copy and leaves the session free, so editing never waits on an
	/// export. `device` is the `savedBy` the copy carries, and `day` the
	/// shell's local date the files are named by.
	pub fn start_backup(&mut self, day: NaiveDate, device: &str) -> Result<BackupPlan, CoreError> {
		let root = self
			.backup_folder
			.clone()
			.ok_or_else(|| CoreError::Invalid("Choose a folder for backups first.".to_owned()))?;
		let (name, budget_id) = self.backup_identity()?;
		sweep_stale_partials(&self.dir, Some("backup.veritas"));
		let (copy, reserved) =
			reserve_partial(&self.dir, "backup.veritas", budget_error("make a copy of"))?;
		drop(reserved);
		let _ = std::fs::remove_file(&copy);
		let header = match self.bus()?.store().write_document_copy(&copy, device) {
			Ok(Some(header)) => header,
			Ok(None) => {
				return Err(CoreError::Invalid(
					"Save this budget to a file before you back it up.".to_owned(),
				));
			}
			Err(error) => return Err(error),
		};
		Ok(BackupPlan {
			at: self.now(),
			root,
			name,
			budget_id,
			day,
			copy,
			generation: header.generation,
			record: self.recorded_backup_folder(),
			volumes: self.volumes.clone(),
		})
	}

	/// Keeps how the last run went, for `last_backup`, and the folder it
	/// was sure is the budget's, for the next run on this Mac.
	pub fn record_backup(&mut self, result: BackupResult) {
		if let Some(folder) = &result.record {
			let recorded = self.recorded_backup_folder().unwrap_or_default();
			let record = recorded.with(folder.clone());
			if record != recorded {
				self.record_backup_folder(&record);
			}
		}
		self.last_backup = Some(result);
	}

	/// A record this Mac can't read counts as none.
	fn recorded_backup_folder(&self) -> Option<FolderRecord> {
		FolderRecord::parse(&std::fs::read_to_string(self.dir.join(BACKUP_FOLDER_ID_FILE)).ok()?)
	}

	/// Best effort: without it, the next run tells the folder by its marker.
	fn record_backup_folder(&self, record: &FolderRecord) {
		sweep_stale_partials(&self.dir, Some(BACKUP_FOLDER_ID_FILE));
		let Ok((partial, file)) =
			reserve_partial(&self.dir, BACKUP_FOLDER_ID_FILE, budget_error("save"))
		else {
			return;
		};
		drop(file);
		let Some(text) = record.to_text() else {
			return;
		};
		let written = std::fs::write(&partial, text)
			.and_then(|()| std::fs::rename(&partial, self.dir.join(BACKUP_FOLDER_ID_FILE)));
		if written.is_err() {
			let _ = std::fs::remove_file(&partial);
		}
	}

	/// A run that couldn't start, such as a budget with no document to copy.
	pub fn record_backup_failure(&mut self, problem: &CoreError) {
		self.last_backup = Some(BackupResult::failed(self.now(), problem));
	}

	/// Puts the budget back to a snapshot, named by its file name, and reloads
	/// it. The current state is snapshotted first, and undo history is
	/// cleared because it describes a budget that no longer exists.
	/// `lastScheduleRun` is cleared too: a snapshot holds only the database,
	/// while Actual's backup brings back metadata.json with it, so restoring
	/// to before today's run makes Actual's service run again on load
	/// (`backups.ts` `loadBackup`). Statement packets stay only when the
	/// snapshot has none at all, and pins likewise, as in the snapshot from
	/// just before the first Mac moved its own into the budget. Otherwise the
	/// snapshot's win, and later ones are only in the snapshot taken first.
	pub fn restore(&mut self, snapshot_id: &str) -> Result<ChangeSet, CoreError> {
		self.ensure_writer()?;
		let snapshot = self.find_snapshot(snapshot_id)?;
		self.settle_open_check(true);
		let document = self.bus()?.store().document_header()?;
		let mut packets_and_pins = crate::packets::rows(self.data()?);
		let listeners = self.close_bus();
		let restored = match &self.lock {
			Some(lock) => restore_snapshot(
				lock,
				&snapshot.path,
				&self.db,
				&self.snapshots,
				(self.options.clock)(),
			),
			None => Err(CoreError::ReadOnly(self.no_lock_reason())),
		};
		let reopened = self.reopen(listeners);
		let safety = restored?;
		reopened?;
		if let Some(document) = document {
			self.bus_mut()?.store_mut().keep_document_row(&document)?;
		}
		let data = self.data()?;
		packets_and_pins.retain(|row| match row {
			Row::StatementPacket(_) => data.statement_packets.is_empty(),
			_ => data.pins.is_empty(),
		});
		self.bus_mut()?
			.perform_rows_outside_undo(packets_and_pins)?;
		self.write_schedule_run(None);
		if safety.is_some() {
			self.last_snapshot = Some(self.now());
		}
		self.dirty = false;
		Ok(self.announce_reload())
	}

	/// Drops everything in memory and loads the budget from disk again, for
	/// recovering after a bug left memory in doubt. Undo history is cleared.
	pub fn reload(&mut self) -> Result<ChangeSet, CoreError> {
		self.settle_open_check(true);
		let listeners = self.close_bus();
		self.reopen(listeners)?;
		Ok(self.announce_reload())
	}

	fn settle_open_check(&mut self, wait: bool) -> Option<ChangeSet> {
		let pending = self.open_check.take()?;
		if !wait && !pending.is_finished() {
			self.open_check = Some(pending);
			return None;
		}
		let checked = pending.wait();
		match checked.snapshot {
			Some(Ok(snapshot)) => {
				self.last_snapshot = Some(snapshot.taken_at);
				self.snapshot_worked(snapshot.reason);
				self.prune_after_open = true;
			}
			Some(Err(error)) => self.snapshot_failed(SnapshotReason::Open, error),
			None => {}
		}
		let sound = checked
			.report
			.as_ref()
			.is_some_and(|report| !report.is_corrupt());
		self.audit = checked.report;
		if sound {
			return None;
		}
		let State::Open(bus) = &mut self.state else {
			return None;
		};
		if rank(Some(ReadOnlyReason::AuditFailed)) >= rank(bus.read_only()) {
			return None;
		}
		bus.make_read_only(ReadOnlyReason::AuditFailed);
		let changed = ChangeSet::everything();
		bus.listeners().notify(&changed);
		Some(changed)
	}

	fn bus(&self) -> Result<&CommandBus<B>, CoreError> {
		match &self.state {
			State::Open(bus) => Ok(bus),
			State::Closed(_) => Err(closed()),
		}
	}

	pub(crate) fn bus_mut(&mut self) -> Result<&mut CommandBus<B>, CoreError> {
		match &mut self.state {
			State::Open(bus) => Ok(bus),
			State::Closed(_) => Err(closed()),
		}
	}

	fn close_bus(&mut self) -> Listeners {
		self.lock_cards();
		match std::mem::replace(&mut self.state, State::Closed(Listeners::default())) {
			State::Open(bus) => (*bus).into_listeners(),
			State::Closed(listeners) => listeners,
		}
	}

	fn reopen(&mut self, listeners: Listeners) -> Result<(), CoreError> {
		self.sheet.reset();
		self.register = None;
		self.classification.clear();
		match open_bus(
			&self.db,
			self.lock.as_ref(),
			self.options.forced_read_only,
			listeners,
			&self.options.clock,
		) {
			Ok((mut bus, report)) => {
				bus.set_local_time(self.local_time.clone());
				self.state = State::Open(Box::new(bus));
				self.load_report = report;
				Ok(())
			}
			Err((error, listeners)) => {
				self.state = State::Closed(listeners);
				Err(error)
			}
		}
	}

	/// For a write that is no row a view can name. The shell saves the
	/// document when it hears of one.
	pub(crate) fn announce_write(&mut self) -> ChangeSet {
		self.dirty = true;
		self.announce_reload()
	}

	fn announce_reload(&self) -> ChangeSet {
		let changed = ChangeSet::everything();
		if let State::Open(bus) = &self.state {
			bus.listeners().notify(&changed);
		}
		changed
	}

	/// The budget's own id: a native working copy keeps it in its
	/// `document` row, an Actual file in its metadata.
	pub fn budget_id(&self) -> Result<Option<String>, CoreError> {
		match self.backend()?.document_header()? {
			Some(header) => Ok(Some(header.budget_id)),
			None => metadata_text(&self.dir, "id"),
		}
	}

	pub(crate) fn backend(&self) -> Result<&B, CoreError> {
		self.bus().map(CommandBus::store)
	}

	pub(crate) fn backend_mut(&mut self) -> Result<&mut B, CoreError> {
		self.bus_mut().map(CommandBus::store_mut)
	}

	pub(crate) fn ensure_writer(&self) -> Result<(), CoreError> {
		let reason = self
			.read_only()
			.or(self.lock.is_none().then_some(self.no_lock_reason()));
		match reason {
			Some(reason) => Err(CoreError::ReadOnly(reason)),
			None => Ok(()),
		}
	}

	pub(crate) fn ensure_holds_lock(&self) -> Result<(), CoreError> {
		match self.lock {
			Some(_) => Ok(()),
			None => Err(CoreError::ReadOnly(self.no_lock_reason())),
		}
	}

	fn no_lock_reason(&self) -> ReadOnlyReason {
		self.options
			.forced_read_only
			.unwrap_or(ReadOnlyReason::OpenElsewhere)
	}

	fn find_snapshot(&self, id: &str) -> Result<Snapshot, CoreError> {
		self.snapshots()?
			.into_iter()
			.find(|snapshot| snapshot.path.file_name().is_some_and(|name| name == id))
			.ok_or_else(|| CoreError::NotFound {
				entity: "snapshot",
				id: id.to_owned(),
			})
	}

	pub(crate) fn now(&self) -> DateTime<Utc> {
		(self.options.clock)()
	}
}

/// Lower ranks win: a reason about the file itself beats one about who else
/// has it open.
fn rank(reason: Option<ReadOnlyReason>) -> u8 {
	match reason {
		Some(ReadOnlyReason::NewerActualVersion) => 0,
		Some(ReadOnlyReason::AuditFailed) => 1,
		Some(ReadOnlyReason::NewerVeritasSchema) => 2,
		Some(ReadOnlyReason::TrackingBudget) => 3,
		Some(ReadOnlyReason::OpenElsewhere | ReadOnlyReason::OpenOnAnotherMac) => 4,
		None => 5,
	}
}

impl<B: Backend> Drop for Session<B> {
	/// The open check and its snapshot run on connections of their own.
	/// Waiting for them means a closed budget has nothing left reading or
	/// writing its files, so the next writer isn't locked out and a deleted
	/// budget folder stays deleted.
	fn drop(&mut self) {
		if let Some(pending) = self.open_check.take() {
			pending.wait();
		}
	}
}

struct Planned {
	rows: Vec<Row>,
	effects: CardEffects,
	/// The copy of the budget the cards' part was worked out on, when there is
	/// one. It is `rows` applied once they are put on it again.
	worked_on: Option<BudgetData>,
}

/// The rows a command writes with what they do to cards added, for a save and
/// for anything that says beforehand what one would do.
fn planned<C: Command + ?Sized>(
	command: &C,
	data: &BudgetData,
	sheets: &mut SheetCache,
	today: CivilDate,
	by_person: bool,
) -> Result<Planned, CoreError> {
	let mut rows = if command.reads_sheet() {
		command.plan_with_sheet(data, sheets.get(data, today)?)?
	} else {
		command.plan(data)?
	};
	let source = command.load_source();
	let origin = if by_person {
		Origin::Person {
			source: source.as_ref(),
		}
	} else {
		Origin::Schedule
	};
	crate::bills::add_followed(data, &mut rows, Some(today))?;
	crate::interest::add_followed(data, &mut rows, Some(today))?;
	let (effects, worked_on) =
		wallet::add_card_effects(data, || sheets.get(data, today), &mut rows, origin, today)?;
	Ok(Planned {
		rows,
		effects,
		worked_on,
	})
}

fn closed() -> CoreError {
	CoreError::Storage("the budget couldn't be reopened. Close it and open it again".to_owned())
}

/// A writer that crashed can hold the lock for a moment longer, while a child
/// process it spawned shares its open files. One that closes unlocks first.
fn acquire_with_retry(
	dir: &Path,
	before_retry: Option<&(dyn Fn() + Send + Sync)>,
) -> Result<Option<WriterLock>, CoreError> {
	let mut attempt = 1;
	loop {
		match acquire(dir)? {
			Access::Writer(lock) => return Ok(Some(lock)),
			Access::ReadOnly(_) if attempt < LOCK_ATTEMPTS => {
				attempt += 1;
				if let Some(hook) = before_retry {
					hook();
				}
				std::thread::sleep(LOCK_RETRY_DELAY);
			}
			Access::ReadOnly(_) => return Ok(None),
		}
	}
}

/// Reasons a file can't be written come first (newer Actual, failed check,
/// newer Veritas tables, tracking budget), ahead of `OpenElsewhere`, which
/// goes away on its own. On failure the listeners come back.
fn open_bus<B: Backend>(
	db: &Path,
	lock: Option<&WriterLock>,
	forced: Option<ReadOnlyReason>,
	listeners: Listeners,
	clock: &Clock,
) -> Result<(CommandBus<B>, LoadReport), (CoreError, Listeners)> {
	let without_lock = forced.unwrap_or(ReadOnlyReason::OpenElsewhere);
	match open_backend::<B>(db, lock.is_some(), without_lock, clock) {
		Ok((backend, loaded, reason)) => {
			let permit = match (reason, lock) {
				(None, Some(lock)) => Permit::Write(lock),
				(reason, _) => Permit::ReadOnly(reason.unwrap_or(without_lock)),
			};
			let data = match veritas_domain::materialize(loaded.data) {
				Ok(data) => data,
				Err(error) => return Err((error, listeners)),
			};
			Ok((
				CommandBus::with_listeners(data, backend, permit, listeners),
				loaded.report,
			))
		}
		Err(error) => Err((error, listeners)),
	}
}

/// The read-only part of opening: the migration check, quick check, load
/// and budget type, with the reason the budget must stay read-only, if any.
fn inspect<B: Backend>(db: &Path) -> Result<(B, Loaded, Option<ReadOnlyReason>), CoreError> {
	let reader = B::open(db, StoreAccess::ReadOnly(ReadOnlyReason::OpenElsewhere))?;
	let mut reason = reader.read_only_reason()?;
	// The quick check reads every page and the load every row, so the quick
	// check runs on a reader of its own alongside the load.
	let (quick_problems, loaded) = std::thread::scope(|scope| {
		let quick = reason.is_none().then(|| {
			scope.spawn(|| {
				B::open(db, StoreAccess::ReadOnly(ReadOnlyReason::OpenElsewhere))?.quick_problems()
			})
		});
		let loaded = reader.load();
		let problems = quick.map_or(Ok(Vec::new()), |thread| {
			thread
				.join()
				.unwrap_or_else(|_| Err(CoreError::Internal("the quick check panicked".to_owned())))
		});
		(problems, loaded)
	});
	if !quick_problems?.is_empty() {
		reason = Some(ReadOnlyReason::AuditFailed);
	}
	let loaded = loaded?;
	if reason.is_none() && loaded.data.budget_type == BudgetType::Tracking {
		reason = Some(ReadOnlyReason::TrackingBudget);
	}
	Ok((reader, loaded, reason))
}

/// Reads everything that decides access through a read-only open, so a
/// budget that turns out read-only is never written. Only a writable one is
/// reopened for writing and adopted. The data loaded read-only is kept: the
/// writer lock means nothing else wrote in between, and adopt only adds
/// empty veritas_* tables.
fn open_backend<B: Backend>(
	db: &Path,
	writable: bool,
	without_lock: ReadOnlyReason,
	clock: &Clock,
) -> Result<(B, Loaded, Option<ReadOnlyReason>), CoreError> {
	if writable && B::needs_migration(db)? {
		migrate_after_snapshot::<B>(db, clock())?;
	}
	let (reader, loaded, reason) = match inspect::<B>(db) {
		// A process killed mid-write can leave a WAL that only a read-write
		// connection may recover. The writer lock means no other writer is
		// alive, so this one recovers it, then looks again.
		Err(CoreError::Storage(message)) if writable && message.contains("readonly database") => {
			B::recover_after_crash(db)?;
			inspect::<B>(db)?
		}
		inspected => inspected?,
	};
	if reason.is_some() || !writable {
		let reason = reason.unwrap_or(without_lock);
		return Ok((reader, loaded, Some(reason)));
	}
	drop(reader);
	let mut writer = B::open(db, StoreAccess::ReadWrite)?;
	match writer.adopt() {
		Ok(()) => Ok((writer, loaded, None)),
		Err(CoreError::ReadOnly(newer)) => {
			drop(writer);
			let reader = B::open(db, StoreAccess::ReadOnly(newer))?;
			Ok((reader, loaded, Some(newer)))
		}
		Err(error) => Err(error),
	}
}

/// D85 Phase C: a working copy from an earlier Veritas is copied into its
/// snapshots before its schema moves forward, so the restore list holds the
/// budget as it was. A snapshot that fails stops the open: nothing is
/// migrated without one.
fn migrate_after_snapshot<B: Backend>(db: &Path, now: DateTime<Utc>) -> Result<(), CoreError> {
	let snapshots = db
		.parent()
		.map(|dir| dir.join(SNAPSHOTS_DIR))
		.ok_or_else(|| CoreError::Internal("the working copy has no folder".to_owned()))?;
	take_snapshot(db, &snapshots, SnapshotReason::VersionChange, now)?;
	drop(B::open(db, StoreAccess::ReadWrite)?);
	Ok(())
}

pub(crate) fn budget_name(dir: &Path) -> Result<Option<String>, CoreError> {
	metadata_text(dir, "budgetName")
}

fn metadata_text(dir: &Path, key: &str) -> Result<Option<String>, CoreError> {
	let path = dir.join(METADATA_FILE);
	let text = match std::fs::read_to_string(&path) {
		Ok(text) => text,
		Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(None),
		Err(error) => return Err(io_error("read", &path)(error)),
	};
	let metadata: serde_json::Value = serde_json::from_str(&text).map_err(|_| {
		CoreError::Invalid(
			"This budget's Actual settings are damaged. Budget › Check Budget for Problems… may find the cause.".to_owned(),
		)
	})?;
	Ok(metadata
		.get(key)
		.and_then(serde_json::Value::as_str)
		.map(str::to_owned))
}

/// Builds a budget in a folder named like `budget_dir` (budgets take their id
/// from their folder's name) inside a hidden sibling, then renames it into
/// place unless cancelled. `build` gets that folder's path, not yet created.
/// On any failure the hidden sibling is removed.
pub(crate) fn build_aside(
	budget_dir: &Path,
	doing: &str,
	cancel: &CancelToken,
	build: impl FnOnce(&Path) -> Result<(), CoreError>,
) -> Result<(), CoreError> {
	if budget_dir.exists() {
		return Err(CoreError::Io(format!(
			"there's already a folder named {} there, so choose another name or folder for the budget",
			shown_name(budget_dir)
		)));
	}
	let parent = budget_dir.parent().unwrap_or(Path::new("."));
	let folder_name = budget_dir
		.file_name()
		.map(|name| name.to_string_lossy().into_owned())
		.ok_or_else(|| CoreError::Invalid("Choose a folder for the budget.".to_owned()))?;
	let prefix = format!(".{folder_name}.{doing}-");
	sweep_stale_folders(parent, &prefix);
	let staging = reserve_folder(parent, &prefix)?;
	let inner = staging.join(&folder_name);
	let built = build(&inner)
		.and_then(|()| sync_folder(&inner))
		.and_then(|()| cancel.check())
		.and_then(|()| std::fs::rename(&inner, budget_dir).map_err(budget_error("save")));
	let _ = std::fs::remove_dir_all(&staging);
	built?;
	sync_dir(parent);
	Ok(())
}

/// A fresh hidden folder `<prefix><pid>-<n>` in `parent`, unique to this
/// process and call.
fn reserve_folder(parent: &Path, prefix: &str) -> Result<PathBuf, CoreError> {
	static NEXT: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
	loop {
		let staging = parent.join(format!(
			"{prefix}{}-{}",
			std::process::id(),
			NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
		));
		match std::fs::create_dir(&staging) {
			Ok(()) => return Ok(staging),
			Err(error) if error.kind() == std::io::ErrorKind::AlreadyExists => {}
			Err(error) => return Err(budget_error("save")(error)),
		}
	}
}

/// What the budget stores in its preferences, read as Actual's useFormat
/// reads them: comma-dot, no currency and fractions shown when unset; the
/// symbol goes before the amount unless the position is `after`, and only
/// `true` puts a space between them, so an unset pair is before, no space.
fn number_format(prefs: &veritas_domain::FormatPrefs) -> veritas_domain::NumberFormat {
	use veritas_domain::NumberStyle;
	let style = [
		NumberStyle::CommaDot,
		NumberStyle::DotComma,
		NumberStyle::SpaceComma,
		NumberStyle::ApostropheDot,
		NumberStyle::CommaDotIn,
	]
	.into_iter()
	.find(|style| prefs.number_format.as_deref() == Some(style.actual_value()))
	.unwrap_or(NumberStyle::CommaDot);
	veritas_domain::NumberFormat {
		currency: prefs.currency_code.clone().filter(|code| !code.is_empty()),
		style,
		hide_decimals: prefs.hide_fraction,
		symbol_first: prefs.symbol_position.as_deref() != Some("after"),
		symbol_space: prefs.symbol_space.as_deref() == Some("true"),
	}
}
