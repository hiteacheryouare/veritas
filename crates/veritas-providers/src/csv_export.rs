//! Plain CSV export (D86): a zip of `transactions.csv`, `accounts.csv`,
//! `categories.csv` and `budget.csv`, with a README that defines the columns.

use std::io::Write;

use veritas_domain::{
	Account, BudgetCell, BudgetData, CancelToken, Category, CivilDate, CoreError, Money, SplitRole,
	Transaction,
};
use zip::write::SimpleFileOptions;

use crate::contents::{interest_left_out, left_out_of_csv};
use crate::{ExportArtifact, ExportOptions, ExportProvider, ExportScope, ProviderId};

pub struct CsvExport;

fn readme(currency: &str) -> String {
	format!(
		"Veritas CSV export

Amounts are in {currency} and always have 2 decimals, so 1500.00 is 1,500 in the currency's main unit. Dates are YYYY-MM-DD with no time zone. A transfer appears once in each account, and a split appears as one row with its total and one row per line.

transactions.csv
  id                          The transaction's id.
  account                     The account's name.
  date                        The transaction date.
  payee                       The payee's name.
  category                    The category's name.
  notes                       The transaction's notes.
  amount                      Signed, in the account. Negative leaves the account, positive enters it.
  cleared                     true or false.
  reconciled                  true or false.
  starting_balance            true on the row that holds the account's opening balance.
  reconciliation_adjustment   true on a row Veritas added when reconciling.
  transfer_account            The name of the other account of a transfer.
  transfer_id                 The id of the other row of a transfer between two of your accounts.
  is_split_parent             true on the row that carries a split's total.
  parent_id                   On each line of a split, the id of its parent row.

accounts.csv
  id, name, off_budget, closed
  balance                     The sum of amount over the account's rows that are not split parents, up to the end date.
  balance_before              The same sum for rows before the start date. Empty when the export has no start date.

categories.csv
  id, name, group, hidden, archived_on
  is_income                   true for a category in an income group.

budget.csv
  month                       YYYY-MM.
  category                    The category's name.
  budgeted                    The amount budgeted.
  category_id                 The category's id, matching id in categories.csv.

Text that starts with =, +, - or @ is written with a leading apostrophe so a spreadsheet doesn't run it as a formula.
"
	)
}

fn money(amount: Money) -> String {
	amount.to_string()
}

/// A text cell a spreadsheet can't run as a formula.
fn cell(text: &str) -> String {
	if text.starts_with(['=', '+', '-', '@', '\t', '\r']) {
		format!("'{text}")
	} else {
		text.to_owned()
	}
}

fn csv_error(error: impl std::fmt::Display) -> CoreError {
	CoreError::Internal(format!("CSV export failed: {error}"))
}

fn write_csv(
	header: &[&str],
	rows: impl IntoIterator<Item = Vec<String>>,
	cancel: &CancelToken,
) -> Result<Vec<u8>, CoreError> {
	let mut writer = csv::Writer::from_writer(Vec::new());
	writer.write_record(header).map_err(csv_error)?;
	for row in rows {
		cancel.advance(1)?;
		writer.write_record(&row).map_err(csv_error)?;
	}
	writer.into_inner().map_err(csv_error)
}

impl ExportProvider for CsvExport {
	fn id(&self) -> ProviderId {
		ProviderId::CSV
	}

	fn export_until(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
		cancel: &CancelToken,
	) -> Result<ExportArtifact, CoreError> {
		let losses = left_out_of_csv(data, &options.filings)
			.into_iter()
			.chain(interest_left_out(data, options.waiting_interest))
			.collect();
		let account_name = |id: &veritas_domain::AccountId| {
			data.accounts
				.get(id)
				.map(|a| a.name.clone())
				.unwrap_or_default()
		};
		let live = |row: &&Transaction| {
			!row.tombstone
				&& match &row.split {
					SplitRole::Child { parent } => data
						.transactions
						.get(parent)
						.is_some_and(|parent| !parent.tombstone),
					_ => true,
				}
		};
		let account_in_scope = |id: &veritas_domain::AccountId| {
			scope.accounts.as_ref().is_none_or(|set| set.contains(id))
		};
		let in_scope = |row: &Transaction| {
			account_in_scope(&row.account)
				&& scope.from.is_none_or(|from| row.date >= from)
				&& scope.to.is_none_or(|to| row.date <= to)
		};
		let mut rows: Vec<&Transaction> = data
			.transactions
			.values()
			.filter(live)
			.filter(|row| in_scope(row))
			.collect();
		rows.sort_by(|a, b| a.date.cmp(&b.date).then_with(|| a.id.cmp(&b.id)));
		let listed_accounts: Vec<&Account> = data
			.accounts
			.values()
			.filter(|a| !a.tombstone && account_in_scope(&a.id))
			.collect();
		let listed_categories: Vec<&Category> =
			data.categories.values().filter(|c| !c.tombstone).collect();
		let cells: Vec<&BudgetCell> = data
			.budget_cells
			.values()
			.filter(|cell| {
				data.categories
					.get(&cell.category)
					.is_some_and(|c| !c.tombstone)
			})
			.filter(|c| {
				scope.from.is_none_or(|from| c.month >= from.year_month())
					&& scope.to.is_none_or(|to| c.month <= to.year_month())
			})
			.collect();
		let counts = [
			rows.len(),
			listed_accounts.len(),
			listed_categories.len(),
			cells.len(),
		]
		.map(|rows| rows as u64);
		cancel.expect(counts.iter().sum::<u64>() * 2);
		let transactions = write_csv(
			&[
				"id",
				"account",
				"date",
				"payee",
				"category",
				"notes",
				"amount",
				"cleared",
				"reconciled",
				"starting_balance",
				"reconciliation_adjustment",
				"transfer_account",
				"transfer_id",
				"is_split_parent",
				"parent_id",
			],
			rows.iter().map(|row| {
				let payee_row = row
					.payee
					.as_ref()
					.map(|id| data.resolve_payee(id).unwrap_or(id))
					.and_then(|id| data.payees.get(id));
				let category = row
					.category
					.as_ref()
					.map(|id| data.resolve_category(id).unwrap_or(id))
					.and_then(|id| data.categories.get(id))
					.map(|c| c.name.clone())
					.unwrap_or_default();
				let transfer_account = payee_row
					.and_then(|p| p.transfer_account.as_ref())
					.map(account_name)
					.unwrap_or_default();
				let paired = row.transfer.as_ref().filter(|other_id| {
					data.transactions.get(*other_id).is_some_and(|other| {
						!other.tombstone
							&& other.transfer.as_ref() == Some(&row.id)
							&& other.amount.minor().checked_add(row.amount.minor()) == Some(0)
					})
				});
				let adjustment = data
					.transaction_meta
					.get(&row.id)
					.is_some_and(|meta| meta.adjustment);
				vec![
					row.id.to_string(),
					cell(&account_name(&row.account)),
					row.date.to_string(),
					cell(payee_row.map_or("", |p| p.name.as_str())),
					cell(&category),
					cell(row.notes.as_deref().unwrap_or_default()),
					money(row.amount),
					row.cleared.to_string(),
					row.reconciled.to_string(),
					row.starting_balance.to_string(),
					adjustment.to_string(),
					cell(&transfer_account),
					paired.map(ToString::to_string).unwrap_or_default(),
					(row.split == SplitRole::Parent).to_string(),
					match &row.split {
						SplitRole::Child { parent } => parent.to_string(),
						_ => String::new(),
					},
				]
			}),
			cancel,
		)?;
		let balance = |account: &veritas_domain::AccountId,
		               before: Option<CivilDate>,
		               upto: Option<CivilDate>| {
			data.transactions
				.values()
				.filter(live)
				.filter(|row| &row.account == account && row.split != SplitRole::Parent)
				.filter(|row| {
					before.is_none_or(|b| row.date < b) && upto.is_none_or(|u| row.date <= u)
				})
				.try_fold(Money::ZERO, |sum, row| sum.checked_add(row.amount))
		};
		let mut account_rows = Vec::new();
		for a in listed_accounts {
			let total = balance(&a.id, None, scope.to)?;
			let before = match scope.from {
				Some(from) => money(balance(&a.id, Some(from), None)?),
				None => String::new(),
			};
			account_rows.push(vec![
				a.id.to_string(),
				cell(&a.name),
				a.off_budget.to_string(),
				a.closed.to_string(),
				money(total),
				before,
			]);
		}
		let accounts = write_csv(
			&[
				"id",
				"name",
				"off_budget",
				"closed",
				"balance",
				"balance_before",
			],
			account_rows,
			cancel,
		)?;
		let group_name = |id: &veritas_domain::CategoryGroupId| {
			data.category_groups
				.get(id)
				.map(|g| g.name.clone())
				.unwrap_or_default()
		};
		let categories = write_csv(
			&["id", "name", "group", "hidden", "archived_on", "is_income"],
			listed_categories.into_iter().map(|c| {
				let archived = data
					.category_meta
					.get(&c.id)
					.and_then(|m| m.archived_on)
					.map(|d| d.to_string())
					.unwrap_or_default();
				vec![
					c.id.to_string(),
					cell(&c.name),
					cell(&group_name(&c.group)),
					c.hidden.to_string(),
					archived,
					c.is_income.to_string(),
				]
			}),
			cancel,
		)?;
		let budget = write_csv(
			&["month", "category", "budgeted", "category_id"],
			cells.into_iter().map(|c| {
				let name = data
					.categories
					.get(&c.category)
					.map(|c| c.name.clone())
					.unwrap_or_default();
				vec![
					c.month.to_string(),
					cell(&name),
					money(c.budgeted),
					c.category.to_string(),
				]
			}),
			cancel,
		)?;

		let currency = data
			.format
			.currency_code
			.clone()
			.unwrap_or_else(|| "the budget's currency".to_owned());
		let readme = readme(&currency);
		let mut archive = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
		let options =
			SimpleFileOptions::default().compression_method(zip::CompressionMethod::Deflated);
		let [transaction_count, account_count, category_count, cell_count] = counts;
		for (name, bytes, rows) in [
			("README.txt", readme.as_bytes(), 0),
			("transactions.csv", &transactions, transaction_count),
			("accounts.csv", &accounts, account_count),
			("categories.csv", &categories, category_count),
			("budget.csv", &budget, cell_count),
		] {
			archive.start_file(name, options).map_err(csv_error)?;
			archive.write_all(bytes).map_err(csv_error)?;
			cancel.advance(rows)?;
		}
		let bytes = archive.finish().map_err(csv_error)?.into_inner();
		Ok(ExportArtifact {
			file_name: "veritas-csv.zip".to_owned(),
			media_type: "application/zip",
			bytes,
			losses,
		})
	}
}
