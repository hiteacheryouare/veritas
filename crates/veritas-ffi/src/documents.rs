//! v58, D85 Phase B part 2a (v60 adds the conflict calls): the calls the shell's document flow makes. The
//! core writes a whole document to a temp path; the shell swaps it into
//! place inside a coordinated write, then tells the core the save landed.

use std::path::Path;
use std::sync::Arc;

use chrono::{DateTime, NaiveDateTime, Utc};
use veritas_domain::{CoreError, ReadOnlyReason};
use veritas_session::native::DocumentCheck as CoreCheck;
use veritas_session::{CancelToken, Session as CoreSession, SessionOptions};

use crate::blocking::{CancelToken as CancelHandle, run};
use crate::records::utc;
use crate::session::{Core, NativeStore, Session};
use crate::{FfiError, guard};

/// A document's `document` row (docs/native-format.md).
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct DocumentHeader {
	pub budget_id: String,
	/// A UUIDv4 minted by every save, never counted.
	pub generation: String,
	/// The last 1,024 generations the file carried, newest first, `generation`
	/// first.
	pub lineage: Vec<String>,
	/// The device that last saved it.
	pub saved_by: Option<String>,
	/// When, as a UTC moment.
	pub saved_at: Option<String>,
	/// The highest native schema version in the file.
	pub schema_version: i64,
}

impl From<veritas_store::DocumentHeader> for DocumentHeader {
	fn from(header: veritas_store::DocumentHeader) -> Self {
		DocumentHeader {
			budget_id: header.budget_id,
			generation: header.generation,
			lineage: header.lineage,
			saved_by: header.saved_by,
			saved_at: header
				.saved_at
				.and_then(DateTime::<Utc>::from_timestamp_millis)
				.map(utc),
			schema_version: header.schema_version,
		}
	}
}

impl TryFrom<DocumentHeader> for veritas_store::DocumentHeader {
	type Error = CoreError;

	fn try_from(header: DocumentHeader) -> Result<Self, CoreError> {
		let saved_at = match header.saved_at {
			Some(text) => Some(
				NaiveDateTime::parse_from_str(&text, "%Y-%m-%dT%H:%M:%SZ")
					.map_err(|_| CoreError::Invalid(format!("{text} isn't a UTC moment")))?
					.and_utc()
					.timestamp_millis(),
			),
			None => None,
		};
		Ok(veritas_store::DocumentHeader {
			budget_id: header.budget_id,
			generation: header.generation,
			lineage: header.lineage,
			saved_by: header.saved_by,
			saved_at,
			schema_version: header.schema_version,
		})
	}
}

/// What checking a file before adopting it found.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum DocumentCheck {
	Valid {
		header: DocumentHeader,
	},
	/// The file isn't adopted, for `reason`, a clause such as "it's a
	/// database, but not one Veritas made". `may_be_downloading` is set for
	/// an empty or cut-short file, as a placeholder or a download in
	/// progress is.
	Refused {
		reason: String,
		may_be_downloading: bool,
	},
}

/// The `document` row of the `.veritas` file at `path`, opened
/// `mode=ro&immutable=1` so SQLite creates nothing beside it. Reads the
/// header bytes and the row, not every page: `Session.loadDocument` runs
/// the integrity check.
#[uniffi::export]
pub fn read_document_header(path: String) -> Result<DocumentCheck, FfiError> {
	guard(|| {
		Ok(
			match veritas_session::native::read_document_header(Path::new(&path))? {
				CoreCheck::Valid(header) => DocumentCheck::Valid {
					header: header.into(),
				},
				CoreCheck::Refused(refusal) => DocumentCheck::Refused {
					reason: refusal.to_string(),
					may_be_downloading: refusal.may_be_downloading(),
				},
			},
		)
	})
}

/// v60. The live transactions in the `.veritas` file at `path`, a split
/// counted once, for the conflict cards. Opened `mode=ro&immutable=1` with
/// the header check only. A file that fails it is `Invalid` with the reason.
#[uniffi::export]
pub fn document_transaction_count(path: String) -> Result<u64, FfiError> {
	guard(|| veritas_session::native::document_transaction_count(Path::new(&path)))
}

/// v60. Writes the `.veritas` file at `from` to `to`, which must not exist,
/// as a separate budget: a new budget id and generation, a lineage that
/// starts with the new generation and continues with `from`'s, `device` as
/// `savedBy`. `from` gets `Session.loadDocument`'s checks and is only read;
/// a file that fails them is `Invalid` with the reason, and nothing is left
/// at `to`.
#[uniffi::export]
pub fn set_aside_document(
	from: String,
	to: String,
	device: String,
) -> Result<DocumentHeader, FfiError> {
	guard(|| {
		veritas_session::native::set_aside_document(Path::new(&from), Path::new(&to), &device)
			.map(Into::into)
	})
}

impl Core<NativeStore> {
	pub(crate) fn load_document(
		path: &str,
		into_directory: &str,
		name: &str,
		cancel: &CancelToken,
	) -> Result<Self, FfiError> {
		guard(|| {
			CoreSession::load_document_until(
				Path::new(path),
				Path::new(into_directory),
				name,
				SessionOptions::default(),
				cancel,
			)
		})
		.map(Core::new)
	}

	pub(crate) fn load_document_read_only(
		path: &str,
		into_directory: &str,
		name: &str,
		cancel: &CancelToken,
	) -> Result<Self, FfiError> {
		guard(|| {
			CoreSession::load_document_until(
				Path::new(path),
				Path::new(into_directory),
				name,
				SessionOptions {
					forced_read_only: Some(ReadOnlyReason::OpenOnAnotherMac),
					..SessionOptions::default()
				},
				cancel,
			)
		})
		.map(Core::new)
	}

	pub(crate) fn transaction_count(&self) -> Result<u64, FfiError> {
		self.call(|session| session.transaction_count())
	}

	pub(crate) fn document_header(&self) -> Result<DocumentHeader, FfiError> {
		self.call(|session| session.document_header().map(Into::into))
	}

	pub(crate) fn write_document(
		&self,
		to: &str,
		device: &str,
	) -> Result<DocumentHeader, FfiError> {
		self.call(|session| {
			session
				.write_document(Path::new(to), device)
				.map(Into::into)
		})
	}

	pub(crate) fn record_saved(&self, header: DocumentHeader) -> Result<(), FfiError> {
		self.call(|session| session.record_saved(&header.try_into()?))
	}

	pub(crate) fn mint_budget_id(&self) -> Result<String, FfiError> {
		self.call(CoreSession::mint_budget_id)
	}

	pub(crate) fn set_budget_name(&self, name: &str) -> Result<(), FfiError> {
		self.call(|session| session.set_budget_name(name))
	}
}

#[uniffi::export]
impl Session {
	/// v58. Checks the `.veritas` file at `path` and loads it into a new
	/// working copy in `into_directory`, which must not exist yet, named
	/// `name`, then opens it. A file that fails the header, integrity or
	/// `document` row check is `Invalid` with the reason, and nothing is
	/// left behind. The file is only read. One from a newer Veritas opens
	/// read-only, `state().readOnly` `newerVeritasSchema`.
	#[uniffi::constructor]
	pub async fn load_document(
		path: String,
		into_directory: String,
		name: String,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::load_document(&path, &into_directory, &name, cancel)
		})
		.await
		.map(Session::wrap)
	}

	/// v60. `loadDocument` for a version the person chose to look at while it
	/// is open on another Mac: the same checks and load, but the session is
	/// read-only from the start, `state().readOnly` `openOnAnotherMac`. Every
	/// command and `writeDocument` is refused with `ReadOnly(openOnAnotherMac)`,
	/// no open snapshot is taken and no writer lock is held. A reason the
	/// file already has (newer Veritas, failed audit, tracking budget) wins.
	#[uniffi::constructor]
	pub async fn load_document_read_only(
		path: String,
		into_directory: String,
		name: String,
		cancel: Arc<CancelHandle>,
	) -> Result<Arc<Session>, FfiError> {
		run(&cancel, move |cancel| {
			Core::load_document_read_only(&path, &into_directory, &name, cancel)
		})
		.await
		.map(Session::wrap)
	}

	/// v60. The live transactions in the working copy, a split counted once:
	/// the same count `documentTransactionCount` gives for a file.
	pub fn transaction_count(&self) -> Result<u64, FfiError> {
		self.core.transaction_count()
	}

	/// v58. The working copy's `document` row: the budget id and the
	/// generation and lineage it last saved or loaded.
	pub fn document_header(&self) -> Result<DocumentHeader, FfiError> {
		self.core.document_header()
	}

	/// v58. Writes the committed budget as a complete document at `to`, which
	/// must not exist (a file in the document's replacement directory),
	/// under a new generation, with `device` as `savedBy`. Nothing in the
	/// working copy changes: once the file is swapped into place, call
	/// `recordSaved` with the header this returns. A window without the
	/// writer lock is `ReadOnly`; a budget the lock holder opened read-only
	/// still writes, so an imported tracking budget gets its file.
	pub fn write_document(&self, to: String, device: String) -> Result<DocumentHeader, FfiError> {
		self.core.write_document(&to, &device)
	}

	/// v58. Adopts a save that landed: its generation and lineage become the
	/// ones the next save starts from. A header that doesn't descend from the
	/// working copy's, or names another budget, is `Invalid`.
	pub fn record_saved(&self, header: DocumentHeader) -> Result<(), FfiError> {
		self.core.record_saved(header)
	}

	/// v58. A new budget id for this working copy, for a copy that becomes a
	/// separate budget. The next save writes it to the file.
	pub fn mint_budget_id(&self) -> Result<String, FfiError> {
		self.core.mint_budget_id()
	}

	/// v58. The name `overview()` and backups use: the document's file name.
	pub fn set_budget_name(&self, name: String) -> Result<(), FfiError> {
		self.core.set_budget_name(&name)
	}
}
