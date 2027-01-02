//! The native working copy as a session backend (D85 section 1), and the
//! calls the shell's document flow makes on it: write a document for the
//! shell to swap into place, adopt a save that landed, load a document into
//! a new working copy. File coordination, bookmarks and the swap itself stay
//! in the shell.

use std::collections::{BTreeMap, BTreeSet};
use std::path::Path;

use veritas_actual::{
	Access as StoreAccess, ActualAdditions, AuditReport, DocumentExport, DocumentImport,
	ExportOutcome, LoadReport, Loaded,
};
use veritas_domain::{
	BudgetData, CardField, CardId, CardVault, Change, CivilDate, CoreError, NewBudget,
	ReadOnlyReason, SealedField, SecretChange, Store as _, StoreTransaction as _,
};
use veritas_store::{Checked, DocumentHeader, OriginFile, WorkingCopy};

use crate::CancelToken;
use crate::from_actual::{FromActual, apply_actual_edits};
use crate::fsio::{budget_error, io_error};
use crate::session::{Backend, DB_FILE, METADATA_FILE, Session, SessionOptions, build_aside};
use crate::snapshot::{SNAPSHOTS_DIR, SnapshotReason, take_snapshot};
use crate::wallet::card_row_edits;

/// The self-check found the export and the budget different.
pub(crate) const EXPORT_MISMATCH: &str = "The export didn't match the budget, so we didn't save the file. Budget › Check Budget for Problems… may find the cause.";

impl Backend for WorkingCopy {
	fn open(db: &Path, access: StoreAccess) -> Result<Self, CoreError> {
		match access {
			StoreAccess::ReadWrite => WorkingCopy::open(db),
			StoreAccess::ReadOnly(reason) => WorkingCopy::open_read_only(db, reason),
		}
	}

	fn needs_migration(db: &Path) -> Result<bool, CoreError> {
		WorkingCopy::needs_migration(db)
	}

	fn read_only_reason(&self) -> Result<Option<ReadOnlyReason>, CoreError> {
		Ok(match self.access() {
			StoreAccess::ReadOnly(ReadOnlyReason::NewerVeritasSchema) => {
				Some(ReadOnlyReason::NewerVeritasSchema)
			}
			_ => None,
		})
	}

	fn quick_problems(&self) -> Result<Vec<String>, CoreError> {
		self.quick_check()
	}

	fn verify(db: &Path) -> Result<AuditReport, CoreError> {
		let copy = WorkingCopy::open_read_only(db, ReadOnlyReason::OpenElsewhere)?;
		let problems = match copy.integrity_check() {
			Err(CoreError::Storage(reason)) => vec![reason],
			checked => checked?,
		};
		if !problems.is_empty() {
			return Ok(AuditReport::from_integrity(problems));
		}
		Ok(veritas_actual::audit(&Loaded {
			data: copy.load()?,
			report: LoadReport {
				valuation_table: true,
				..LoadReport::default()
			},
		}))
	}

	fn adopt(&mut self) -> Result<(), CoreError> {
		match self.access() {
			StoreAccess::ReadWrite => Ok(()),
			StoreAccess::ReadOnly(reason) => Err(CoreError::ReadOnly(reason)),
		}
	}

	fn load(&self) -> Result<Loaded, CoreError> {
		Ok(Loaded {
			data: WorkingCopy::load(self)?,
			report: LoadReport::default(),
		})
	}

	/// Export by replay with its self-check (D85 section 3). It reads the
	/// working copy itself, so it doesn't need the snapshot. The origin's
	/// metadata goes into the zip, under the name the budget has now.
	fn export_actual_zip(
		&self,
		_snapshot: Option<&Path>,
		metadata: &Path,
		to: &Path,
		choices: &ActualExportChoices,
		today: CivilDate,
		cancel: &CancelToken,
	) -> Result<ExportOutcome, CoreError> {
		let name = metadata
			.parent()
			.map(crate::session::budget_name)
			.transpose()?
			.flatten();
		let additions = additions(&WorkingCopy::load(self)?, choices, name, today);
		match veritas_actual::export_document_to_actual_zip_until(self, to, &additions, cancel)? {
			DocumentExport::Exported(report) => Ok(ExportOutcome::Exported(report)),
			DocumentExport::Refused(report) => Ok(ExportOutcome::Refused(report)),
			DocumentExport::Mismatch { .. } => Err(CoreError::Invalid(EXPORT_MISMATCH.to_owned())),
		}
	}

	fn create(dir: &Path, budget: &NewBudget, today: CivilDate) -> Result<(), CoreError> {
		let (copy, _) = veritas_actual::create_budget_document(&dir.join(DB_FILE), budget, today)?;
		write_metadata(&copy, dir, None)
	}

	fn import_actual_zip(
		zip: &Path,
		dir: &Path,
		today: CivilDate,
		cancel: &CancelToken,
	) -> Result<FromActual, CoreError> {
		std::fs::create_dir(dir).map_err(budget_error("import"))?;
		match veritas_actual::import_actual_zip_as_document_until(
			zip,
			&dir.join(DB_FILE),
			today,
			cancel,
		)? {
			DocumentImport::Imported(mut imported) => {
				let (rows, edits) = apply_actual_edits(&imported.data, &imported.marks, today)?;
				if !rows.is_empty() {
					let mut tx = imported.working_copy.begin()?;
					for row in rows {
						let change = Change::put(&imported.data, row);
						tx.apply(&change)?;
						change.apply(&mut imported.data);
					}
					tx.commit()?;
				}
				write_metadata(&imported.working_copy, dir, None)?;
				// Advice about a budget that is already written.
				let card_rows = card_row_edits(&imported.data, &imported.dropped_set_asides, today)
					.unwrap_or_default();
				Ok(FromActual { edits, card_rows })
			}
			DocumentImport::Refused(report) => Err(CoreError::AuditFailed {
				violations: report.violations.len(),
			}),
		}
	}

	fn actual_origin(&self) -> Result<Option<Vec<u8>>, CoreError> {
		veritas_actual::origin_zip(self)
	}

	fn declined_note_lines(&self) -> Result<BTreeSet<String>, CoreError> {
		veritas_actual::declined_note_lines(self)
	}

	/// A writer connection replays what a killed writer left in the WAL.
	fn recover_after_crash(db: &Path) -> Result<(), CoreError> {
		WorkingCopy::open(db).map(drop)
	}

	fn document_header(&self) -> Result<Option<DocumentHeader>, CoreError> {
		self.header().map(Some)
	}

	fn keep_document_row(&mut self, kept: &DocumentHeader) -> Result<(), CoreError> {
		WorkingCopy::keep_document_row(self, kept)
	}

	fn write_document_copy(
		&self,
		dest: &Path,
		device: &str,
	) -> Result<Option<DocumentHeader>, CoreError> {
		veritas_store::write_document(self, dest, device).map(Some)
	}

	fn card_vault(&self) -> Result<Option<CardVault>, CoreError> {
		WorkingCopy::card_vault(self)
	}

	fn card_secret(
		&self,
		card: &CardId,
		field: CardField,
	) -> Result<Option<SealedField>, CoreError> {
		WorkingCopy::card_secret(self, card, field)
	}

	fn saved_card_fields(&self) -> Result<BTreeSet<(CardId, CardField)>, CoreError> {
		WorkingCopy::saved_card_fields(self)
	}

	fn replace_card_vault(
		&mut self,
		expected: Option<&CardVault>,
		new: &CardVault,
		resealed: &[SecretChange],
	) -> Result<(), CoreError> {
		WorkingCopy::replace_card_vault(self, expected, new, resealed)
	}

	fn erase_card_vault(&mut self) -> Result<(), CoreError> {
		WorkingCopy::erase_card_vault(self)
	}

	fn empty_log(&self) -> Result<bool, CoreError> {
		WorkingCopy::empty_log(self)
	}
}

/// What the person chose for one Actual export, and how this app writes
/// dates, for a budget Actual has no date settings for.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct ActualExportChoices {
	/// Add the `Veritas:` note lines. Off for a backup, which nobody reviews.
	pub note_lines: bool,
	pub date_format: Option<String>,
	pub first_day_of_week: Option<String>,
}

pub(crate) fn additions(
	data: &BudgetData,
	choices: &ActualExportChoices,
	budget_name: Option<String>,
	today: CivilDate,
) -> ActualAdditions {
	ActualAdditions {
		note_lines: if choices.note_lines {
			veritas_providers::note_lines(data, today)
		} else {
			BTreeMap::new()
		},
		schedule_names: veritas_providers::schedule_names(data).filled,
		budget_name,
		date_format: choices.date_format.clone(),
		first_day_of_week: choices.first_day_of_week.clone(),
		loan_rates_bps: veritas_providers::loan_rates_in_bps(data, today),
	}
}

/// The binding folder's metadata.json: the origin's, which holds Actual's
/// budget id and name, renamed to `name` when given. The schedule service's
/// `lastScheduleRun` is kept here, on this Mac.
fn write_metadata(copy: &WorkingCopy, dir: &Path, name: Option<&str>) -> Result<(), CoreError> {
	let metadata = copy
		.origin(OriginFile::Metadata)?
		.ok_or_else(|| CoreError::Internal("the budget has no Actual metadata.json".to_owned()))?;
	let path = dir.join(METADATA_FILE);
	std::fs::write(&path, metadata).map_err(io_error("save", &path))?;
	if let Some(name) = name {
		veritas_actual::set_budget_name(&path, name)?;
	}
	Ok(())
}

/// What checking a file before adopting it found (D85 section 4).
pub enum DocumentCheck {
	Valid(DocumentHeader),
	Refused(veritas_store::Refusal),
}

/// The `document` row of the file at `path`, opened `mode=ro&immutable=1`
/// so SQLite creates nothing beside it, for the check every save makes first
/// and for deciding what an opened file is.
pub fn read_document_header(path: &Path) -> Result<DocumentCheck, CoreError> {
	Ok(match veritas_store::read_document_header(path)? {
		Checked::Valid(header) => DocumentCheck::Valid(header),
		Checked::Refused(refusal) => DocumentCheck::Refused(refusal),
	})
}

/// The live transactions in the `.veritas` file at `path`, a split counted
/// once, for the conflict cards. The file is opened `mode=ro&immutable=1` and
/// gets the header check only; a refused file is `Invalid`.
pub fn document_transaction_count(path: &Path) -> Result<u64, CoreError> {
	match veritas_store::document_transaction_count(path)? {
		Checked::Valid(count) => Ok(count),
		Checked::Refused(refusal) => Err(CoreError::Invalid(refusal.to_string())),
	}
}

/// Writes the document at `from` to `to`, which must not exist, as a
/// separate budget: a new budget id and generation, and a lineage that
/// starts there and continues with `from`'s. `from` gets `load_document`'s
/// checks and is only read; a refused file is `Invalid` and leaves nothing
/// at `to`.
pub fn set_aside_document(
	from: &Path,
	to: &Path,
	device: &str,
) -> Result<DocumentHeader, CoreError> {
	match veritas_store::set_aside_document(from, to, device)? {
		Checked::Valid(header) => Ok(header),
		Checked::Refused(refusal) => Err(CoreError::Invalid(refusal.to_string())),
	}
}

impl Session<WorkingCopy> {
	/// Checks the document at `document` (header bytes, integrity, foreign
	/// keys, the `document` row) and loads it into a new working copy in
	/// `dir`, which must not exist, named `name`, then opens it. A file that
	/// fails is refused with `Invalid` and the reason, and nothing is left
	/// at `dir`. The document is only read. One from a newer Veritas opens
	/// read-only.
	pub fn load_document_until(
		document: &Path,
		dir: &Path,
		name: &str,
		options: SessionOptions,
		cancel: &CancelToken,
	) -> Result<Self, CoreError> {
		build_aside(dir, "loading", cancel, |inner| {
			std::fs::create_dir(inner).map_err(budget_error("open"))?;
			match veritas_store::load_document(document, &inner.join(DB_FILE))? {
				Checked::Valid(loaded) => {
					if options.forced_read_only.is_none() && WorkingCopy::needs_migration(document)?
					{
						take_snapshot(
							document,
							&inner.join(SNAPSHOTS_DIR),
							SnapshotReason::VersionChange,
							(options.clock)(),
						)?;
					}
					write_metadata(&loaded.working_copy, inner, Some(name))
				}
				Checked::Refused(refusal) => Err(CoreError::Invalid(refusal.to_string())),
			}
		})?;
		Session::open(dir, options)
	}

	/// The working copy's `document` row: the budget id, and the generation
	/// and lineage it last saved or loaded.
	pub fn document_header(&self) -> Result<DocumentHeader, CoreError> {
		self.backend()?.header()
	}

	/// The live transactions in the working copy, a split counted once.
	pub fn transaction_count(&self) -> Result<u64, CoreError> {
		self.backend()?.transaction_count()
	}

	/// Writes the committed budget as a complete document at `dest`, which
	/// must not exist, under a new generation. Nothing in the working copy
	/// changes until the shell has swapped `dest` into place and calls
	/// `record_saved`. Only the window holding the writer lock writes, but
	/// a budget it opened read-only, such as a tracking budget, still writes:
	/// its new file has to exist (D85 section 1).
	pub fn write_document(&self, dest: &Path, device: &str) -> Result<DocumentHeader, CoreError> {
		self.ensure_holds_lock()?;
		veritas_store::write_document(self.backend()?, dest, device)
	}

	/// Adopts a save that landed on disk: its generation and lineage become
	/// the ones the next save starts from. Refuses a header that doesn't
	/// descend from this working copy's.
	pub fn record_saved(&mut self, saved: &DocumentHeader) -> Result<(), CoreError> {
		self.ensure_writer()?;
		self.backend_mut()?.record_saved(saved)
	}

	/// Gives the working copy a budget id of its own, for a copy made
	/// outside Veritas that becomes a separate budget. The next save writes
	/// it to the file.
	pub fn mint_budget_id(&mut self) -> Result<String, CoreError> {
		self.ensure_writer()?;
		self.backend_mut()?.mint_budget_id()
	}

	/// The name the budget goes by, kept in the binding folder's
	/// metadata.json: the document's file name.
	pub fn set_budget_name(&mut self, name: &str) -> Result<(), CoreError> {
		veritas_actual::set_budget_name(&self.dir().join(METADATA_FILE), name)
	}
}
