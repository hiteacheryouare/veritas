//! Where an imported row came from (D86 section 3), so the next import of an
//! overlapping file skips what is already here.

use crate::{AccountId, BudgetData, TransactionId};

/// One `veritas_import_source` row. `external_id` is the bank's own id (an OFX
/// `FITID`); `fingerprint` is kept for rows from sources without ids.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportSource {
	pub provider: String,
	pub account: AccountId,
	pub external_id: Option<String>,
	pub fingerprint: Option<String>,
	pub batch: String,
}

impl ImportSource {
	pub const OFX: &str = "ofx";
	/// A row whose bank id came with an Actual file (`transactions.financial_id`).
	pub const ACTUAL: &str = "actual";

	/// What to store once `file`'s row is linked to this one's, or `None` to
	/// leave this as it is (IMP-6.5). A record has room for one id and one
	/// fingerprint, so when only one side has an id it takes the other's
	/// fingerprint, and both files are still recognized.
	#[must_use]
	pub fn linked_to(&self, file: ImportSource) -> Option<ImportSource> {
		// Another account's record keeps that account's file from adding back a
		// row the person moved.
		if self.account != file.account {
			return None;
		}
		if self.provider == Self::ACTUAL {
			// Only an OFX file's id can take over from the bank id Actual has (IMP-6.9).
			return (file.provider == Self::OFX).then_some(file);
		}
		Some(match (&self.external_id, &file.external_id) {
			(Some(id), None) => ImportSource {
				provider: self.provider.clone(),
				external_id: Some(id.clone()),
				..file
			},
			(None, Some(_)) => ImportSource {
				fingerprint: self.fingerprint.clone().or(file.fingerprint),
				..file
			},
			_ => file,
		})
	}
}

impl BudgetData {
	/// The file a row came from. A bank id Actual had isn't one (IMP-6.9).
	pub fn imported_from(&self, row: &TransactionId) -> Option<&ImportSource> {
		self.import_sources
			.get(row)
			.filter(|source| source.provider != ImportSource::ACTUAL)
	}
}

/// `veritas_import_source` as a row a command may also delete: `None` is no row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportSourceRow {
	pub transaction: TransactionId,
	pub value: Option<ImportSource>,
}
