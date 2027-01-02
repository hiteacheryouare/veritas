//! The Actual adapter (D85): the Actual-schema SQLite reader and writer, the veritas_* extension tables, the invariant audit, zip import and export, the migration manifest guard and the canonical dump. The only crate that knows Actual's physical table and column names.

mod archive;
mod audit;
mod canonical;
mod cards;
mod carry;
mod cells;
mod connection;
mod create;
mod export;
mod import;
mod load;
mod manifest;
mod metadata;
mod native;
mod new_budget;
pub mod replay;
mod schema;
mod scratch;
mod starter;
mod store_trait;
mod valuations;
mod write;

pub use audit::{AuditReport, Check, Violation, audit};
pub use canonical::{
	DUMP_FORMAT, DUMP_VERSION, VOLATILE_METADATA_KEYS, canonical_dump,
	canonical_dump_of_actual_tables, canonical_dump_to_vec,
};
pub use carry::{ActualAdditions, ExportMarks, GoalMark};
pub use connection::{
	Store, audit_connection, export_copy, integrity_check, migration_ids, open_read_only,
	recover_after_crash,
};
pub use create::{
	TEMPLATE_DB, paycheck_accounts, plan_default_dashboard, plan_new_account,
	plan_starter_categories,
};
pub use export::{ExportOutcome, export_actual_zip, export_actual_zip_from_snapshot, origin_zip};
pub use import::{ImportOutcome, ImportedBudget, import_actual_zip, open_budget};
pub use load::{LoadReport, Loaded, SkippedRow, load};
pub use manifest::Manifest;
pub use metadata::{last_schedule_run, set_budget_name, set_last_schedule_run};
pub use native::{
	DocumentExport, DocumentImport, ImportedDocument, create_budget_document, declined_note_lines,
	export_document_to_actual_zip, export_document_to_actual_zip_until,
	export_document_to_actual_zip_with, import_actual_zip_as_document,
	import_actual_zip_as_document_until,
};
pub use new_budget::create_budget;
pub use schema::VERITAS_SCHEMA_VERSION;
pub use starter::{StarterCategory, StarterGroup, veritas_starter_set};
pub use valuations::recognize_valuations;
pub use veritas_store::{Access, new_id};
pub use write::Writer;
