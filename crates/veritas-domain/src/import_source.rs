//! Where an imported row came from (D86 section 3), so the next import of an
//! overlapping file skips what is already here.

use crate::{AccountId, TransactionId};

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
}

/// `veritas_import_source` as a row a command may also delete: `None` is no row.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ImportSourceRow {
	pub transaction: TransactionId,
	pub value: Option<ImportSource>,
}
