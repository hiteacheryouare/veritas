//! Which files the user chose and what each one is (docs/finance/ynab-import-export.md
//! YNAB-2.1 to YNAB-2.5): a zip or loose files, told apart by their headers.

use std::collections::BTreeSet;
use std::io::{Cursor, Read};

use crate::ImportError;
use crate::csv_import::read::{
	CsvFile, Delimiter, ReadOptions, normalize_header, propose_delimiter, read,
};
use crate::text::{MAX_INPUT_BYTES, decode_csv};

pub const MAX_ZIP_ENTRIES: usize = 8;

const REGISTER_NAME_SUFFIXES: [&str; 2] = ["register.csv", "register.tsv"];
const PLAN_NAME_SUFFIXES: [&str; 4] = ["plan.csv", "plan.tsv", "budget.csv", "budget.tsv"];

/// A file the user chose, and its name. The name is a hint and never decides alone.
#[derive(Clone, Copy, Debug)]
pub struct InputFile<'a> {
	pub name: &'a str,
	pub bytes: &'a [u8],
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Kind {
	Register,
	Plan,
}

impl Kind {
	fn word(self) -> &'static str {
		match self {
			Kind::Register => "register",
			Kind::Plan => "plan",
		}
	}
}

/// What a header line says the file is.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Looks {
	Register,
	Plan,
	YnabFour,
	Bank,
	Unknown,
}

const REGISTER_REQUIRED: [&str; 8] = [
	"account",
	"date",
	"payee",
	"category group",
	"category",
	"memo",
	"outflow",
	"inflow",
];
const REGISTER_OPTIONAL: [&str; 3] = ["flag", "cleared", "category group/category"];
const PLAN_REQUIRED: [&str; 5] = [
	"month",
	"category group",
	"category",
	"activity",
	"available",
];
const PLAN_OPTIONAL: [&str; 1] = ["category group/category"];

fn has(signature: &[String], name: &str) -> bool {
	signature.iter().any(|cell| cell == name)
}

fn looks_like(signature: &[String]) -> Looks {
	let ynab_four = has(signature, "check number") || has(signature, "running balance");
	if ynab_four
		&& has(signature, "account")
		&& has(signature, "payee")
		&& has(signature, "outflow")
		&& has(signature, "inflow")
	{
		return Looks::YnabFour;
	}
	if has(signature, "account")
		&& has(signature, "date")
		&& has(signature, "outflow")
		&& has(signature, "inflow")
	{
		return Looks::Register;
	}
	let amounts = ["assigned", "budgeted", "activity", "available"];
	if has(signature, "month")
		&& has(signature, "category")
		&& amounts.iter().any(|name| has(signature, name))
	{
		return Looks::Plan;
	}
	let bank_columns = ["amount", "debit", "credit", "description"];
	if has(signature, "date") && bank_columns.iter().any(|name| has(signature, name)) {
		return Looks::Bank;
	}
	Looks::Unknown
}

/// A file read into records, with where each wanted column sits.
#[derive(Clone, Debug)]
pub struct Table {
	pub name: String,
	pub delimiter: Delimiter,
	pub file: CsvFile,
	pub columns: Columns,
}

#[derive(Clone, Debug, Default)]
pub struct Columns {
	pub account: usize,
	pub date: usize,
	pub payee: usize,
	pub group: usize,
	pub category: usize,
	pub memo: usize,
	pub outflow: usize,
	pub inflow: usize,
	pub flag: Option<usize>,
	pub cleared: Option<usize>,
	pub month: usize,
	pub assigned: usize,
	pub activity: usize,
	pub available: usize,
	/// Headers neither required nor optional, as the file wrote them.
	pub extra: Vec<String>,
}

fn position(signature: &[String], name: &str) -> Option<usize> {
	signature.iter().position(|cell| cell == name)
}

fn extras(file: &CsvFile, known: &[&str]) -> Vec<String> {
	let Some(header) = file.header.as_ref() else {
		return Vec::new();
	};
	header
		.iter()
		.filter(|cell| !cell.is_empty())
		.filter(|cell| !known.contains(&normalize_header(cell).as_str()))
		.cloned()
		.collect()
}

fn register_columns(file: &CsvFile) -> Result<Columns, ImportError> {
	let signature = file.signature().unwrap_or_default();
	let missing: Vec<&str> = REGISTER_REQUIRED
		.iter()
		.copied()
		.filter(|name| !has(&signature, name))
		.collect();
	if !missing.is_empty() {
		return Err(ImportError::Malformed(format!(
			"The register file is missing required columns: {}.",
			missing.join(", ")
		)));
	}
	let at = |name: &str| position(&signature, name).unwrap_or_default();
	let known: Vec<&str> = REGISTER_REQUIRED
		.iter()
		.chain(&REGISTER_OPTIONAL)
		.copied()
		.collect();
	Ok(Columns {
		account: at("account"),
		date: at("date"),
		payee: at("payee"),
		group: at("category group"),
		category: at("category"),
		memo: at("memo"),
		outflow: at("outflow"),
		inflow: at("inflow"),
		flag: position(&signature, "flag"),
		cleared: position(&signature, "cleared"),
		extra: extras(file, &known),
		..Columns::default()
	})
}

/// Why a chosen plan file is refused as a whole (YNAB-2.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum PlanRefusal {
	MissingColumns(Vec<String>),
	NoMonths,
}

fn plan_columns(file: &CsvFile) -> Result<Columns, PlanRefusal> {
	let signature = file.signature().unwrap_or_default();
	let mut missing: Vec<String> = PLAN_REQUIRED
		.iter()
		.filter(|name| !has(&signature, name))
		.map(|name| (*name).to_owned())
		.collect();
	let amount = ["assigned", "budgeted"]
		.into_iter()
		.find(|name| has(&signature, name));
	if amount.is_none() {
		missing.push("assigned".to_owned());
	}
	if !missing.is_empty() {
		return Err(PlanRefusal::MissingColumns(missing));
	}
	let at = |name: &str| position(&signature, name).unwrap_or_default();
	let known: Vec<&str> = PLAN_REQUIRED
		.iter()
		.chain(&PLAN_OPTIONAL)
		.copied()
		.chain(["assigned", "budgeted"])
		.collect();
	Ok(Columns {
		month: at("month"),
		group: at("category group"),
		category: at("category"),
		activity: at("activity"),
		available: at("available"),
		assigned: amount.map_or(0, at),
		extra: extras(file, &known),
		..Columns::default()
	})
}

#[derive(Clone, Debug)]
pub enum PlanFile {
	Read(Table),
	Refused { name: String, reason: PlanRefusal },
}

/// The chosen files, each checked by its header.
#[derive(Clone, Debug)]
pub struct Opened {
	pub register: Table,
	pub plan: Option<PlanFile>,
}

fn name_kind(name: &str) -> Option<Kind> {
	let lower = name.to_lowercase();
	if REGISTER_NAME_SUFFIXES.iter().any(|s| lower.ends_with(s)) {
		Some(Kind::Register)
	} else if PLAN_NAME_SUFFIXES.iter().any(|s| lower.ends_with(s)) {
		Some(Kind::Plan)
	} else {
		None
	}
}

fn is_zip(file: &InputFile<'_>) -> bool {
	file.bytes.starts_with(b"PK\x03\x04")
		|| file.bytes.starts_with(b"PK\x05\x06")
		|| file.name.to_lowercase().ends_with(".zip")
}

fn is_junk(name: &str) -> bool {
	let last = name.rsplit('/').next().unwrap_or(name);
	name.starts_with("__MACOSX/") || last.starts_with("._") || last == ".DS_Store"
}

struct Owned {
	name: String,
	bytes: Vec<u8>,
}

fn unzip(file: &InputFile<'_>, limit: usize, spent: &mut usize) -> Result<Vec<Owned>, ImportError> {
	let unreadable =
		|| ImportError::Malformed(format!("Veritas couldn't read {} as a zip.", file.name));
	let mut archive = zip::ZipArchive::new(Cursor::new(file.bytes)).map_err(|_| unreadable())?;
	if archive.len() > MAX_ZIP_ENTRIES {
		return Err(ImportError::Malformed(format!(
			"{} holds more than {MAX_ZIP_ENTRIES} files. A YNAB export holds two.",
			file.name
		)));
	}
	let mut out = Vec::new();
	for at in 0..archive.len() {
		let mut entry = archive.by_index(at).map_err(|_| unreadable())?;
		let name = entry.name().map_err(|_| unreadable())?.into_owned();
		if entry.is_dir() || is_junk(&name) {
			continue;
		}
		if usize::try_from(entry.size()).map_or(true, |size| size > limit) {
			return Err(ImportError::TooLarge {
				megabytes: (entry.size() / (1024 * 1024)).max(1),
			});
		}
		let room = limit.saturating_sub(*spent);
		let mut bytes = Vec::new();
		(&mut entry)
			.take(room as u64 + 1)
			.read_to_end(&mut bytes)
			.map_err(|_| unreadable())?;
		if bytes.len() > room {
			return Err(ImportError::TooLarge {
				megabytes: (limit / (1024 * 1024)) as u64,
			});
		}
		*spent += bytes.len();
		out.push(Owned { name, bytes });
	}
	Ok(out)
}

fn expand(files: &[InputFile<'_>], limit: usize) -> Result<Vec<Owned>, ImportError> {
	if files.len() > MAX_ZIP_ENTRIES {
		return Err(ImportError::Malformed(format!(
			"Choose at most {MAX_ZIP_ENTRIES} files. A YNAB export is a zip, or the register and plan files."
		)));
	}
	let mut out = Vec::new();
	let mut spent = 0usize;
	for file in files {
		if is_zip(file) {
			out.extend(unzip(file, limit, &mut spent)?);
		} else {
			spent += file.bytes.len();
			if spent > limit {
				return Err(ImportError::TooLarge {
					megabytes: (limit / (1024 * 1024)) as u64,
				});
			}
			out.push(Owned {
				name: file.name.to_owned(),
				bytes: file.bytes.to_vec(),
			});
		}
	}
	Ok(out)
}

fn table_of(owned: &Owned) -> Result<(Delimiter, CsvFile), ImportError> {
	let text = decode_csv(&owned.bytes)?.text;
	let delimiter = propose_delimiter(&text).ok_or_else(|| {
		ImportError::Malformed(format!(
			"Veritas couldn't tell how the cells in {} are separated.",
			owned.name
		))
	})?;
	let file = read(
		&text,
		ReadOptions {
			delimiter,
			has_header: true,
			skip_first: 0,
			skip_last: 0,
		},
	)?;
	Ok((delimiter, file))
}

fn refusal_for(name: &str, named: Option<Kind>, looks: Looks) -> Option<String> {
	match (named, looks) {
		(_, Looks::YnabFour) => {
			Some("This looks like a YNAB 4 export. Veritas reads YNAB's current export.".to_owned())
		}
		(_, Looks::Bank) => Some(format!("{name} looks like a bank file, not a YNAB export.")),
		(_, Looks::Unknown) => Some(format!("Veritas doesn't recognize {name} as a YNAB file.")),
		(Some(Kind::Register), Looks::Plan) | (Some(Kind::Plan), Looks::Register) => {
			let (named, looks) = match named {
				Some(kind) => (
					kind.word(),
					if kind == Kind::Register {
						"plan"
					} else {
						"register"
					},
				),
				None => ("", ""),
			};
			Some(format!(
				"{name} is named like the {named} file but looks like the {looks} file."
			))
		}
		_ => None,
	}
}

/// Opens what the user chose (YNAB-2.1). A file that doesn't fit is refused
/// with what it looks like; a plan file that fits but lacks a required column
/// or any readable month is kept aside, because the import goes on without it.
pub fn open(files: &[InputFile<'_>]) -> Result<Opened, ImportError> {
	open_up_to(files, MAX_INPUT_BYTES)
}

pub fn open_up_to(files: &[InputFile<'_>], limit: usize) -> Result<Opened, ImportError> {
	let owned = expand(files, limit)?;
	if owned.is_empty() {
		return Err(ImportError::Empty);
	}
	let mut register: Option<Table> = None;
	let mut plan: Option<PlanFile> = None;
	for file in &owned {
		let named = name_kind(&file.name);
		let (delimiter, csv) = table_of(file)?;
		let signature = csv.signature().unwrap_or_default();
		let looks = looks_like(&signature);
		if let Some(message) = refusal_for(&file.name, named, looks) {
			return Err(ImportError::Malformed(message));
		}
		match looks {
			Looks::Register => {
				if register.is_some() {
					return Err(ImportError::Malformed(
						"More than one register file was chosen. Choose one.".to_owned(),
					));
				}
				let columns = register_columns(&csv)?;
				register = Some(Table {
					name: file.name.clone(),
					delimiter,
					file: csv,
					columns,
				});
			}
			Looks::Plan => {
				if plan.is_some() {
					return Err(ImportError::Malformed(
						"More than one plan file was chosen. Choose one.".to_owned(),
					));
				}
				plan = Some(match plan_columns(&csv) {
					Ok(columns) => PlanFile::Read(Table {
						name: file.name.clone(),
						delimiter,
						file: csv,
						columns,
					}),
					Err(reason) => PlanFile::Refused {
						name: file.name.clone(),
						reason,
					},
				});
			}
			Looks::YnabFour | Looks::Bank | Looks::Unknown => {}
		}
	}
	let register = register.ok_or_else(|| {
		ImportError::Malformed(
			"The register file is missing. Choose the file whose name ends in Register.csv or Register.tsv."
				.to_owned(),
		)
	})?;
	if register.file.records.is_empty() {
		return Err(ImportError::Malformed(
			"The register file has no transactions.".to_owned(),
		));
	}
	Ok(Opened { register, plan })
}

/// Every header neither required nor optional, once each, register first.
pub fn extra_columns(opened: &Opened) -> Vec<String> {
	let mut seen = BTreeSet::new();
	let mut out = Vec::new();
	let plan = match &opened.plan {
		Some(PlanFile::Read(table)) => Some(table),
		_ => None,
	};
	for table in std::iter::once(&opened.register).chain(plan) {
		for name in &table.columns.extra {
			if seen.insert(normalize_header(name)) {
				out.push(name.clone());
			}
		}
	}
	out
}

#[cfg(test)]
mod tests {
	use super::*;

	fn file<'a>(name: &'a str, text: &'a str) -> InputFile<'a> {
		InputFile {
			name,
			bytes: text.as_bytes(),
		}
	}

	const REGISTER: &str = "Account,Flag,Date,Payee,Category Group/Category,Category Group,Category,Memo,Outflow,Inflow,Cleared\nCHK,,01/02/2026,Shop,,Bills,Rent,,$5.00,$0.00,Cleared\n";
	const PLAN: &str = "Month,Category Group/Category,Category Group,Category,Assigned,Activity,Available\nJan 2026,Bills: Rent,Bills,Rent,$5.00,-$5.00,$0.00\n";

	#[test]
	fn two_loose_files_are_told_apart_by_their_headers() {
		let opened = open(&[
			file("a - Plan.csv", PLAN),
			file("a - Register.csv", REGISTER),
		])
		.unwrap();
		assert_eq!(opened.register.file.records.len(), 1);
		assert!(matches!(opened.plan, Some(PlanFile::Read(_))));
	}

	#[test]
	fn a_register_alone_is_enough() {
		let opened = open(&[file("Register.csv", REGISTER)]).unwrap();
		assert!(opened.plan.is_none());
	}

	#[test]
	fn a_ynab_4_register_is_refused_by_name() {
		let text = "Account,Flag,Check Number,Date,Payee,Category,Master Category,Sub Category,Memo,Outflow,Inflow,Cleared,Running Balance\nA,,,01/02/2026,P,,,,,1,0,C,1\n";
		let error = open(&[file("Register.csv", text)]).unwrap_err();
		assert_eq!(
			error.to_string(),
			"This looks like a YNAB 4 export. Veritas reads YNAB's current export."
		);
	}

	#[test]
	fn a_bank_file_and_a_swapped_name_are_refused_with_what_they_look_like() {
		let bank = "Date,Description,Amount\n01/02/2026,Shop,-5\n";
		let error = open(&[file("Register.csv", bank)]).unwrap_err();
		assert!(
			error.to_string().contains("looks like a bank file"),
			"{error}"
		);
		let error = open(&[file("Register.csv", PLAN)]).unwrap_err();
		assert!(
			error
				.to_string()
				.contains("named like the register file but looks like the plan file"),
			"{error}"
		);
	}

	#[test]
	fn a_register_missing_columns_lists_them_and_a_plan_missing_one_is_set_aside() {
		let text =
			"Account,Date,Payee,Category Group,Category,Outflow,Inflow\nA,01/02/2026,P,,,1,0\n";
		let error = open(&[file("Register.csv", text)]).unwrap_err();
		assert_eq!(
			error.to_string(),
			"The register file is missing required columns: memo."
		);
		let plan = "Month,Category Group,Category,Assigned,Activity\nJan 2026,A,B,1,1\n";
		let opened = open(&[file("Register.csv", REGISTER), file("Plan.csv", plan)]).unwrap();
		assert!(matches!(
			opened.plan,
			Some(PlanFile::Refused {
				reason: PlanRefusal::MissingColumns(ref names),
				..
			}) if names == &["available".to_owned()]
		));
	}

	#[test]
	fn the_old_budgeted_header_is_the_assigned_column() {
		let plan =
			"Month,Category Group,Category,Budgeted,Activity,Available\nJan 2026,A,B,1,1,1\n";
		let opened = open(&[file("Register.csv", REGISTER), file("Budget.csv", plan)]).unwrap();
		assert!(matches!(opened.plan, Some(PlanFile::Read(_))));
	}

	#[test]
	fn two_registers_and_no_register_are_refused() {
		assert!(
			open(&[
				file("Register.csv", REGISTER),
				file("Other Register.csv", REGISTER)
			])
			.is_err()
		);
		assert!(open(&[file("Plan.csv", PLAN)]).is_err());
		assert!(open(&[]).is_err());
	}

	#[test]
	fn other_columns_are_listed_once() {
		let text = "Account,Date,Payee,Category Group,Category,Memo,Outflow,Inflow,Notes\nA,01/02/2026,P,,,,1,0,x\n";
		let plan = "Month,Category Group,Category,Assigned,Activity,Available,notes\nJan 2026,A,B,1,1,1,y\n";
		let opened = open(&[file("Register.csv", text), file("Plan.csv", plan)]).unwrap();
		assert_eq!(extra_columns(&opened), ["Notes"]);
	}

	fn zip_of(entries: &[(&str, &[u8])]) -> Vec<u8> {
		use std::io::Write;
		let mut archive = zip::ZipWriter::new(Cursor::new(Vec::new()));
		for (name, bytes) in entries {
			archive
				.start_file(*name, zip::write::SimpleFileOptions::default())
				.unwrap();
			archive.write_all(bytes).unwrap();
		}
		archive.finish().unwrap().into_inner()
	}

	#[test]
	fn a_zip_is_read_in_memory_by_suffix_and_macos_junk_is_skipped() {
		let bytes = zip_of(&[
			("__MACOSX/._x - Register.csv", b"junk"),
			("x - Register.csv", REGISTER.as_bytes()),
			("x - Plan.csv", PLAN.as_bytes()),
		]);
		let opened = open(&[InputFile {
			name: "export.zip",
			bytes: &bytes,
		}])
		.unwrap();
		assert!(matches!(opened.plan, Some(PlanFile::Read(_))));
	}

	#[test]
	fn a_hostile_zip_is_a_typed_error() {
		let many: Vec<(String, Vec<u8>)> = (0..9)
			.map(|n| (format!("{n}.csv"), b"a".to_vec()))
			.collect();
		let refs: Vec<(&str, &[u8])> = many
			.iter()
			.map(|(n, b)| (n.as_str(), b.as_slice()))
			.collect();
		let bytes = zip_of(&refs);
		let error = open(&[InputFile {
			name: "a.zip",
			bytes: &bytes,
		}])
		.unwrap_err();
		assert!(error.to_string().contains("more than 8 files"), "{error}");

		let bytes = zip_of(&[("../../etc/Register.csv", REGISTER.as_bytes())]);
		assert!(
			open(&[InputFile {
				name: "a.zip",
				bytes: &bytes
			}])
			.is_ok()
		);

		let big = vec![b'a'; 4096];
		let bytes = zip_of(&[("Register.csv", &big)]);
		let error = open_up_to(
			&[InputFile {
				name: "a.zip",
				bytes: &bytes,
			}],
			1024,
		)
		.unwrap_err();
		assert!(matches!(error, ImportError::TooLarge { .. }), "{error}");

		let bytes = zip_of(&[
			("a - Register.csv", REGISTER.as_bytes()),
			("b - Register.csv", REGISTER.as_bytes()),
		]);
		assert!(
			open(&[InputFile {
				name: "a.zip",
				bytes: &bytes
			}])
			.is_err()
		);

		assert!(
			open(&[InputFile {
				name: "a.zip",
				bytes: b"PK\x03\x04garbage"
			}])
			.is_err()
		);
	}
}
