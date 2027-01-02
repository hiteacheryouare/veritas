//! Actual as an adapter to the native store (D85 section 3): an Actual zip
//! imported into a native working copy, a native budget exported to an
//! Actual zip by replay with a self-check, and a new budget made natively.

use std::collections::BTreeSet;
use std::path::Path;

use rusqlite::Connection;
use veritas_domain::{
	BudgetData, CancelToken, CardMove, Change, CivilDate, CoreError, Delta, EntityRef, NewBudget,
	NextDateReset, budget_file_error, file_error,
};
use veritas_store::{Access, DateWriteKind, OriginFile, ScheduleDateWrite, WorkingCopy, new_id};

use crate::archive::BudgetArchive;
use crate::canonical::json;
use crate::carry::{self, ActualAdditions, ExportMarks};
use crate::connection::storage;
use crate::export::{export_metadata, partial_path, write_zip};
use crate::manifest::Manifest;
use crate::scratch::ScratchDir;
use crate::{AuditReport, LoadReport, Loaded, Store};

/// An Actual zip, now a native working copy under a new budget id.
pub struct ImportedDocument {
	pub working_copy: WorkingCopy,
	pub data: BudgetData,
	/// What the invariant audit found. Never damage: that refuses the import.
	pub audit: AuditReport,
	/// Rows the Actual reader couldn't represent. They stay in the origin,
	/// untouched, so an export writes them back.
	pub report: LoadReport,
	/// What the export recorded, to tell an edit made in Actual (EXP-6). The
	/// data here is as it was before any rule for those edits.
	pub marks: ExportMarks,
	/// The set-asides whose card row was deleted, split or moved off its card
	/// in Actual (EXP-6.4).
	pub dropped_set_asides: Vec<CardMove>,
}

pub enum DocumentImport {
	Imported(Box<ImportedDocument>),
	/// SQLite found the zip's database damaged. Nothing was kept.
	Refused(AuditReport),
}

/// Imports an Actual export into a new native working copy at
/// `working_copy`, which must not exist: the zip is unpacked under Actual's
/// own limits (R-IO-1), its files are stored as the origin, and what
/// today's reader reads from it, `veritas_*` tables included, is written
/// through the native store. Every import mints a new budget id, so the same
/// zip imported twice gives two budgets. A file from a newer Actual imports
/// read-write when every migration Veritas doesn't know is after Actual's
/// additive-only cutoff (D85 section 3). Value-update rows become the
/// valuations they came from, with the file's balances (VAL-11.3 to 11.6);
/// `today` is the date their eligibility is judged on. The zip is only read;
/// nothing is left at `working_copy` unless the import succeeds.
pub fn import_actual_zip_as_document(
	zip_path: &Path,
	working_copy: &Path,
	today: CivilDate,
) -> Result<DocumentImport, CoreError> {
	import_actual_zip_as_document_until(zip_path, working_copy, today, &CancelToken::default())
}

/// Each row counts three times: read, audited and written.
const IMPORT_PASSES: u64 = 3;

/// [`import_actual_zip_as_document`], saying on `cancel` how far it has got
/// and stopping when it's cancelled.
pub fn import_actual_zip_as_document_until(
	zip_path: &Path,
	working_copy: &Path,
	today: CivilDate,
	cancel: &CancelToken,
) -> Result<DocumentImport, CoreError> {
	let mut archive = BudgetArchive::open(zip_path)?;
	let metadata = archive.metadata_bytes()?;
	json::parse(&String::from_utf8_lossy(&metadata))
		.map_err(|reason| CoreError::NotAnActualBudget(reason.to_owned()))?;
	let scratch = ScratchDir::new("import")?;
	let db_path = scratch.path().join("db.sqlite");
	archive.extract_db(&db_path)?;
	cancel.check()?;

	let conn = crate::open_read_only(&db_path)?;
	// The file is a fresh copy in a private folder, so anything SQLite can't
	// read in it is damage it found, not a failure of this Mac.
	let problems = match crate::integrity_check(&conn) {
		Err(CoreError::Storage(reason)) => vec![reason],
		checked => checked?,
	};
	if !problems.is_empty() {
		return Ok(DocumentImport::Refused(AuditReport::from_integrity(
			problems,
		)));
	}
	match Manifest::supported()?.check(&crate::migration_ids(&conn)?)? {
		Access::ReadWrite
		| Access::ReadOnly(veritas_domain::ReadOnlyReason::NewerActualVersion) => {}
		Access::ReadOnly(reason) => return Err(CoreError::ReadOnly(reason)),
	}
	cancel.check()?;
	let mut loaded = crate::load(&conn)?;
	let rows = loaded.data.row_count();
	cancel.expect(rows * IMPORT_PASSES);
	cancel.advance(rows)?;
	let marks = ExportMarks::read(&conn)?;
	carry::remove_additions(&conn, &marks, &mut loaded.data)?;
	carry::add_bank_ids(&conn, &mut loaded.data)?;
	drop(conn);
	crate::valuations::recognize_valuations(
		&mut loaded.data,
		loaded.report.valuation_table,
		today,
	)?;
	let dropped_set_asides = crate::cards::drop_orphaned_set_asides(&mut loaded.data);
	crate::cards::clear_put_away_on_open(&mut loaded.data);
	let audit = crate::audit(&loaded);
	cancel.advance(rows)?;
	let db = std::fs::read(&db_path).map_err(|error| file_error("read", &db_path, &error))?;
	let copy = WorkingCopy::create_until(
		working_copy,
		&loaded.data,
		&[(OriginFile::Db, &db), (OriginFile::Metadata, &metadata)],
		cancel,
	)?;
	Ok(DocumentImport::Imported(Box::new(ImportedDocument {
		working_copy: copy,
		data: loaded.data,
		audit,
		report: loaded.report,
		marks,
		dropped_set_asides,
	})))
}

/// Makes a new budget as a native working copy at `working_copy`: the same
/// starter categories and accounts as [`crate::create_budget`], with no
/// origin database, so it exports onto the pinned template.
pub fn create_budget_document(
	working_copy: &Path,
	budget: &NewBudget,
	today: CivilDate,
) -> Result<(WorkingCopy, BudgetData), CoreError> {
	let scratch = ScratchDir::new("create")?;
	let dir = scratch.path().join(new_id());
	std::fs::create_dir(&dir).map_err(|error| budget_file_error("create", &error))?;
	let made = crate::create_budget(&dir, budget, today)?;
	let data = crate::load(&crate::open_read_only(&made.db_path)?)?.data;
	let metadata = std::fs::read(&made.metadata_path)
		.map_err(|error| file_error("read", &made.metadata_path, &error))?;
	let copy = WorkingCopy::create(working_copy, &data, &[(OriginFile::Metadata, &metadata)])?;
	Ok((copy, data))
}

#[derive(Debug, PartialEq, Eq)]
pub enum DocumentExport {
	/// The zip is at the requested path. The produced file passed the self-check
	/// and its audit found no damage; anything else the audit found is here.
	Exported(AuditReport),
	/// SQLite found the produced file damaged. Nothing was written.
	Refused(AuditReport),
	/// The produced file reads back differently from the budget, here. Nothing
	/// was written.
	Mismatch { entity: String },
}

/// The working copy's schedule date writes as the change log replay reads.
fn date_log(native: &BudgetData, writes: &[ScheduleDateWrite]) -> Vec<Change> {
	writes
		.iter()
		.filter_map(|write| match write.kind {
			DateWriteKind::Reset => Some(Change::NextDateReset(Delta {
				key: write.schedule.clone(),
				before: None,
				after: Some(NextDateReset {
					schedule: write.schedule.clone(),
					date: write.next_date,
				}),
			})),
			DateWriteKind::Local => native.schedules.get(&write.schedule).map(|schedule| {
				let mut row = schedule.clone();
				row.next_date = write.next_date;
				Change::Schedule(Delta {
					key: write.schedule.clone(),
					before: None,
					after: Some(row),
				})
			}),
		})
		.collect()
}

fn describe(entity: &EntityRef) -> String {
	match entity {
		EntityRef::Account(id) => format!("account {id}"),
		EntityRef::AccountGroup(id) => format!("account group {id}"),
		EntityRef::CategoryGroup(id) => format!("category group {id}"),
		EntityRef::Category(id) => format!("category {id}"),
		EntityRef::Payee(id) => format!("payee {id}"),
		EntityRef::Transaction(id) => format!("transaction {id}"),
		EntityRef::BudgetCell(month, category) => {
			format!("the {month} budget of category {category}")
		}
		EntityRef::Hold(month) => format!("the {month} hold"),
		EntityRef::Rule(id) => format!("rule {id}"),
		EntityRef::Schedule(id) => format!("schedule {id}"),
		EntityRef::Tag(id) => format!("tag {id}"),
		EntityRef::Note(id) => format!("note {id}"),
		EntityRef::CategoryMapping(id) => format!("the mapping of category {id}"),
		EntityRef::PayeeMapping(id) => format!("the mapping of payee {id}"),
		EntityRef::CategoryMeta(id) => format!("the Veritas details of category {id}"),
		EntityRef::AccountMeta(id) => format!("the Veritas details of account {id}"),
		EntityRef::TransactionMeta(id) => format!("the Veritas details of transaction {id}"),
		EntityRef::BillOccurrence(bill, date) => format!("{date} of bill {bill}"),
		EntityRef::BillPayment(id) => format!("the bill payment of transaction {id}"),
		EntityRef::AccountInterest(id) => format!("the interest settings of account {id}"),
		EntityRef::AccountRate(id, from) => match from {
			Some(from) => format!("the {from} rate of account {id}"),
			None => format!("the first rate of account {id}"),
		},
		EntityRef::InterestSpan(id, from) => {
			format!("the interest added from {from} to account {id}")
		}
		EntityRef::InterestPeriod(id, end) => {
			format!("the interest of account {id} through {end}")
		}
		EntityRef::UnpaidFigure(id, figure) => {
			format!("the unpaid interest {figure} of account {id}")
		}
		EntityRef::LoanPaymentPart(id) => format!("loan payment part {id}"),
		EntityRef::TaxTag(tag) => format!("the tax bucket of tag {tag}"),
		EntityRef::Setting(key) => format!("setting {}", key.id()),
		EntityRef::Format => "the number format".to_owned(),
		EntityRef::Goal(id) => format!("goal {id}"),
		EntityRef::CustomReport(id) => format!("custom report {id}"),
		EntityRef::DashboardPage(id) => format!("dashboard page {id}"),
		EntityRef::Widget(id) => format!("widget {id}"),
		EntityRef::Scenario(id) => format!("scenario {id}"),
		EntityRef::WidgetOverride(id) => format!("the Veritas card of widget {id}"),
		EntityRef::MigrationApplied(key) => format!("upgrade record {key}"),
		EntityRef::AccountIdentity(id) => format!("the icon of account {id}"),
		EntityRef::CategoryEmoji(id) => format!("the emoji of category {id}"),
		EntityRef::ImportSource(id) => format!("the import source of transaction {id}"),
		EntityRef::ReportCard(id) => format!("report card {id}"),
		EntityRef::StatementPacket(year) => format!("the statement packet for {year}"),
		EntityRef::Pin(pin) => format!("the pin {pin}"),
		EntityRef::AssetValuation(id) => format!("asset value {id}"),
		EntityRef::Card(id) => format!("card {id}"),
		EntityRef::CardMove(id) => format!("the card set-aside of transaction {id}"),
		EntityRef::AiProposal(id) => format!("AI proposal {id}"),
		EntityRef::AiDecision(key) => {
			format!(
				"the decision on change {} of AI proposal {}",
				key.change, key.proposal
			)
		}
	}
}

/// The first entity where what the export file reads back as differs from
/// the budget, or `None` when they agree on every modeled entity.
fn first_difference(budget: &BudgetData, read_back: &BudgetData) -> Option<String> {
	match crate::replay::diff(read_back, budget, &[]) {
		Ok(changes) => changes.first().map(|change| describe(&change.entity())),
		Err(CoreError::Invalid(reason)) => Some(
			reason
				.strip_prefix(crate::replay::UNWRITABLE)
				.unwrap_or(&reason)
				.to_owned(),
		),
		Err(_) => Some("the budget".to_owned()),
	}
}

/// Writes an Actual export of the working copy's budget to `to` (D85 section
/// 3): its origin, or the pinned template for a budget made in Veritas,
/// with the native state replayed onto it. Before anything is published the
/// produced file is read back with the Actual reader and compared on every
/// modeled entity, then integrity-checked and audited; a difference or
/// damage refuses the export and `to` is left as it was. The zip is written
/// beside `to` and renamed into place, so `to` is the old file or the whole
/// new one.
pub fn export_document_to_actual_zip(
	working_copy: &WorkingCopy,
	to: &Path,
) -> Result<DocumentExport, CoreError> {
	export_document_to_actual_zip_with(working_copy, to, &ActualAdditions::default())
}

/// The notes an export adds no `Veritas:` line to, because the person edited
/// or deleted the one an earlier export wrote (EXA-11).
pub fn declined_note_lines(working_copy: &WorkingCopy) -> Result<BTreeSet<String>, CoreError> {
	let Some(db) = working_copy.origin(OriginFile::Db)? else {
		return Ok(BTreeSet::new());
	};
	let scratch = ScratchDir::new("origin")?;
	let path = scratch.path().join("origin.sqlite");
	std::fs::write(&path, db).map_err(|error| file_error("save", &path, &error))?;
	carry::declined_notes(&crate::open_read_only(&path)?)
}

/// [`export_document_to_actual_zip`] with what a person can read in Actual
/// added to the produced file only. The self-check takes the additions back
/// out, as an import would, before it compares.
pub fn export_document_to_actual_zip_with(
	working_copy: &WorkingCopy,
	to: &Path,
	additions: &ActualAdditions,
) -> Result<DocumentExport, CoreError> {
	export_document_to_actual_zip_until(working_copy, to, additions, &CancelToken::default())
}

/// Each row counts four times: written, read back, compared and packed.
const EXPORT_PASSES: u64 = 4;

/// [`export_document_to_actual_zip_with`], saying on `cancel` how far it has
/// got and stopping, with `to` as it was, when it's cancelled.
pub fn export_document_to_actual_zip_until(
	working_copy: &WorkingCopy,
	to: &Path,
	additions: &ActualAdditions,
	cancel: &CancelToken,
) -> Result<DocumentExport, CoreError> {
	let budget = veritas_domain::materialize(working_copy.load()?)?;
	let rows = budget.row_count();
	cancel.expect(rows * EXPORT_PASSES);
	let log = date_log(&budget, &working_copy.schedule_date_writes()?);
	let origin_db = working_copy.origin(OriginFile::Db)?;
	let metadata = working_copy.origin(OriginFile::Metadata)?.ok_or_else(|| {
		CoreError::Internal("the budget has no Actual metadata.json to export".to_owned())
	})?;

	let scratch = ScratchDir::new("export")?;
	let replayed = scratch.path().join("origin.sqlite");
	let origin_db = origin_db.as_deref().unwrap_or(crate::TEMPLATE_DB);
	std::fs::write(&replayed, origin_db).map_err(|error| file_error("copy", &replayed, &error))?;
	let metadata_path = scratch.path().join("metadata.json");
	std::fs::write(&metadata_path, &metadata)
		.map_err(|error| file_error("save", &metadata_path, &error))?;
	if let Some(name) = &additions.budget_name {
		crate::set_budget_name(&metadata_path, name)?;
	}
	let mut origin = Connection::open(&replayed).map_err(storage)?;
	let declined = carry::declined_notes(&origin)?;
	carry::remove_additions_from_file(&mut origin)?;
	drop(origin);
	match crate::replay::replay_onto(&replayed, &budget, &log, cancel) {
		Err(CoreError::Invalid(reason)) if reason.starts_with(crate::replay::UNWRITABLE) => {
			return Ok(DocumentExport::Mismatch {
				entity: reason[crate::replay::UNWRITABLE.len()..].to_owned(),
			});
		}
		replayed => replayed?,
	}
	let mut store = Store::open(&replayed, Access::ReadWrite)?;
	carry::write(store.connection(), &budget, additions, &declined)?;
	drop(store);
	cancel.check()?;

	let conn = crate::open_read_only(&replayed)?;
	let problems = crate::integrity_check(&conn)?;
	if !problems.is_empty() {
		return Ok(DocumentExport::Refused(AuditReport::from_integrity(
			problems,
		)));
	}
	let mut read_back: Loaded = crate::load(&conn)?;
	carry::remove_additions(&conn, &ExportMarks::read(&conn)?, &mut read_back.data)?;
	drop(conn);
	cancel.advance(rows)?;
	let mut expected = budget;
	expected.value_updates.clear();
	if let Some(entity) = first_difference(&expected, &read_back.data) {
		return Ok(DocumentExport::Mismatch { entity });
	}
	if read_back.data != expected {
		return Ok(DocumentExport::Mismatch {
			entity: "the budget".to_owned(),
		});
	}
	let audit = crate::audit(&read_back);
	cancel.advance(rows)?;

	let db_copy = scratch.path().join("db.sqlite");
	crate::export_copy(&replayed, None, &db_copy)?;
	let partial = partial_path(to)?;
	let written = export_metadata(&metadata_path)
		.and_then(|metadata| write_zip(&partial, &db_copy, &metadata))
		.and_then(|()| cancel.advance(rows))
		.and_then(|()| {
			std::fs::rename(&partial, to).map_err(|error| file_error("save", to, &error))
		});
	if written.is_err() {
		let _ = std::fs::remove_file(&partial);
	}
	written.map(|()| DocumentExport::Exported(audit))
}

#[cfg(test)]
mod tests {
	use super::*;
	use veritas_domain::{AccountId, BudgetType, ScheduleId};

	#[test]
	fn the_self_check_names_the_entity_that_differs() {
		let mut budget = BudgetData::empty(BudgetType::Envelope);
		let read_back = budget.clone();
		assert_eq!(first_difference(&budget, &read_back), None);
		budget
			.notes
			.insert("account-a".to_owned(), Some("x".to_owned()));
		assert_eq!(
			first_difference(&budget, &read_back).as_deref(),
			Some("note account-a")
		);
		let mut typed = read_back.clone();
		typed
			.account_types
			.insert(AccountId::new("a"), "savings".to_owned());
		assert_eq!(
			first_difference(&typed, &read_back).as_deref(),
			Some("account types")
		);
	}

	#[test]
	fn a_local_write_for_a_schedule_the_budget_lacks_is_dropped() {
		let budget = BudgetData::empty(BudgetType::Envelope);
		let writes = [ScheduleDateWrite {
			schedule: ScheduleId::new("gone"),
			kind: DateWriteKind::Local,
			next_date: None,
		}];
		assert!(date_log(&budget, &writes).is_empty());
	}
}
