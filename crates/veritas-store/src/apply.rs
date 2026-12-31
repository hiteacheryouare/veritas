//! One `Change` becomes the row its `Record::write` would leave in memory:
//! an upsert of the row's whole value, or a delete when no row remains.

use rusqlite::{Connection, params};
use veritas_domain::{AiProposalDecision, Change, CoreError, Delta, Record};

use crate::rows::{self, DateWriteKind, ScheduleDateWrite, same_key};

/// The row a delta leaves, after checking it is filed under its own key.
fn kept<'a, R: Record>(
	table: &str,
	delta: &'a Delta<R>,
	key_of: impl Fn(&R) -> R::Key,
) -> Result<Option<&'a R>, CoreError>
where
	R::Key: std::fmt::Debug,
{
	if let Some(row) = &delta.after {
		same_key(table, &delta.key, &key_of(row))?;
	}
	Ok(delta.after.as_ref())
}

fn delete_by_id(conn: &Connection, table: &rows::Table, id: &str) -> Result<(), CoreError> {
	table.delete(conn, params![id])
}

pub(crate) fn apply(conn: &Connection, change: &Change) -> Result<(), CoreError> {
	macro_rules! by_id {
		($delta:expr, $table:expr, $label:literal, $put:path) => {
			match kept($label, $delta, |row| row.id.clone())? {
				Some(row) => $put(conn, row),
				None => delete_by_id(conn, &$table, $delta.key.as_str()),
			}
		};
	}
	match change {
		Change::Account(delta) => by_id!(delta, rows::ACCOUNTS, "account", rows::put_account),
		Change::AccountGroup(delta) => by_id!(
			delta,
			rows::ACCOUNT_GROUPS,
			"account group",
			rows::put_account_group
		),
		Change::CategoryGroup(delta) => by_id!(
			delta,
			rows::CATEGORY_GROUPS,
			"category group",
			rows::put_category_group
		),
		Change::Category(delta) => by_id!(delta, rows::CATEGORIES, "category", rows::put_category),
		Change::Payee(delta) => by_id!(delta, rows::PAYEES, "payee", rows::put_payee),
		Change::Transaction(delta) => by_id!(
			delta,
			rows::TRANSACTIONS,
			"transaction",
			rows::put_transaction
		),
		Change::Rule(delta) => by_id!(delta, rows::RULES, "rule", rows::put_rule),
		Change::Tag(delta) => by_id!(delta, rows::TAGS, "tag", rows::put_tag),
		Change::LoanPaymentPart(delta) => by_id!(
			delta,
			rows::LOAN_PAYMENT_PARTS,
			"loan payment part",
			rows::put_loan_payment_part
		),
		Change::Goal(delta) => by_id!(delta, rows::GOALS, "goal", rows::put_goal),
		Change::CustomReport(delta) => by_id!(
			delta,
			rows::CUSTOM_REPORTS,
			"custom report",
			rows::put_custom_report
		),
		Change::DashboardPage(delta) => by_id!(
			delta,
			rows::DASHBOARD_PAGES,
			"dashboard page",
			rows::put_dashboard_page
		),
		Change::Widget(delta) => by_id!(delta, rows::WIDGETS, "widget", rows::put_widget),
		Change::Schedule(delta) => {
			let Some(after) = kept("schedule", delta, |row| row.id.clone())? else {
				return delete_by_id(conn, &rows::SCHEDULES, delta.key.as_str());
			};
			rows::put_schedule(conn, after)?;
			if delta.before.as_ref().map(|row| row.next_date) != Some(after.next_date) {
				rows::log_date_write(
					conn,
					&ScheduleDateWrite {
						schedule: delta.key.clone(),
						kind: DateWriteKind::Local,
						next_date: after.next_date,
					},
				)?;
			}
			Ok(())
		}
		Change::NextDateReset(delta) => {
			let Some(after) = kept("next date", delta, |row| row.schedule.clone())? else {
				return Ok(());
			};
			rows::put_schedule_next_date(conn, &delta.key, after.date)?;
			if delta.before.as_ref().map(|row| row.date) != Some(after.date) {
				rows::log_date_write(
					conn,
					&ScheduleDateWrite {
						schedule: delta.key.clone(),
						kind: DateWriteKind::Reset,
						next_date: after.date,
					},
				)?;
			}
			Ok(())
		}
		Change::ScheduleJsonPaths(delta) => {
			match kept("schedule json paths", delta, |row| row.schedule.clone())? {
				Some(row) => rows::put_schedule_json_paths(conn, &delta.key, &row.paths),
				None => delete_by_id(conn, &rows::SCHEDULE_JSON_PATHS, delta.key.as_str()),
			}
		}
		Change::BillOccurrence(delta) => {
			match kept("bill date", delta, |row| (row.bill.clone(), row.date))?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_bill_occurrence(conn, value),
				None => rows::BILL_OCCURRENCES.delete(
					conn,
					params![delta.key.0.as_str(), crate::codec::date(delta.key.1)],
				),
			}
		}
		Change::BillPayment(delta) => {
			match kept("bill payment", delta, |row| row.transaction.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_bill_payment(conn, value),
				None => delete_by_id(conn, &rows::BILL_PAYMENTS, delta.key.as_str()),
			}
		}
		Change::AccountInterest(delta) => {
			match kept("account interest", delta, |row| row.account.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_account_interest(conn, value),
				None => delete_by_id(conn, &rows::ACCOUNT_INTEREST, delta.key.as_str()),
			}
		}
		Change::AccountRate(delta) => {
			match kept("rate", delta, |row| (row.account.clone(), row.from))?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_account_rate(conn, value),
				None => rows::ACCOUNT_RATES.delete(
					conn,
					params![delta.key.0.as_str(), rows::rate_start(delta.key.1)],
				),
			}
		}
		Change::InterestSpan(delta) => {
			match kept("interest stretch", delta, |row| {
				(row.account.clone(), row.from)
			})?
			.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_interest_span(conn, value),
				None => rows::INTEREST_SPANS.delete(
					conn,
					params![delta.key.0.as_str(), crate::codec::date(delta.key.1)],
				),
			}
		}
		Change::InterestPeriod(delta) => {
			match kept("interest period", delta, |row| {
				(row.account.clone(), row.end)
			})?
			.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_interest_period(conn, value),
				None => rows::INTEREST_PERIODS.delete(
					conn,
					params![delta.key.0.as_str(), crate::codec::date(delta.key.1)],
				),
			}
		}
		Change::UnpaidFigure(delta) => {
			match kept("unpaid interest", delta, |row| {
				(row.account.clone(), row.id.clone())
			})?
			.and_then(|row| row.value.as_ref())
			{
				Some(value) => rows::put_unpaid_figure(conn, value),
				None => rows::UNPAID_FIGURES.delete(conn, params![delta.key.1.as_str()]),
			}
		}
		Change::ScheduleMeta(delta) => {
			match kept("schedule meta", delta, |row| row.schedule.clone())? {
				Some(row) => rows::put_schedule_meta(conn, &delta.key, &row.meta),
				None => delete_by_id(conn, &rows::SCHEDULE_META, delta.key.as_str()),
			}
		}
		Change::BudgetCell(delta) => {
			match kept("budget cell", delta, |row| {
				(row.month, row.category.clone())
			})? {
				Some(row) => rows::put_budget_cell(conn, row),
				None => rows::delete_budget_cell(conn, &delta.key),
			}
		}
		Change::Hold(delta) => match kept("hold", delta, |row| row.month)? {
			Some(row) => rows::put_hold(conn, delta.key, row.amount),
			None => rows::HOLDS.delete(conn, params![crate::codec::month(delta.key)]),
		},
		Change::Note(delta) => match kept("note", delta, |row| row.id.clone())? {
			Some(row) => rows::put_note(conn, &delta.key, row.text.as_deref()),
			None => delete_by_id(conn, &rows::NOTES, &delta.key),
		},
		Change::CategoryMapping(delta) => {
			match kept("category mapping", delta, |row| row.from.clone())? {
				Some(row) => rows::put_mapping(
					conn,
					&rows::CATEGORY_MAPPING,
					delta.key.as_str(),
					row.to.as_str(),
				),
				None => delete_by_id(conn, &rows::CATEGORY_MAPPING, delta.key.as_str()),
			}
		}
		Change::PayeeMapping(delta) => {
			match kept("payee mapping", delta, |row| row.from.clone())? {
				Some(row) => rows::put_mapping(
					conn,
					&rows::PAYEE_MAPPING,
					delta.key.as_str(),
					row.to.as_str(),
				),
				None => delete_by_id(conn, &rows::PAYEE_MAPPING, delta.key.as_str()),
			}
		}
		Change::CategoryMeta(delta) => {
			match kept("category meta", delta, |row| row.category.clone())? {
				Some(row) => rows::put_category_meta(conn, &delta.key, &row.meta),
				None => delete_by_id(conn, &rows::CATEGORY_META, delta.key.as_str()),
			}
		}
		Change::AccountMeta(delta) => {
			match kept("account meta", delta, |row| row.account.clone())? {
				Some(row) => rows::put_account_meta(conn, &delta.key, &row.meta),
				None => rows::delete_account_meta(conn, &delta.key),
			}
		}
		Change::TransactionMeta(delta) => {
			match kept("transaction meta", delta, |row| row.transaction.clone())? {
				Some(row) => rows::put_transaction_meta(conn, &delta.key, &row.meta),
				None => delete_by_id(conn, &rows::TRANSACTION_META, delta.key.as_str()),
			}
		}
		Change::TaxTag(delta) => {
			match kept("tax tag", delta, |row| row.tag.clone())?.and_then(|row| row.bucket.as_ref())
			{
				Some(bucket) => rows::TAX_TAGS.upsert(conn, params![delta.key, bucket]),
				None => delete_by_id(conn, &rows::TAX_TAGS, &delta.key),
			}
		}
		Change::Setting(delta) => {
			match kept("setting", delta, |row| row.key)?.and_then(|row| row.value.as_ref()) {
				Some(value) => rows::SETTINGS.upsert(conn, params![delta.key.id(), value]),
				None => delete_by_id(conn, &rows::SETTINGS, delta.key.id()),
			}
		}
		Change::Format(delta) => match &delta.after {
			Some(format) => rows::put_format(conn, format),
			None => Ok(()),
		},
		Change::Scenario(delta) => {
			match kept("scenario", delta, |row| row.id.clone())?
				.and_then(|row| row.scenario.as_ref())
			{
				Some(scenario) => {
					same_key("scenario", &delta.key, &scenario.id)?;
					rows::put_scenario(conn, scenario)
				}
				None => delete_by_id(conn, &rows::SCENARIOS, delta.key.as_str()),
			}
		}
		Change::WidgetOverride(delta) => {
			match kept("widget override", delta, |row| row.widget.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => {
					same_key("widget override", &delta.key, &value.widget)?;
					rows::put_widget_override(conn, value)
				}
				None => delete_by_id(conn, &rows::WIDGET_OVERRIDES, delta.key.as_str()),
			}
		}
		Change::MigrationApplied(delta) => {
			match kept("migration record", delta, |row| row.key.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => {
					same_key("migration record", &delta.key, &value.key)?;
					rows::put_migration_applied(conn, value)
				}
				None => delete_by_id(conn, &rows::MIGRATION_APPLIED, &delta.key),
			}
		}
		Change::GoalRemoval(delta) => {
			match kept("goal", delta, |row| row.id.clone())?.and_then(|row| row.goal.as_ref()) {
				Some(goal) => {
					same_key("goal", &delta.key, &goal.id)?;
					rows::put_goal(conn, goal)
				}
				None => delete_by_id(conn, &rows::GOALS, delta.key.as_str()),
			}
		}
		Change::AccountIdentity(delta) => {
			match kept("account identity", delta, |row| row.account.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(identity) => rows::put_account_identity(conn, &delta.key, identity),
				None => delete_by_id(conn, &rows::ACCOUNT_IDENTITIES, delta.key.as_str()),
			}
		}
		Change::CategoryEmoji(delta) => {
			match kept("category emoji", delta, |row| row.category.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(emoji) => rows::put_category_emoji(conn, &delta.key, emoji),
				None => delete_by_id(conn, &rows::CATEGORY_EMOJI, delta.key.as_str()),
			}
		}
		Change::ReportCard(delta) => {
			match kept("report card", delta, |row| row.id.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(card) => {
					same_key("report card", &delta.key, &card.id)?;
					rows::put_report_card(conn, card)
				}
				None => delete_by_id(conn, &rows::REPORT_CARDS, delta.key.as_str()),
			}
		}
		Change::StatementPacket(delta) => {
			match kept("statement packet", delta, |row| row.year)?
				.and_then(|row| row.content.as_deref())
			{
				Some(content) => rows::put_statement_packet(conn, delta.key, content),
				None => rows::STATEMENT_PACKETS.delete(conn, params![delta.key]),
			}
		}
		Change::Pin(delta) => {
			match kept("pin", delta, |row| row.pin.clone())?.and_then(|row| row.position) {
				Some(position) => rows::put_pin(conn, &delta.key, position),
				None => delete_by_id(conn, &rows::BUDGET_PINS, &delta.key),
			}
		}
		Change::AssetValuation(delta) => {
			match kept("asset valuation", delta, |row| row.id.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(valuation) => {
					same_key("asset valuation", &delta.key, &valuation.id)?;
					rows::put_asset_valuation(conn, valuation)
				}
				None => delete_by_id(conn, &rows::ASSET_VALUATIONS, delta.key.as_str()),
			}
		}
		Change::Card(delta) => {
			match kept("card", delta, |row| row.id.clone())?.and_then(|row| row.value.as_ref()) {
				Some(card) => {
					same_key("card", &delta.key, &card.id)?;
					rows::put_card(conn, card)
				}
				None => delete_by_id(conn, &rows::CARDS, delta.key.as_str()),
			}
		}
		Change::CardMove(delta) => {
			match kept("card set-aside", delta, |row| row.transaction.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(value) => {
					same_key("card set-aside", &delta.key, &value.transaction)?;
					rows::put_card_move(conn, value)
				}
				None => delete_by_id(conn, &rows::CARD_MOVES, delta.key.as_str()),
			}
		}
		Change::ImportSource(delta) => {
			match kept("import source", delta, |row| row.transaction.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(source) => rows::put_import_source(conn, &delta.key, source),
				None => delete_by_id(conn, &rows::IMPORT_SOURCES, delta.key.as_str()),
			}
		}
		Change::AiProposal(delta) => {
			match kept("AI proposal", delta, |row| row.id.clone())?
				.and_then(|row| row.value.as_ref())
			{
				Some(proposal) => rows::put_ai_proposal(conn, proposal),
				None => delete_by_id(conn, &rows::AI_PROPOSALS, delta.key.as_str()),
			}
		}
		Change::AiDecision(delta) => {
			match kept("AI proposal decision", delta, |row| row.key.clone())?
				.and_then(|row| row.value)
			{
				Some(decision) => rows::put_ai_decision(
					conn,
					&AiProposalDecision {
						key: delta.key.clone(),
						decision,
					},
				),
				None => rows::AI_PROPOSAL_DECISIONS
					.delete(conn, params![delta.key.proposal.as_str(), delta.key.change]),
			}
		}
	}
}
