//! Export by replay (D85 section 3): rebuild an Actual file by diffing native
//! state against the imported origin and applying the difference with the
//! same writer the Actual working copy uses.

use std::collections::BTreeSet;
use std::path::Path;

use veritas_domain::{
	BudgetData, CancelToken, Change, CoreError, Delta, NextDateReset, Record, ScheduleId,
	StoreTransaction, file_error,
};
use veritas_store::Access;

use crate::connection::Store;
use crate::export::{export_metadata, partial_path, write_zip};
use crate::scratch::ScratchDir;

/// How [`diff`] starts the message for state replay has no write for.
pub(crate) const UNWRITABLE: &str = "replay can't write a change to the ";

fn changes_of<R: Record>(
	origin: &BudgetData,
	native: &BudgetData,
	keys: impl Iterator<Item = R::Key>,
	wrap: fn(Delta<R>) -> Change,
	out: &mut Vec<Change>,
) where
	R::Key: Ord,
{
	let keys: BTreeSet<R::Key> = keys.collect();
	for key in keys {
		let before = R::read(origin, &key);
		let after = R::read(native, &key);
		if before != after {
			out.push(wrap(Delta { key, before, after }));
		}
	}
}

fn keys_of<K: Clone, V>(
	origin: &std::collections::BTreeMap<K, V>,
	native: &std::collections::BTreeMap<K, V>,
) -> Vec<K> {
	origin.keys().chain(native.keys()).cloned().collect()
}

/// The changes that turn `origin` into `native`, one per differing row.
///
/// A schedule's next date is one field in memory but two writes in Actual: a
/// local date and, for `setNextDate({reset: true})`, the base date. State
/// can't tell which was written, so for a schedule the log resets, its date
/// writes are replayed from `log` in order, one change per date it took.
pub fn diff(
	origin: &BudgetData,
	native: &BudgetData,
	log: &[Change],
) -> Result<Vec<Change>, CoreError> {
	let BudgetData {
		budget_type,
		accounts,
		account_groups,
		category_groups,
		categories,
		payees,
		transactions,
		budget_cells,
		holds,
		rules,
		schedules,
		tags,
		notes,
		category_mapping,
		payee_mapping,
		category_meta,
		account_meta,
		transaction_meta,
		loan_payment_parts,
		bill_occurrences,
		bill_payments,
		account_interest,
		account_rates,
		interest_spans,
		interest_periods,
		unpaid_figures,
		tax_tags,
		settings,
		schedule_json_paths,
		schedule_meta,
		format: _,
		goals,
		custom_reports,
		dashboard_pages,
		widgets,
		scenarios,
		widget_overrides,
		migration_applied,
		account_types,
		category_templates,
		account_identities,
		category_emoji,
		import_sources,
		asset_valuations,
		report_cards,
		statement_packets,
		pins,
		value_updates: _,
		local_time: _,
		ai_proposals,
		ai_decisions,
		cards,
		card_moves,
	} = native;
	let unwritable = [
		("budget type", origin.budget_type == *budget_type),
		("account types", origin.account_types == *account_types),
		(
			"category templates",
			origin.category_templates == *category_templates,
		),
	];
	if let Some((name, _)) = unwritable.iter().find(|(_, same)| !same) {
		return Err(CoreError::Invalid(format!("{UNWRITABLE}{name}")));
	}
	let reset: BTreeSet<ScheduleId> = log
		.iter()
		.filter_map(|change| match change {
			Change::NextDateReset(delta) => Some(delta.key.clone()),
			_ => None,
		})
		.collect();
	let mut out = Vec::new();
	macro_rules! rows {
		($($variant:ident($ty:ty) over $field:ident),* $(,)?) => {$(
			changes_of::<$ty>(
				origin,
				native,
				keys_of(&origin.$field, $field).into_iter(),
				Change::$variant,
				&mut out,
			);
		)*};
	}
	rows!(
		Account(veritas_domain::Account) over accounts,
		AccountGroup(veritas_domain::AccountGroup) over account_groups,
		CategoryGroup(veritas_domain::CategoryGroup) over category_groups,
		Category(veritas_domain::Category) over categories,
		Payee(veritas_domain::Payee) over payees,
		Transaction(veritas_domain::Transaction) over transactions,
		BudgetCell(veritas_domain::BudgetCell) over budget_cells,
		Hold(veritas_domain::Hold) over holds,
		Rule(veritas_domain::Rule) over rules,
		Schedule(veritas_domain::Schedule) over schedules,
		Tag(veritas_domain::Tag) over tags,
		Note(veritas_domain::Note) over notes,
		CategoryMapping(veritas_domain::CategoryMapping) over category_mapping,
		PayeeMapping(veritas_domain::PayeeMapping) over payee_mapping,
		CategoryMeta(veritas_domain::CategoryMetaRow) over category_meta,
		AccountMeta(veritas_domain::AccountMetaRow) over account_meta,
		TransactionMeta(veritas_domain::TransactionMetaRow) over transaction_meta,
		LoanPaymentPart(veritas_domain::LoanPaymentPart) over loan_payment_parts,
		BillOccurrence(veritas_domain::BillOccurrenceRow) over bill_occurrences,
		BillPayment(veritas_domain::BillPaymentRow) over bill_payments,
		AccountInterest(veritas_domain::AccountInterestRow) over account_interest,
		AccountRate(veritas_domain::AccountRateRow) over account_rates,
		InterestSpan(veritas_domain::InterestSpanRow) over interest_spans,
		InterestPeriod(veritas_domain::InterestPeriodRow) over interest_periods,
		UnpaidFigure(veritas_domain::UnpaidFigureRow) over unpaid_figures,
		TaxTag(veritas_domain::TaxTag) over tax_tags,
		Setting(veritas_domain::Setting) over settings,
		ScheduleJsonPaths(veritas_domain::ScheduleJsonPathsRow) over schedule_json_paths,
		ScheduleMeta(veritas_domain::ScheduleMetaRow) over schedule_meta,
		Goal(veritas_domain::Goal) over goals,
		CustomReport(veritas_domain::CustomReportRow) over custom_reports,
		DashboardPage(veritas_domain::DashboardPage) over dashboard_pages,
		Widget(veritas_domain::Widget) over widgets,
		Scenario(veritas_domain::ScenarioRow) over scenarios,
		WidgetOverride(veritas_domain::WidgetOverrideRow) over widget_overrides,
		MigrationApplied(veritas_domain::MigrationAppliedRow) over migration_applied,
		AccountIdentity(veritas_domain::AccountIdentityRow) over account_identities,
		CategoryEmoji(veritas_domain::CategoryEmojiRow) over category_emoji,
		ImportSource(veritas_domain::ImportSourceRow) over import_sources,
		AssetValuation(veritas_domain::AssetValuationRow) over asset_valuations,
		ReportCard(veritas_domain::ReportCardRow) over report_cards,
		StatementPacket(veritas_domain::StatementPacketRow) over statement_packets,
		Pin(veritas_domain::PinRow) over pins,
		AiProposal(veritas_domain::AiProposalRow) over ai_proposals,
		AiDecision(veritas_domain::AiDecisionRow) over ai_decisions,
		Card(veritas_domain::CardRow) over cards,
		CardMove(veritas_domain::CardMoveRow) over card_moves,
	);
	changes_of::<veritas_domain::FormatPrefs>(
		origin,
		native,
		std::iter::once(()),
		Change::Format,
		&mut out,
	);
	for key in &reset {
		let Some(schedule) = native.schedules.get(key) else {
			continue;
		};
		let initial = match origin.schedules.get(key) {
			Some(existing) => existing.next_date,
			None => log
				.iter()
				.find_map(|change| match change {
					Change::Schedule(delta) if delta.key == *key => {
						delta.after.as_ref().map(|row| row.next_date)
					}
					_ => None,
				})
				.unwrap_or(schedule.next_date),
		};
		for change in &mut out {
			if let Change::Schedule(delta) = change
				&& delta.key == *key
				&& let Some(after) = &mut delta.after
			{
				after.next_date = initial;
			}
		}
		out.retain(|change| !change.is_noop());
		let mut date = initial;
		let with_date = |next_date| {
			let mut row = schedule.clone();
			row.next_date = next_date;
			row
		};
		for change in log {
			match change {
				Change::NextDateReset(delta) if delta.key == *key => {
					let Some(after) = &delta.after else { continue };
					if after.date != date {
						out.push(Change::NextDateReset(Delta {
							key: key.clone(),
							before: Some(NextDateReset {
								schedule: key.clone(),
								date,
							}),
							after: Some(after.clone()),
						}));
						date = after.date;
					}
				}
				Change::Schedule(delta) if delta.key == *key => {
					let Some(after) = &delta.after else { continue };
					if after.next_date != date {
						out.push(Change::Schedule(Delta {
							key: key.clone(),
							before: Some(with_date(date)),
							after: Some(with_date(after.next_date)),
						}));
						date = after.next_date;
					}
				}
				_ => {}
			}
		}
	}
	Ok(out)
}

/// Adopts the Actual file at `replayed`, a copy of the origin, and writes
/// [`diff`] of its state against `native` into it as one transaction.
pub(crate) fn replay_onto(
	replayed: &Path,
	native: &BudgetData,
	log: &[Change],
	cancel: &CancelToken,
) -> Result<(), CoreError> {
	let mut store = Store::open(replayed, Access::ReadWrite)?;
	store.adopt()?;
	let origin = store.load()?.data;
	let changes = diff(&origin, native, log)?;
	let mut writer = store.writer()?;
	let mut pass = cancel.pass(native.row_count(), changes.len());
	for change in &changes {
		pass.step()?;
		writer.apply(change)?;
	}
	pass.finish()?;
	writer.commit()
}

/// Writes an Actual export of `native` to `to`: the imported `origin_db`,
/// copied and adopted like a working copy, with [`diff`] applied to it, then
/// shaped for export exactly as [`crate::export_actual_zip`] shapes a working
/// copy. `origin_db` is only read. Phase A's family 3 compares it with
/// today's export; native documents export through
/// [`crate::export_document_to_actual_zip`], which adds the self-check.
pub fn export_actual_zip_by_replay(
	origin_db: &Path,
	native: &BudgetData,
	log: &[Change],
	metadata_path: &Path,
	to: &Path,
) -> Result<(), CoreError> {
	let scratch = ScratchDir::new("replay")?;
	let replayed = scratch.path().join("origin.sqlite");
	std::fs::copy(origin_db, &replayed).map_err(|error| file_error("copy", &replayed, &error))?;
	replay_onto(&replayed, native, log, &CancelToken::default())?;

	let metadata = export_metadata(metadata_path)?;
	let db_copy = scratch.path().join("db.sqlite");
	crate::export_copy(&replayed, None, &db_copy)?;
	let partial = partial_path(to)?;
	let written = write_zip(&partial, &db_copy, &metadata).and_then(|()| {
		std::fs::rename(&partial, to).map_err(|error| file_error("save", to, &error))
	});
	if written.is_err() {
		let _ = std::fs::remove_file(&partial);
	}
	written
}
