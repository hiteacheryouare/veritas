use std::path::Path;
use std::sync::{Arc, Mutex, MutexGuard, PoisonError};

use veritas_domain::{CoreError, LocalTime, NewBudget, ZoneOffset};
use veritas_session::{
	Backend, Cadence, CancelToken, ChangeSet, Session as CoreSession, SessionOptions,
	SharedSession, SnapshotReason, run_backup,
};

use crate::accounts::{
	AccountList, AlsoDeleted, PayeeDetail, PayeeMemory, Reconciliation, RegisterFilter,
	RegisterPage, RegisterRow, RegisterScope, RegisterSort, RegisterTotals,
};
use crate::blocking::{CancelToken as CancelHandle, run};
use crate::budget::BudgetMonth;
use crate::closing::{ArchivedBalance, BudgetPlace, ClosePreview, CoverPreview, SplitDraft};
use crate::commands::Command;
use crate::from_actual::{ActualEdit, ActualExportOptions};
use crate::goals::GoalList;
use crate::interest::LoanStarts;
use crate::proposals::KeptGroups;
use crate::records::NewBudgetOptions;
use crate::records::{
	AuditFinding, BackupInfo, CategoryHistory, Change, InterestProblem, NumberFormat, Overview,
	Retention, SessionState, SnapshotInfo, StepTaken,
};
use crate::{FfiError, Month, guard};

/// Implemented in Swift. Called after every commit, undo, redo, restore or
/// reload, on the thread that made the call, once the session is free again,
/// so a listener may call straight back into the session.
#[uniffi::export(with_foreign)]
pub trait ChangeListener: Send + Sync {
	fn changed(&self, change: Change);
}

type Subscribers = Mutex<Vec<(u64, Arc<dyn ChangeListener>)>>;

/// Implemented in Swift: the UUID of the volume `path` is on and whether
/// that volume supports persistent IDs, each nil when the system gives none.
/// Backup runs call them off the main thread, without the session held.
#[uniffi::export(with_foreign)]
pub trait VolumeReader: Send + Sync {
	fn volume_uuid(&self, path: String) -> Option<String>;
	fn volume_supports_persistent_ids(&self, path: String) -> Option<bool>;
}

struct ForeignVolumes(Arc<dyn VolumeReader>);

impl veritas_session::VolumeIds for ForeignVolumes {
	fn volume_id(&self, root: &Path) -> Option<String> {
		self.0.volume_uuid(root.display().to_string())
	}

	fn supports_persistent_ids(&self, root: &Path) -> Option<bool> {
		self.0
			.volume_supports_persistent_ids(root.display().to_string())
	}
}

/// Collects what the core announces while it holds the session, so the
/// announcements can go out after the lock is released.
#[derive(Default)]
struct Outbox(Mutex<Vec<ChangeSet>>);

impl veritas_session::ChangeListener for Outbox {
	fn changed(&self, changes: &ChangeSet) {
		self.0
			.lock()
			.unwrap_or_else(PoisonError::into_inner)
			.push(changes.clone());
	}
}

fn options_on(today: &str) -> Result<SessionOptions, FfiError> {
	Ok(SessionOptions {
		today: Some(crate::budget::civil_date(today)?),
		..SessionOptions::default()
	})
}

/// The native working copy every `Session` edits (D85).
pub(crate) type NativeStore = veritas_store::WorkingCopy;

/// The FFI session over any backend, so tests can run it without SQLite
/// writes. `Session` below is this over the native working copy.
pub(crate) struct Core<B: Backend> {
	shared: SharedSession<B>,
	outbox: Arc<Outbox>,
	subscribers: Subscribers,
	next_subscription: Mutex<u64>,
	kept_groups: Mutex<KeptGroups>,
}

impl<B: Backend> Core<B> {
	pub(crate) fn new(mut session: CoreSession<B>) -> Self {
		let outbox = Arc::new(Outbox::default());
		session.subscribe(outbox.clone());
		Core {
			shared: SharedSession::new(session),
			outbox,
			subscribers: Mutex::new(Vec::new()),
			next_subscription: Mutex::new(0),
			kept_groups: Mutex::default(),
		}
	}

	/// A cancel that lands after the budget opened closes it again.
	pub(crate) fn open(
		directory: &str,
		today: &str,
		cancel: &CancelToken,
	) -> Result<Self, FfiError> {
		let options = options_on(today)?;
		guard(|| {
			let session = CoreSession::open(Path::new(directory), options)?;
			if cancel.is_cancelled() {
				return Err(CoreError::Cancelled);
			}
			Ok(session)
		})
		.map(Core::new)
	}

	pub(crate) fn create_budget(
		name: &str,
		directory: &str,
		format: &NumberFormat,
		options: &NewBudgetOptions,
		today: &str,
		cancel: &CancelToken,
	) -> Result<Self, FfiError> {
		let session_options = options_on(today)?;
		if options
			.accounts
			.iter()
			.any(|new| new.savings_rate.is_some())
		{
			let only = "only createAccount takes a savings rate";
			return Err(CoreError::Internal(only.to_owned()).into());
		}
		let budget = NewBudget {
			name: name.to_owned(),
			format: format.into(),
			retirement_401k: options.retirement_401k,
			hsa: options.hsa,
			accounts: options.accounts.iter().map(Into::into).collect(),
		};
		guard(|| {
			CoreSession::create_budget_until(Path::new(directory), &budget, session_options, cancel)
		})
		.map(Core::new)
	}

	pub(crate) fn import_actual_zip(
		zip: &str,
		into_directory: &str,
		today: &str,
		cancel: &CancelToken,
	) -> Result<Self, FfiError> {
		let options = options_on(today)?;
		guard(|| {
			CoreSession::import_actual_zip_until(
				Path::new(zip),
				Path::new(into_directory),
				options,
				cancel,
			)
		})
		.map(Core::new)
	}

	pub(crate) fn kept_groups(&self) -> MutexGuard<'_, KeptGroups> {
		self.kept_groups
			.lock()
			.unwrap_or_else(PoisonError::into_inner)
	}

	/// Runs one call on the session, then hands what changed to subscribers.
	pub(crate) fn call<T>(
		&self,
		call: impl FnOnce(&mut CoreSession<B>) -> Result<T, CoreError>,
	) -> Result<T, FfiError> {
		let result = guard(|| self.shared.with(call));
		self.deliver();
		result
	}

	fn deliver(&self) {
		let pending =
			std::mem::take(&mut *self.outbox.0.lock().unwrap_or_else(PoisonError::into_inner));
		if pending.is_empty() {
			return;
		}
		let subscribers: Vec<Arc<dyn ChangeListener>> = self
			.subscribers
			.lock()
			.unwrap_or_else(PoisonError::into_inner)
			.iter()
			.map(|(_, listener)| listener.clone())
			.collect();
		for changes in &pending {
			let change = Change::from(changes);
			for listener in &subscribers {
				listener.changed(change.clone());
			}
		}
	}

	pub(crate) fn state(&self) -> Result<SessionState, FfiError> {
		self.call(|session| {
			session.poll();
			Ok(SessionState {
				directory: session.dir().display().to_string(),
				read_only: session.read_only().map(Into::into),
				can_undo: session.can_undo(),
				can_redo: session.can_redo(),
				undo_name: session.undo_name().map(|name| name.title().to_owned()),
				redo_name: session.redo_name().map(|name| name.title().to_owned()),
				checking: session.open_check_pending(),
				snapshot_problem: session.snapshot_problem().map(ToString::to_string),
				snapshot_problem_is_import: session.snapshot_problem_reason()
					== Some(SnapshotReason::Import),
				schedule_problem: session.schedule_problem().map(ToOwned::to_owned),
				interest_problem: interest_problem(session)?,
				skipped_rows: session.load_report().skipped.len() as u64,
				audit_findings: match session.audit_report() {
					Some(report) => Some(
						report.violations.len() as u64
							+ u64::from(AuditFinding::old_scale(session.data()?).is_some()),
					),
					None => None,
				},
				backup_folder: session
					.backup_folder()
					.map(|folder| folder.display().to_string()),
				last_backup: session.last_backup().map(BackupInfo::from),
			})
		})
	}

	pub(crate) fn overview(&self, today: &str) -> Result<Overview, FfiError> {
		self.call(|session| {
			session.set_today(crate::budget::civil_date(today)?);
			session.overview().map(|overview| Overview::from(&overview))
		})
	}

	pub(crate) fn category_history(&self, category_id: &str) -> Result<CategoryHistory, FfiError> {
		self.call(|session| {
			let history = veritas_session::categories::category_history(
				session.data()?,
				&veritas_domain::CategoryId::new(category_id),
			)?;
			Ok(CategoryHistory {
				transactions: history.transactions as u64,
				budgeted_months: history.budgeted_months as u64,
				tax_bucket: history.tax_bucket,
			})
		})
	}

	pub(crate) fn accounts(&self) -> Result<AccountList, FfiError> {
		self.call(|session| crate::accounts::account_list(session.data()?))
	}

	pub(crate) fn register(
		&self,
		scope: &RegisterScope,
		filter: &RegisterFilter,
		sort: RegisterSort,
		offset: u64,
		limit: u64,
	) -> Result<RegisterPage, FfiError> {
		self.call(|session| {
			crate::accounts::register_page(session, scope, filter, sort, offset, limit)
		})
	}

	pub(crate) fn register_totals(
		&self,
		scope: &RegisterScope,
		filter: &RegisterFilter,
	) -> Result<RegisterTotals, FfiError> {
		self.call(|session| crate::accounts::register_totals(session.data()?, scope, filter))
	}

	pub(crate) fn register_row(&self, id: &str) -> Result<RegisterRow, FfiError> {
		self.call(|session| crate::accounts::register_row(session.data()?, id))
	}

	pub(crate) fn can_make_transfer(&self, ids: &[String]) -> Result<bool, FfiError> {
		let ids: Vec<veritas_domain::TransactionId> = ids
			.iter()
			.map(|id| veritas_domain::TransactionId::new(id.as_str()))
			.collect();
		self.call(|session| {
			Ok(veritas_session::make_transfer::can_make_transfer(
				session.data()?,
				&ids,
			))
		})
	}

	pub(crate) fn also_deleted(&self, ids: &[String]) -> Result<Option<AlsoDeleted>, FfiError> {
		let ids: Vec<veritas_domain::TransactionId> = ids
			.iter()
			.map(|id| veritas_domain::TransactionId::new(id.as_str()))
			.collect();
		self.call(|session| crate::accounts::also_deleted(session.data()?, &ids))
	}

	pub(crate) fn payees(&self) -> Result<Vec<PayeeDetail>, FfiError> {
		self.call(|session| Ok(crate::accounts::payee_list(session.data()?)))
	}

	pub(crate) fn payee_memory(&self, payee: &str) -> Result<Option<PayeeMemory>, FfiError> {
		self.call(|session| Ok(crate::accounts::payee_memory(session.data()?, payee)))
	}

	pub(crate) fn reconciliation(
		&self,
		account: &str,
		statement: i64,
	) -> Result<Reconciliation, FfiError> {
		self.call(|session| crate::accounts::reconciliation(session.data()?, account, statement))
	}

	pub(crate) fn goal_list(&self, today: &str) -> Result<GoalList, FfiError> {
		self.call(|session| {
			session.with_sheet_and_classification(
				crate::budget::civil_date(today)?,
				crate::goals::goal_list,
			)
		})
	}

	#[cfg(test)]
	pub(crate) fn goals(&self, today: &str) -> Result<Vec<crate::GoalSummary>, FfiError> {
		self.goal_list(today).map(|list| list.goals)
	}

	pub(crate) fn close_preview(
		&self,
		category_id: &str,
		rows: &[SplitDraft],
		move_later_to: Option<&BudgetPlace>,
		today: &str,
	) -> Result<ClosePreview, FfiError> {
		self.call(|session| {
			session.with_sheet(crate::budget::civil_date(today)?, |data, sheet| {
				crate::closing::close_preview(data, sheet, category_id, rows, move_later_to)
			})
		})
	}

	pub(crate) fn refresh_budget_range(&self, today: &str) -> Result<(), FfiError> {
		self.call(|session| session.refresh_budget_range(crate::budget::civil_date(today)?))
	}

	pub(crate) fn budget_month(&self, month: Month, today: &str) -> Result<BudgetMonth, FfiError> {
		self.call(|session| {
			let today = crate::budget::civil_date(today)?;
			session.with_sheet(today, |data, sheet| {
				crate::budget::budget_month(data, sheet, month)
			})
		})
	}

	pub(crate) fn budget_months(
		&self,
		first: Month,
		count: u32,
		today: &str,
	) -> Result<Vec<BudgetMonth>, FfiError> {
		self.call(|session| {
			let today = crate::budget::civil_date(today)?;
			session.with_sheet(today, |data, sheet| {
				crate::budget::budget_months(data, sheet, first, count)
			})
		})
	}

	pub(crate) fn export_actual_zip(
		&self,
		to: &str,
		options: ActualExportOptions,
		cancel: &CancelToken,
	) -> Result<Vec<AuditFinding>, FfiError> {
		self.call(|session| {
			session
				.export_actual_zip_until(Path::new(to), &options.into(), cancel)
				.map(|report| report.violations.iter().map(AuditFinding::from).collect())
		})
	}

	pub(crate) fn set_backup_folder(&self, folder: Option<String>) -> Result<(), FfiError> {
		self.call(|session| {
			session.set_backup_folder(folder.map(Into::into));
			Ok(())
		})
	}

	pub(crate) fn set_volume_reader(
		&self,
		reader: Option<Arc<dyn VolumeReader>>,
	) -> Result<(), FfiError> {
		self.call(|session| {
			session.set_volume_ids(reader.map(|reader| {
				Arc::new(ForeignVolumes(reader)) as Arc<dyn veritas_session::VolumeIds>
			}));
			Ok(())
		})
	}

	/// One backup run (D85 section 5). The session is held only to read what
	/// the due check needs, to copy the budget out, and to record the result:
	/// the due check reads the backup folder and the export writes it, and
	/// both run between, so edits never wait on a slow folder. `only_if_due`
	/// skips the run when the budget's folder already has its `.veritas`
	/// copy for `today`, or for `today`'s ISO week when it's `Weekly`.
	pub(crate) fn back_up(
		&self,
		today: &str,
		device: &str,
		only_if_due: Option<Cadence>,
	) -> Result<Option<BackupInfo>, FfiError> {
		let day = crate::budget::civil_date(today)?.naive();
		if let Some(cadence) = only_if_due {
			let probe = self.call(|session| match session.backup_probe() {
				Ok(probe) => Ok(Ok(probe)),
				Err(problem) => {
					session.record_backup_failure(&problem);
					Ok(Err(problem))
				}
			})?;
			let Some(probe) = probe.map_err(FfiError::from)? else {
				return Ok(None);
			};
			match probe.is_due(day, cadence) {
				Ok(true) => {}
				Ok(false) => return Ok(None),
				Err(problem) => {
					self.call(|session| {
						session.record_backup_failure(&problem);
						Ok(())
					})?;
					return Err(FfiError::from(problem));
				}
			}
		}
		let started = self.call(|session| match session.start_backup(day, device) {
			Ok(plan) => Ok(Ok(plan)),
			Err(problem) => {
				session.record_backup_failure(&problem);
				Ok(Err(problem))
			}
		})?;
		let plan = started.map_err(FfiError::from)?;
		let result = run_backup(plan);
		self.call(|session| {
			session.record_backup(result.clone());
			Ok(())
		})?;
		Ok(Some(BackupInfo::from(&result)))
	}

	pub(crate) fn audit_report(&self) -> Result<Option<Vec<AuditFinding>>, FfiError> {
		self.call(|session| {
			session.poll();
			let Some(report) = session.audit_report() else {
				return Ok(None);
			};
			let mut findings: Vec<AuditFinding> =
				report.violations.iter().map(AuditFinding::from).collect();
			findings.extend(AuditFinding::old_scale(session.data()?));
			Ok(Some(findings))
		})
	}

	pub(crate) fn dismiss_old_scale_notice(&self) -> Result<Change, FfiError> {
		self.call(|session| {
			let rows = veritas_session::amount_scale::dismiss_notice_rows(session.data()?);
			session.write_outside_undo(rows)
		})
		.map(|changes| Change::from(&changes))
	}

	pub(crate) fn perform(&self, command: Command) -> Result<Change, FfiError> {
		self.perform_until(command, &CancelToken::default())
	}

	/// `cancel` stops an import of a file, with the budget as it was. Any
	/// other command runs as `perform` runs it.
	pub(crate) fn perform_until(
		&self,
		command: Command,
		cancel: &CancelToken,
	) -> Result<Change, FfiError> {
		self.call(|session| {
			if let Some(today) = command.local_today() {
				session.set_today(crate::budget::civil_date(today)?);
			}
			let before = match &command {
				Command::Interest { command, .. } => command.before(session.data()?),
				_ => None,
			};
			let starts = LoanStarts::of(session.data()?);
			let changed = match command.file_import(cancel)? {
				Some(import) => session.perform(import.as_ref())?,
				None => session.perform(&command)?,
			};
			let mut change = Change::from(&changed);
			let data = session.data()?;
			change.interest_added = match &before {
				Some(before) => before.added(data),
				None => {
					change.unpaid_moved_to = starts.moved_to(data).map(|on| on.to_string());
					let added = starts.added(data);
					(!added.is_empty()).then(|| crate::interest::interest_added(&added))
				}
			};
			if let (Some(before), None) = (&before, &change.interest_added) {
				change.interest_changed = before.changed(data);
			}
			Ok(change)
		})
	}

	#[cfg(test)]
	pub(crate) fn undo(&self) -> Result<Change, FfiError> {
		self.call(CoreSession::undo)
			.map(|changes| Change::from(&changes))
	}

	#[cfg(test)]
	pub(crate) fn redo(&self) -> Result<Change, FfiError> {
		self.call(CoreSession::redo)
			.map(|changes| Change::from(&changes))
	}

	fn take_step(
		&self,
		name: fn(&CoreSession<B>) -> Option<veritas_session::UndoName>,
		take: fn(&mut CoreSession<B>) -> Result<veritas_session::ChangeSet, CoreError>,
	) -> Result<StepTaken, FfiError> {
		self.call(|session| {
			let name = name(session).map(|name| name.title().to_owned());
			let changes = take(session)?;
			Ok(StepTaken {
				name,
				change: Change::from(&changes),
			})
		})
	}

	pub(crate) fn subscribe(&self, listener: Arc<dyn ChangeListener>) -> Result<u64, FfiError> {
		guard(|| {
			let mut next = self
				.next_subscription
				.lock()
				.unwrap_or_else(PoisonError::into_inner);
			let id = *next;
			*next += 1;
			self.subscribers
				.lock()
				.unwrap_or_else(PoisonError::into_inner)
				.push((id, listener));
			Ok(id)
		})
	}

	pub(crate) fn unsubscribe(&self, subscription: u64) -> Result<(), FfiError> {
		guard(|| {
			self.subscribers
				.lock()
				.unwrap_or_else(PoisonError::into_inner)
				.retain(|(id, _)| *id != subscription);
			Ok(())
		})
	}

	pub(crate) fn snapshots(&self) -> Result<Vec<SnapshotInfo>, FfiError> {
		self.call(|session| {
			session
				.snapshots()
				.map(|snapshots| snapshots.iter().map(SnapshotInfo::from).collect())
		})
	}

	pub(crate) fn restore_snapshot(&self, id: &str) -> Result<Change, FfiError> {
		self.call(|session| session.restore(id))
			.map(|changes| Change::from(&changes))
	}

	pub(crate) fn retention(&self) -> Result<Retention, FfiError> {
		self.call(|session| Ok(session.retention().into()))
	}

	pub(crate) fn set_retention(&self, retention: Retention) -> Result<(), FfiError> {
		self.call(|session| {
			session.set_retention(retention.into());
			Ok(())
		})
	}

	/// Sets the session's local date from a call that carries the shell's
	/// `today` (v15), for reads that don't otherwise pass through it.
	pub(crate) fn pin_today(&self, today: &str) -> Result<(), FfiError> {
		self.call(|session| {
			session.set_today(crate::budget::civil_date(today)?);
			Ok(())
		})
	}

	pub(crate) fn maintain(&self, today: &str) -> Result<Maintained, FfiError> {
		self.call(|session| {
			let today = crate::budget::civil_date(today)?;
			session.set_today(today);
			session.lock_cards_if_idle();
			let flipped = session.poll();
			session.snapshot_if_due()?;
			let starts = LoanStarts::of(session.data()?);
			let mut posted = session.run_schedules(today).unwrap_or_default();
			let mut added = starts.added(session.data()?);
			let (interest, due) = session.run_interest(today).unwrap_or_default();
			added.extend(due);
			posted.entities.extend(interest.entities);
			Ok(Maintained {
				change: Change::from(&flipped.unwrap_or(posted)),
				interest_added: (!added.is_empty())
					.then(|| crate::interest::interest_added(&added)),
			})
		})
	}

	pub(crate) fn close(&self) -> Result<(), FfiError> {
		guard(|| self.shared.close())
	}
}

fn interest_problem<B: Backend>(
	session: &veritas_session::Session<B>,
) -> Result<Option<InterestProblem>, CoreError> {
	Ok(match session.interest_problem() {
		None => None,
		Some(veritas_session::InterestProblem::Failed(message)) => Some(InterestProblem::Failed {
			message: message.clone(),
		}),
		Some(veritas_session::InterestProblem::Skipped(account)) => {
			let found = session.data()?.accounts.get(account);
			found.map(|found| InterestProblem::Skipped {
				account_id: account.to_string(),
				account_name: found.name.clone(),
			})
		}
	})
}

/// How far a time zone is ahead of UTC from one moment on.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct TimeZoneOffset {
	/// Milliseconds since 1970.
	pub from_ms: i64,
	pub seconds: i32,
}

/// What `maintain` did.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Maintained {
	pub change: Change,
	/// For the toast. `nil` when it added none.
	pub interest_added: Option<crate::interest::InterestAdded>,
}

/// An open working copy's folder (D85): the working copy, its lock, its
/// snapshots and its metadata.json. Writing needs the folder's lock: a
/// second window on the same budget opens read-only, and
/// `state().read_only` says why.
#[derive(uniffi::Object)]
pub struct Session {
	pub(crate) core: Arc<Core<NativeStore>>,
}

impl Session {
	pub(crate) fn wrap(core: Core<NativeStore>) -> Arc<Session> {
		Arc::new(Session {
			core: Arc::new(core),
		})
	}
}

#[uniffi::export]
impl Session {
	/// Opens a budget folder. It is usable as soon as this returns, while the
	/// full integrity check finishes in the background. The work runs off the
	/// caller's thread; cancelling `cancel` closes the budget again.
	#[uniffi::constructor]
	pub async fn open(
		directory: String,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::open(&directory, &today, cancel)
		})
		.await
		.map(Session::wrap)
	}

	/// Starts a brand-new budget in `directory`, which must not exist yet, and
	/// opens it (R-IO-0). `today` is the local date, which its starting
	/// balances are dated. It is built aside and renamed into place, so
	/// cancelling `cancel` before then leaves nothing behind.
	#[uniffi::constructor]
	pub async fn create_budget(
		name: String,
		directory: String,
		format: NumberFormat,
		options: NewBudgetOptions,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::create_budget(&name, &directory, &format, &options, &today, cancel)
		})
		.await
		.map(Session::wrap)
	}

	/// Copies an Actual export into `into_directory`, which must not exist
	/// yet, then opens it as of `today`, the local date. The zip itself is
	/// only read, and cancelling
	/// `cancel` before the copy is in place leaves nothing behind.
	#[uniffi::constructor]
	pub async fn import_actual_zip(
		zip: String,
		into_directory: String,
		today: String,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::import_actual_zip(&zip, &into_directory, &today, cancel)
		})
		.await
		.map(Session::wrap)
	}

	pub fn state(&self) -> Result<SessionState, FfiError> {
		self.core.state()
	}

	/// v83, EXP-6. What Actual changed in the file this session imported, for
	/// the summary after the import. Empty for a budget that was only opened.
	pub fn actual_edits(&self) -> Result<Vec<ActualEdit>, FfiError> {
		self.core.call(|session| {
			let mut edits: Vec<ActualEdit> =
				session.actual_edits().iter().map(Into::into).collect();
			let data = session.data()?;
			edits.extend(
				session
					.card_rows_edited_in_actual()
					.iter()
					.map(|edit| ActualEdit::card_row(data, edit)),
			);
			Ok(edits)
		})
	}

	/// `None` while the background check still runs, or if it couldn't run.
	/// v31: with CLS-12.20's informational `oldScaleAmounts` finding last.
	pub fn audit_report(&self) -> Result<Option<Vec<AuditFinding>>, FfiError> {
		self.core.audit_report()
	}

	/// v31, CLS-12.20: dismisses the old-scale notice for good by stamping
	/// `amount_scale = 2dp`, a settings write that is not an undo step. The
	/// audit finding goes with it.
	pub fn dismiss_old_scale_notice(&self) -> Result<Change, FfiError> {
		self.core.dismiss_old_scale_notice()
	}

	/// The Budget screen for `month`, clamped to the months Actual has created.
	/// `today` is the local civil date, `YYYY-MM-DD`; it decides that range.
	/// Whether a category can simply be deleted, or has history to archive or
	/// move first.
	pub fn category_history(&self, category_id: String) -> Result<CategoryHistory, FfiError> {
		self.core.category_history(&category_id)
	}

	/// Every live account with its balances, note and last reconcile, and the
	/// account groups (R-ACC-1).
	pub fn accounts(&self) -> Result<AccountList, FfiError> {
		self.core.accounts()
	}

	/// One page of the register (R-ACC-2). `offset` rows in, at most `limit`.
	/// The running balance is set for one account in Actual's order with no
	/// filter.
	pub fn register(
		&self,
		scope: RegisterScope,
		filter: RegisterFilter,
		sort: RegisterSort,
		offset: u64,
		limit: u64,
	) -> Result<RegisterPage, FfiError> {
		self.core.register(&scope, &filter, sort, offset, limit)
	}

	/// The register header's figures for a scope: balance, cleared and
	/// uncleared over every row in it, and the filter's own sum while one is set.
	pub fn register_totals(
		&self,
		scope: RegisterScope,
		filter: RegisterFilter,
	) -> Result<RegisterTotals, FfiError> {
		self.core.register_totals(&scope, &filter)
	}

	/// One row as the register shows it, to refresh it after a `Change`.
	pub fn register_row(&self, transaction_id: String) -> Result<RegisterRow, FfiError> {
		self.core.register_row(&transaction_id)
	}

	/// v45. Whether `Command::MakeTransfer` accepts these rows: exactly two,
	/// neither already a transfer, in different accounts, amounts that cancel.
	pub fn can_make_transfer(&self, transaction_ids: Vec<String>) -> Result<bool, FfiError> {
		self.core.can_make_transfer(&transaction_ids)
	}

	/// v97. What `Command::DeleteTransactions` would delete beyond these rows,
	/// read before it runs. `nil` when nothing else goes.
	pub fn also_deleted(
		&self,
		transaction_ids: Vec<String>,
	) -> Result<Option<AlsoDeleted>, FfiError> {
		self.core.also_deleted(&transaction_ids)
	}

	/// Every live payee by name, transfer payees under their account's name.
	pub fn payees(&self) -> Result<Vec<PayeeDetail>, FfiError> {
		self.core.payees()
	}

	/// D38: the category and amount of the payee's most recent row, for quick
	/// entry. `nil` for a payee with no rows.
	pub fn payee_memory(&self, payee_id: String) -> Result<Option<PayeeMemory>, FfiError> {
		self.core.payee_memory(&payee_id)
	}

	/// The reconcile sheet's numbers for a statement balance (R-ACC-3).
	pub fn reconciliation(
		&self,
		account_id: String,
		statement_balance: i64,
	) -> Result<Reconciliation, FfiError> {
		self.core.reconciliation(&account_id, statement_balance)
	}

	/// Every goal, in budget order, as of `today` (`YYYY-MM-DD`). v31: with
	/// the old-scale notice (CLS-12.20).
	pub fn goals(&self, today: String) -> Result<GoalList, FfiError> {
		self.core.goal_list(&today)
	}

	/// v79. What `Command::CloseEnvelope` or `Command::CloseGoal` would do as
	/// the lines stand, and nothing is written. `rows` can be unfinished.
	pub fn close_preview(
		&self,
		category_id: String,
		rows: Vec<SplitDraft>,
		move_later_to: Option<BudgetPlace>,
		today: String,
	) -> Result<ClosePreview, FfiError> {
		self.core
			.close_preview(&category_id, &rows, move_later_to.as_ref(), &today)
	}

	/// v79. What `Command::CoverFromSeveral` would do in `month`. Refused once
	/// the envelope isn't overspent there.
	pub fn cover_preview(
		&self,
		category_id: String,
		month: Month,
		rows: Vec<SplitDraft>,
		today: String,
	) -> Result<CoverPreview, FfiError> {
		self.core.call(|session| {
			session.with_sheet(crate::budget::civil_date(&today)?, |data, sheet| {
				crate::closing::cover_preview(data, sheet, &category_id, month, &rows)
			})
		})
	}

	/// v79. Archived envelopes that hold money or are overspent this month, in
	/// budget order (TB-13.15). A closed goal isn't one.
	pub fn archived_balances(&self, today: String) -> Result<Vec<ArchivedBalance>, FfiError> {
		self.core.call(|session| {
			session.with_sheet(crate::budget::civil_date(&today)?, |data, sheet| {
				Ok(crate::closing::archived_balances(data, sheet))
			})
		})
	}

	/// Call when the Budget screen opens, before `budget_month`: the months
	/// reach three past the latest allocation, up to sixty after today's
	/// (Actual 26.12, PAR-1). Every commit, undo and redo grows it too; this
	/// catches a file changed before the screen opened. It never shrinks while
	/// the budget stays open.
	pub fn refresh_budget_range(&self, today: String) -> Result<(), FfiError> {
		self.core.refresh_budget_range(&today)
	}

	pub fn budget_month(&self, month: Month, today: String) -> Result<BudgetMonth, FfiError> {
		self.core.budget_month(month, &today)
	}

	/// v67. The multi-month Budget screen: `count` months from `first` in one read,
	/// oldest first. The window moves back so its last month is one Actual has
	/// created, and it holds at most as many months as the budget has.
	pub fn budget_months(
		&self,
		first: Month,
		count: u32,
		today: String,
	) -> Result<Vec<BudgetMonth>, FfiError> {
		self.core.budget_months(first, count, &today)
	}

	/// The budget's name and its accounts in the sidebar groups, balances as
	/// of today.
	pub fn overview(&self, today: String) -> Result<Overview, FfiError> {
		self.core.overview(&today)
	}

	/// Writes an Actual zip to `to` (R-IO-2), snapshotting a writable budget
	/// first. SQLite damage refuses it with `AuditFailed`. Other audit
	/// findings come back with the export.
	/// v83: `options` says what the file adds for a person to read in Actual.
	pub async fn export_actual_zip(
		&self,
		to: String,
		options: ActualExportOptions,
		cancel: Arc<CancelHandle>,
	) -> Result<Vec<AuditFinding>, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| {
			core.export_actual_zip(&to, options, cancel)
		})
		.await
	}

	/// The folder `back_up_now` writes to. Swift starts security-scoped
	/// access to it before setting it and keeps that access while the budget
	/// is open.
	pub fn set_backup_folder(&self, folder: Option<String>) -> Result<(), FfiError> {
		self.core.set_backup_folder(folder)
	}

	/// v66. How backup runs learn which volume the backup folder is on.
	/// Without a reader, or when it returns nil, no folder is ever sure, so
	/// runs never prune, rename or record one.
	pub fn set_volume_reader(&self, reader: Option<Arc<dyn VolumeReader>>) -> Result<(), FfiError> {
		self.core.set_volume_reader(reader)
	}

	/// v59. Writes today's backup into the backup folder, in a subfolder
	/// named after the budget: `YYYY-MM-DD-<budget name>.zip`, the Actual
	/// export with its self-check, and `YYYY-MM-DD-<budget name>.veritas`, a
	/// copy of the document. Each is written beside its name and renamed into
	/// place, and one that already exists for `today` is replaced whole. Then
	/// the tiers prune what they no longer keep: the newest of each of the
	/// last 7 days, 4 weeks and 12 months, only among files that match this
	/// naming for this budget. `today` is the local date, `YYYY-MM-DD`, and
	/// `device` is the `savedBy` the copy carries. A zip that fails its
	/// self-check isn't written, the copy still is, and `problem` says why.
	/// `Invalid` when no folder is set. The outcome also shows in
	/// `state().last_backup`.
	pub fn back_up_now(&self, today: String, device: String) -> Result<BackupInfo, FfiError> {
		self.core
			.back_up(&today, &device, None)?
			.ok_or_else(|| FfiError::Internal {
				message: "a forced backup was skipped".to_owned(),
			})
	}

	/// v59. `back_up_now`, but only when a backup folder is set and the
	/// budget's folder has no `.veritas` copy yet for `today`, or for
	/// `today`'s ISO week (Monday to Sunday) when `weekly`. `nil` means
	/// nothing was due. Throws when the backup folder can't be reached, or
	/// the run can't start (see `back_up_now`); a run that starts and fails
	/// returns a `BackupInfo` with `problem`. The folder is read without
	/// holding the budget, but never run it on the main thread.
	pub fn back_up_if_due(
		&self,
		today: String,
		device: String,
		weekly: bool,
	) -> Result<Option<BackupInfo>, FfiError> {
		let cadence = if weekly {
			Cadence::Weekly
		} else {
			Cadence::Daily
		};
		self.core.back_up(&today, &device, Some(cadence))
	}

	pub fn perform(&self, command: Command) -> Result<Change, FfiError> {
		self.core.perform(command)
	}

	/// v96. `perform` for `importTransactions` and `importCsv`, off the main
	/// thread: it says how many rows it has gone over and it can be cancelled,
	/// which leaves the budget as it was. Any other command runs to its end.
	pub async fn perform_import(
		&self,
		command: Command,
		cancel: Arc<CancelHandle>,
	) -> Result<Change, FfiError> {
		let core = self.core.clone();
		run(&cancel, move |cancel| core.perform_until(command, cancel)).await
	}

	pub fn undo(&self) -> Result<StepTaken, FfiError> {
		self.core
			.take_step(CoreSession::undo_name, CoreSession::undo)
	}

	pub fn redo(&self) -> Result<StepTaken, FfiError> {
		self.core
			.take_step(CoreSession::redo_name, CoreSession::redo)
	}

	/// Returns an id for `unsubscribe`.
	pub fn subscribe(&self, listener: Arc<dyn ChangeListener>) -> Result<u64, FfiError> {
		self.core.subscribe(listener)
	}

	pub fn unsubscribe(&self, subscription: u64) -> Result<(), FfiError> {
		self.core.unsubscribe(subscription)
	}

	/// Newest first.
	pub fn snapshots(&self) -> Result<Vec<SnapshotInfo>, FfiError> {
		self.core.snapshots()
	}

	/// Puts the budget back to a snapshot. The current state is snapshotted
	/// first, and undo history is cleared.
	pub fn restore_snapshot(&self, id: String) -> Result<Change, FfiError> {
		self.core.restore_snapshot(&id)
	}

	pub fn retention(&self) -> Result<Retention, FfiError> {
		self.core.retention()
	}

	pub fn set_retention(&self, retention: Retention) -> Result<(), FfiError> {
		self.core.set_retention(retention)
	}

	/// The app calls this right after opening a budget and then on a timer,
	/// every few minutes, with the local date (`YYYY-MM-DD`). It collects the
	/// background integrity check, takes the hourly snapshot when one is due,
	/// and once a day runs Actual's schedule service: due and missed
	/// auto-post bills are posted and paid ones move on, outside undo as in Actual,
	/// gated by `metadata.json`'s `lastScheduleRun` as Actual gates it
	/// (R-BILL-2). The change says what that posted, or that the check
	/// turned the budget read-only. v87: then it adds the interest that is due
	/// and needn't be asked about, as one undo step.
	pub fn maintain(&self, today: String) -> Result<Maintained, FfiError> {
		self.core.maintain(&today)
	}

	/// v83. The local date (`YYYY-MM-DD`) for calls that take none, such as
	/// `perform`. The app sets it before each one, so a budget left open past
	/// midnight writes the new day.
	pub fn set_today(&self, today: String) -> Result<(), FfiError> {
		self.core.pin_today(&today)
	}

	/// v89. The person's time zone, as every change of its offset, for a day
	/// that is stored as a moment, such as when an account was last
	/// reconciled. Each moment takes the offset in force then. Until it is
	/// set, those days are UTC's. The app sets it beside `setToday`.
	pub fn set_time_zone(&self, offsets: Vec<TimeZoneOffset>) -> Result<(), FfiError> {
		self.core.call(|session| {
			let offsets = offsets.iter().map(|offset| ZoneOffset {
				from_ms: offset.from_ms,
				seconds: offset.seconds,
			});
			session.set_local_time(LocalTime::new(offsets.collect())?);
			Ok(())
		})
	}

	/// Releases the budget's connection and lock now. Later calls fail.
	pub fn close(&self) -> Result<(), FfiError> {
		self.core.close()
	}
}

#[cfg(test)]
pub(crate) mod tests {
	use std::path::{Path, PathBuf};
	use std::sync::atomic::{AtomicUsize, Ordering};

	use veritas_engine::EnvelopeSheet;
	use veritas_session::SnapshotReason;

	use super::*;
	use crate::ReadOnlyKind;
	use crate::records::EntityKind;
	use crate::test_support::while_no_child_starts;

	pub(crate) struct Scratch(pub(crate) PathBuf);

	impl Scratch {
		fn new(label: &str) -> Self {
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

		fn budget(&self) -> String {
			self.0.join("budget").display().to_string()
		}
	}

	impl Drop for Scratch {
		fn drop(&mut self) {
			let _ = std::fs::remove_dir_all(&self.0);
		}
	}

	fn small_zip() -> String {
		Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/small.zip")
			.display()
			.to_string()
	}

	fn imported(label: &str) -> (Scratch, Arc<Core<crate::session::NativeStore>>) {
		let scratch = Scratch::new(label);
		let core = Core::<crate::session::NativeStore>::import_actual_zip(
			&small_zip(),
			&scratch.budget(),
			TODAY,
			&CancelToken::default(),
		)
		.unwrap();
		(scratch, Arc::new(core))
	}

	fn accounts(core: &Core<crate::session::NativeStore>) -> Vec<(String, String, bool)> {
		core.call(|session| {
			Ok(session
				.data()?
				.accounts
				.values()
				.map(|account| {
					(
						account.id.to_string(),
						account.name.clone(),
						account.tombstone,
					)
				})
				.collect())
		})
		.unwrap()
	}

	fn live_account(core: &Core<crate::session::NativeStore>) -> String {
		accounts(core)
			.into_iter()
			.find(|(_, _, tombstone)| !tombstone)
			.map(|(id, _, _)| id)
			.unwrap()
	}

	/// Calls back into the session from inside the callback, the way a view
	/// model refetching straight away would.
	struct Refetcher {
		core: Mutex<Option<Arc<Core<crate::session::NativeStore>>>>,
		heard: Mutex<Vec<(Change, bool)>>,
	}

	impl ChangeListener for Refetcher {
		fn changed(&self, change: Change) {
			let core = self.core.lock().unwrap().clone();
			let refetched = core.is_some_and(|core| core.state().is_ok());
			self.heard.lock().unwrap().push((change, refetched));
		}
	}

	fn refetcher(core: &Arc<Core<crate::session::NativeStore>>) -> Arc<Refetcher> {
		let listener = Arc::new(Refetcher {
			core: Mutex::new(Some(core.clone())),
			heard: Mutex::new(Vec::new()),
		});
		core.subscribe(listener.clone()).unwrap();
		listener
	}

	fn rename(account_id: &str, name: &str) -> Command {
		Command::RenameAccount {
			account_id: account_id.to_owned(),
			name: name.to_owned(),
		}
	}

	#[test]
	fn a_listener_hears_each_commit_and_can_call_straight_back_in() {
		// R-REL-5, and no deadlock when Swift refetches inside the callback.
		let (_scratch, core) = imported("listener");
		let listener = refetcher(&core);
		let account = live_account(&core);

		let change = core.perform(rename(&account, "  Everyday  ")).unwrap();
		core.undo().unwrap();
		core.redo().unwrap();

		assert_eq!(
			change.entities,
			[crate::EntityRef {
				kind: EntityKind::Account,
				id: Some(account.clone()),
				month: None,
			}]
		);
		let heard = listener.heard.lock().unwrap().clone();
		assert_eq!(heard.len(), 3);
		assert!(
			heard
				.iter()
				.all(|(heard, refetched)| *heard == change && *refetched)
		);
		assert!(accounts(&core).contains(&(account, "Everyday".to_owned(), false)));
		*listener.core.lock().unwrap() = None;
	}

	#[test]
	fn an_unsubscribed_listener_hears_nothing_more() {
		let (_scratch, core) = imported("unsubscribe");
		let listener = refetcher(&core);
		core.unsubscribe(0).unwrap();
		core.perform(rename(&live_account(&core), "Everyday"))
			.unwrap();
		assert!(listener.heard.lock().unwrap().is_empty());
		*listener.core.lock().unwrap() = None;
	}

	#[test]
	fn rename_account_validates_the_way_actual_does() {
		let (_scratch, core) = imported("rename-rules");
		let all = accounts(&core);
		let live: Vec<_> = all.iter().filter(|(_, _, tombstone)| !tombstone).collect();
		assert!(live.len() >= 2, "small has at least two open accounts");
		let (first, second) = (&live[0].0, &live[1].1);

		assert!(matches!(
			core.perform(rename("no-such-account", "Anything")),
			Err(FfiError::NotFound { .. })
		));
		assert!(matches!(
			core.perform(rename(first, "   ")),
			Err(FfiError::Invalid { .. })
		));
		match core.perform(rename(first, second)) {
			Err(FfiError::Invalid { message }) => assert!(!message.contains(second.as_str())),
			other => panic!("a duplicate name should be refused, got {other:?}"),
		}
		assert_eq!(accounts(&core), all);
		assert!(!core.state().unwrap().can_undo);
	}

	#[test]
	fn the_shell_reads_its_whole_state_in_one_call() {
		// R-REL-6: the second window shows the banner and refuses edits.
		let (scratch, core) = imported("state");
		let state = core.state().unwrap();
		assert_eq!(state.read_only, None);
		assert!(!state.can_undo);
		assert_eq!(state.snapshot_problem, None);
		assert!(!state.snapshot_problem_is_import);
		assert!(state.directory.ends_with("budget"));

		let second = Core::<crate::session::NativeStore>::open(
			&scratch.budget(),
			"2026-11-18",
			&CancelToken::default(),
		)
		.unwrap();
		assert_eq!(
			second.state().unwrap().read_only,
			Some(ReadOnlyKind::OpenElsewhere)
		);
		assert!(matches!(
			second.perform(rename(&live_account(&core), "Nope")),
			Err(FfiError::ReadOnly {
				reason: ReadOnlyKind::OpenElsewhere
			})
		));
	}

	#[test]
	fn restoring_a_snapshot_tells_every_listener_to_refetch_everything() {
		// R-REL-3
		let (_scratch, core) = imported("restore");
		core.call(|session| {
			session.wait_for_open_check();
			Ok(())
		})
		.unwrap();
		let snapshots = core.snapshots().unwrap();
		let mut reasons: Vec<crate::SnapshotKind> = snapshots.iter().map(|s| s.reason).collect();
		reasons.sort_by_key(|reason| format!("{reason:?}"));
		assert_eq!(
			reasons,
			[crate::SnapshotKind::Import, crate::SnapshotKind::Open],
			"the import's own snapshot, then the open check's"
		);
		let opened = snapshots
			.iter()
			.find(|s| s.reason == crate::SnapshotKind::Open)
			.unwrap();
		assert!(opened.taken_at.ends_with('Z'));
		let listener = refetcher(&core);

		let change = core.restore_snapshot(&opened.id).unwrap();

		assert!(change.everything);
		assert_eq!(listener.heard.lock().unwrap().len(), 1);
		let reasons: Vec<_> = core
			.call(|session| session.snapshots())
			.unwrap()
			.into_iter()
			.map(|snapshot| snapshot.reason)
			.collect();
		assert!(reasons.contains(&SnapshotReason::Restore));
		*listener.core.lock().unwrap() = None;
	}

	#[test]
	fn retention_changes_round_trip() {
		let (_scratch, core) = imported("retention");
		let retention = Retention {
			hourly: 24,
			daily: 14,
			monthly: 6,
			operation_days: 7,
		};
		core.set_retention(retention).unwrap();
		assert_eq!(core.retention().unwrap(), retention);
	}

	#[test]
	fn a_closed_session_frees_the_budget_and_refuses_calls() {
		// R-REL-6
		let (scratch, core) = imported("close");
		let reopened = while_no_child_starts(|| {
			core.close().unwrap();
			assert!(matches!(core.state(), Err(FfiError::Invalid { .. })));
			Core::<crate::session::NativeStore>::open(
				&scratch.budget(),
				"2026-11-18",
				&CancelToken::default(),
			)
			.unwrap()
		});
		assert_eq!(reopened.state().unwrap().read_only, None);
	}

	#[test]
	fn cls_12_20_an_imported_yen_budget_shows_the_notice_until_dismissed() {
		// An Actual import has no one-scale stamp. Read as yen, its budget
		// amounts may be old, so the Budget screen, the Goals screen and the
		// audit say so. Dismissing stamps the marker outside undo, and the
		// notice and the finding both go.
		let (_scratch, core) = imported("old-scale");
		let (month, today) = this_month();
		let as_yen = |core: &Core<crate::session::NativeStore>| {
			core.call(|session| {
				let mut data = session.data()?.clone();
				data.format.currency_code = Some("JPY".to_owned());
				let sheet = EnvelopeSheet::compute(&data, crate::budget::civil_date(&today)?)?;
				let shown = crate::budget::budget_month(&data, &sheet, month)?;
				Ok((shown.old_scale_notice, AuditFinding::old_scale(&data)))
			})
			.unwrap()
		};
		let (notice, finding) = as_yen(&core);
		assert!(notice.unwrap().starts_with(
			"Some budget amounts, holds or goals in this budget may show 100 times too small"
		));
		let finding = finding.unwrap();
		assert_eq!(finding.check, crate::AuditCheck::OldScaleAmounts);
		assert!(finding.detail.unwrap().contains("budget amounts"));
		assert_eq!(
			core.call(|session| Ok(AuditFinding::old_scale(session.data()?)))
				.unwrap(),
			None,
			"the fixture's own 2-place currency has one scale"
		);

		core.dismiss_old_scale_notice().unwrap();
		assert!(!core.state().unwrap().can_undo, "not an undo step");
		let (notice, finding) = as_yen(&core);
		assert_eq!((notice, finding), (None, None), "stamped for good");
	}

	#[test]
	fn the_audit_report_reaches_the_shell_once_the_background_check_is_done() {
		// R-REL-2
		let (_scratch, core) = imported("audit");
		core.call(|session| {
			session.wait_for_open_check();
			Ok(())
		})
		.unwrap();
		assert_eq!(core.state().unwrap().audit_findings, Some(0));
		assert_eq!(core.audit_report().unwrap(), Some(Vec::new()));
	}

	#[test]
	fn the_number_format_places_the_symbol_where_actual_does() {
		// Actual keeps the symbol's side and spacing as budget preferences
		// (currencySymbolPosition, currencySpaceBetweenAmountAndSymbol), set
		// from the currency table when a currency is picked. EUR reads
		// `1.234,56 €` there. Unset, useFormat puts the symbol before with no
		// space, so an imported budget reads the same in both apps.
		let scratch = Scratch::new("symbol-placement");
		let format = crate::NumberFormat {
			currency: Some("EUR".to_owned()),
			style: crate::NumberStyle::DotComma,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		};
		let options = crate::NewBudgetOptions {
			retirement_401k: false,
			hsa: false,
			accounts: Vec::new(),
		};
		let core = Core::<crate::session::NativeStore>::create_budget(
			"Euro",
			&scratch.budget(),
			&format,
			&options,
			TODAY,
			&CancelToken::default(),
		)
		.unwrap();
		let placement = |core: &Core<crate::session::NativeStore>| {
			let format = core.overview(TODAY).unwrap().number_format.unwrap();
			(format.symbol_first, format.symbol_space)
		};
		assert_eq!(placement(&core), (Some(false), Some(true)));
		assert!(
			!core
				.overview(TODAY)
				.unwrap()
				.number_format
				.unwrap()
				.hide_decimals,
			"a 2-place currency shows its fraction"
		);
		let stored: Vec<(String, String)> =
			crate::test_support::exported_actual_db(&scratch.0, &core)
				.prepare("SELECT id, value FROM preferences WHERE id LIKE 'currency%' ORDER BY id")
				.unwrap()
				.query_map([], |row| Ok((row.get(0)?, row.get(1)?)))
				.unwrap()
				.collect::<Result<_, _>>()
				.unwrap();
		assert_eq!(
			stored,
			[
				(
					"currencySpaceBetweenAmountAndSymbol".to_owned(),
					"true".to_owned()
				),
				("currencySymbolPosition".to_owned(), "after".to_owned()),
			]
		);
		core.close().unwrap();
		let db = scratch.0.join("budget").join("db.sqlite");
		let prefs = |sql: &str| {
			let connection = rusqlite::Connection::open(&db).unwrap();
			connection.execute_batch(sql).unwrap();
		};
		let reopened = || {
			Core::<crate::session::NativeStore>::open(
				&scratch.budget(),
				"2026-11-18",
				&CancelToken::default(),
			)
			.unwrap()
		};

		prefs("UPDATE budget SET symbol_position = 'before', symbol_space = 'false';");
		let core = reopened();
		assert_eq!(
			placement(&core),
			(Some(true), Some(false)),
			"the user's choice wins"
		);
		core.close().unwrap();

		prefs("UPDATE budget SET symbol_position = NULL, symbol_space = NULL;");
		let core = reopened();
		assert_eq!(
			placement(&core),
			(Some(true), Some(false)),
			"unset: Actual's default, not the table"
		);
		core.close().unwrap();
	}

	#[test]
	fn a_new_zero_place_budget_hides_the_fraction_as_actuals_picker_does() {
		// CLS-12.3, Currency.tsx:115-122: picking a 0-place currency sets
		// hideFraction to true, and any other currency to false.
		for (code, hidden) in [("JPY", "true"), ("KRW", "true"), ("USD", "false")] {
			let scratch = Scratch::new(&format!("hide-{code}"));
			let core = Core::<crate::session::NativeStore>::create_budget(
				code,
				&scratch.budget(),
				&crate::NumberFormat {
					currency: Some(code.to_owned()),
					style: crate::NumberStyle::CommaDot,
					hide_decimals: false,
					symbol_first: None,
					symbol_space: None,
				},
				&crate::NewBudgetOptions {
					retirement_401k: false,
					hsa: false,
					accounts: Vec::new(),
				},
				TODAY,
				&CancelToken::default(),
			)
			.unwrap();
			let shown = core
				.overview(TODAY)
				.unwrap()
				.number_format
				.unwrap()
				.hide_decimals;
			assert_eq!(shown.to_string(), hidden, "{code}");
			let stored: String = crate::test_support::exported_actual_db(&scratch.0, &core)
				.query_row(
					"SELECT value FROM preferences WHERE id = 'hideFraction'",
					[],
					|row| row.get(0),
				)
				.unwrap();
			core.close().unwrap();
			assert_eq!(stored, hidden, "{code}");
		}
	}

	#[test]
	fn the_shell_gets_an_overview_an_export_a_backup_and_the_budget_list() {
		// R-IO-2, R-REL-4, docs/finance/statements.md ST-9
		let (scratch, core) = imported("shell");
		let overview = core.overview(TODAY).unwrap();
		assert!(overview.budget_name.is_some());
		let format = overview.number_format.clone().unwrap();
		let prefs = data(&core).format;
		assert_eq!(
			format.currency,
			prefs.currency_code.filter(|c| !c.is_empty())
		);
		assert_eq!(format.hide_decimals, prefs.hide_fraction);
		assert_eq!(overview.groups.len(), 4);
		assert!(
			overview
				.groups
				.iter()
				.any(|group| !group.accounts.is_empty())
		);

		let zip = scratch.0.join("export.zip");
		core.export_actual_zip(
			&zip.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		assert!(zip.is_file());

		let back_up = |core: &Arc<Core<NativeStore>>| core.back_up("2026-12-14", "Test Mac", None);
		assert!(matches!(back_up(&core), Err(FfiError::Invalid { .. })));
		let folder = scratch.0.join("Backups");
		std::fs::create_dir(&folder).unwrap();
		core.set_backup_folder(Some(folder.display().to_string()))
			.unwrap();
		let info = back_up(&core).unwrap().unwrap();
		let state = core.state().unwrap();
		assert_eq!(state.backup_folder, Some(folder.display().to_string()));
		let last = state.last_backup.unwrap();
		assert_eq!(last, info);
		assert_eq!(last.problem, None);
		assert!(last.file.unwrap().contains("2026-12-14-"));
		assert!(last.document.unwrap().ends_with(".veritas"));
		assert!(last.document_generation.is_some());
		assert!(
			core.back_up("2026-12-14", "Test Mac", Some(Cadence::Daily))
				.unwrap()
				.is_none(),
			"today's copy is there, so nothing is due"
		);

		let weekly = |day: &str| core.back_up(day, "Test Mac", Some(Cadence::Weekly));
		assert!(
			weekly("2026-12-18").unwrap().is_none(),
			"Monday's copy is this ISO week's"
		);
		assert!(
			weekly("2026-12-21").unwrap().is_some(),
			"the next Monday starts a new week"
		);

		std::fs::remove_dir_all(&folder).unwrap();
		assert!(
			core.back_up("2026-12-15", "Test Mac", Some(Cadence::Daily))
				.is_err(),
			"an unplugged drive is a failure, not a quiet skip"
		);
		assert!(core.state().unwrap().last_backup.unwrap().problem.is_some());
	}

	/// Runs Actual's own API on a zip (tools/actual-oracle `dump`) with its
	/// clock pinned to `today`: it imports the budget and reports what Actual
	/// computes. `None` without the oracle, unless CI requires it.
	pub(crate) fn actual_reads(zip: &Path, today: &str) -> Option<serde_json::Value> {
		let oracle = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
		if !oracle.join("node_modules").exists() {
			assert!(
				std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
				"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
			);
			eprintln!("skipping the Actual side: run `cargo xtask oracle setup`");
			return None;
		}
		let output = crate::test_support::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.arg("dump")
				.arg(zip)
				.args(["--today", today]),
		)
		.expect("node runs");
		assert!(
			output.status.success(),
			"Actual couldn't read the export: {}",
			String::from_utf8_lossy(&output.stderr)
		);
		Some(serde_json::from_slice(&output.stdout).unwrap())
	}

	#[test]
	fn a_budget_created_in_veritas_exports_into_actual_with_the_same_balances() {
		// R-IO-0, R-IO-2, D52 to D56: create through the FFI with accounts of
		// several kinds and the 401(k) and HSA, export, and let Actual import it.
		use crate::{NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle};
		let scratch = Scratch::new("create-export");
		let account = |name: &str, kind, starting_balance| NewAccount {
			name: name.to_owned(),
			kind,
			starting_balance,
			loan: None,
			savings_rate: None,
		};
		let options = NewBudgetOptions {
			retirement_401k: true,
			hsa: true,
			accounts: vec![
				account("Checking", NewAccountKind::Checking, 250_000),
				account("Savings", NewAccountKind::Savings, 1_000_000),
				account("Visa", NewAccountKind::CreditCard, 45_000),
				account("Brokerage", NewAccountKind::Investment, 900_000),
				account("Mortgage", NewAccountKind::Mortgage, 25_000_000),
				account("Car loan", NewAccountKind::Loan, 1_200_000),
			],
		};
		let format = NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		};
		let core = Core::<crate::session::NativeStore>::create_budget(
			"Household",
			&scratch.budget(),
			&format,
			&options,
			TODAY,
			&CancelToken::default(),
		)
		.unwrap();

		let overview = core.overview(TODAY).unwrap();
		assert_eq!(overview.budget_name.as_deref(), Some("Household"));
		let balances: std::collections::BTreeMap<String, (String, i64)> = overview
			.groups
			.iter()
			.flat_map(|group| group.accounts.iter())
			.map(|account| (account.id.clone(), (account.name.clone(), account.balance)))
			.collect();
		assert_eq!(
			balances.len(),
			8,
			"six accounts plus the 401(k) and HSA: {balances:?}"
		);
		let by_name = |name: &str| balances.values().find(|(n, _)| n == name).unwrap().1;
		assert_eq!(by_name("Visa"), -45_000);
		assert_eq!(by_name("Mortgage"), -25_000_000);
		assert_eq!(by_name("Savings"), 1_000_000);

		let zip = scratch.0.join("Household.zip");
		let findings = core
			.export_actual_zip(
				&zip.display().to_string(),
				ActualExportOptions::default(),
				&CancelToken::default(),
			)
			.unwrap();
		assert!(findings.is_empty(), "{findings:?}");

		let Some(actual) = actual_reads(&zip, TODAY) else {
			return;
		};
		let computed = &actual["computed"]["accounts"];
		for (id, (name, balance)) in &balances {
			assert_eq!(
				computed[id]["balance"].as_i64(),
				Some(*balance),
				"{name}: Actual reads {}",
				computed[id]
			);
		}
		assert_eq!(computed.as_object().unwrap().len(), balances.len());
	}

	#[test]
	fn a_budget_left_open_past_midnight_writes_the_new_day() {
		let scratch = Scratch::new("past-midnight");
		let made = Core::<crate::session::NativeStore>::create_budget(
			"Household",
			&scratch.budget(),
			&crate::NumberFormat {
				currency: Some("USD".to_owned()),
				style: crate::NumberStyle::CommaDot,
				hide_decimals: false,
				symbol_first: None,
				symbol_space: None,
			},
			&crate::NewBudgetOptions {
				accounts: vec![crate::NewAccount {
					name: "Everyday".to_owned(),
					kind: crate::NewAccountKind::Checking,
					starting_balance: 100_000,
					loan: None,
					savings_rate: None,
				}],
				retirement_401k: false,
				hsa: false,
			},
			"2026-12-31",
			&CancelToken::default(),
		)
		.unwrap();
		let session = Session::wrap(made);
		let account = session.accounts().unwrap().accounts[0].id.clone();
		let adjust = |statement_balance| {
			let before = dates(&session);
			session
				.perform(Command::AddReconcileAdjustment {
					account_id: account.clone(),
					statement_balance,
				})
				.unwrap();
			let mut after = dates(&session);
			for date in before {
				after.remove(after.iter().position(|kept| *kept == date).unwrap());
			}
			after
		};
		assert_eq!(dates(&session), ["2026-12-31"]);
		assert_eq!(adjust(100_500), ["2026-12-31"]);
		session.set_today("2027-01-01".to_owned()).unwrap();
		assert_eq!(adjust(100_900), ["2027-01-01"]);
	}

	fn dates(session: &Session) -> Vec<String> {
		session
			.core
			.call(|session| {
				Ok(session
					.data()?
					.transactions
					.values()
					.map(|row| row.date.to_string())
					.collect())
			})
			.unwrap()
	}

	fn entries(dir: &Path) -> Vec<String> {
		let mut names: Vec<String> = std::fs::read_dir(dir)
			.unwrap()
			.map(|entry| entry.unwrap().file_name().to_string_lossy().into_owned())
			.collect();
		names.sort();
		names
	}

	/// Runs `work` while another thread cancels it after `delay`, the way
	/// Swift cancels the task when the user closes the setup sheet.
	fn cancelled_after<T>(
		delay: std::time::Duration,
		work: impl FnOnce(&CancelToken) -> Result<T, FfiError>,
	) -> Result<T, FfiError> {
		let cancel = CancelToken::default();
		let canceller = {
			let cancel = cancel.clone();
			std::thread::spawn(move || {
				std::thread::sleep(delay);
				cancel.cancel();
			})
		};
		let result = work(&cancel);
		canceller.join().unwrap();
		result
	}

	#[test]
	fn cancelling_a_create_or_import_at_any_moment_leaves_a_whole_budget_or_nothing() {
		// R-REL-7, PLAN §6.6: a cancel either wins, and the folder is as it was,
		// or lands after the rename, and the budget is whole and free to open.
		use crate::{NewAccount, NewAccountKind, NewBudgetOptions, NumberFormat, NumberStyle};
		let format = NumberFormat {
			currency: Some("USD".to_owned()),
			style: NumberStyle::CommaDot,
			hide_decimals: false,
			symbol_first: None,
			symbol_space: None,
		};
		let options = NewBudgetOptions {
			retirement_401k: true,
			hsa: true,
			accounts: vec![NewAccount {
				name: "Checking".to_owned(),
				kind: NewAccountKind::Checking,
				starting_balance: 120_000,
				loan: None,
				savings_rate: None,
			}],
		};
		let create = |into: &str, cancel: &CancelToken| {
			Core::<crate::session::NativeStore>::create_budget(
				"Household",
				into,
				&format,
				&options,
				TODAY,
				cancel,
			)
		};
		let import = |into: &str, cancel: &CancelToken| {
			Core::<crate::session::NativeStore>::import_actual_zip(
				&small_zip(),
				into,
				TODAY,
				cancel,
			)
		};
		let mut outcomes = std::collections::BTreeMap::new();

		for (what, start) in [
			(
				"create",
				&create as &dyn Fn(&str, &CancelToken) -> Result<Core<_>, FfiError>,
			),
			("import", &import),
		] {
			let timing = Scratch::new("cancel-timing");
			let began = std::time::Instant::now();
			start(&timing.budget(), &CancelToken::default()).unwrap();
			let takes = began.elapsed();

			for step in 0..24u32 {
				let scratch = Scratch::new("cancel");
				let delay = takes * step / 16;
				match cancelled_after(delay, |cancel| start(&scratch.budget(), cancel)) {
					Err(FfiError::Cancelled) => {
						assert_eq!(
							entries(&scratch.0),
							Vec::<String>::new(),
							"{what} at {delay:?}"
						);
						*outcomes.entry((what, "cancelled")).or_insert(0) += 1;
					}
					Ok(core) => {
						assert_eq!(entries(&scratch.0), ["budget"], "{what} at {delay:?}");
						assert_eq!(core.state().unwrap().read_only, None);
						let reopened = while_no_child_starts(|| {
							core.close().unwrap();
							Core::<crate::session::NativeStore>::open(
								&scratch.budget(),
								"2026-11-18",
								&CancelToken::default(),
							)
							.unwrap()
						});
						assert_eq!(
							reopened.state().unwrap().read_only,
							None,
							"{what} at {delay:?}"
						);
						reopened
							.call(|session| {
								session.wait_for_open_check();
								Ok(())
							})
							.unwrap();
						assert_eq!(reopened.audit_report().unwrap(), Some(Vec::new()));
						*outcomes.entry((what, "finished")).or_insert(0) += 1;
					}
					Err(other) => panic!("{what} cancelled at {delay:?}: {other:?}"),
				}
			}
		}
		eprintln!("cancel outcomes: {outcomes:?}");
	}

	#[test]
	fn a_cancel_that_lands_after_open_finished_closes_the_budget_again() {
		// The token is checked once the budget is open, so a late cancel still
		// leaves no window holding the budget's lock.
		let (scratch, core) = imported("cancel-after-open");
		let reopened = while_no_child_starts(|| {
			core.close().unwrap();
			let cancel = CancelToken::default();
			cancel.cancel();

			let opened =
				Core::<crate::session::NativeStore>::open(&scratch.budget(), "2026-11-18", &cancel);

			assert!(
				matches!(opened, Err(FfiError::Cancelled)),
				"{:?}",
				opened.err()
			);
			Core::<crate::session::NativeStore>::open(
				&scratch.budget(),
				"2026-11-18",
				&CancelToken::default(),
			)
			.unwrap()
		});
		assert_eq!(reopened.state().unwrap().read_only, None);
	}

	#[test]
	fn an_import_cancelled_mid_flight_leaves_nothing_behind() {
		// The 100k-transaction fixture takes long enough to cancel mid-copy.
		let scratch = Scratch::new("cancel-import");
		let zip = Path::new(env!("CARGO_MANIFEST_DIR"))
			.join("../../fixtures/synthetic/perf-100k.zip")
			.display()
			.to_string();
		let cancel = CancelToken::default();
		let canceller = {
			let cancel = cancel.clone();
			std::thread::spawn(move || {
				std::thread::sleep(std::time::Duration::from_millis(30));
				cancel.cancel();
			})
		};

		let imported = Core::<crate::session::NativeStore>::import_actual_zip(
			&zip,
			&scratch.budget(),
			TODAY,
			&cancel,
		);

		canceller.join().unwrap();
		assert!(
			matches!(imported, Err(FfiError::Cancelled)),
			"{:?}",
			imported.err().map(|e| e.to_string())
		);
		assert_eq!(std::fs::read_dir(&scratch.0).unwrap().count(), 0);
	}

	/// A fixed today keeps the month range stable.
	pub(crate) fn this_month() -> (Month, String) {
		(
			Month {
				year: 2026,
				month: 11,
			},
			"2026-11-15".to_owned(),
		)
	}

	fn envelopes(sheet: &crate::BudgetMonth) -> Vec<&crate::EnvelopeRow> {
		sheet
			.groups
			.iter()
			.filter(|group| !group.is_income)
			.flat_map(|group| &group.envelopes)
			.collect()
	}

	#[test]
	fn the_budget_month_lists_every_group_with_income_last() {
		// R-BUD-1
		let (_scratch, core) = imported("budget-month");
		let (month, today) = this_month();
		let sheet = core.budget_month(month, &today).unwrap();
		assert!(!sheet.groups.is_empty());
		assert!(sheet.groups.last().unwrap().is_income);
		assert!(
			sheet.groups[..sheet.groups.len() - 1]
				.iter()
				.all(|g| !g.is_income)
		);
		let budgeted: i64 = sheet
			.groups
			.iter()
			.filter(|g| !g.is_income)
			.map(|g| g.budgeted)
			.sum();
		assert_eq!(budgeted, sheet.budgeted);
		let far = Month {
			year: 2999,
			month: 1,
		};
		assert_eq!(
			core.budget_month(far, &today).unwrap().month,
			sheet.last_month
		);
	}

	#[test]
	fn the_budget_months_are_each_months_screen_side_by_side_across_a_new_year() {
		let (_scratch, core) = imported("budget-months");
		let (_, today) = this_month();
		core.refresh_budget_range(&today).unwrap();
		let ym = |text: &str| -> Month { veritas_domain::YearMonth::parse(text).unwrap().into() };
		let window = core.budget_months(ym("2026-11"), 3, &today).unwrap();
		assert_eq!(
			window.iter().map(|sheet| sheet.month).collect::<Vec<_>>(),
			[ym("2026-11"), ym("2026-12"), ym("2027-01")]
		);
		for sheet in &window {
			assert_eq!(*sheet, core.budget_month(sheet.month, &today).unwrap());
		}
	}

	#[test]
	fn the_budget_months_stay_inside_the_months_actual_has_created() {
		// DynamicBudgetTable.tsx: the last column never passes the bounds' end
		let (_scratch, core) = imported("budget-months-bounds");
		let (month, today) = this_month();
		core.refresh_budget_range(&today).unwrap();
		let sheet = core.budget_month(month, &today).unwrap();
		let shown = |first: Month, count: u32| -> Vec<Month> {
			core.budget_months(first, count, &today)
				.unwrap()
				.into_iter()
				.map(|sheet| sheet.month)
				.collect()
		};
		let far = Month {
			year: 2999,
			month: 1,
		};
		let late = shown(far, 6);
		assert_eq!(late.len(), 6);
		assert_eq!(*late.last().unwrap(), sheet.last_month);
		let early = shown(
			Month {
				year: 1990,
				month: 1,
			},
			2,
		);
		assert_eq!(early[0], sheet.first_month);
		assert_eq!(shown(month, 0), [month], "a window always holds a month");
		let every = shown(sheet.first_month, u32::MAX);
		assert_eq!(every.first(), Some(&sheet.first_month));
		assert_eq!(every.last(), Some(&sheet.last_month));
	}

	#[test]
	fn the_months_grow_after_an_allocation_and_never_shrink_while_open() {
		// PAR-1 rules 1 and 2, as Actual 26.12's desktop re-asks for the
		// bounds after each change
		let (_scratch, core) = imported("budget-range");
		let (month, today) = this_month();
		let far = Month {
			year: 2999,
			month: 1,
		};
		let last = core.budget_month(month, &today).unwrap().last_month;
		let envelope = envelopes(&core.budget_month(month, &today).unwrap())[0].clone();
		let set = |amount: i64| {
			core.perform(Command::SetBudget {
				month: last,
				category_id: envelope.id.clone(),
				amount,
			})
			.unwrap();
		};
		set(1234);
		let extended: Month = crate::budget::year_month(last)
			.unwrap()
			.offset(3)
			.unwrap()
			.into();
		assert_eq!(
			core.budget_month(far, &today).unwrap().month,
			extended,
			"the edit itself adds the months"
		);
		core.refresh_budget_range(&today).unwrap();
		assert_eq!(core.budget_month(far, &today).unwrap().month, extended);

		set(0);
		core.refresh_budget_range(&today).unwrap();
		core.undo().unwrap();
		core.undo().unwrap();
		assert_eq!(
			core.budget_month(far, &today).unwrap().month,
			extended,
			"the range never shrinks while the budget is open"
		);
	}

	/// Fred's P1-11, with P1-9's numbers: with the Budget screen open, an
	/// allocation in 2028-09 creates months through 2028-12, so rollover from
	/// 2028-02 writes 11 rows and Car carries -30.00 into 2028-03.
	#[test]
	fn rollover_after_an_allocation_past_the_end_reaches_the_new_months() {
		let (_scratch, core) = imported("small");
		let today = "2027-03-10";
		let ym = |text: &str| -> Month { veritas_domain::YearMonth::parse(text).unwrap().into() };
		let far = ym("2999-01");
		core.refresh_budget_range(today).unwrap();
		assert_eq!(
			core.budget_month(far, today).unwrap().month,
			ym("2028-03"),
			"small.zip allocates nothing past 2027-12"
		);
		let january = core.budget_month(ym("2028-01"), today).unwrap();
		let car = envelopes(&january)[0].clone();
		let other = envelopes(&january)[1].id.clone();
		let account = core
			.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|a| !a.off_budget && !a.closed)
			.unwrap()
			.id;
		core.perform(Command::SetBudget {
			month: ym("2028-02"),
			category_id: car.id.clone(),
			amount: 10_000,
		})
		.unwrap();
		let mut purchase = typed(&account, -(13_000 + car.available));
		purchase.date = "2028-02-10".to_owned();
		purchase.category_id = Some(car.id.clone());
		add(&core, purchase);
		let available = |month: &str| {
			envelopes(&core.budget_month(ym(month), today).unwrap())
				.into_iter()
				.find(|e| e.id == car.id)
				.unwrap()
				.available
		};
		assert_eq!(available("2028-02"), -3_000);

		core.perform(Command::SetBudget {
			month: ym("2028-09"),
			category_id: other,
			amount: 5_000,
		})
		.unwrap();
		let rollover = || {
			core.perform(Command::SetCarryover {
				month: ym("2028-02"),
				category_id: car.id.clone(),
				carryover: true,
			})
			.unwrap();
		};
		let flagged = || -> Vec<String> {
			core.call(|session| {
				Ok(session
					.data()?
					.budget_cells
					.values()
					.filter(|cell| cell.category.as_str() == car.id && cell.carryover)
					.map(|cell| cell.month.to_string())
					.collect())
			})
			.unwrap()
		};
		rollover();
		let months = flagged();
		assert_eq!(months.len(), 11, "{months:?}");
		assert_eq!(months.first().map(String::as_str), Some("2028-02"));
		assert_eq!(months.last().map(String::as_str), Some("2028-12"));
		assert_eq!(available("2028-03"), -3_000);
		assert_eq!(available("2028-12"), -3_000);

		core.undo().unwrap();
		core.undo().unwrap();
		assert!(flagged().is_empty());
		assert_eq!(
			core.budget_month(far, today).unwrap().month,
			ym("2028-12"),
			"undoing the allocation keeps the months"
		);
		rollover();
		assert_eq!(flagged().len(), 11);
	}

	/// Fred's P1-12: a session date earlier than the latest it has seen
	/// restarts from that date's own range, and no budget row changes.
	#[test]
	fn a_session_date_moving_back_restarts_the_budget_range() {
		let (_scratch, core) = imported("small");
		let ym = |text: &str| -> Month { veritas_domain::YearMonth::parse(text).unwrap().into() };
		let far = ym("2999-01");
		core.refresh_budget_range("2027-03-10").unwrap();
		let january = core.budget_month(ym("2028-01"), "2027-03-10").unwrap();
		let other = envelopes(&january)[1].id.clone();
		let set = |amount: i64| {
			core.perform(Command::SetBudget {
				month: ym("2028-09"),
				category_id: other.clone(),
				amount,
			})
			.unwrap();
		};
		set(5_000);
		assert_eq!(
			core.budget_month(far, "2027-03-10").unwrap().month,
			ym("2028-12")
		);
		set(0);
		let cells = || {
			core.call(|session| Ok(session.data()?.budget_cells.clone()))
				.unwrap()
		};
		let before = cells();
		assert_eq!(
			core.budget_month(far, "2027-03-10").unwrap().month,
			ym("2028-12")
		);

		assert_eq!(
			core.budget_month(far, "2027-02-10").unwrap().month,
			ym("2028-02")
		);
		assert_eq!(cells(), before);
	}

	#[test]
	fn setting_a_budget_is_one_undo_step() {
		// R-BUD-1, R-REL-5
		let (_scratch, core) = imported("set-budget");
		let (month, today) = this_month();
		let envelope = envelopes(&core.budget_month(month, &today).unwrap())[0].clone();
		core.perform(Command::SetBudget {
			month,
			category_id: envelope.id.clone(),
			amount: envelope.budgeted + 1234,
		})
		.unwrap();
		let after = core.budget_month(month, &today).unwrap();
		let changed = envelopes(&after)
			.into_iter()
			.find(|e| e.id == envelope.id)
			.unwrap()
			.clone();
		assert_eq!(changed.budgeted, envelope.budgeted + 1234);
		assert_eq!(changed.available, envelope.available + 1234);
		assert_eq!(
			after.to_budget,
			core.budget_month(month, &today).unwrap().to_budget
		);
		core.undo().unwrap();
		let undone = core.budget_month(month, &today).unwrap();
		assert_eq!(
			envelopes(&undone)
				.into_iter()
				.find(|e| e.id == envelope.id)
				.unwrap()
				.budgeted,
			envelope.budgeted
		);
	}

	#[test]
	fn moving_budget_takes_from_one_envelope_and_gives_to_another() {
		// R-BUD-4
		let (_scratch, core) = imported("move-budget");
		let (month, today) = this_month();
		let before = core.budget_month(month, &today).unwrap();
		let rows = envelopes(&before);
		let (from, to) = (rows[0].clone(), rows[1].clone());
		core.perform(Command::MoveBudget {
			month,
			amount: 500,
			from_category_id: Some(from.id.clone()),
			to_category_id: Some(to.id.clone()),
		})
		.unwrap();
		let after = core.budget_month(month, &today).unwrap();
		let find = |id: &str| {
			envelopes(&after)
				.into_iter()
				.find(|e| e.id == id)
				.unwrap()
				.clone()
		};
		assert_eq!(find(&from.id).budgeted, from.budgeted - 500);
		assert_eq!(find(&to.id).budgeted, to.budgeted + 500);
		assert_eq!(after.to_budget, before.to_budget);
	}

	#[test]
	fn covering_overspending_brings_the_envelope_back_to_zero() {
		// R-BUD-4
		let (_scratch, core) = imported("cover");
		let (month, today) = this_month();
		let before = core.budget_month(month, &today).unwrap();
		let rows = envelopes(&before);
		let (target, source) = (rows[0].clone(), rows[1].clone());
		core.perform(Command::SetBudget {
			month,
			category_id: target.id.clone(),
			amount: target.budgeted - target.available - 700,
		})
		.unwrap();
		core.perform(Command::SetBudget {
			month,
			category_id: source.id.clone(),
			amount: source.budgeted - source.available + 1_000,
		})
		.unwrap();
		let overspent = core.budget_month(month, &today).unwrap();
		let row = envelopes(&overspent)
			.into_iter()
			.find(|e| e.id == target.id)
			.unwrap()
			.clone();
		assert_eq!(row.available, -700);
		assert_eq!(row.tone, crate::MoneyTone::Overspent);
		core.perform(Command::CoverOverspending {
			month,
			category_id: target.id.clone(),
			from_category_id: Some(source.id.clone()),
			amount: None,
		})
		.unwrap();
		let covered = core.budget_month(month, &today).unwrap();
		let source_after = envelopes(&covered)
			.into_iter()
			.find(|e| e.id == source.id)
			.unwrap()
			.available;
		assert_eq!(source_after, 300);
		assert_eq!(
			envelopes(&covered)
				.into_iter()
				.find(|e| e.id == target.id)
				.unwrap()
				.available,
			0
		);
	}

	#[test]
	fn a_note_is_saved_and_a_blank_one_removed() {
		// R-BUD-6
		let (_scratch, core) = imported("note");
		let (month, today) = this_month();
		let id = envelopes(&core.budget_month(month, &today).unwrap())[0]
			.id
			.clone();
		let note = |text: &str| {
			core.perform(Command::SetCategoryNote {
				category_id: id.clone(),
				text: text.to_owned(),
			})
			.unwrap();
			envelopes(&core.budget_month(month, &today).unwrap())
				.into_iter()
				.find(|e| e.id == id)
				.unwrap()
				.note
				.clone()
		};
		assert_eq!(
			note("  Annual renewal in March  "),
			Some("Annual renewal in March".to_owned())
		);
		assert_eq!(note("  "), None);
	}

	fn group_note(core: &Core<crate::session::NativeStore>, id: &str) -> Option<String> {
		let (month, today) = this_month();
		core.budget_month(month, &today)
			.unwrap()
			.groups
			.into_iter()
			.find(|group| group.id == id)
			.unwrap()
			.note
	}

	fn first_group(core: &Core<crate::session::NativeStore>) -> String {
		let (month, today) = this_month();
		core.budget_month(month, &today).unwrap().groups[0]
			.id
			.clone()
	}

	fn notes_row(scratch: &Scratch, id: &str) -> Vec<(String, Option<String>)> {
		let db = scratch.0.join("budget").join("db.sqlite");
		let connection =
			rusqlite::Connection::open_with_flags(db, rusqlite::OpenFlags::SQLITE_OPEN_READ_ONLY)
				.unwrap();
		let mut statement = connection
			.prepare("SELECT id, note FROM notes WHERE id = ?")
			.unwrap();
		statement
			.query_map([id], |row| Ok((row.get(0)?, row.get(1)?)))
			.unwrap()
			.map(Result::unwrap)
			.collect()
	}

	#[test]
	fn a_group_note_is_saved_trimmed_under_the_groups_id_and_a_blank_one_removed() {
		let (scratch, core) = imported("group-note");
		let id = first_group(&core);
		assert_eq!(group_note(&core, &id), None);

		core.perform(Command::SetCategoryGroupNote {
			group_id: id.clone(),
			text: "  Everything we eat  ".to_owned(),
		})
		.unwrap();
		assert_eq!(group_note(&core, &id), Some("Everything we eat".to_owned()));
		assert_eq!(
			notes_row(&scratch, &id),
			[(id.clone(), Some("Everything we eat".to_owned()))],
			"one notes row, keyed by the group id, as Actual's sidebar saves it"
		);
		assert_eq!(
			core.state().unwrap().undo_name.as_deref(),
			Some("Edit Note")
		);

		core.perform(Command::SetCategoryGroupNote {
			group_id: id.clone(),
			text: "  ".to_owned(),
		})
		.unwrap();
		assert_eq!(group_note(&core, &id), None);
		assert_eq!(
			notes_row(&scratch, &id),
			[(id, None)],
			"blank empties the note, as a category's blank note does"
		);
	}

	#[test]
	fn a_group_note_is_one_undo_step() {
		let (_scratch, core) = imported("group-note-undo");
		let id = first_group(&core);
		for text in ["First", "Second"] {
			core.perform(Command::SetCategoryGroupNote {
				group_id: id.clone(),
				text: text.to_owned(),
			})
			.unwrap();
		}

		core.undo().unwrap();
		assert_eq!(group_note(&core, &id), Some("First".to_owned()));
		assert_eq!(
			core.state().unwrap().redo_name.as_deref(),
			Some("Edit Note")
		);
		core.undo().unwrap();
		assert_eq!(group_note(&core, &id), None);
		core.redo().unwrap();
		core.redo().unwrap();
		assert_eq!(group_note(&core, &id), Some("Second".to_owned()));
	}

	#[test]
	fn a_group_note_on_an_unknown_group_is_not_found_and_leaves_no_undo_step() {
		let (_scratch, core) = imported("group-note-missing");
		assert!(matches!(
			core.perform(Command::SetCategoryGroupNote {
				group_id: "no-such-group".to_owned(),
				text: "x".to_owned(),
			}),
			Err(FfiError::NotFound { .. })
		));
		assert_eq!(core.state().unwrap().undo_name, None);
	}

	#[test]
	fn a_group_note_is_the_notes_row_actual_writes_for_the_same_group() {
		let (_, today) = this_month();
		let (scratch, base, ..) = two_account_base("group-note-oracle");
		let core = imported_from(&scratch, &base, "veritas");
		let id = first_group(&core);
		core.perform(Command::SetCategoryGroupNote {
			group_id: id.clone(),
			text: "  Weekly stuff ".to_owned(),
		})
		.unwrap();
		let veritas = scratch.0.join("veritas.zip");
		core.export_actual_zip(
			&veritas.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();

		let actual = scratch.0.join("actual.zip");
		let ops = serde_json::json!([{"op": "setNote", "id": id, "note": "Weekly stuff"}]);
		if !actual_apply(&base, ops, &actual, &today) {
			return;
		}
		let note = |zip: &Path| {
			let dump = actual_reads(zip, &today).unwrap();
			table(&dump, "notes")
				.iter()
				.find(|row| row["id"] == serde_json::json!(id))
				.cloned()
		};
		assert_eq!(
			note(&veritas),
			Some(serde_json::json!({"id": id, "note": "Weekly stuff"}))
		);
		assert_eq!(note(&veritas), note(&actual));
	}

	#[test]
	fn commands_name_missing_envelopes() {
		let (_scratch, core) = imported("missing");
		let (month, _) = this_month();
		assert!(matches!(
			core.perform(Command::SetBudget {
				month,
				category_id: "nope".to_owned(),
				amount: 1
			}),
			Err(FfiError::NotFound { .. })
		));
	}

	pub(crate) fn data(core: &Core<crate::session::NativeStore>) -> veritas_domain::BudgetData {
		core.call(|session| Ok(session.data()?.clone())).unwrap()
	}

	/// An expense group of the small fixture with at least two live categories.
	fn busy_group(data: &veritas_domain::BudgetData) -> (String, Vec<String>) {
		let mut groups: std::collections::BTreeMap<String, Vec<(f64, String)>> = Default::default();
		for category in data
			.categories
			.values()
			.filter(|c| !c.tombstone && !c.is_income)
		{
			groups
				.entry(category.group.to_string())
				.or_default()
				.push((category.sort_order, category.id.to_string()));
		}
		let (group, mut members) = groups.into_iter().find(|(_, m)| m.len() >= 2).unwrap();
		members.sort_by(|a, b| a.0.total_cmp(&b.0).then_with(|| a.1.cmp(&b.1)));
		(group, members.into_iter().map(|(_, id)| id).collect())
	}

	/// v20: each envelope carries its effective kind, the
	/// one `kindTarget` reads. An archived category shown again keeps its
	/// kind beside a visible one of the same kind, where `kindTarget` would
	/// name only the visible one.
	#[test]
	fn every_envelope_carries_its_effective_kind_archived_ones_too() {
		use crate::CategoryKind;
		let (scratch, core) = imported("kinds");
		let (_, members) = busy_group(&data(&core));
		let (visible, archived) = (members[0].clone(), members[1].clone());
		for id in [&visible, &archived] {
			core.perform(Command::SetCategoryKind {
				category_id: id.clone(),
				kind: CategoryKind::DebtPrincipal,
			})
			.unwrap();
		}
		core.perform(Command::ArchiveCategory {
			category_id: archived.clone(),
		})
		.unwrap();
		core.close().unwrap();
		// Showing it again in Veritas restores it; in Actual, unhiding it
		// leaves Veritas's archive date in place.
		let db = std::path::Path::new(&scratch.budget()).join(veritas_session::DB_FILE);
		rusqlite::Connection::open(&db)
			.unwrap()
			.execute(
				"UPDATE categories SET hidden = 0 WHERE id = ?1",
				[&archived],
			)
			.unwrap();
		let core = Arc::new(
			Core::<crate::session::NativeStore>::open(
				&scratch.budget(),
				"2026-11-18",
				&CancelToken::default(),
			)
			.unwrap(),
		);
		let after = data(&core);
		let archived_id = veritas_domain::CategoryId::new(archived.as_str());
		assert!(after.category_meta[&archived_id].archived_on.is_some());
		assert!(!after.categories[&archived_id].hidden);
		assert_eq!(
			veritas_engine::category_kinds::kind_target(
				&after,
				veritas_domain::CategoryKind::DebtPrincipal
			)
			.unwrap(),
			veritas_engine::category_kinds::KindTarget::One(veritas_domain::CategoryId::new(
				visible.as_str()
			)),
			"kindTarget names only the visible one"
		);

		let (month, today) = this_month();
		let sheet = core.budget_month(month, &today).unwrap();
		let rows: Vec<_> = sheet
			.groups
			.iter()
			.flat_map(|group| group.envelopes.iter().map(move |row| (group, row)))
			.collect();
		let kind_of = |id: &str| {
			rows.iter()
				.find(|(_, row)| row.id == id)
				.map(|(_, row)| row.kind)
		};
		assert_eq!(kind_of(&visible), Some(CategoryKind::DebtPrincipal));
		assert_eq!(kind_of(&archived), Some(CategoryKind::DebtPrincipal));
		for (group, row) in &rows {
			if row.id != visible && row.id != archived {
				let expected = if group.is_income {
					CategoryKind::Income
				} else {
					CategoryKind::Expense
				};
				assert_eq!(row.kind, expected, "{}", row.name);
			}
		}
	}

	fn created_category(change: &Change) -> String {
		change
			.entities
			.iter()
			.find(|e| e.kind == crate::EntityKind::Category && e.id.is_some())
			.and_then(|e| e.id.clone())
			.unwrap()
	}

	#[test]
	fn a_new_category_lands_at_the_top_of_its_group_and_undo_takes_it_away() {
		// R-BUD-5, Actual's insertCategory (db/index.ts:470-499).
		let (_scratch, core) = imported("category-create");
		let (group, members) = busy_group(&data(&core));
		let change = core
			.perform(Command::CreateCategory {
				group_id: group.clone(),
				name: "  Coffee  ".to_owned(),
			})
			.unwrap();
		let id = created_category(&change);
		let after = data(&core);
		let created = &after.categories[&veritas_domain::CategoryId::new(id.as_str())];
		assert_eq!(created.name, "Coffee");
		let first = &after.categories[&veritas_domain::CategoryId::new(members[0].as_str())];
		assert!(created.sort_order < first.sort_order);
		assert_eq!(
			after.category_mapping.get(&created.id),
			Some(&created.id),
			"every new category maps to itself"
		);
		let (month, today) = this_month();
		let sheet = core.budget_month(month, &today).unwrap();
		assert!(envelopes(&sheet).iter().any(|e| e.id == id));

		assert!(matches!(
			core.perform(Command::CreateCategory {
				group_id: group,
				name: "COFFEE".to_owned(),
			}),
			Err(FfiError::Invalid { .. })
		));
		core.undo().unwrap();
		assert!(data(&core).categories[&created.id].tombstone);
	}

	#[test]
	fn categories_reorder_move_between_groups_and_hide() {
		// R-BUD-5, Actual's moveCategory (db/index.ts:517-536).
		let (_scratch, core) = imported("category-move");
		let before = data(&core);
		let (group, members) = busy_group(&before);
		let last = members.last().unwrap().clone();

		core.perform(Command::MoveCategory {
			category_id: last.clone(),
			group_id: group.clone(),
			before_category_id: Some(members[0].clone()),
		})
		.unwrap();
		let (_, order) = busy_group(&data(&core));
		assert_eq!(order.first(), Some(&last));

		let change = core
			.perform(Command::CreateCategoryGroup {
				name: "Somewhere else".to_owned(),
			})
			.unwrap();
		let new_group = change.entities[0].id.clone().unwrap();
		core.perform(Command::MoveCategory {
			category_id: last.clone(),
			group_id: new_group.clone(),
			before_category_id: None,
		})
		.unwrap();
		let moved = &data(&core).categories[&veritas_domain::CategoryId::new(last.as_str())];
		assert_eq!(moved.group.to_string(), new_group);

		let income_group = before
			.category_groups
			.values()
			.find(|g| g.is_income && !g.tombstone)
			.unwrap();
		assert!(matches!(
			core.perform(Command::MoveCategory {
				category_id: last.clone(),
				group_id: income_group.id.to_string(),
				before_category_id: None,
			}),
			Err(FfiError::Invalid { .. })
		));

		core.perform(Command::SetCategoryHidden {
			category_id: last.clone(),
			hidden: true,
		})
		.unwrap();
		assert!(data(&core).categories[&moved.id].hidden);
	}

	#[test]
	fn a_category_with_history_is_archived_or_deleted_with_its_history_moved() {
		// R-BUD-5, Actual's category-delete with transferId (budget/app.ts:378-422,
		// db/index.ts:538-562).
		let (scratch, core) = imported("category-delete");
		let before = data(&core);
		let with_history = before
			.categories
			.values()
			.find(|c| {
				!c.tombstone
					&& !c.is_income && core.category_history(c.id.as_str()).unwrap().transactions > 0
			})
			.unwrap()
			.clone();
		let target = before
			.categories
			.values()
			.find(|c| !c.tombstone && !c.is_income && c.id != with_history.id)
			.unwrap()
			.clone();

		assert!(matches!(
			core.perform(Command::DeleteCategory {
				category_id: with_history.id.to_string()
			}),
			Err(FfiError::Invalid { .. })
		));
		let (month, today) = this_month();
		core.budget_month(month, &today).unwrap();
		core.perform(Command::ArchiveCategory {
			category_id: with_history.id.to_string(),
		})
		.unwrap();
		let archived = data(&core);
		assert!(archived.categories[&with_history.id].hidden);
		assert!(
			archived.category_meta[&with_history.id]
				.archived_on
				.is_some()
		);
		core.undo().unwrap();
		assert!(!data(&core).categories[&with_history.id].hidden);

		let moved_transactions = core
			.category_history(with_history.id.as_str())
			.unwrap()
			.transactions;
		let target_before = core
			.category_history(target.id.as_str())
			.unwrap()
			.transactions;
		core.perform(Command::DeleteCategoryMovingHistory {
			category_id: with_history.id.to_string(),
			to_category_id: target.id.to_string(),
		})
		.unwrap();
		let after = data(&core);
		assert!(after.categories[&with_history.id].tombstone);
		assert_eq!(
			after.category_mapping.get(&with_history.id),
			Some(&target.id)
		);
		assert_eq!(
			core.category_history(target.id.as_str())
				.unwrap()
				.transactions,
			target_before + moved_transactions
		);

		core.close().unwrap();
		let reopened = Core::<crate::session::NativeStore>::open(
			&scratch.budget(),
			"2026-11-18",
			&CancelToken::default(),
		)
		.unwrap();
		let reloaded = data(&reopened);
		assert!(reloaded.categories[&with_history.id].tombstone);
		assert_eq!(
			reloaded.category_mapping.get(&with_history.id),
			Some(&target.id)
		);
	}

	#[test]
	fn a_category_with_no_history_simply_deletes() {
		let (_scratch, core) = imported("category-delete-empty");
		let (group, _) = busy_group(&data(&core));
		let id = created_category(
			&core
				.perform(Command::CreateCategory {
					group_id: group,
					name: "Nothing yet".to_owned(),
				})
				.unwrap(),
		);
		assert_eq!(
			core.category_history(&id).unwrap(),
			crate::CategoryHistory {
				transactions: 0,
				budgeted_months: 0,
				tax_bucket: None,
			}
		);
		core.perform(Command::DeleteCategory {
			category_id: id.clone(),
		})
		.unwrap();
		assert!(data(&core).categories[&veritas_domain::CategoryId::new(id.as_str())].tombstone);
	}

	#[test]
	fn groups_are_created_renamed_reordered_and_hidden() {
		// R-BUD-5, Actual's group rules (db/index.ts:364-434).
		let (_scratch, core) = imported("group-edits");
		let change = core
			.perform(Command::CreateCategoryGroup {
				name: "Travel".to_owned(),
			})
			.unwrap();
		let travel = change.entities[0].id.clone().unwrap();
		let after = data(&core);
		let created =
			&after.category_groups[&veritas_domain::CategoryGroupId::new(travel.as_str())];
		let highest = after
			.category_groups
			.values()
			.filter(|g| !g.tombstone && g.id != created.id)
			.map(|g| g.sort_order)
			.fold(0.0, f64::max);
		assert_eq!(created.sort_order, highest + 16384.0);
		assert!(matches!(
			core.perform(Command::CreateCategoryGroup {
				name: "travel".to_owned()
			}),
			Err(FfiError::Invalid { .. })
		));

		core.perform(Command::RenameCategoryGroup {
			group_id: travel.clone(),
			name: "Trips".to_owned(),
		})
		.unwrap();
		let first = after
			.category_groups
			.values()
			.filter(|g| !g.tombstone)
			.min_by(|a, b| a.sort_order.total_cmp(&b.sort_order))
			.unwrap()
			.id
			.to_string();
		core.perform(Command::MoveCategoryGroup {
			group_id: travel.clone(),
			before_group_id: Some(first.clone()),
		})
		.unwrap();
		core.perform(Command::SetCategoryGroupHidden {
			group_id: travel.clone(),
			hidden: true,
		})
		.unwrap();
		let done = data(&core);
		let trips = &done.category_groups[&veritas_domain::CategoryGroupId::new(travel.as_str())];
		assert_eq!(trips.name, "Trips");
		assert!(trips.hidden);
		let first_order =
			done.category_groups[&veritas_domain::CategoryGroupId::new(first.as_str())].sort_order;
		assert!(trips.sort_order < first_order);
	}

	const NOVEMBER: Month = Month {
		year: 2026,
		month: 11,
	};
	const DECEMBER: Month = Month {
		year: 2026,
		month: 12,
	};

	/// Closing a goal with the whole leftover, or shortfall, in one place.
	fn close_goal(
		core: &Core<crate::session::NativeStore>,
		id: &str,
		to: Option<String>,
		move_later: bool,
	) -> Command {
		let place = BudgetPlace { category_id: to };
		let balance = goal_of(core, id).available;
		let amount = balance.abs();
		let rows = (amount != 0).then(|| crate::SplitRow {
			place: place.clone(),
			amount,
		});
		Command::CloseGoal {
			goal_id: id.to_owned(),
			balance,
			rows: rows.into_iter().collect(),
			move_later_to: move_later.then_some(place),
		}
	}

	/// One line of the whole balance at `to`.
	fn close_preview(
		core: &Core<crate::session::NativeStore>,
		id: &str,
		to: Option<String>,
	) -> crate::ClosePreview {
		let (_, today) = this_month();
		let row = SplitDraft {
			place: Some(BudgetPlace { category_id: to }),
			amount: None,
		};
		core.close_preview(&goal_of(core, id).category_id, &[row], None, &today)
			.unwrap()
	}

	fn goal_of(core: &Core<crate::session::NativeStore>, id: &str) -> crate::GoalSummary {
		let (_, today) = this_month();
		core.goals(&today)
			.unwrap()
			.into_iter()
			.find(|goal| goal.id == id)
			.unwrap()
	}

	fn new_goal(
		core: &Core<crate::session::NativeStore>,
		name: &str,
		target: i64,
		due: Option<&str>,
	) -> String {
		let (_, today) = this_month();
		core.goals(&today).unwrap();
		let change = core
			.perform(Command::CreateGoal {
				name: name.to_owned(),
				target,
				target_date: due.map(str::to_owned),
				icon: Some("laptopcomputer".to_owned()),
				color: None,
			})
			.unwrap();
		change
			.entities
			.iter()
			.find(|e| e.kind == crate::EntityKind::Goal)
			.and_then(|e| e.id.clone())
			.unwrap()
	}

	fn budget(core: &Core<crate::session::NativeStore>, month: Month, category: &str, amount: i64) {
		core.perform(Command::SetBudget {
			month,
			category_id: category.to_owned(),
			amount,
		})
		.unwrap();
	}

	fn budgeted(core: &Core<crate::session::NativeStore>, month: Month, category: &str) -> i64 {
		let data = data(core);
		let month = veritas_domain::YearMonth::new(month.year, month.month).unwrap();
		data.budget_cells
			.get(&(month, veritas_domain::CategoryId::new(category)))
			.map_or(0, |cell| cell.budgeted.minor())
	}

	/// An expense category of the fixture that isn't a goal.
	fn other_envelope(core: &Core<crate::session::NativeStore>, not: &str) -> String {
		let data = data(core);
		data.categories
			.values()
			.find(|c| !c.tombstone && !c.is_income && !c.hidden && c.id.as_str() != not)
			.unwrap()
			.id
			.to_string()
	}

	/// CLS-12.24: exports and the `#goal` note write 2 decimals, a dot, no
	/// separators and no symbol, whatever the four format controls hold.
	#[test]
	fn the_format_controls_change_no_export_and_no_goal_note() {
		let (_scratch, core) = imported("goal-create");
		let token = veritas_session::CancelToken::default();
		core.perform(Command::SetCurrency {
			code: "USD".to_owned(),
		})
		.unwrap();
		let exports = |core: &Core<crate::session::NativeStore>| {
			(
				core.export_csv("2026-11-10", &token).unwrap().bytes,
				core.export_ofx(1_769_947_200, TODAY, &token).unwrap().bytes,
				core.export_json(&token).unwrap().bytes,
			)
		};
		let (csv, ofx, json) = exports(&core);

		for command in [
			Command::SetNumberFormat {
				style: crate::NumberStyle::DotComma,
			},
			Command::SetHideFraction { hidden: true },
			Command::SetSymbolPosition {
				symbol_first: false,
			},
			Command::SetSymbolSpace { space: true },
		] {
			core.perform(command).unwrap();
		}
		let (csv_after, ofx_after, json_after) = exports(&core);
		assert_eq!(csv_after, csv, "a CSV export is byte for byte the same");
		assert_eq!(ofx_after, ofx, "and so is the OFX file");

		let parse = |bytes: &[u8]| serde_json::from_slice::<serde_json::Value>(bytes).unwrap();
		let (mut before, mut after) = (parse(&json), parse(&json_after));
		assert_eq!(
			after["budget"]["format"]["hide_fraction"], "true",
			"the JSON file records the preferences themselves"
		);
		before["budget"].as_object_mut().unwrap().remove("format");
		after["budget"].as_object_mut().unwrap().remove("format");
		assert_eq!(after, before, "and none of its amounts change");

		let id = new_goal(&core, "New laptop", 150_000, Some("2027-04-15"));
		let goal = goal_of(&core, &id);
		assert_eq!(
			data(&core).notes[goal.category_id.as_str()].as_deref(),
			Some("#goal 1500.00")
		);
	}

	#[test]
	fn a_new_goal_is_an_envelope_in_the_goals_group_with_actuals_long_term_goal() {
		// R-GOAL-1, DEBT-8 Definitions, D36, G-1.
		let (_scratch, core) = imported("goal-create");
		let id = new_goal(&core, "New laptop", 150_000, Some("2027-04-15"));
		let goal = goal_of(&core, &id);
		assert_eq!(goal.state, crate::GoalState::Active);
		assert_eq!(goal.name, "New laptop");
		assert_eq!(
			(goal.months_left, goal.suggested_monthly),
			(Some(6), Some(25_000))
		);
		assert_eq!(goal.target_date.as_deref(), Some("2027-04-15"));

		let after = data(&core);
		let category =
			&after.categories[&veritas_domain::CategoryId::new(goal.category_id.as_str())];
		assert_eq!(after.category_groups[&category.group].name, "Goals");
		assert_eq!(
			after.notes[goal.category_id.as_str()].as_deref(),
			Some("#goal 1500.00")
		);
		let november = veritas_domain::YearMonth::new(2026, 11).unwrap();
		let cell = &after.budget_cells[&(november, category.id.clone())];
		assert_eq!(
			(cell.goal, cell.long_goal),
			(Some(veritas_domain::Money::from_minor(150_000)), true)
		);

		let second = new_goal(&core, "Vacation", 10_000, None);
		let groups = data(&core)
			.category_groups
			.values()
			.filter(|g| !g.tombstone && g.name == "Goals")
			.count();
		assert_eq!(groups, 1, "the second goal reuses the Goals group");
		assert_eq!(goal_of(&core, &second).suggested_monthly, None);

		core.undo().unwrap();
		core.undo().unwrap();
		let (_, today) = this_month();
		assert!(core.goals(&today).unwrap().is_empty());
	}

	#[test]
	fn budgeting_the_target_reaches_the_goal_in_the_same_undo_step() {
		// DEBT-8.2 active → reached, R-REL-1.
		let (_scratch, core) = imported("goal-reach");
		let id = new_goal(&core, "New laptop", 100_000, Some("2027-01-31"));
		let category = goal_of(&core, &id).category_id;
		budget(&core, NOVEMBER, &category, 60_000);
		assert_eq!(goal_of(&core, &id).state, crate::GoalState::Active);
		budget(&core, DECEMBER, &category, 40_000);
		assert_eq!(
			goal_of(&core, &id).state,
			crate::GoalState::Active,
			"future budget never reaches a goal (GOAL-9)"
		);
		budget(&core, NOVEMBER, &category, 100_000);
		let reached = goal_of(&core, &id);
		assert_eq!(reached.state, crate::GoalState::Reached);
		assert_eq!(reached.reached_month, Some(NOVEMBER));

		budget(&core, NOVEMBER, &category, 10_000);
		assert_eq!(
			goal_of(&core, &id).state,
			crate::GoalState::ReachedSpent,
			"it stays reached, and now holds less than its target"
		);
		core.undo().unwrap();
		core.undo().unwrap();
		let undone = goal_of(&core, &id);
		assert_eq!(
			(undone.state, undone.reached_month),
			(crate::GoalState::Active, None)
		);
	}

	fn bought(account: &str, category: &str, date: &str, amount: i64) -> crate::TransactionDraft {
		let mut draft = typed(account, amount);
		draft.date = date.to_owned();
		draft.category_id = Some(category.to_owned());
		draft
	}

	fn report_expense(core: &Core<crate::session::NativeStore>, category: &str) -> i64 {
		let november = veritas_domain::YearMonth::new(2026, 11).unwrap();
		core.call(|session| {
			session.with_classification(|data, kinds| {
				crate::reports::net_profit_report(data, kinds, november, november, &|| false)
			})
		})
		.unwrap()
		.total
		.expenses
		.categories
		.iter()
		.find(|line| line.category_id.as_deref() == Some(category))
		.map_or(0, |line| line.total)
	}

	#[test]
	fn spending_to_date_is_the_reports_expense_total_and_a_refund_can_take_it_below_zero() {
		// DEBT-8 Status (Fred's ruling on #64): CLS-6 `expense_total` for the
		// goal's category, never the sheet's spent cells, and never clamped at 0
		// (ST-1.2). Today is 2026-11-15, so a row dated later isn't to date yet.
		let (_scratch, core) = imported("goal-refund");
		let id = new_goal(&core, "New laptop", 150_000, Some("2027-06-30"));
		let category = goal_of(&core, &id).category_id;
		let checking = new_account(&core, "Goal checking", crate::NewAccountKind::Checking, 0);

		add(&core, bought(&checking, &category, "2026-11-10", -40_000));
		assert_eq!(goal_of(&core, &id).spent, 40_000);

		add(&core, bought(&checking, &category, "2026-11-13", 55_000));
		let refunded = goal_of(&core, &id);
		assert_eq!(
			refunded.spent, -15_000,
			"a refund bigger than the purchase shows as a true minus"
		);
		assert_eq!(refunded.spent, report_expense(&core, &category));
		assert_eq!(
			refunded.available, 15_000,
			"the envelope is Actual's, as before"
		);

		add(&core, bought(&checking, &category, "2026-11-20", -5_000));
		assert_eq!(goal_of(&core, &id).spent, -15_000);
	}

	#[test]
	fn a_yen_goal_reads_on_the_one_scale_like_any_other() {
		// CLS-12.21 items 1 and 9: a yen goal of ¥150,000 (15000000), ¥30,000
		// budgeted (3000000) and a ¥500 purchase (-50000). Spending to date is
		// 50000 and Available 2950000, true figures, and a budget Veritas
		// created carries the one-scale stamp, so no notice shows (CLS-12.20).
		let scratch = Scratch::new("goal-yen");
		let format = crate::NumberFormat {
			currency: Some("JPY".to_owned()),
			style: crate::NumberStyle::CommaDot,
			hide_decimals: true,
			symbol_first: None,
			symbol_space: None,
		};
		let core = Core::<crate::session::NativeStore>::create_budget(
			"Yen",
			&scratch.budget(),
			&format,
			&crate::NewBudgetOptions {
				retirement_401k: false,
				hsa: false,
				accounts: Vec::new(),
			},
			TODAY,
			&CancelToken::default(),
		)
		.unwrap();
		let id = new_goal(&core, "Camera", 15_000_000, None);
		let category = goal_of(&core, &id).category_id;
		let checking = new_account(&core, "Goal checking", crate::NewAccountKind::Checking, 0);
		budget(&core, NOVEMBER, &category, 3_000_000);
		add(&core, bought(&checking, &category, "2026-11-12", -50_000));

		let goal = goal_of(&core, &id);
		assert_eq!(
			(goal.target, goal.spent, goal.available),
			(15_000_000, 50_000, 2_950_000)
		);
		assert_eq!(goal.spent, report_expense(&core, &category));
		assert_eq!(goal.state, crate::GoalState::Active);
		assert_eq!(goal.tone, crate::MoneyTone::Available);
		let (_, today) = this_month();
		let month = core.budget_month(NOVEMBER, &today).unwrap();
		assert_eq!(month.old_scale_notice, None, "stamped when created");
		assert_eq!(core.goal_list(&today).unwrap().old_scale_notice, None);
	}

	#[test]
	fn the_goal_card_reads_its_tone_and_progress_from_the_core() {
		// design/mockups/goals.html: 75% is $1,120 of $1,500, rounded down;
		// Reached → Spent reads 100% and its target, and a spent goal below
		// zero is overspent.
		let (_scratch, core) = imported("goal-progress");
		let id = new_goal(&core, "New laptop", 150_000, None);
		let category = goal_of(&core, &id).category_id;
		budget(&core, NOVEMBER, &category, 112_000);
		let saving = goal_of(&core, &id);
		assert_eq!(
			(saving.progress_percent, saving.progress_amount, saving.tone),
			(74, 112_000, crate::MoneyTone::Available)
		);

		budget(&core, NOVEMBER, &category, 150_000);
		let reached = goal_of(&core, &id);
		assert_eq!(
			(
				reached.state,
				reached.progress_percent,
				reached.progress_amount
			),
			(crate::GoalState::Reached, 100, 150_000)
		);

		let checking = new_account(&core, "Goal checking", crate::NewAccountKind::Checking, 0);
		add(&core, bought(&checking, &category, "2026-11-14", -152_000));
		let spent = goal_of(&core, &id);
		assert_eq!(
			(spent.state, spent.progress_percent, spent.progress_amount),
			(crate::GoalState::ReachedSpent, 100, 150_000)
		);
		assert_eq!(spent.available, -2_000);
		assert_eq!(spent.tone, crate::MoneyTone::Overspent);

		let (_, today) = this_month();
		let month = core.budget_month(NOVEMBER, &today).unwrap();
		assert_eq!(month.old_scale_notice, None);
		assert_eq!(core.goal_list(&today).unwrap().old_scale_notice, None);
		let expected = match month.to_budget {
			..0 => crate::MoneyTone::Overspent,
			0 => crate::MoneyTone::Neutral,
			_ => crate::MoneyTone::Income,
		};
		assert_eq!(month.to_budget_tone, expected);
	}

	#[test]
	fn an_active_goal_overspent_this_month_reads_overspent_in_a_two_place_budget() {
		let (_scratch, core) = imported("goal-progress");
		let id = new_goal(&core, "New laptop", 150_000, None);
		let category = goal_of(&core, &id).category_id;
		budget(&core, NOVEMBER, &category, 50_000);
		let checking = new_account(&core, "Goal checking", crate::NewAccountKind::Checking, 0);
		add(&core, bought(&checking, &category, "2026-11-14", -80_000));
		let goal = goal_of(&core, &id);
		assert_eq!(goal.state, crate::GoalState::Active);
		assert_eq!(goal.available, -30_000);
		assert_eq!(goal.tone, crate::MoneyTone::Overspent);
		assert_eq!(goal.progress_percent, 0);
	}

	pub(crate) struct Rows(pub(crate) Vec<veritas_domain::Row>);

	impl veritas_session::Command for Rows {
		fn plan(
			&self,
			_: &veritas_domain::BudgetData,
		) -> Result<Vec<veritas_domain::Row>, CoreError> {
			Ok(self.0.clone())
		}
	}

	#[test]
	fn a_reached_goal_reads_spent_only_once_it_holds_less_than_its_target() {
		// DEBT-8.2, GOAL-10, FC-5, FC-6 with Fred's examples: overfunded to
		// 200000 on a 150000 target, 40000 spent, still holds 160000: Reached.
		// Budget moved away below the target: Reached → Spent. Neither gets a
		// suggestion or an ETA.
		let (_scratch, core) = imported("goal-spent");
		let id = new_goal(&core, "New laptop", 150_000, Some("2027-06-30"));
		let category = goal_of(&core, &id).category_id;
		budget(&core, NOVEMBER, &category, 200_000);
		let reached = goal_of(&core, &id);
		assert_eq!(reached.state, crate::GoalState::Reached);
		assert_eq!(
			(reached.suggested_monthly, reached.months_left),
			(None, None)
		);

		let account = data(&core)
			.accounts
			.values()
			.find(|a| !a.tombstone && !a.off_budget && !a.closed)
			.unwrap()
			.id
			.clone();
		let bought = veritas_domain::Transaction {
			id: veritas_domain::TransactionId::new("laptop-bought"),
			account,
			date: veritas_domain::CivilDate::new(2026, 11, 10).unwrap(),
			amount: veritas_domain::Money::from_minor(-40_000),
			payee: None,
			imported_payee: None,
			category: Some(veritas_domain::CategoryId::new(category.as_str())),
			notes: None,
			cleared: true,
			reconciled: false,
			split: veritas_domain::SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: false,
			sort_order: 1.0,
			tombstone: false,
			split_error: None,
		};
		core.call(|session| {
			session.perform(&Rows(vec![veritas_domain::Row::Transaction(bought)]))?;
			Ok(())
		})
		.unwrap();
		let after_spending = goal_of(&core, &id);
		assert_eq!(after_spending.available, 160_000);
		assert_eq!(after_spending.state, crate::GoalState::Reached);
		assert_eq!(after_spending.spent, 40_000);

		core.perform(Command::MoveBudget {
			month: NOVEMBER,
			amount: 50_000,
			from_category_id: Some(category.clone()),
			to_category_id: None,
		})
		.unwrap();
		let spent = goal_of(&core, &id);
		assert_eq!(spent.state, crate::GoalState::ReachedSpent);
		assert_eq!((spent.suggested_monthly, spent.months_left), (None, None));
	}

	#[test]
	fn closing_a_goal_releases_this_months_leftover_and_flags_later_budget() {
		// DEBT-8.3 R-1/R-4/R-5, GOAL-1, GOAL-4, D66, GOAL-10.
		let (_scratch, core) = imported("goal-close");
		let id = new_goal(&core, "New laptop", 100_000, Some("2027-06-30"));
		let category = goal_of(&core, &id).category_id;
		let destination = other_envelope(&core, &category);
		budget(&core, NOVEMBER, &category, 50_000);
		budget(&core, DECEMBER, &category, 30_000);
		let (_, today) = this_month();
		let destination_available = |core: &Core<crate::session::NativeStore>| {
			envelopes(&core.budget_month(NOVEMBER, &today).unwrap())
				.iter()
				.find(|e| e.id == destination)
				.unwrap()
				.available
		};
		let dest_before = destination_available(&core);
		let dest_budget = budgeted(&core, NOVEMBER, &destination);
		let dest_december = budgeted(&core, DECEMBER, &destination);

		let preview = close_preview(&core, &id, Some(destination.clone()));
		assert_eq!(preview.split.balance, 50_000);
		assert_eq!(
			preview.later_budget,
			vec![crate::MonthAmount {
				month: DECEMBER,
				amount: 30_000
			}]
		);
		assert_eq!(
			preview.split.rows[0].change.as_ref().unwrap().after,
			dest_before + 50_000
		);

		let transactions = data(&core).transactions;
		core.perform(close_goal(&core, &id, Some(destination.clone()), false))
			.unwrap();
		let closed = goal_of(&core, &id);
		assert_eq!(closed.state, crate::GoalState::Closed);
		assert_eq!(closed.closed_month, Some(NOVEMBER));
		assert_eq!(closed.available, 0);
		assert!(!closed.new_activity);
		assert_eq!(closed.later_budget, preview.later_budget);
		assert_eq!(budgeted(&core, NOVEMBER, &category), 0);
		assert_eq!(
			budgeted(&core, NOVEMBER, &destination),
			dest_budget + 50_000
		);
		assert_eq!(destination_available(&core), dest_before + 50_000);
		let after = data(&core);
		assert!(after.categories[&veritas_domain::CategoryId::new(category.as_str())].hidden);
		assert_eq!(after.transactions, transactions, "GOAL-1");
		assert!(matches!(
			core.perform(close_goal(&core, &id, None, false)),
			Err(FfiError::Invalid { .. })
		));

		core.undo().unwrap();
		assert_eq!(goal_of(&core, &id).state, crate::GoalState::Active);
		assert_eq!(budgeted(&core, NOVEMBER, &category), 50_000);

		core.perform(close_goal(&core, &id, Some(destination.clone()), true))
			.unwrap();
		assert!(goal_of(&core, &id).later_budget.is_empty());
		assert_eq!(budgeted(&core, DECEMBER, &category), 0);
		let december_note = data(&core).notes["budget-2026-12"]
			.clone()
			.unwrap_or_default();
		assert!(
			december_note.contains("New laptop"),
			"GOAL-7: the later move writes its movement note: {december_note:?}"
		);
		assert_eq!(
			budgeted(&core, DECEMBER, &destination),
			dest_december + 30_000
		);
	}

	#[test]
	fn a_closed_goal_counts_new_activity_only_from_on_budget_rows() {
		// GOAL-6 as landed: a month's net activity sums the live rows in the
		// category in on-budget accounts. An off-budget row carrying the
		// category (an imported file can hold one) raises no notice.
		use crate::NewAccountKind::{Checking, Investment};
		let (_scratch, core) = imported("goal-off-budget");
		let checking = new_account(&core, "Everyday", Checking, 0);
		let brokerage = new_account(&core, "Brokerage", Investment, 0);
		let id = new_goal(&core, "New laptop", 100_000, None);
		let category = goal_of(&core, &id).category_id;
		let on = |today: &str| {
			core.goals(today)
				.unwrap()
				.into_iter()
				.find(|goal| goal.id == id)
				.unwrap()
		};
		on("2027-03-10");
		core.perform(Command::CloseGoal {
			goal_id: id.clone(),
			balance: 0,
			rows: Vec::new(),
			move_later_to: None,
		})
		.unwrap();
		let row = |id: &str, account: &str, amount: i64| veritas_domain::Transaction {
			id: veritas_domain::TransactionId::new(id),
			account: veritas_domain::AccountId::new(account),
			date: veritas_domain::CivilDate::new(2027, 4, 5).unwrap(),
			amount: veritas_domain::Money::from_minor(amount),
			payee: None,
			imported_payee: None,
			category: Some(veritas_domain::CategoryId::new(category.as_str())),
			notes: None,
			cleared: true,
			reconciled: false,
			split: veritas_domain::SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: false,
			sort_order: 1.0,
			tombstone: false,
			split_error: None,
		};
		let write = |transaction| {
			core.call(|session| {
				session.perform(&Rows(vec![veritas_domain::Row::Transaction(transaction)]))?;
				Ok(())
			})
			.unwrap();
		};
		write(row("off-budget", &brokerage, -1_000));
		assert!(
			!on("2027-04-20").new_activity,
			"an off-budget row isn't activity in the envelope"
		);
		write(row("on-budget", &checking, -1_000));
		assert!(on("2027-04-20").new_activity, "(B) after the on-budget row");
	}

	#[test]
	fn dismissing_new_activity_on_a_closed_goal_waits_for_something_new() {
		// GOAL-6 R-16 (D72), in cents.
		use crate::NewAccountKind::Checking;
		let (_scratch, core) = imported("goal-dismiss");
		let checking = new_account(&core, "Everyday", Checking, 0);
		let id = new_goal(&core, "New laptop", 100_000, None);
		let category = goal_of(&core, &id).category_id;
		let march = Month {
			year: 2027,
			month: 3,
		};
		let on = |today: &str| {
			core.goals(today)
				.unwrap()
				.into_iter()
				.find(|goal| goal.id == id)
				.unwrap()
		};
		on("2027-03-10");
		core.perform(Command::CloseGoal {
			goal_id: id.clone(),
			balance: 0,
			rows: Vec::new(),
			move_later_to: None,
		})
		.unwrap();
		assert_eq!(on("2027-03-10").closed_month, Some(march));
		let buy = |date: &str, amount: i64| {
			let mut draft = typed(&checking, amount);
			draft.date = date.to_owned();
			draft.category_id = Some(category.clone());
			add(&core, draft);
		};
		let dismiss = || {
			let before = data(&core);
			core.perform(Command::DismissGoalActivity {
				goal_id: id.clone(),
			})
			.unwrap();
			let after = data(&core);
			assert_eq!(after.budget_cells, before.budget_cells, "no money moves");
			assert_eq!(after.transactions, before.transactions, "no money moves");
			let goal = after.goals[&veritas_domain::GoalId::new(id.as_str())].clone();
			(
				goal.activity_seen_through.map(|m| (m.year(), m.month())),
				goal.activity_seen_total.map(|m| m.minor()),
				goal.close_month_dismissed_available.map(|m| m.minor()),
			)
		};

		buy("2027-04-05", -1000);
		assert!(
			on("2027-04-20").new_activity,
			"(B) after the April purchase"
		);
		assert_eq!(dismiss(), (Some((2027, 4)), Some(-1000), None));
		assert!(!on("2027-04-20").new_activity);
		buy("2027-04-21", -200);
		assert!(on("2027-04-21").new_activity, "April's total is now -1200");
		assert_eq!(dismiss(), (Some((2027, 4)), Some(-1200), None));
		assert!(!on("2027-04-21").new_activity);

		buy("2027-05-03", -500);
		assert!(on("2027-05-03").new_activity, "May is later than 2027-04");
		assert_eq!(dismiss(), (Some((2027, 5)), Some(-1700), None));
		assert!(!on("2027-05-03").new_activity);

		budget(&core, march, &category, 300);
		assert!(on("2027-05-03").new_activity, "(A): March ends at +300");
		assert_eq!(dismiss(), (Some((2027, 5)), Some(-1700), Some(300)));
		assert!(!on("2027-05-03").new_activity);
		budget(&core, march, &category, 0);
		assert!(!on("2027-05-03").new_activity, "March back at 0");
		budget(&core, march, &category, -200);
		assert!(on("2027-05-03").new_activity, "-200 is neither 0 nor 300");

		core.perform(Command::ReopenGoal {
			goal_id: id.clone(),
		})
		.unwrap();
		let reopened = &data(&core).goals[&veritas_domain::GoalId::new(id.as_str())];
		assert_eq!(
			(
				reopened.activity_seen_through,
				reopened.activity_seen_total,
				reopened.close_month_dismissed_available
			),
			(None, None, None),
			"reopen clears all three"
		);
	}

	#[test]
	fn an_overspent_goal_released_to_to_budget_ends_at_zero() {
		// GOAL-8, R-5 with L < 0. The goal is overspent by moving its budget away.
		let (_scratch, core) = imported("goal-close-to-budget");
		let id = new_goal(&core, "New laptop", 100_000, None);
		let category = goal_of(&core, &id).category_id;
		budget(&core, NOVEMBER, &category, -2_000);
		let (_, today) = this_month();
		let to_budget = core.budget_month(NOVEMBER, &today).unwrap().to_budget;
		let preview = close_preview(&core, &id, None);
		assert_eq!(preview.split.balance, -2_000);
		assert_eq!(
			preview.split.rows[0].change.as_ref().unwrap().after,
			to_budget - 2_000
		);
		core.perform(close_goal(&core, &id, None, false)).unwrap();
		assert_eq!(goal_of(&core, &id).available, 0);
		assert_eq!(
			core.budget_month(NOVEMBER, &today).unwrap().to_budget,
			to_budget - 2_000
		);
	}

	#[test]
	fn reopening_follows_the_money_and_retargeting_keeps_the_first_reach() {
		// DEBT-8.2 Reopen and Re-target, R-13, D71.
		let (scratch, core) = imported("goal-reopen");
		let id = new_goal(&core, "New laptop", 50_000, None);
		let category = goal_of(&core, &id).category_id;
		assert!(matches!(
			core.perform(Command::ReopenGoal {
				goal_id: id.clone()
			}),
			Err(FfiError::Invalid { .. })
		));
		budget(&core, NOVEMBER, &category, 50_000);
		assert_eq!(goal_of(&core, &id).state, crate::GoalState::Reached);
		core.perform(close_goal(&core, &id, None, false)).unwrap();
		assert!(
			matches!(
				core.perform(Command::RetargetGoal {
					goal_id: id.clone(),
					target: 80_000,
					target_date: None,
				}),
				Err(FfiError::Invalid { .. })
			),
			"a closed goal is reopened first"
		);

		core.perform(Command::ReopenGoal {
			goal_id: id.clone(),
		})
		.unwrap();
		let reopened = goal_of(&core, &id);
		assert_eq!(
			(reopened.state, reopened.available, reopened.reached_month),
			(crate::GoalState::Active, 0, Some(NOVEMBER)),
			"R-13: the money was released, so it comes back active"
		);
		let category_id = veritas_domain::CategoryId::new(category.as_str());
		assert!(!data(&core).categories[&category_id].hidden);

		core.perform(Command::RetargetGoal {
			goal_id: id.clone(),
			target: 80_000,
			target_date: Some("2027-02-28".to_owned()),
		})
		.unwrap();
		let retargeted = goal_of(&core, &id);
		assert_eq!(retargeted.state, crate::GoalState::Active);
		assert_eq!(retargeted.target, 80_000);
		assert_eq!(retargeted.reached_month, Some(NOVEMBER), "kept as history");
		assert_eq!(
			(retargeted.months_left, retargeted.suggested_monthly),
			(Some(4), Some(20_000))
		);
		let after = data(&core);
		assert_eq!(
			after.notes[category.as_str()].as_deref(),
			Some("#goal 800.00")
		);
		assert_eq!(after.goals.len(), 1, "D71 updates the same row");

		let reopened = while_no_child_starts(|| {
			core.close().unwrap();
			Core::<crate::session::NativeStore>::open(
				&scratch.budget(),
				"2026-11-18",
				&CancelToken::default(),
			)
			.unwrap()
		});
		assert_eq!(goal_of(&reopened, &id), retargeted);
		budget(&reopened, NOVEMBER, &category, 80_000);
		let again = goal_of(&reopened, &id);
		assert_eq!(
			(again.state, again.reached_month),
			(crate::GoalState::Reached, Some(NOVEMBER))
		);
	}

	#[test]
	fn actual_reads_a_closed_goal_and_its_long_term_goal_as_veritas_wrote_them() {
		// R-IO-2, D36, DEBT-8.3 parity with Actual's own sheet.
		let (scratch, core) = imported("goal-oracle");
		let id = new_goal(&core, "New laptop", 100_000, Some("2027-06-30"));
		let category = goal_of(&core, &id).category_id;
		let destination = other_envelope(&core, &category);
		budget(&core, NOVEMBER, &category, 50_000);
		core.perform(close_goal(&core, &id, Some(destination.clone()), false))
			.unwrap();
		let (_, today) = this_month();
		let ours = core.budget_month(NOVEMBER, &today).unwrap();
		let zip = scratch.0.join("Goals.zip");
		core.export_actual_zip(
			&zip.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		let Some(actual) = actual_reads(&zip, &today) else {
			return;
		};
		let november = &actual["computed"]["months"]["2026-11"]["categories"];
		assert_eq!(november[&category]["balance"].as_i64(), Some(0));
		assert_eq!(november[&category]["budgeted"].as_i64(), Some(0));
		let available = envelopes(&ours)
			.iter()
			.find(|e| e.id == destination)
			.unwrap()
			.available;
		assert_eq!(november[&destination]["balance"].as_i64(), Some(available));
		assert_eq!(
			actual["computed"]["months"]["2026-11"]["toBudget"].as_i64(),
			Some(ours.to_budget)
		);
		let notes = actual["tables"]["notes"]["rows"].as_array().unwrap();
		assert!(
			notes
				.iter()
				.any(|row| row["id"] == category.as_str() && row["note"] == "#goal 1000.00")
		);
		let cells = actual["tables"]["zero_budgets"]["rows"].as_array().unwrap();
		let goal_cell = cells
			.iter()
			.find(|row| row["category"] == category.as_str() && row["month"] == 202611)
			.unwrap();
		assert_eq!(goal_cell["goal"].as_i64(), Some(100_000));
		assert_eq!(goal_cell["long_goal"].as_i64(), Some(1));
	}

	fn month(year: i32, month: u32) -> Month {
		Month { year, month }
	}

	/// A goal with budget in August through October 2026 (the complete months
	/// before November), November's budget, and spending from it if any.
	fn paced_goal(
		target: i64,
		due: Option<&str>,
		history: &[i64],
		november: i64,
		spent_in_october: i64,
	) -> crate::GoalSummary {
		let (_scratch, core) = imported("goal-pace");
		let id = new_goal(&core, "New laptop", target, due);
		let category = goal_of(&core, &id).category_id;
		let months = [month(2026, 8), month(2026, 9), month(2026, 10)];
		for (month, amount) in months[3 - history.len()..].iter().zip(history) {
			budget(&core, *month, &category, *amount);
		}
		if spent_in_october != 0 {
			let account = data(&core)
				.accounts
				.values()
				.find(|a| !a.tombstone && !a.off_budget && !a.closed)
				.unwrap()
				.id
				.clone();
			let spending = veritas_domain::Transaction {
				id: veritas_domain::TransactionId::new("goal-spending"),
				account,
				date: veritas_domain::CivilDate::new(2026, 10, 20).unwrap(),
				amount: veritas_domain::Money::from_minor(-spent_in_october),
				payee: None,
				imported_payee: None,
				category: Some(veritas_domain::CategoryId::new(category.as_str())),
				notes: None,
				cleared: true,
				reconciled: false,
				split: veritas_domain::SplitRole::None,
				transfer: None,
				schedule: None,
				starting_balance: false,
				sort_order: 1.0,
				tombstone: false,
				split_error: None,
			};
			core.call(|session| {
				session.perform(&Rows(vec![veritas_domain::Row::Transaction(spending)]))?;
				Ok(())
			})
			.unwrap();
		}
		budget(&core, NOVEMBER, &category, november);
		goal_of(&core, &id)
	}

	#[test]
	fn the_goal_card_paces_by_fc6_like_the_forecast() {
		// FC-6 E-1 to E-6, moved to November 2026 as the current month.
		use crate::GoalPace::{Behind, NoHistory, NotAdding, OnTrack};
		// E-1: available 112000, contributions 25000, 25000, 20000: remaining
		// 38000, pace 25000, 2 months: January 2027.
		let e1 = paced_goal(
			150_000,
			Some("2027-01-31"),
			&[25_000, 25_000, 20_000],
			42_000,
			0,
		);
		assert_eq!(e1.available, 112_000);
		assert_eq!(
			e1.pace,
			Some(OnTrack {
				eta_month: month(2027, 1)
			})
		);
		// The same goal due in December is behind and needs DEBT-8.1's
		// monthly amount: carry 70000, remaining 80000 over 2 months.
		let late = paced_goal(
			150_000,
			Some("2026-12-31"),
			&[25_000, 25_000, 20_000],
			42_000,
			0,
		);
		assert_eq!(
			late.pace,
			Some(Behind {
				needed_monthly: 40_000
			})
		);
		// E-2: contributions 30000, 20000, 10000: the median 20000 still gives
		// 2 months.
		let e2 = paced_goal(
			150_000,
			Some("2027-01-31"),
			&[30_000, 20_000, 10_000],
			52_000,
			0,
		);
		assert_eq!(
			e2.pace,
			Some(OnTrack {
				eta_month: month(2027, 1)
			})
		);
		// E-3, E-14: contributions 0, 0, 0: "Nothing is being added".
		let e3 = paced_goal(150_000, Some("2027-04-30"), &[0, 0, 0], 0, 0);
		assert_eq!(
			e3.pace,
			Some(NotAdding {
				needed_monthly: 25_000
			})
		);
		// E-13: a brand-new goal, no complete month of history, needs 25000 a
		// month: "Too soon to say when".
		let new = paced_goal(150_000, Some("2027-04-30"), &[], 25_000, 0);
		assert_eq!(
			new.pace,
			Some(NoHistory {
				needed_monthly: 25_000
			})
		);
		// E-4: available 150000 is reached: no pace.
		let e4 = paced_goal(150_000, Some("2027-04-30"), &[50_000, 50_000, 50_000], 0, 0);
		assert_eq!((e4.state, e4.pace), (crate::GoalState::Reached, None));
		// E-5: one month of history at 25000.
		let e5 = paced_goal(150_000, Some("2027-04-30"), &[25_000], 25_000, 0);
		assert_eq!(
			e5.pace,
			Some(OnTrack {
				eta_month: month(2027, 3)
			})
		);
		// E-6: budgeted 25000, available 25000, pace 25000, due April 2027:
		// remaining 125000 over 5 months lands on the target month, and the
		// suggestion agrees at 25000.
		let e6 = paced_goal(150_000, Some("2027-04-15"), &[25_000], 25_000, 25_000);
		assert_eq!(e6.available, 25_000);
		assert_eq!(
			e6.pace,
			Some(OnTrack {
				eta_month: month(2027, 4)
			})
		);
		assert_eq!(e6.suggested_monthly, Some(25_000));
		// No target date: no pace.
		let undated = paced_goal(150_000, None, &[25_000], 25_000, 0);
		assert_eq!(undated.pace, None);
		// $5.00 a month toward $10,000.00 is about 2000 months: something is
		// being added, it just lands past FC-6's cap.
		let drip = paced_goal(1_000_000, Some("2027-04-30"), &[500, 500, 500], 500, 0);
		assert!(
			matches!(drip.pace, Some(crate::GoalPace::TooSlow { .. })),
			"{:?}",
			drip.pace
		);
		assert_eq!(drip.tone, crate::MoneyTone::Low);
	}

	fn entity(change: &Change, kind: crate::EntityKind) -> String {
		change
			.entities
			.iter()
			.find(|e| e.kind == kind && e.id.is_some())
			.and_then(|e| e.id.clone())
			.unwrap()
	}

	fn new_account(
		core: &Core<crate::session::NativeStore>,
		name: &str,
		kind: crate::NewAccountKind,
		starting_balance: i64,
	) -> String {
		let (_, today) = this_month();
		core.goals(&today).unwrap();
		let change = core
			.perform(Command::CreateAccount {
				account: crate::NewAccount {
					name: name.to_owned(),
					kind,
					starting_balance,
					loan: None,
					savings_rate: None,
				},
			})
			.unwrap();
		entity(&change, crate::EntityKind::Account)
	}

	fn account_of(core: &Core<crate::session::NativeStore>, id: &str) -> crate::AccountDetail {
		core.accounts()
			.unwrap()
			.accounts
			.into_iter()
			.find(|a| a.id == id)
			.unwrap()
	}

	pub(crate) fn transfer_payee_of(
		core: &Core<crate::session::NativeStore>,
		account: &str,
	) -> String {
		core.payees()
			.unwrap()
			.into_iter()
			.find(|p| p.transfer_account_id.as_deref() == Some(account))
			.unwrap()
			.id
	}

	pub(crate) fn typed(account: &str, amount: i64) -> crate::TransactionDraft {
		static NEXT: std::sync::atomic::AtomicUsize = std::sync::atomic::AtomicUsize::new(0);
		let n = NEXT.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
		crate::TransactionDraft {
			id: Some(format!("typed-{n}")),
			account_id: account.to_owned(),
			date: "2026-11-12".to_owned(),
			amount,
			payee_id: None,
			payee_name: None,
			category_id: None,
			notes: None,
			cleared: false,
			splits: Vec::new(),
		}
	}

	pub(crate) fn add(
		core: &Core<crate::session::NativeStore>,
		draft: crate::TransactionDraft,
	) -> String {
		let id = draft.id.clone().unwrap();
		core.perform(Command::AddTransaction { transaction: draft })
			.unwrap();
		id
	}

	pub(crate) fn row(
		core: &Core<crate::session::NativeStore>,
		id: &str,
	) -> veritas_domain::Transaction {
		data(core).transactions[&veritas_domain::TransactionId::new(id)].clone()
	}

	fn an_expense(core: &Core<crate::session::NativeStore>) -> String {
		let (_, members) = busy_group(&data(core));
		members[0].clone()
	}

	#[test]
	fn accounts_are_created_grouped_noted_moved_closed_and_reopened() {
		// R-ACC-1, docs/actual-format.md §4.6, §4.8, §4.9.
		use crate::NewAccountKind::{Checking, CreditCard};
		let (_scratch, core) = imported("accounts");
		let checking = new_account(&core, "Everyday", Checking, 100_000);
		let card = new_account(&core, "Travel card", CreditCard, 50_000);
		assert!(matches!(
			core.perform(Command::CreateAccount {
				account: crate::NewAccount {
					name: " Everyday ".to_owned(),
					kind: Checking,
					starting_balance: 0,
					loan: None,
					savings_rate: None,
				},
			}),
			Err(FfiError::Invalid { .. })
		));
		let opened = account_of(&core, &card);
		assert_eq!(
			(opened.total, opened.cleared, opened.uncleared),
			(-50_000, -50_000, 0)
		);
		assert!(!opened.off_budget);

		let group = entity(
			&core
				.perform(Command::CreateAccountGroup {
					name: "Cards".to_owned(),
				})
				.unwrap(),
			crate::EntityKind::AccountGroup,
		);
		core.perform(Command::SetAccountGroup {
			account_id: card.clone(),
			group_id: Some(group.clone()),
		})
		.unwrap();
		core.perform(Command::SetAccountNote {
			account_id: card.clone(),
			text: "Paid off monthly".to_owned(),
		})
		.unwrap();
		let first = core.accounts().unwrap().accounts[0].id.clone();
		core.perform(Command::MoveAccount {
			account_id: card.clone(),
			before_account_id: Some(first),
		})
		.unwrap();
		let list = core.accounts().unwrap();
		assert_eq!(list.accounts[0].id, card);
		assert_eq!(list.accounts[0].group_id.as_deref(), Some(group.as_str()));
		assert_eq!(list.accounts[0].note.as_deref(), Some("Paid off monthly"));
		assert_eq!(
			list.groups
				.iter()
				.map(|g| g.name.as_str())
				.collect::<Vec<_>>(),
			["Cards"]
		);

		assert!(matches!(
			core.perform(Command::CloseAccount {
				account_id: card.clone(),
				transfer_to_account_id: None,
				category_id: None,
				final_interest: None,
			}),
			Err(FfiError::Invalid { .. })
		));
		core.perform(Command::CloseAccount {
			account_id: card.clone(),
			transfer_to_account_id: Some(checking.clone()),
			category_id: None,
			final_interest: None,
		})
		.unwrap();
		let closed = account_of(&core, &card);
		assert!(closed.closed);
		assert_eq!(closed.total, 0);
		assert_eq!(account_of(&core, &checking).total, 50_000);
		let closing = data(&core)
			.transactions
			.values()
			.find(|t| t.notes.as_deref() == Some("Closing account") && t.account.as_str() == card)
			.unwrap()
			.clone();
		assert_eq!(closing.amount.minor(), 50_000);
		assert_eq!(
			closing.category, None,
			"on budget to on budget: no category"
		);
		let other = row(&core, closing.transfer.as_ref().unwrap().as_str());
		assert_eq!(
			(
				other.account.as_str(),
				other.amount.minor(),
				other.transfer.as_ref()
			),
			(checking.as_str(), -50_000, Some(&closing.id))
		);

		core.perform(Command::ReopenAccount {
			account_id: card.clone(),
		})
		.unwrap();
		assert!(!account_of(&core, &card).closed);

		let empty = new_account(&core, "Never used", Checking, 0);
		core.perform(Command::CloseAccount {
			account_id: empty.clone(),
			transfer_to_account_id: None,
			category_id: None,
			final_interest: None,
		})
		.unwrap();
		assert!(
			data(&core).accounts[&veritas_domain::AccountId::new(empty.as_str())].tombstone,
			"an account with no rows is deleted, not closed"
		);
		core.undo().unwrap();
		assert!(!data(&core).accounts[&veritas_domain::AccountId::new(empty.as_str())].tombstone);
	}

	#[test]
	fn a_typed_transfer_gets_its_counterpart_and_edits_drive_it() {
		// R-ACC-2, R-XFER via WS-RULES' transfers(), §4.2.
		use crate::NewAccountKind::{Checking, Savings};
		let (_scratch, core) = imported("transfers");
		let checking = new_account(&core, "Everyday", Checking, 100_000);
		let savings = new_account(&core, "Rainy day", Savings, 0);
		let mut draft = typed(&checking, -10_000);
		draft.payee_id = Some(transfer_payee_of(&core, &savings));
		draft.notes = Some("to savings".to_owned());
		draft.category_id = Some(an_expense(&core));
		let id = add(&core, draft.clone());
		let source = row(&core, &id);
		assert_eq!(
			source.category, None,
			"on budget to on budget clears the category"
		);
		let other = row(&core, source.transfer.as_ref().unwrap().as_str());
		assert_eq!(other.account.as_str(), savings);
		assert_eq!(other.amount.minor(), 10_000);
		assert!(!other.cleared);
		assert_eq!(other.notes.as_deref(), Some("to savings"));
		assert_eq!(
			other.payee.as_ref().map(|p| p.to_string()),
			Some(transfer_payee_of(&core, &checking))
		);
		assert_eq!(
			other.transfer.as_ref().map(|t| t.as_str()),
			Some(id.as_str())
		);
		let shown = core.register_row(&id).unwrap();
		assert_eq!(shown.transfer_account_id.as_deref(), Some(savings.as_str()));
		assert_eq!(shown.payee_name.as_deref(), Some("Rainy day"));

		draft.amount = -12_000;
		draft.notes = Some("more".to_owned());
		core.perform(Command::EditTransaction {
			transaction_id: id.clone(),
			transaction: draft.clone(),
		})
		.unwrap();
		let other = row(&core, &other.id.to_string());
		assert_eq!(
			(other.amount.minor(), other.notes.as_deref()),
			(12_000, Some("more"))
		);

		draft.payee_id = None;
		draft.payee_name = Some("Corner Grocer".to_owned());
		core.perform(Command::EditTransaction {
			transaction_id: id.clone(),
			transaction: draft,
		})
		.unwrap();
		assert!(
			row(&core, &other.id.to_string()).tombstone,
			"no longer a transfer"
		);
		assert_eq!(row(&core, &id).transfer, None);
		core.undo().unwrap();
		assert!(!row(&core, &other.id.to_string()).tombstone);

		core.perform(Command::DeleteTransaction {
			transaction_id: id.clone(),
		})
		.unwrap();
		assert!(row(&core, &id).tombstone && row(&core, &other.id.to_string()).tombstone);
		assert_eq!(account_of(&core, &savings).total, 0);
	}

	#[test]
	fn splits_keep_their_lines_and_refuse_to_unbalance() {
		// R-ACC-2, §4.3, edge case 6.
		let (_scratch, core) = imported("splits");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 100_000);
		let (_, members) = busy_group(&data(&core));
		let line = |amount, category: &str, id: Option<String>| crate::SplitLineDraft {
			id,
			amount,
			payee_id: None,
			payee_name: None,
			category_id: Some(category.to_owned()),
			notes: None,
		};
		let mut draft = typed(&checking, -9_000);
		draft.payee_name = Some("Warehouse".to_owned());
		draft.splits = vec![
			line(-6_000, &members[0], None),
			line(-3_000, &members[1], None),
		];
		let id = add(&core, draft.clone());
		let shown = core.register_row(&id).unwrap();
		assert_eq!(shown.category_id, None);
		assert_eq!(shown.lines.len(), 2);
		assert_eq!(shown.split_difference, None);
		assert!(shown.payee_id.is_some());
		assert!(
			shown
				.lines
				.iter()
				.all(|line| line.payee_id == shown.payee_id),
			"makeChild: lines without a payee take the parent's"
		);
		let first = shown.lines[0].id.clone();

		draft.splits = vec![
			line(-5_000, &members[0], Some(first.clone())),
			line(-3_000, &members[1], Some(shown.lines[1].id.clone())),
			line(-2_000, &members[1], None),
		];
		assert!(matches!(
			core.perform(Command::EditTransaction {
				transaction_id: id.clone(),
				transaction: draft.clone(),
			}),
			Err(FfiError::Invalid { .. })
		));
		draft.amount = -10_000;
		core.perform(Command::EditTransaction {
			transaction_id: id.clone(),
			transaction: draft.clone(),
		})
		.unwrap();
		let edited = core.register_row(&id).unwrap();
		assert_eq!(edited.lines.len(), 3);
		assert_eq!(edited.lines[0].id, first, "a kept line keeps its row");
		assert_eq!(edited.lines[0].amount, -5_000);

		draft.splits.clear();
		draft.category_id = Some(members[0].clone());
		core.perform(Command::EditTransaction {
			transaction_id: id.clone(),
			transaction: draft,
		})
		.unwrap();
		let plain = core.register_row(&id).unwrap();
		assert!(plain.lines.is_empty());
		assert_eq!(plain.category_id.as_deref(), Some(members[0].as_str()));
		assert!(row(&core, &first).tombstone);

		let copy = "the-copy".to_owned();
		core.perform(Command::DuplicateTransaction {
			transaction_id: id.clone(),
			new_id: Some(copy.clone()),
		})
		.unwrap();
		let copied = row(&core, &copy);
		assert_eq!(
			(copied.amount.minor(), copied.cleared, copied.reconciled),
			(-10_000, false, false)
		);
		assert_ne!(copy, id);
	}

	#[test]
	fn quick_entry_remembers_a_payee_and_learns_its_category() {
		// R-ACC-4, D38, §4.5 learn_categories.
		let (_scratch, core) = imported("quick-entry");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 100_000);
		let category = an_expense(&core);
		let rules_before = data(&core).rules.values().filter(|r| !r.tombstone).count();
		for amount in [-450, -500, -475] {
			let mut draft = typed(&checking, amount);
			draft.payee_name = Some("Corner Cafe".to_owned());
			draft.category_id = Some(category.clone());
			add(&core, draft);
		}
		let payee = core
			.payees()
			.unwrap()
			.into_iter()
			.find(|p| p.name == "Corner Cafe")
			.unwrap();
		assert_eq!(
			payee.transactions, 3,
			"the name was reused, not made three times"
		);
		let memory = core.payee_memory(&payee.id).unwrap().unwrap();
		assert_eq!(memory.category_id.as_deref(), Some(category.as_str()));
		assert!([-450, -500, -475].contains(&memory.amount));

		let after = data(&core);
		let learned: Vec<_> = after
			.rules
			.values()
			.filter(|r| !r.tombstone && r.conditions_json.contains(payee.id.as_str()))
			.collect();
		assert_eq!(
			after.rules.values().filter(|r| !r.tombstone).count(),
			rules_before + 1
		);
		assert_eq!(learned.len(), 1);
		assert!(learned[0].actions_json.contains(category.as_str()));

		let mut typed_in = typed(&checking, -520);
		typed_in.payee_id = Some(payee.id.clone());
		let id = add(&core, typed_in);
		assert_eq!(
			row(&core, &id).category.map(|c| c.to_string()),
			Some(category),
			"the learned rule fills the empty category"
		);
	}

	#[test]
	fn reconciling_checks_off_adjusts_and_locks() {
		// R-ACC-3, §4.7, CLS-5.
		let (_scratch, core) = imported("reconcile");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 100_000);
		let lunch = add(&core, typed(&checking, -1_500));
		let coffee = add(&core, typed(&checking, -400));
		core.perform(Command::SetCleared {
			transaction_ids: vec![lunch.clone()],
			cleared: true,
		})
		.unwrap();
		let state = core.reconciliation(&checking, 98_000).unwrap();
		assert_eq!((state.cleared, state.difference), (98_500, -500));

		core.perform(Command::FinishReconcile {
			account_id: checking.clone(),
			statement_balance: 98_000,
		})
		.unwrap();
		assert!(
			!row(&core, &lunch).reconciled,
			"a difference leaves rows unlocked"
		);
		assert!(account_of(&core, &checking).last_reconciled.is_some());

		core.perform(Command::AddReconcileAdjustment {
			account_id: checking.clone(),
			statement_balance: 98_000,
		})
		.unwrap();
		let after = data(&core);
		let adjustment = after
			.transactions
			.values()
			.find(|t| t.notes.as_deref() == Some("Reconciliation balance adjustment"))
			.unwrap();
		assert_eq!(
			(
				adjustment.amount.minor(),
				adjustment.cleared,
				adjustment.payee.as_ref()
			),
			(-500, true, None)
		);
		assert!(after.transaction_meta[&adjustment.id].adjustment);
		assert_eq!(
			core.reconciliation(&checking, 98_000).unwrap().difference,
			0
		);

		core.perform(Command::FinishReconcile {
			account_id: checking.clone(),
			statement_balance: 98_000,
		})
		.unwrap();
		assert!(row(&core, &lunch).reconciled);
		assert!(!row(&core, &coffee).reconciled, "uncleared rows stay open");
		core.perform(Command::SetCleared {
			transaction_ids: vec![lunch.clone()],
			cleared: false,
		})
		.unwrap();
		assert!(
			row(&core, &lunch).cleared,
			"batch clearing skips reconciled rows"
		);
		let mut noted = typed(&checking, -1_500);
		noted.notes = Some("with Sam".to_owned());
		noted.cleared = true;
		core.perform(Command::EditTransaction {
			transaction_id: lunch.clone(),
			transaction: noted.clone(),
		})
		.unwrap();
		let mut unchecked = noted;
		unchecked.cleared = false;
		let refused = core.perform(Command::EditTransaction {
			transaction_id: lunch.clone(),
			transaction: unchecked.clone(),
		});
		assert!(
			matches!(refused, Err(FfiError::Invalid { .. })),
			"Actual never unchecks a locked row, it only offers to unlock it"
		);
		let locked = row(&core, &lunch);
		assert!(locked.reconciled && locked.cleared);
		core.perform(Command::UnlockReconciled {
			transaction_id: lunch.clone(),
		})
		.unwrap();
		let unlocked = row(&core, &lunch);
		assert!(!unlocked.reconciled && unlocked.cleared);
		core.perform(Command::EditTransaction {
			transaction_id: lunch.clone(),
			transaction: unchecked,
		})
		.unwrap();
		assert!(!row(&core, &lunch).cleared, "once unlocked it unchecks");
	}

	#[test]
	fn payees_rename_favorite_and_merge_with_their_mappings() {
		// R-ACC-5, §4.5.
		let (_scratch, core) = imported("payees");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
		let mut ids = Vec::new();
		for name in ["Cafe A", "Cafe B", "Cafe C"] {
			let mut draft = typed(&checking, -300);
			draft.payee_name = Some(name.to_owned());
			let id = add(&core, draft);
			ids.push(row(&core, &id).payee.unwrap().to_string());
		}
		core.perform(Command::RenamePayee {
			payee_id: ids[2].clone(),
			name: "The Cafe".to_owned(),
		})
		.unwrap();
		core.perform(Command::SetPayeeFavorite {
			payee_id: ids[2].clone(),
			favorite: true,
		})
		.unwrap();
		core.perform(Command::MergePayees {
			target_payee_id: ids[1].clone(),
			payee_ids: vec![ids[0].clone()],
		})
		.unwrap();
		core.perform(Command::MergePayees {
			target_payee_id: ids[2].clone(),
			payee_ids: vec![ids[1].clone(), transfer_payee_of(&core, &checking)],
		})
		.unwrap();
		let after = data(&core);
		let mapped = |id: &str| after.payee_mapping[&veritas_domain::PayeeId::new(id)].to_string();
		assert_eq!(
			mapped(&ids[0]),
			ids[2],
			"an earlier merge's mapping follows the chain"
		);
		assert_eq!(mapped(&ids[1]), ids[2]);
		assert!(
			!after.payees
				[&veritas_domain::PayeeId::new(transfer_payee_of(&core, &checking).as_str())]
				.tombstone
		);
		let the_cafe = core
			.payees()
			.unwrap()
			.into_iter()
			.find(|p| p.id == ids[2])
			.unwrap();
		assert_eq!(
			(
				the_cafe.name.as_str(),
				the_cafe.favorite,
				the_cafe.transactions
			),
			("The Cafe", true, 3)
		);
		assert!(matches!(
			core.perform(Command::MergePayees {
				target_payee_id: transfer_payee_of(&core, &checking),
				payee_ids: vec![ids[2].clone()],
			}),
			Err(FfiError::Invalid { .. })
		));
	}

	#[test]
	fn merging_payees_and_clearing_many_rows_snapshot_the_budget_first() {
		// R-REL-3: a snapshot before each bulk edit, and restoring it undoes
		// the edit. Clearing one row is not a bulk edit.
		let (_scratch, core) = imported("bulk-snapshots");
		core.call(|session| {
			session.wait_for_open_check();
			Ok(())
		})
		.unwrap();
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
		let mut payees = Vec::new();
		let mut rows = Vec::new();
		for name in ["Cafe A", "Cafe B"] {
			let mut draft = typed(&checking, -300);
			draft.payee_name = Some(name.to_owned());
			let id = add(&core, draft);
			payees.push(row(&core, &id).payee.unwrap().to_string());
			rows.push(id);
		}
		let bulk = |core: &Core<crate::session::NativeStore>| {
			core.snapshots()
				.unwrap()
				.into_iter()
				.filter(|s| s.reason == crate::SnapshotKind::BulkEdit)
				.collect::<Vec<_>>()
		};

		core.perform(Command::SetCleared {
			transaction_ids: vec![rows[0].clone()],
			cleared: true,
		})
		.unwrap();
		assert!(bulk(&core).is_empty(), "one row is not a bulk edit");
		core.perform(Command::SetCleared {
			transaction_ids: rows.clone(),
			cleared: true,
		})
		.unwrap();
		assert_eq!(bulk(&core).len(), 1);
		core.perform(Command::MergePayees {
			target_payee_id: payees[1].clone(),
			payee_ids: vec![payees[0].clone()],
		})
		.unwrap();
		let snapshots = bulk(&core);
		assert_eq!(snapshots.len(), 2);
		assert!(!core.payees().unwrap().iter().any(|p| p.id == payees[0]));

		core.restore_snapshot(&snapshots[0].id).unwrap();
		assert!(
			core.payees().unwrap().iter().any(|p| p.id == payees[0]),
			"the snapshot was taken before the merge"
		);
		assert!(row(&core, &rows[1]).cleared);
	}

	#[test]
	fn the_register_pages_sorts_filters_and_runs_a_balance() {
		// R-ACC-2.
		let (_scratch, core) = imported("register");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 100_000);
		for (amount, notes) in [
			(-1_000, "rent #home"),
			(-2_000, "food"),
			(-3_000, "fuel #car"),
		] {
			let mut draft = typed(&checking, amount);
			draft.notes = Some(notes.to_owned());
			add(&core, draft);
		}
		let scope = crate::RegisterScope::Account {
			account_id: checking.clone(),
		};
		let default_sort = crate::RegisterSort {
			key: crate::RegisterSortKey::Date,
			ascending: false,
		};
		let all = core
			.register(
				&scope,
				&crate::RegisterFilter::default(),
				default_sort,
				0,
				100,
			)
			.unwrap();
		assert_eq!(all.total, 4);
		assert_eq!(all.rows[0].running_balance, Some(94_000));
		let oldest = all.rows.last().unwrap();
		assert_eq!(oldest.running_balance, Some(oldest.amount));
		let page = core
			.register(
				&scope,
				&crate::RegisterFilter::default(),
				default_sort,
				1,
				2,
			)
			.unwrap();
		assert_eq!(
			page.rows.iter().map(|r| r.id.clone()).collect::<Vec<_>>(),
			all.rows[1..3]
				.iter()
				.map(|r| r.id.clone())
				.collect::<Vec<_>>()
		);
		let tagged = core
			.register(
				&scope,
				&crate::RegisterFilter {
					search: Some("FUEL".to_owned()),
					..Default::default()
				},
				default_sort,
				0,
				100,
			)
			.unwrap();
		assert_eq!(tagged.total, 1);
		assert_eq!(tagged.rows[0].tags, ["car"]);
		assert_eq!(
			tagged.rows[0].running_balance, None,
			"no running balance under a filter"
		);
		let by_amount = core
			.register(
				&scope,
				&crate::RegisterFilter::default(),
				crate::RegisterSort {
					key: crate::RegisterSortKey::Amount,
					ascending: true,
				},
				0,
				100,
			)
			.unwrap();
		assert_eq!(by_amount.rows[0].amount, -3_000);
	}

	#[test]
	fn an_imported_unbalanced_split_survives_an_edit_elsewhere_and_the_round_trip() {
		// Edge case 6: shown, never fixed or rewritten.
		let (scratch, core) = imported("unbalanced");
		let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
		let error = r#"{"type":"SplitTransactionError","version":1,"difference":-500}"#;
		let core = crate::test_support::reimported_with(
			&scratch.0,
			&core,
			&format!(
				"INSERT INTO transactions (id, acct, date, amount, isParent, isChild, cleared, sort_order, tombstone, error)
				 VALUES ('odd', '{checking}', 20261101, -3000, 1, 0, 0, 3, 0, '{error}');
				 INSERT INTO transactions (id, acct, date, amount, isParent, isChild, parent_id, cleared, sort_order, tombstone)
				 VALUES ('odd-1', '{checking}', 20261101, -2500, 0, 1, 'odd', 0, -1, 0);"
			),
		);
		let shown = core.register_row("odd").unwrap();
		assert_eq!(shown.split_difference, Some(-500));
		core.perform(Command::SetCleared {
			transaction_ids: vec!["odd".to_owned()],
			cleared: true,
		})
		.unwrap();
		let other = add(&core, typed(&checking, -100));
		core.perform(Command::DeleteTransaction {
			transaction_id: other,
		})
		.unwrap();
		let stored: Option<String> = rusqlite::Connection::open(
			std::path::Path::new(&scratch.budget()).join(veritas_session::DB_FILE),
		)
		.unwrap()
		.query_row(
			"SELECT split_error FROM transactions WHERE id = 'odd'",
			[],
			|r| r.get(0),
		)
		.unwrap();
		assert_eq!(stored.as_deref(), Some(error));
		assert!(core.register_row("odd").unwrap().cleared);

		let zip = scratch.0.join("odd.zip");
		core.export_actual_zip(
			&zip.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		let (_, today) = this_month();
		let Some(actual) = actual_reads(&zip, &today) else {
			return;
		};
		let rows = actual["tables"]["transactions"]["rows"].as_array().unwrap();
		let odd = rows.iter().find(|r| r["id"] == "odd").unwrap();
		assert_eq!(odd["error"].as_str(), Some(error));
		assert_eq!(odd["cleared"].as_i64(), Some(1));
	}

	#[test]
	fn actual_reads_the_register_veritas_wrote_with_the_same_balances() {
		// R-ACC-1..3 parity: accounts, a transfer, a split, a close with its
		// closing transfer and a reconcile adjustment, read back by Actual.
		use crate::NewAccountKind::{Checking, CreditCard, Savings};
		let (scratch, core) = imported("register-oracle");
		let checking = new_account(&core, "Everyday", Checking, 100_000);
		let savings = new_account(&core, "Rainy day", Savings, 0);
		let card = new_account(&core, "Old card", CreditCard, 20_000);
		let mut transfer = typed(&checking, -15_000);
		transfer.payee_id = Some(transfer_payee_of(&core, &savings));
		add(&core, transfer);
		let (_, members) = busy_group(&data(&core));
		let mut split = typed(&checking, -9_000);
		split.payee_name = Some("Warehouse".to_owned());
		split.splits = [(-6_000, 0), (-3_000, 1)]
			.into_iter()
			.map(|(amount, n)| crate::SplitLineDraft {
				id: None,
				amount,
				payee_id: None,
				payee_name: None,
				category_id: Some(members[n].clone()),
				notes: None,
			})
			.collect();
		add(&core, split);
		core.perform(Command::CloseAccount {
			account_id: card.clone(),
			transfer_to_account_id: Some(checking.clone()),
			category_id: None,
			final_interest: None,
		})
		.unwrap();
		core.perform(Command::AddReconcileAdjustment {
			account_id: savings.clone(),
			statement_balance: 15_250,
		})
		.unwrap();

		let (_, today) = this_month();
		let ours = core.accounts().unwrap();
		let budget = core.budget_month(NOVEMBER, &today).unwrap();
		let zip = scratch.0.join("register.zip");
		core.export_actual_zip(
			&zip.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		let Some(actual) = actual_reads(&zip, &today) else {
			return;
		};
		for account in &ours.accounts {
			assert_eq!(
				actual["computed"]["accounts"][&account.id]["balance"].as_i64(),
				Some(account.total),
				"{}",
				account.name
			);
		}
		assert_eq!(
			actual["computed"]["months"]["2026-11"]["toBudget"].as_i64(),
			Some(budget.to_budget)
		);
	}

	#[test]
	fn a_closed_goal_whose_category_changed_kind_reopens_only_as_an_expense() {
		// CLS-3.3: reopening never flips the kind.
		let (_scratch, core) = imported("goal-kind");
		let id = new_goal(&core, "New laptop", 50_000, None);
		let category = veritas_domain::CategoryId::new(goal_of(&core, &id).category_id.as_str());
		core.perform(close_goal(&core, &id, None, false)).unwrap();
		let set_kind = |kind| {
			core.call(|session| {
				let write = veritas_engine::category_kinds::set_category_kind(
					session.data()?,
					&category,
					kind,
				)?;
				session.perform(&Rows(vec![veritas_domain::Row::CategoryMeta(
					veritas_domain::CategoryMetaRow {
						category: write.category,
						meta: write.meta,
					},
				)]))?;
				Ok(())
			})
			.unwrap();
		};
		set_kind(veritas_domain::CategoryKind::Savings);
		match core.perform(Command::ReopenGoal {
			goal_id: id.clone(),
		}) {
			Err(FfiError::Invalid { message }) => assert_eq!(
				message,
				"This envelope is now set to savings. Set it back to spending to reopen this goal."
			),
			other => panic!("{other:?}"),
		}
		assert_eq!(
			data(&core).category_kind(&category),
			veritas_domain::CategoryKind::Savings
		);
		set_kind(veritas_domain::CategoryKind::Expense);
		core.perform(Command::ReopenGoal {
			goal_id: id.clone(),
		})
		.unwrap();
		assert_eq!(goal_of(&core, &id).state, crate::GoalState::Active);
	}

	/// Runs Actual's own ops on `zip` (tools/actual-oracle `apply`) into `out`.
	/// `false` without the oracle, unless CI requires it.
	pub(crate) fn actual_apply(
		zip: &Path,
		ops: serde_json::Value,
		out: &Path,
		today: &str,
	) -> bool {
		actual_apply_text(zip, &ops.to_string(), out, today)
	}

	/// `actual_apply` with the ops as JSON text, for ops whose key order matters.
	pub(crate) fn actual_apply_text(zip: &Path, ops: &str, out: &Path, today: &str) -> bool {
		let oracle = Path::new(env!("CARGO_MANIFEST_DIR")).join("../../tools/actual-oracle");
		if !oracle.join("node_modules").exists() {
			assert!(
				std::env::var_os("VERITAS_REQUIRE_ORACLE").is_none(),
				"VERITAS_REQUIRE_ORACLE is set but tools/actual-oracle/node_modules is missing"
			);
			return false;
		}
		let file = out.with_extension("ops.json");
		std::fs::write(&file, format!(r#"{{"version":1,"ops":{ops}}}"#)).unwrap();
		let output = crate::test_support::output(
			std::process::Command::new("node")
				.current_dir(&oracle)
				.arg("src/main.ts")
				.arg("apply")
				.arg(zip)
				.arg(&file)
				.arg("--out")
				.arg(out)
				.args(["--today", today]),
		)
		.expect("node runs");
		assert!(
			output.status.success(),
			"Actual couldn't apply the ops: {}",
			String::from_utf8_lossy(&output.stderr)
		);
		true
	}

	pub(crate) fn table<'a>(dump: &'a serde_json::Value, name: &str) -> &'a Vec<serde_json::Value> {
		dump["tables"][name]["rows"].as_array().unwrap()
	}

	/// A Veritas budget with two open accounts, exported as the base both
	/// sides start from.
	pub(crate) fn two_account_base(
		label: &str,
	) -> (Scratch, std::path::PathBuf, String, String, String) {
		use crate::NewAccountKind::{Checking, Savings};
		let (scratch, core) = imported(label);
		let checking = new_account(&core, "Everyday", Checking, 0);
		let savings = new_account(&core, "Rainy day", Savings, 0);
		let category = an_expense(&core);
		let base = scratch.0.join("base.zip");
		core.export_actual_zip(
			&base.display().to_string(),
			ActualExportOptions::default(),
			&CancelToken::default(),
		)
		.unwrap();
		core.close().unwrap();
		(scratch, base, checking, savings, category)
	}

	pub(crate) fn imported_from(
		scratch: &Scratch,
		zip: &Path,
		name: &str,
	) -> Core<crate::session::NativeStore> {
		Core::<crate::session::NativeStore>::import_actual_zip(
			&zip.display().to_string(),
			&scratch.0.join(name).display().to_string(),
			TODAY,
			&CancelToken::default(),
		)
		.unwrap()
	}

	#[test]
	fn a_learned_category_rule_is_stored_as_actual_stores_it() {
		// §4.5 learn_categories, against Actual's own addTransactions with
		// learnCategories on the same base.
		let (_, today) = this_month();
		let (scratch, base, checking, _, category) = two_account_base("learn-oracle");
		let core = imported_from(&scratch, &base, "veritas");
		core.call(|session| {
			let id = veritas_domain::PayeeId::new("cafe");
			session.perform(&Rows(vec![
				veritas_domain::Row::Payee(veritas_domain::Payee {
					id: id.clone(),
					name: "Corner Cafe".to_owned(),
					transfer_account: None,
					favorite: false,
					learn_categories: true,
					tombstone: false,
				}),
				veritas_domain::Row::PayeeMapping(veritas_domain::PayeeMapping {
					from: id.clone(),
					to: id,
				}),
			]))?;
			Ok(())
		})
		.unwrap();
		core.goals(&today).unwrap();
		for amount in [-450, -500, -475] {
			let mut draft = typed(&checking, amount);
			draft.payee_id = Some("cafe".to_owned());
			draft.category_id = Some(category.clone());
			draft.cleared = true;
			add(&core, draft);
		}
		let ours = data(&core);
		let ours: Vec<_> = ours
			.rules
			.values()
			.filter(|r| r.conditions_json.contains("cafe"))
			.collect();
		assert_eq!(ours.len(), 1);

		let out = scratch.0.join("actual.zip");
		let transactions: Vec<serde_json::Value> = [-450, -500, -475]
			.iter()
			.map(|amount| {
				serde_json::json!({"date": "2026-11-12", "amount": amount, "payee": "cafe", "category": category})
			})
			.collect();
		let ops = serde_json::json!([
			{"op": "createPayee", "id": "cafe", "name": "Corner Cafe"},
			{"op": "addTransactions", "account": checking, "learnCategories": true, "transactions": transactions},
		]);
		if !actual_apply(&base, ops, &out, &today) {
			return;
		}
		let actual = actual_reads(&out, &today).unwrap();
		let theirs: Vec<&serde_json::Value> = table(&actual, "rules")
			.iter()
			.filter(|r| r["conditions"].as_str().is_some_and(|c| c.contains("cafe")))
			.collect();
		assert_eq!(theirs.len(), 1, "Actual learned one rule too");
		let parse = |text: &str| serde_json::from_str::<serde_json::Value>(text).unwrap();
		assert_eq!(
			parse(&ours[0].conditions_json),
			parse(theirs[0]["conditions"].as_str().unwrap())
		);
		assert_eq!(
			parse(&ours[0].actions_json),
			parse(theirs[0]["actions"].as_str().unwrap())
		);
		assert_eq!(theirs[0]["stage"], serde_json::Value::Null);
		assert_eq!(theirs[0]["conditions_op"], "and");
	}

	#[test]
	fn a_transfer_pair_is_written_as_actual_writes_it_on_add_and_edit() {
		// §4.2 addTransfer and updateTransfer, against Actual's own
		// addTransactions and updateTransaction on the same base.
		let (_, today) = this_month();
		let (scratch, base, checking, savings, _) = two_account_base("transfer-oracle");
		let core = imported_from(&scratch, &base, "veritas");
		core.goals(&today).unwrap();
		let mut draft = typed(&checking, -10_000);
		draft.payee_id = Some(transfer_payee_of(&core, &savings));
		draft.notes = Some("to savings".to_owned());
		draft.cleared = true;
		let id = add(&core, draft.clone());
		let pair = |core: &Core<crate::session::NativeStore>| {
			let source = row(core, &id);
			let other = row(core, source.transfer.as_ref().unwrap().as_str());
			let view = |t: &veritas_domain::Transaction| {
				serde_json::json!({
					"acct": t.account.as_str(),
					"amount": t.amount.minor(),
					"description": t.payee.as_ref().map(|p| p.as_str()),
					"notes": t.notes,
					"cleared": i64::from(t.cleared),
					"reconciled": i64::from(t.reconciled),
					"category": t.category.as_ref().map(|c| c.as_str()),
				})
			};
			(view(&source), view(&other))
		};
		let added = pair(&core);
		draft.amount = -12_000;
		draft.notes = Some("more".to_owned());
		core.perform(Command::EditTransaction {
			transaction_id: id.clone(),
			transaction: draft,
		})
		.unwrap();
		let edited = pair(&core);

		let theirs = |dump: &serde_json::Value| {
			let rows = table(dump, "transactions");
			let source = rows
				.iter()
				.find(|r| {
					r["acct"] == checking.as_str()
						&& r["transferred_id"].is_string()
						&& r["tombstone"] == 0
				})
				.unwrap()
				.clone();
			let other = rows
				.iter()
				.find(|r| r["id"] == source["transferred_id"])
				.unwrap()
				.clone();
			let view = |r: &serde_json::Value| {
				serde_json::json!({
					"acct": r["acct"], "amount": r["amount"], "description": r["description"],
					"notes": r["notes"], "cleared": r["cleared"], "reconciled": r["reconciled"],
					"category": r["category"],
				})
			};
			(
				source["id"].as_str().unwrap().to_owned(),
				view(&source),
				view(&other),
			)
		};
		let first = scratch.0.join("actual-added.zip");
		let ops = serde_json::json!([{"op": "addTransactions", "account": checking, "transactions": [
			{"date": "2026-11-12", "amount": -10_000, "payee": {"transferTo": savings}, "notes": "to savings"}
		]}]);
		if !actual_apply(&base, ops, &first, &today) {
			return;
		}
		let (source_id, source, other) = theirs(&actual_reads(&first, &today).unwrap());
		assert_eq!((source, other), added, "after the add");
		let second = scratch.0.join("actual-edited.zip");
		let ops = serde_json::json!([{"op": "updateTransaction", "id": source_id, "fields": {"amount": -12_000, "notes": "more"}}]);
		assert!(actual_apply(&first, ops, &second, &today));
		let (_, source, other) = theirs(&actual_reads(&second, &today).unwrap());
		assert_eq!((source, other), edited, "after the edit");
	}

	#[test]
	fn a_schedule_linked_on_the_savings_leg_is_written_back_as_actual_does() {
		// transfer.ts:81-85: a rule on the savings side links the leg, and
		// Actual puts the same schedule on the checking row.
		let (_, today) = this_month();
		let (scratch, base, checking, savings, _) = two_account_base("link-back-oracle");
		let linked = scratch.0.join("linked.zip");
		let ops = serde_json::json!([
			{"op": "createSchedule", "id": "savings-plan", "name": "Savings plan", "amount": 999_999, "date": "2030-01-01"},
			{"op": "createRule", "id": "link-savings", "conditions": [{"field": "account", "op": "is", "value": savings}],
			 "actions": [{"op": "link-schedule", "value": "savings-plan"}]},
		]);
		if !actual_apply(&base, ops, &linked, &today) {
			return;
		}
		let core = imported_from(&scratch, &linked, "veritas");
		let mut draft = typed(&checking, -10_000);
		draft.payee_id = Some(transfer_payee_of(&core, &savings));
		let id = add(&core, draft);
		let source = row(&core, &id);
		let leg = row(&core, source.transfer.as_ref().unwrap().as_str());
		let ours = (
			source.schedule.as_ref().map(|s| s.as_str().to_owned()),
			leg.schedule.as_ref().map(|s| s.as_str().to_owned()),
		);
		assert_eq!(
			ours,
			(
				Some("savings-plan".to_owned()),
				Some("savings-plan".to_owned())
			)
		);

		let out = scratch.0.join("actual.zip");
		let ops = serde_json::json!([{"op": "addTransactions", "account": checking, "transactions": [
			{"date": "2026-11-12", "amount": -10_000, "payee": {"transferTo": savings}}
		]}]);
		assert!(actual_apply(&linked, ops, &out, &today));
		let dump = actual_reads(&out, &today).unwrap();
		let rows = table(&dump, "transactions");
		let theirs = rows
			.iter()
			.find(|r| r["acct"] == checking.as_str() && r["transferred_id"].is_string())
			.unwrap();
		let other = rows
			.iter()
			.find(|r| r["id"] == theirs["transferred_id"])
			.unwrap();
		let schedule = |r: &serde_json::Value| r["schedule"].as_str().map(str::to_owned);
		assert_eq!((schedule(theirs), schedule(other)), ours);
	}

	const TODAY: &str = "2026-11-18";

	mod bills {
		// Bills through the FFI (R-BILL-1 to R-BILL-5), checked against Actual's
		// own schedule handlers on the same base where Actual has one.

		use serde_json::{Value, json};

		use super::*;
		use crate::{
			BillAmount, BillDate, BillDraft, BillFrequency, BillRepeat, BillRepeatEnd, BillState,
			BillStatus,
		};

		const TODAY: &str = "2026-11-15";
		const LANDLORD: &str = "11111111-1111-4111-8111-111111111111";

		fn last_run(metadata: &Path) -> Option<String> {
			let text = std::fs::read_to_string(metadata).unwrap();
			let value: Value = serde_json::from_str(&text).unwrap();
			value["lastScheduleRun"].as_str().map(str::to_owned)
		}

		fn set_last_run(metadata: &Path, day: Option<&str>) {
			let mut value: Value =
				serde_json::from_str(&std::fs::read_to_string(metadata).unwrap()).unwrap();
			match day {
				Some(day) => value["lastScheduleRun"] = json!(day),
				None => {
					value.as_object_mut().unwrap().remove("lastScheduleRun");
				}
			}
			std::fs::write(metadata, value.to_string()).unwrap();
		}

		fn monthly(start: &str) -> BillDate {
			BillDate::Repeat {
				repeat: BillRepeat {
					start: start.to_owned(),
					interval: 1,
					frequency: BillFrequency::Monthly,
					patterns: Vec::new(),
					weekend: None,
					end: BillRepeatEnd::Never,
				},
			}
		}

		fn rent(account: &str, amount: BillAmount, date: BillDate, auto_post: bool) -> BillDraft {
			BillDraft {
				name: Some("Rent".to_owned()),
				payee_id: Some(LANDLORD.to_owned()),
				account_id: Some(account.to_owned()),
				amount,
				date,
				category_id: None,
				auto_post,
				extras: None,
				filed_as: None,
				icon: None,
				lines: None,
				parties: None,
			}
		}

		fn add_landlord(core: &Core<crate::session::NativeStore>) {
			core.call(|session| {
				let id = veritas_domain::PayeeId::new(LANDLORD);
				session.perform(&Rows(vec![
					veritas_domain::Row::Payee(veritas_domain::Payee {
						id: id.clone(),
						name: "Maple Court".to_owned(),
						transfer_account: None,
						favorite: false,
						learn_categories: true,
						tombstone: false,
					}),
					veritas_domain::Row::PayeeMapping(veritas_domain::PayeeMapping {
						from: id.clone(),
						to: id,
					}),
				]))?;
				Ok(())
			})
			.unwrap();
		}

		/// A budget with one checking account and the landlord, exported as the base
		/// both sides start from.
		fn bill_base(
			label: &str,
			bill: Option<&dyn Fn(&str) -> BillDraft>,
		) -> (Scratch, PathBuf, String) {
			let (scratch, core) = imported(label);
			let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
			add_landlord(&core);
			if let Some(bill) = bill {
				core.perform(Command::CreateBill {
					bill_id: Some("bill-1".to_owned()),
					bill: bill(&checking),
				})
				.unwrap();
			}
			let base = scratch.0.join("base.zip");
			core.export_actual_zip(
				&base.display().to_string(),
				ActualExportOptions::default(),
				&CancelToken::default(),
			)
			.unwrap();
			core.close().unwrap();
			(scratch, base, checking)
		}

		fn export(
			core: &Core<crate::session::NativeStore>,
			scratch: &Scratch,
			name: &str,
		) -> PathBuf {
			let zip = scratch.0.join(name);
			core.export_actual_zip(
				&zip.display().to_string(),
				ActualExportOptions::default(),
				&CancelToken::default(),
			)
			.unwrap();
			zip
		}

		fn schedule_rule<'a>(dump: &'a Value, schedule: &str) -> &'a Value {
			let rule = table(dump, "schedules")
				.iter()
				.find(|row| row["id"] == schedule)
				.unwrap()["rule"]
				.clone();
			table(dump, "rules")
				.iter()
				.find(|row| row["id"] == rule)
				.unwrap()
		}

		fn parsed(value: &Value) -> Value {
			serde_json::from_str(value.as_str().unwrap()).unwrap()
		}

		fn without(row: &Value, keys: &[&str]) -> Value {
			let mut row = row.clone();
			for key in keys {
				row.as_object_mut().unwrap().remove(*key);
			}
			row
		}

		fn posted_for(dump: &Value, schedule: &str) -> Vec<Value> {
			table(dump, "transactions")
				.iter()
				.filter(|row| row["schedule"] == schedule && row["tombstone"] == 0)
				.cloned()
				.collect()
		}

		#[test]
		fn a_bill_is_created_edited_paused_resumed_and_skipped_as_actual_does_it() {
			// R-BILL-1, R-BILL-4, D65: against Actual's createSchedule, schedule/update
			// and skip-next-date on the same base.
			let (scratch, base, checking) = bill_base("bill-oracle", None);
			let core = imported_from(&scratch, &base, "veritas");
			core.goals(TODAY).unwrap();
			let created = rent(
				&checking,
				BillAmount::Exact { amount: -150_000 },
				monthly("2026-11-20"),
				false,
			);
			core.perform(Command::CreateBill {
				bill_id: Some("bill-1".to_owned()),
				bill: created,
			})
			.unwrap();
			let first = data(&core);
			let first_rule =
				&first.rules[&first.schedules[&veritas_domain::ScheduleId::new("bill-1")].rule];
			let first_conditions: Value =
				serde_json::from_str(&first_rule.conditions_json).unwrap();
			let edited = rent(
				&checking,
				BillAmount::About { amount: -155_000 },
				monthly("2026-11-25"),
				false,
			);
			core.perform(Command::EditBill {
				bill_id: "bill-1".to_owned(),
				bill: edited,
			})
			.unwrap();
			let second = data(&core);
			let second_rule =
				&second.rules[&second.schedules[&veritas_domain::ScheduleId::new("bill-1")].rule];
			let second_conditions: Value =
				serde_json::from_str(&second_rule.conditions_json).unwrap();
			for command in [
				Command::PauseBill {
					bill_id: "bill-1".to_owned(),
				},
				Command::ResumeBill {
					bill_id: "bill-1".to_owned(),
				},
				Command::SkipBill {
					bill_id: "bill-1".to_owned(),
					occurrence: None,
				},
			] {
				core.perform(command).unwrap();
			}
			let ours_zip = export(&core, &scratch, "ours.zip");

			let date = first_conditions
				.as_array()
				.unwrap()
				.iter()
				.find(|c| c["field"] == "date")
				.unwrap()["value"]
				.clone();
			let ops = json!([
								{"op": "createSchedule", "id": "bill-1", "name": "Rent", "postsTransaction": false,
					"payee": LANDLORD, "account": checking, "amount": -150_000, "amountOp": "is", "date": date},
				{"op": "tick"},
					{"op": "updateSchedule", "id": "bill-1", "fields": {"name": "Rent", "posts_transaction": false},
					"conditions": second_conditions},
				{"op": "tick"},
					{"op": "updateSchedule", "id": "bill-1", "fields": {"completed": true}},
				{"op": "tick"},
					{"op": "updateSchedule", "id": "bill-1", "fields": {"completed": false}, "resetNextDate": true},
				{"op": "tick"},
					{"op": "skipSchedule", "id": "bill-1"},
			]);
			let theirs_zip = scratch.0.join("theirs.zip");
			if !actual_apply(&base, ops, &theirs_zip, TODAY) {
				return;
			}
			let ours = actual_reads(&ours_zip, TODAY).unwrap();
			let theirs = actual_reads(&theirs_zip, TODAY).unwrap();
			assert_eq!(
				ours["computed"]["schedules"]["bill-1"], theirs["computed"]["schedules"]["bill-1"],
				"Actual reads the same next date and upcoming dates"
			);
			let row = |dump: &Value| {
				without(
					table(dump, "schedules")
						.iter()
						.find(|row| row["id"] == "bill-1")
						.unwrap(),
					&["rule"],
				)
			};
			assert_eq!(row(&ours), row(&theirs));
			let (our_rule, their_rule) = (
				schedule_rule(&ours, "bill-1"),
				schedule_rule(&theirs, "bill-1"),
			);
			assert_eq!(
				parsed(&our_rule["conditions"]),
				parsed(&their_rule["conditions"])
			);
			assert_eq!(parsed(&our_rule["actions"]), parsed(&their_rule["actions"]));
			assert_eq!(
				without(our_rule, &["id", "conditions", "actions"]),
				without(their_rule, &["id", "conditions", "actions"])
			);
			let paths = |dump: &Value| {
				table(dump, "schedules_json_paths")
					.iter()
					.find(|row| row["schedule_id"] == "bill-1")
					.cloned()
			};
			assert!(paths(&ours).is_some());
			assert_eq!(paths(&ours), paths(&theirs));
		}

		#[test]
		fn veritas_and_actual_opening_the_same_budget_never_post_a_due_bill_twice() {
			// R-BILL-2, docs/actual-format.md §6.3: the service runs once a day on
			// open on either side, gated by lastScheduleRun.
			let due = |account: &str| {
				rent(
					account,
					BillAmount::Exact { amount: -150_000 },
					monthly(TODAY),
					true,
				)
			};
			let (scratch, base, _) = bill_base("bill-twice", Some(&due));

			// Veritas opens first, then Actual, which also forces a second run.
			let core = imported_from(&scratch, &base, "veritas-first");
			let posted = core.maintain(TODAY).unwrap();
			assert!(!posted.change.entities.is_empty());
			assert!(
				core.maintain(TODAY).unwrap().change.entities.is_empty(),
				"once a day"
			);
			assert_eq!(
				last_run(&scratch.0.join("veritas-first/metadata.json")).as_deref(),
				Some(TODAY)
			);
			let ours = export(&core, &scratch, "veritas-first.zip");
			core.close().unwrap();
			let then_actual = scratch.0.join("then-actual.zip");
			let ops = json!([{"op": "openBudgetSchedules"}, {"op": "runSchedules"}]);
			if !actual_apply(&ours, ops, &then_actual, TODAY) {
				return;
			}
			let dump = actual_reads(&then_actual, TODAY).unwrap();
			let rows = posted_for(&dump, "bill-1");
			assert_eq!(rows.len(), 1, "{rows:?}");
			assert_eq!(rows[0]["date"], 20_261_115);
			assert_eq!(rows[0]["amount"], -150_000);

			// Actual opens first, then Veritas.
			let actual_first = scratch.0.join("actual-first.zip");
			assert!(actual_apply(
				&base,
				json!([{"op": "openBudgetSchedules"}]),
				&actual_first,
				TODAY
			));
			assert_eq!(
				posted_for(&actual_reads(&actual_first, TODAY).unwrap(), "bill-1").len(),
				1
			);
			let core = imported_from(&scratch, &actual_first, "actual-first");
			core.maintain(TODAY).unwrap();
			let again = export(&core, &scratch, "actual-then-veritas.zip");
			let dump = actual_reads(&again, TODAY).unwrap();
			assert_eq!(posted_for(&dump, "bill-1").len(), 1);

			// Even with the day cleared, Veritas sees the occurrence paid.
			set_last_run(&scratch.0.join("actual-first/metadata.json"), None);
			core.maintain(TODAY).unwrap();
			let cleared = export(&core, &scratch, "cleared.zip");
			assert_eq!(
				posted_for(&actual_reads(&cleared, TODAY).unwrap(), "bill-1").len(),
				1
			);
		}

		#[test]
		fn the_service_run_is_not_an_undo_step_and_saving_an_auto_post_bill_lets_it_run_again() {
			let (scratch, core) = imported("bill-service");
			let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
			add_landlord(&core);
			core.goals(TODAY).unwrap();
			let metadata = Path::new(&scratch.budget()).join("metadata.json");
			set_last_run(&metadata, Some("2026-11-14"));
			core.perform(Command::CreateBill {
				bill_id: Some("bill-1".to_owned()),
				bill: rent(
					&checking,
					BillAmount::Exact { amount: -150_000 },
					monthly("2026-11-15"),
					true,
				),
			})
			.unwrap();
			assert_eq!(
				last_run(&metadata),
				None,
				"createSchedule clears it for an auto-post bill"
			);
			let bills = |core: &Core<crate::session::NativeStore>| {
				core.call(|session| {
					crate::bills::bills(session.data()?, crate::budget::civil_date(TODAY)?)
				})
				.unwrap()
			};
			assert_eq!(bills(&core)[0].status, BillStatus::Due);
			let upcoming = core
				.call(|session| {
					crate::bills::upcoming(session.data()?, 40, crate::budget::civil_date(TODAY)?)
				})
				.unwrap();
			assert_eq!(
				upcoming
					.iter()
					.map(|u| (u.date.as_str(), u.status))
					.collect::<Vec<_>>(),
				[
					("2026-11-15", BillStatus::Due),
					("2026-12-15", BillStatus::Upcoming)
				]
			);

			core.maintain(TODAY).unwrap();
			let after = data(&core);
			assert_eq!(
				after
					.transactions
					.values()
					.filter(|t| t.schedule.as_ref().map(|s| s.as_str()) == Some("bill-1"))
					.count(),
				1
			);
			// As in Actual, the occurrence is posted and the bill moves on at
			// the next day's run, once it counts as paid.
			assert_eq!(bills(&core)[0].next_date.as_deref(), Some(TODAY));
			assert_eq!(bills(&core)[0].status, BillStatus::Paid);
			assert_eq!(last_run(&metadata).as_deref(), Some(TODAY));
			core.undo().unwrap();
			assert_eq!(
				data(&core)
					.transactions
					.values()
					.filter(|t| t.schedule.as_ref().map(|s| s.as_str()) == Some("bill-1"))
					.filter(|t| !t.tombstone)
					.count(),
				1,
				"the run is not an undo step: undo takes back creating the bill, not the post"
			);
			core.redo().unwrap();
			assert_eq!(bills(&core)[0].next_date.as_deref(), Some(TODAY));
			assert_eq!(
				last_run(&metadata).as_deref(),
				Some(TODAY),
				"undo and redo don't touch metadata.json"
			);

			core.perform(Command::PauseBill {
				bill_id: "bill-1".to_owned(),
			})
			.unwrap();
			assert_eq!(last_run(&metadata), None);
			assert_eq!(bills(&core)[0].state, BillState::Paused);
			core.perform(Command::EndBill {
				bill_id: "bill-1".to_owned(),
			})
			.unwrap();
			assert_eq!(bills(&core)[0].state, BillState::Ended);
			assert_eq!(bills(&core)[0].status, BillStatus::Completed);
			core.perform(Command::ResumeBill {
				bill_id: "bill-1".to_owned(),
			})
			.unwrap();
			assert_eq!(bills(&core)[0].state, BillState::Active);
		}

		#[test]
		fn restoring_a_snapshot_from_before_the_run_lets_the_service_post_again_today() {
			let (scratch, core) = imported("bill-restore");
			core.call(|session| {
				session.wait_for_open_check();
				Ok(())
			})
			.unwrap();
			let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
			add_landlord(&core);
			core.perform(Command::CreateBill {
				bill_id: Some("bill-1".to_owned()),
				bill: rent(
					&checking,
					BillAmount::Exact { amount: -150_000 },
					monthly(TODAY),
					true,
				),
			})
			.unwrap();
			core.call(|session| session.snapshot(SnapshotReason::BulkEdit))
				.unwrap();
			let before_run = core
				.snapshots()
				.unwrap()
				.into_iter()
				.find(|snapshot| snapshot.reason == crate::SnapshotKind::BulkEdit)
				.unwrap();
			let posted_rent = |core: &Core<crate::session::NativeStore>| {
				data(core)
					.transactions
					.values()
					.filter(|t| {
						!t.tombstone && t.schedule.as_ref().map(|s| s.as_str()) == Some("bill-1")
					})
					.count()
			};
			let metadata = Path::new(&scratch.budget()).join("metadata.json");

			core.maintain(TODAY).unwrap();
			assert_eq!(posted_rent(&core), 1);
			assert_eq!(last_run(&metadata).as_deref(), Some(TODAY));

			core.restore_snapshot(&before_run.id).unwrap();
			assert_eq!(posted_rent(&core), 0, "the snapshot predates the post");
			assert_eq!(last_run(&metadata), None);
			core.maintain(TODAY).unwrap();
			assert_eq!(posted_rent(&core), 1, "posted again today, not tomorrow");
			assert_eq!(last_run(&metadata).as_deref(), Some(TODAY));
		}

		#[test]
		fn post_now_writes_the_transaction_actual_posts() {
			// R-BILL-3: "Post transaction" and "Post transaction today", against
			// schedule/post-transaction on the same base.
			let confirm = |account: &str| {
				rent(
					account,
					BillAmount::About { amount: -150_000 },
					monthly("2026-11-20"),
					false,
				)
			};
			let (scratch, base, _) = bill_base("bill-post", Some(&confirm));
			let core = imported_from(&scratch, &base, "veritas");
			core.goals(TODAY).unwrap();
			for dated_today in [false, true] {
				let occurrence = data(&core).schedules[&veritas_domain::ScheduleId::new("bill-1")]
					.next_date
					.unwrap()
					.to_string();
				core.perform(Command::PostBillNow {
					bill_id: "bill-1".to_owned(),
					occurrence,
					dated_today,
					showed: None,
				})
				.unwrap();
			}
			let ours_zip = export(&core, &scratch, "ours.zip");
			let theirs_zip = scratch.0.join("theirs.zip");
			let ops = json!([
				{"op": "postSchedule", "id": "bill-1", "today": false},
				{"op": "postSchedule", "id": "bill-1", "today": true},
			]);
			if !actual_apply(&base, ops, &theirs_zip, TODAY) {
				return;
			}
			let ours = actual_reads(&ours_zip, TODAY).unwrap();
			let theirs = actual_reads(&theirs_zip, TODAY).unwrap();
			let rows = |dump: &Value| {
				let mut rows: Vec<Value> = posted_for(dump, "bill-1")
					.iter()
					.map(|row| without(row, &["id", "sort_order"]))
					.collect();
				rows.sort_by_key(|row| row["date"].as_i64());
				rows
			};
			assert_eq!(rows(&ours).len(), 2);
			assert_eq!(rows(&ours), rows(&theirs));
			assert_eq!(
				ours["computed"]["schedules"]["bill-1"],
				theirs["computed"]["schedules"]["bill-1"]
			);
		}

		#[test]
		fn bills_actual_would_misread_are_refused_and_income_is_a_bill_too() {
			// R-BILL-4, R-BILL-5.
			let (_scratch, core) = imported("bill-checks");
			let checking = new_account(&core, "Everyday", crate::NewAccountKind::Checking, 0);
			add_landlord(&core);
			core.goals(TODAY).unwrap();
			let refused = |bill: BillDraft| match core.perform(Command::CreateBill {
				bill_id: None,
				bill,
			}) {
				Err(FfiError::Invalid { message }) => message,
				other => panic!("{other:?}"),
			};
			let mut ended = rent(
				&checking,
				BillAmount::Exact { amount: -100 },
				monthly("2026-11-20"),
				false,
			);
			if let BillDate::Repeat { repeat } = &mut ended.date {
				repeat.end = BillRepeatEnd::OnDate {
					date: "2026-11-01".to_owned(),
				};
			}
			assert!(refused(ended).contains("never comes due"));
			let range = rent(
				&checking,
				BillAmount::Between {
					low: -100,
					high: -100,
				},
				monthly("2026-11-20"),
				false,
			);
			assert_eq!(refused(range), "A range needs two different amounts.");
			let mut weekly = rent(
				&checking,
				BillAmount::Exact { amount: -100 },
				monthly("2026-11-20"),
				false,
			);
			if let BillDate::Repeat { repeat } = &mut weekly.date {
				repeat.frequency = BillFrequency::Weekly;
				repeat.patterns = vec![crate::BillRepeatPattern::Day { day: 3 }];
			}
			assert_eq!(
				refused(weekly),
				"Only monthly bills can repeat on chosen days."
			);

			let mut paycheck = rent(
				&checking,
				BillAmount::Exact { amount: 250_000 },
				BillDate::Once {
					date: "2026-11-30".to_owned(),
				},
				false,
			);
			paycheck.name = Some("Paycheck".to_owned());
			core.perform(Command::CreateBill {
				bill_id: Some("pay".to_owned()),
				bill: paycheck.clone(),
			})
			.unwrap();
			assert!(matches!(
				core.perform(Command::CreateBill {
					bill_id: None,
					bill: paycheck,
				}),
				Err(FfiError::Invalid { .. })
			));
			let detail = core
				.call(|session| {
					crate::bills::bill_detail(
						session.data()?,
						"pay",
						crate::budget::civil_date(TODAY)?,
					)
				})
				.unwrap();
			assert!(detail.bill.is_income);
			assert_eq!(detail.next_dates, ["2026-11-30"]);
			assert!(matches!(
				core.perform(Command::SkipBill {
					bill_id: "pay".to_owned(),
					occurrence: None
				}),
				Err(FfiError::Invalid { .. })
			));
			core.perform(Command::PayBill {
				payment: crate::BillPayment {
					bill_id: "pay".to_owned(),
					occurrence: "2026-11-30".to_owned(),
					amount: 251_000,
					date: "2026-11-29".to_owned(),
					showed: None,
					rest: crate::BillRest::ThatsAll,
					lines: None,
					sides: Vec::new(),
					budget_principal: false,
				},
			})
			.unwrap();
			let paid = data(&core);
			let row = paid
				.transactions
				.values()
				.find(|t| t.schedule.as_ref().map(|s| s.as_str()) == Some("pay"))
				.unwrap();
			assert_eq!(
				(row.amount.minor(), row.date.to_string().as_str()),
				(251_000, "2026-11-29")
			);
			// Paid before its date, so the one-time bill completes at once, as
			// Actual 26.12's Post transaction does (Ryan's ruling on #160).
			let pay = &paid.schedules[&veritas_domain::ScheduleId::new("pay")];
			assert!(pay.completed);
			assert_eq!(
				crate::bills::bill_detail(&paid, "pay", crate::budget::civil_date(TODAY).unwrap())
					.unwrap()
					.bill
					.status,
				BillStatus::Completed
			);
		}
	}
}
