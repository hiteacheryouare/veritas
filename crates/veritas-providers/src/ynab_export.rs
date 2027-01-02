//! YNAB-compatible CSV export (D86 phase 5, YEX-1 and YEX-2): a zip of one
//! file per account in the five columns YNAB's file import reads, a reference
//! plan file and a README.

use std::collections::{BTreeMap, BTreeSet};
use std::io::Write;

use veritas_domain::{
	BudgetData, CancelToken, Category, CategoryGroupId, CategoryId, CoreError, Money, Pass,
	YearMonth,
};
use zip::write::SimpleFileOptions;

use crate::contents::{interest_left_out, left_out_of_ynab};
use crate::export_common::{
	AccountRows, Collected, collect, file_stems, guard, magnitude_text, shared_losses, signed_text,
};
use crate::plan::{Loss, LossKind};
use crate::{ExportArtifact, ExportOptions, ExportProvider, ExportScope, ProviderId};

const MONTH_NAMES: [&str; 12] = [
	"Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec",
];

/// One category's figures for one month, exactly as the Budget screen shows
/// them. The core reads them from its envelope sheet and passes them in, so
/// this crate never works out an envelope balance (YEX-D2, CLS-7).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PlanFigure {
	pub month: YearMonth,
	pub category: CategoryId,
	pub assigned: Money,
	pub activity: Money,
	pub available: Money,
}

/// `plan` is `None` when the caller has no Budget figures to pass in. The plan
/// file is then left out of the zip, along with its loss line.
#[derive(Clone, Debug, Default)]
pub struct YnabCsvExport {
	pub plan: Option<Vec<PlanFigure>>,
}

fn csv_error(error: impl std::fmt::Display) -> CoreError {
	CoreError::Internal(format!("YNAB export failed: {error}"))
}

fn write_csv(
	header: &[&str],
	rows: impl ExactSizeIterator<Item = Vec<String>>,
	mut pass: Pass<'_>,
) -> Result<Vec<u8>, CoreError> {
	let mut writer = csv::Writer::from_writer(Vec::new());
	writer.write_record(header).map_err(csv_error)?;
	for row in rows {
		pass.step()?;
		writer.write_record(&row).map_err(csv_error)?;
	}
	pass.finish()?;
	writer.into_inner().map_err(csv_error)
}

fn account_file(
	account: &AccountRows,
	guarded: &mut usize,
	cancel: &CancelToken,
) -> Result<Vec<u8>, CoreError> {
	let mut text = |text: &str| {
		let (text, changed) = guard(text);
		*guarded += usize::from(changed);
		text
	};
	write_csv(
		&["Date", "Payee", "Memo", "Outflow", "Inflow"],
		account.rows.iter().map(|row| {
			let (outflow, inflow) = if row.amount.minor() > 0 {
				(String::new(), magnitude_text(row.amount))
			} else {
				(magnitude_text(row.amount), String::new())
			};
			vec![
				row.date.to_string(),
				text(&row.payee),
				text(&row.notes),
				outflow,
				inflow,
			]
		}),
		cancel.pass(account.rows.len() as u64, account.rows.len()),
	)
}

fn month_text(month: YearMonth) -> String {
	let name = MONTH_NAMES
		.get(month.month().saturating_sub(1) as usize)
		.copied()
		.unwrap_or("Jan");
	format!("{name} {:04}", month.year())
}

fn plan_file(
	data: &BudgetData,
	figures: &[PlanFigure],
	guarded: &mut usize,
	cancel: &CancelToken,
) -> Result<Vec<u8>, CoreError> {
	let by_cell: BTreeMap<(YearMonth, &CategoryId), &PlanFigure> = figures
		.iter()
		.map(|figure| ((figure.month, &figure.category), figure))
		.collect();
	let months: BTreeSet<YearMonth> = figures.iter().map(|figure| figure.month).collect();
	let mut groups: Vec<_> = data
		.category_groups
		.values()
		.filter(|group| !group.tombstone && !group.is_income)
		.collect();
	groups.sort_by(|a, b| {
		a.sort_order
			.total_cmp(&b.sort_order)
			.then_with(|| a.id.cmp(&b.id))
	});
	let mut by_group: BTreeMap<&CategoryGroupId, Vec<&Category>> = BTreeMap::new();
	for category in data
		.categories
		.values()
		.filter(|c| !c.tombstone && !c.is_income)
	{
		by_group.entry(&category.group).or_default().push(category);
	}
	let mut categories = Vec::new();
	for group in groups {
		let mut mine = by_group.remove(&group.id).unwrap_or_default();
		mine.sort_by(|a, b| {
			a.sort_order
				.total_cmp(&b.sort_order)
				.then_with(|| a.id.cmp(&b.id))
		});
		categories.extend(mine.into_iter().map(|c| (group, c)));
	}
	let mut guarded_groups = BTreeSet::new();
	let mut guarded_categories = BTreeSet::new();
	let mut records = Vec::new();
	for month in months {
		for (group, category) in &categories {
			let Some(figure) = by_cell.get(&(month, &category.id)) else {
				continue;
			};
			if figure.assigned == Money::ZERO
				&& figure.activity == Money::ZERO
				&& figure.available == Money::ZERO
			{
				continue;
			}
			let archived = data
				.category_meta
				.get(&category.id)
				.is_some_and(|meta| meta.archived_on.is_some());
			let (group_name, group_guarded) = guard(&group.name);
			let (category_name, category_guarded) = guard(&category.name);
			if group_guarded {
				guarded_groups.insert(&group.id);
			}
			if category_guarded {
				guarded_categories.insert(&category.id);
			}
			records.push(vec![
				month_text(month),
				guard(&format!("{}/{}", group.name, category.name)).0,
				group_name,
				category_name,
				signed_text(figure.assigned),
				signed_text(figure.activity),
				signed_text(figure.available),
				(category.hidden || group.hidden).to_string(),
				archived.to_string(),
			]);
		}
	}
	*guarded += guarded_groups.len() + guarded_categories.len();
	let pass = cancel.pass(figures.len() as u64, records.len());
	write_csv(
		&[
			"Month",
			"Category Group/Category",
			"Category Group",
			"Category",
			"Assigned",
			"Activity",
			"Available",
			"Hidden",
			"Archived",
		],
		records.into_iter(),
		pass,
	)
}

fn one_line(text: &str) -> String {
	text.chars()
		.map(|c| if c.is_control() { ' ' } else { c })
		.collect()
}

struct ReadmeInput<'a> {
	currency: &'a str,
	scope: &'a ExportScope,
	files: &'a [(String, &'a AccountRows)],
	with_plan: bool,
	losses: &'a [Loss],
}

fn readme(input: &ReadmeInput<'_>) -> Result<String, CoreError> {
	let mut out = String::new();
	out.push_str(&format!(
		"Veritas export for YNAB\n\nAmounts are in {} and always have 2 decimals with a period, so 1500.00 is 1,500 in the currency's main unit. Import these files into a YNAB plan whose number format uses a period. Dates are YYYY-MM-DD with no time zone.\n\n",
		input.currency
	));
	out.push_str(
		"Accounts/{account}.csv\n  Date     The transaction's date.\n  Payee    The payee's name. A transfer is written as \"Transfer to {account}\" or \"Transfer from {account}\".\n  Memo     The transaction's notes.\n  Outflow  Money that left the account, as a positive number.\n  Inflow   Money that entered the account, as a positive number.\nA split is written as one row with its total.\nText that starts with =, +, -, @, a tab or a carriage return is written with a leading apostrophe so a spreadsheet doesn't run it as a formula. This covers payees and memos here, and the group and category names in the plan file.\n\n",
	);
	if input.with_plan {
		out.push_str(
			"Veritas Plan.csv\n  Month                     Mon YYYY.\n  Category Group/Category   The group and the category, joined with a slash.\n  Category Group, Category  The two names on their own.\n  Assigned, Activity, Available  The Budget screen's figures for that month, signed.\n  Hidden, Archived          true or false.\nIt is a reference for the envelopes. YNAB can't import it.\n\n",
		);
	}
	out.push_str("Check the result in YNAB\n");
	for (name, account) in input.files {
		out.push_str(&format!(
			"  {name}: {} rows, net total {} (the sum of Inflow minus the sum of Outflow).\n",
			account.rows.len(),
			signed_text(account.net()?)
		));
		if let Some(from) = input.scope.from {
			out.push_str(&format!(
				"    Rows before {from} aren't written. The account's balance before them is {}.\n",
				signed_text(account.balance_before)
			));
		}
		for (date, payee) in &account.openings {
			out.push_str(&format!(
				"    The row dated {date} with the payee \"{}\" is the account's opening balance.\n",
				one_line(payee)
			));
		}
	}
	out.push('\n');
	if !input.losses.is_empty() {
		out.push_str("What the files leave out\n");
		for loss in input.losses {
			out.push_str(&format!("  {}\n", loss.message));
		}
		out.push('\n');
	}
	out.push_str(
		"What YNAB does with an import, according to YNAB's help\n  Imported rows are matched with rows you entered when the amounts are exactly the same and the dates are within ten days.\n  Rows dated more than three days before your most recent reconciled transaction are left out on iOS, and on the web are not imported unless you tick the option to include older ones.\n  YNAB doesn't recommend importing transactions more than one year old.\n  YNAB skips imported transactions with the exact same date and amount to avoid duplicates, so the second of two identical purchases on one day may be left out.\n  A deleted import can't come back.\n",
	);
	Ok(out)
}

impl YnabCsvExport {
	/// The bytes of `Veritas Plan.csv`, or `None` when there are no figures.
	pub fn plan_csv(&self, data: &BudgetData) -> Result<Option<Vec<u8>>, CoreError> {
		self.plan
			.as_ref()
			.map(|figures| plan_file(data, figures, &mut 0, &CancelToken::default()))
			.transpose()
	}
}

impl ExportProvider for YnabCsvExport {
	fn id(&self) -> ProviderId {
		ProviderId::YNAB_CSV
	}

	fn export_until(
		&self,
		data: &BudgetData,
		scope: &ExportScope,
		options: &ExportOptions,
		cancel: &CancelToken,
	) -> Result<ExportArtifact, CoreError> {
		let Collected { accounts, counts } = collect(data, scope)?;
		let names: Vec<&str> = accounts.iter().map(|a| a.name.as_str()).collect();
		let stems = file_stems(&names);
		let mut guarded = 0usize;
		let mut files: Vec<(String, Vec<u8>, usize)> = Vec::new();
		let account_rows: usize = accounts.iter().map(|account| account.rows.len()).sum();
		let figures = self.plan.as_ref().map_or(0, Vec::len);
		cancel.expect((account_rows + figures) as u64 * 2);
		for (account, stem) in accounts.iter().zip(&stems) {
			files.push((
				format!("Accounts/{stem}.csv"),
				account_file(account, &mut guarded, cancel)?,
				account.rows.len(),
			));
		}
		if let Some(figures) = &self.plan {
			files.push((
				"Veritas Plan.csv".to_owned(),
				plan_file(data, figures, &mut guarded, cancel)?,
				figures.len(),
			));
		}

		let [xl2, xl3, xl4, xl10, xl11] = shared_losses(counts);
		let fixed = |kind, text: &str| Loss::new(kind, 1, text);
		let mut losses: Vec<Loss> = vec![fixed(
			LossKind::ExportCannotCarry,
			"Only each transaction's date, payee, memo and amount can go into YNAB by file, so envelopes, splits, budgets, flags and cleared marks stay out.",
		)];
		losses.extend(left_out_of_ynab(data, &options.filings));
		losses.extend(interest_left_out(data, options.waiting_interest));
		losses.extend(xl2);
		losses.extend(xl3.clone());
		losses.extend(xl4);
		if guarded > 0 {
			losses.push(Loss::new(
				LossKind::GuardedText,
				guarded,
				if guarded == 1 {
					"1 name or note started with a character spreadsheets read as a formula, so it starts with an apostrophe in the file.".to_owned()
				} else {
					format!(
						"{guarded} names or notes started with a character spreadsheets read as a formula, so they start with an apostrophe in the file."
					)
				},
			));
		}
		if self.plan.is_some() {
			losses.push(fixed(
				LossKind::PlanFileScope,
				"The plan file holds only the envelopes outside your income groups, so income and To Budget aren't in it. YNAB can't import a plan file.",
			));
		}
		losses.extend(xl10);
		losses.extend(xl11);
		if xl3.is_some() {
			losses.push(fixed(
				LossKind::TransferInYnab,
				"YNAB asks for a category on an outflow in a budget account and may file an uncategorized inflow as income. In YNAB, turn each transfer pair into a transfer, or leave the rows out.",
			));
		}

		let currency = data
			.format
			.currency_code
			.clone()
			.unwrap_or_else(|| "the budget's currency".to_owned());
		let listed: Vec<(String, &AccountRows)> = accounts
			.iter()
			.zip(&stems)
			.map(|(account, stem)| (format!("{stem}.csv"), account))
			.collect();
		let readme = readme(&ReadmeInput {
			currency: &currency,
			scope,
			files: &listed,
			with_plan: self.plan.is_some(),
			losses: &losses,
		})?;

		let mut archive = zip::ZipWriter::new(std::io::Cursor::new(Vec::new()));
		let options = SimpleFileOptions::default()
			.compression_method(zip::CompressionMethod::Deflated)
			.last_modified_time(zip::DateTime::default());
		files.push(("README.txt".to_owned(), readme.into_bytes(), 0));
		for (name, bytes, rows) in &files {
			archive.start_file(name, options).map_err(csv_error)?;
			archive.write_all(bytes).map_err(csv_error)?;
			cancel.advance(*rows as u64)?;
		}
		let bytes = archive.finish().map_err(csv_error)?.into_inner();
		Ok(ExportArtifact {
			file_name: "veritas-ynab.zip".to_owned(),
			media_type: "application/zip",
			bytes,
			losses,
		})
	}
}
