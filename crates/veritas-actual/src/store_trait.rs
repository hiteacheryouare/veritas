use veritas_domain::{Change, CoreError, StoreTransaction};

use crate::connection::Store;
use crate::write::Writer;

impl veritas_domain::Store for Store {
	type Transaction<'a> = Writer<'a>;

	fn begin(&mut self) -> Result<Writer<'_>, CoreError> {
		self.writer()
	}
}

impl StoreTransaction for Writer<'_> {
	fn apply(&mut self, change: &Change) -> Result<(), CoreError> {
		match change {
			Change::Account(delta) => self.put_account(delta.before.as_ref(), delta.after.as_ref()),
			Change::AccountGroup(delta) => {
				self.put_account_group(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::CategoryGroup(delta) => {
				self.put_category_group(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::Category(delta) => {
				self.put_category(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::Payee(delta) => self.put_payee(delta.before.as_ref(), delta.after.as_ref()),
			Change::Transaction(delta) => {
				self.put_transaction(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::Rule(delta) => self.put_rule(delta.before.as_ref(), delta.after.as_ref()),
			Change::Schedule(delta) => {
				self.put_schedule(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::NextDateReset(delta) => self.put_next_date_reset(
				&delta.key,
				delta.before.as_ref().map(|row| row.date),
				delta.after.as_ref().map(|row| row.date),
			),
			Change::ScheduleJsonPaths(delta) => self.put_schedule_json_paths(
				&delta.key,
				delta.before.as_ref().map(|row| &row.paths),
				delta.after.as_ref().map(|row| &row.paths),
			),
			Change::BillOccurrence(delta) => self.put_bill_occurrence(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::BillPayment(delta) => self.put_bill_payment(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AccountInterest(delta) => self.put_account_interest(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AccountRate(delta) => self.put_account_rate(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::InterestSpan(delta) => self.put_interest_span(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::InterestPeriod(delta) => self.put_interest_period(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::UnpaidFigure(delta) => self.put_unpaid_figure(
				&delta.key.1,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::LoanPaymentPart(delta) => {
				self.put_loan_payment_part(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::ScheduleMeta(delta) => self.put_schedule_meta(
				&delta.key,
				delta.before.as_ref().map(|row| &row.meta),
				delta.after.as_ref().map(|row| &row.meta),
			),
			Change::Tag(delta) => self.put_tag(delta.before.as_ref(), delta.after.as_ref()),
			Change::BudgetCell(delta) => {
				self.put_budget_cell(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::Hold(delta) => self.put_hold(
				delta.key,
				delta.before.as_ref().map(|hold| hold.amount),
				delta.after.as_ref().map(|hold| hold.amount),
			),
			Change::Note(delta) => self.put_note(
				&delta.key,
				delta.before.as_ref().map(|note| note.text.as_deref()),
				delta.after.as_ref().map(|note| note.text.as_deref()),
			),
			Change::CategoryMapping(delta) => self.put_category_mapping(
				&delta.key,
				delta.before.as_ref().map(|row| &row.to),
				delta.after.as_ref().map(|row| &row.to),
			),
			Change::PayeeMapping(delta) => self.put_payee_mapping(
				&delta.key,
				delta.before.as_ref().map(|row| &row.to),
				delta.after.as_ref().map(|row| &row.to),
			),
			Change::CategoryMeta(delta) => self.put_category_meta(
				&delta.key,
				delta.before.as_ref().map(|row| &row.meta),
				delta.after.as_ref().map(|row| &row.meta),
			),
			Change::AccountIdentity(delta) => self.put_account_identity(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::ImportSource(delta) => self.put_import_source(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AiProposal(delta) => self.put_ai_proposal(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AiDecision(delta) => self.put_ai_decision(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value),
				delta.after.as_ref().and_then(|row| row.value),
			),
			Change::CategoryEmoji(delta) => self.put_category_emoji(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AssetValuation(delta) => self.put_asset_valuation(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::Card(delta) => self.put_card(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::CardMove(delta) => self.put_card_move(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::AccountMeta(delta) => self.put_account_meta(
				&delta.key,
				delta.before.as_ref().map(|row| &row.meta),
				delta.after.as_ref().map(|row| &row.meta),
			),
			Change::TransactionMeta(delta) => self.put_transaction_meta(
				&delta.key,
				delta.before.as_ref().map(|row| &row.meta),
				delta.after.as_ref().map(|row| &row.meta),
			),
			Change::TaxTag(delta) => self.put_tax_tag(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.bucket.as_deref()),
				delta.after.as_ref().and_then(|row| row.bucket.as_deref()),
			),
			Change::Setting(delta) => self.put_setting(
				delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_deref()),
				delta.after.as_ref().and_then(|row| row.value.as_deref()),
			),
			Change::Format(delta) => match (&delta.before, &delta.after) {
				(Some(before), Some(after)) => self.put_format(before, after),
				_ => Err(CoreError::Internal(
					"the number format is one row that is never created or removed".to_owned(),
				)),
			},
			Change::Goal(delta) => self.put_goal(delta.before.as_ref(), delta.after.as_ref()),
			Change::CustomReport(delta) => {
				self.put_custom_report(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::DashboardPage(delta) => {
				self.put_dashboard_page(delta.before.as_ref(), delta.after.as_ref())
			}
			Change::Widget(delta) => self.put_widget(delta.before.as_ref(), delta.after.as_ref()),
			Change::Scenario(delta) => self.put_scenario(
				delta.before.as_ref().and_then(|row| row.scenario.as_ref()),
				delta.after.as_ref().and_then(|row| row.scenario.as_ref()),
			),
			Change::WidgetOverride(delta) => self.put_widget_override(
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::ReportCard(delta) => self.put_report_card(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::StatementPacket(delta) => self.put_statement_packet(
				delta.key,
				delta.before.as_ref().and_then(|row| row.content.as_ref()),
				delta.after.as_ref().and_then(|row| row.content.as_ref()),
			),
			Change::Pin(delta) => self.put_pin(
				&delta.key,
				delta.before.as_ref().and_then(|row| row.position.as_ref()),
				delta.after.as_ref().and_then(|row| row.position.as_ref()),
			),
			Change::MigrationApplied(delta) => self.put_migration_applied(
				delta.before.as_ref().and_then(|row| row.value.as_ref()),
				delta.after.as_ref().and_then(|row| row.value.as_ref()),
			),
			Change::GoalRemoval(delta) => self.put_goal(
				delta.before.as_ref().and_then(|row| row.goal.as_ref()),
				delta.after.as_ref().and_then(|row| row.goal.as_ref()),
			),
		}
	}

	fn commit(self) -> Result<(), CoreError> {
		Writer::commit(self)
	}

	fn rollback(self) -> Result<(), CoreError> {
		Writer::rollback(self)
	}
}
