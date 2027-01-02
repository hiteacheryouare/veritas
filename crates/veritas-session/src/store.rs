use std::path::Path;

use veritas_actual::{Access, AuditReport, ExportOutcome, ImportOutcome, Loaded, Manifest, Store};
use veritas_domain::{CivilDate, CoreError, ReadOnlyReason};

use veritas_domain::NewBudget;

use crate::CancelToken;
use crate::from_actual::FromActual;
use crate::native::ActualExportChoices;
use crate::session::Backend;

/// veritas-actual's working copy is the real backend. Its writes come from
/// veritas-actual's own `veritas_domain::Store` impl.
impl Backend for Store {
	fn open(db: &Path, access: Access) -> Result<Self, CoreError> {
		Store::open(db, access)
	}

	fn read_only_reason(&self) -> Result<Option<ReadOnlyReason>, CoreError> {
		Ok(
			match Manifest::supported()?.check(&Store::migration_ids(self)?)? {
				Access::ReadWrite => None,
				Access::ReadOnly(reason) => Some(reason),
			},
		)
	}

	fn quick_problems(&self) -> Result<Vec<String>, CoreError> {
		let verdict = self.pragma_text("quick_check")?;
		Ok(if verdict == "ok" {
			Vec::new()
		} else {
			vec![verdict]
		})
	}

	fn verify(db: &Path) -> Result<AuditReport, CoreError> {
		let (_, report) = veritas_actual::audit_connection(&veritas_actual::open_read_only(db)?)?;
		Ok(report)
	}

	fn adopt(&mut self) -> Result<(), CoreError> {
		Store::adopt(self)
	}

	/// An Actual file opened directly reads as Actual reads it: its value
	/// updates are ordinary rows, and its `veritas_asset_valuation` rows are
	/// left out so they aren't derived a second time. Valuations live in a
	/// Veritas document.
	fn load(&self) -> Result<Loaded, CoreError> {
		let mut loaded = Store::load(self)?;
		loaded.data.asset_valuations.clear();
		Ok(loaded)
	}

	fn export_actual_zip(
		&self,
		snapshot: Option<&Path>,
		metadata: &Path,
		to: &Path,
		_choices: &ActualExportChoices,
		_today: CivilDate,
		_cancel: &CancelToken,
	) -> Result<ExportOutcome, CoreError> {
		match snapshot {
			Some(snapshot) => {
				veritas_actual::export_actual_zip_from_snapshot(self, snapshot, metadata, to)
			}
			None => veritas_actual::export_actual_zip(self, metadata, to),
		}
	}

	fn create(dir: &Path, budget: &NewBudget, today: CivilDate) -> Result<(), CoreError> {
		veritas_actual::create_budget(dir, budget, today).map(|_| ())
	}

	fn import_actual_zip(
		zip: &Path,
		dir: &Path,
		_today: CivilDate,
		_cancel: &CancelToken,
	) -> Result<FromActual, CoreError> {
		match veritas_actual::import_actual_zip(zip, dir)? {
			ImportOutcome::Imported(_) => Ok(FromActual::default()),
			ImportOutcome::Refused(report) => Err(CoreError::AuditFailed {
				violations: report.violations.len(),
			}),
		}
	}

	fn recover_after_crash(db: &Path) -> Result<(), CoreError> {
		veritas_actual::recover_after_crash(db)
	}
}
