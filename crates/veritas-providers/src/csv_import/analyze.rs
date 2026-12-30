//! A file read under a mapping: every record becomes a staged row, a refusal
//! with its reason, or a pending row left out (CSV-3 to CSV-5, CSV-8, CSV-9).

use std::collections::{BTreeMap, HashMap, HashSet};

use veritas_domain::{CivilDate, Money};

use super::date::{DateFormat, parse_date};
use super::mapping::{Layout, Mapping, Role};
use super::preset::Preset;
use super::read::{CsvFile, Record, width_reason};
use super::tags::{split_tags, with_tags};
use super::ynab_register;
use crate::amount::{AmountError, DecimalMark, parse_csv_parts};
use crate::{ImportError, LedgerBalance, StagedValue};

#[derive(Clone, Copy, Debug)]
pub struct Options {
	pub today: CivilDate,
	/// CSV-D1: tag Copilot's excluded rows `#excluded`.
	pub tag_excluded: bool,
}

#[derive(Clone, Debug, PartialEq, Eq, Hash)]
pub struct SourceAccount {
	pub name: String,
	pub mask: Option<String>,
}

impl SourceAccount {
	/// "Checking …1234": the mask reduced to its last four characters.
	pub fn label(&self) -> String {
		match &self.mask {
			Some(mask) => {
				let chars: Vec<char> = mask.chars().collect();
				let last: String = chars[chars.len().saturating_sub(4)..].iter().collect();
				format!("{} …{last}", self.name)
			}
			None => self.name.clone(),
		}
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ParsedRow {
	/// The record's number (`Record::number`).
	pub number: usize,
	pub date: CivilDate,
	/// After the sign switch (CSV-4.7).
	pub amount: i64,
	pub payee: Option<String>,
	pub imported_payee: Option<String>,
	/// The memo, then the tags (CSV-8.2).
	pub notes: Option<String>,
	pub category: Option<String>,
	pub parent_category: Option<String>,
	pub account: Option<usize>,
	pub id: Option<String>,
	/// As the file gave it, never negated (CSV-4.7).
	pub balance: Option<i64>,
	pub excluded: bool,
	pub recurring: bool,
	pub marked_transfer: bool,
	/// A YNAB register row whose payee is `Starting Balance` (CSV-9.7).
	pub starting_balance: bool,
	/// A YNAB register row whose memo says it is part of a split (CSV-9.7).
	pub split_part: bool,
	pub owner: bool,
	/// Tags of this row that were changed or left out to fit Veritas tag names (CL1, CL2).
	pub tags_changed: usize,
	pub tags_dropped: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RefusalKind {
	DateFormat,
	AmountTwoWays,
	Other,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Refusal {
	pub number: usize,
	pub kind: RefusalKind,
	pub reason: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Outcome {
	Row(Box<ParsedRow>),
	Refused(Refusal),
	/// A pending row, left out (L8).
	Pending,
}

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Line {
	pub text: String,
	pub rows: usize,
	pub money_in: i64,
	pub money_out: i64,
	/// Copilot's parent category, the first one a row of the line carried.
	pub parent: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Balance {
	pub offered: Option<LedgerBalance>,
	pub checked: usize,
	pub disagreeing: usize,
	/// CSV-4.8's notice: turning the switch on would make every pair agree.
	pub suggests_reversed: bool,
}

#[derive(Clone, Debug)]
pub struct Analysis {
	pub columns: Vec<String>,
	pub outcomes: Vec<Outcome>,
	pub accounts: Vec<SourceAccount>,
	pub tag_changed: usize,
	pub tag_dropped: usize,
	pub layout: Layout,
	pub reverse_signs: bool,
	pub has_balance_column: bool,
	pub has_accounts: bool,
	pub unmapped_columns: Vec<String>,
	/// A category column is mapped, so the category step applies (CSV-5.4).
	pub category_step: bool,
	/// What a value column says the account is worth (CSV-4.12).
	pub value: Option<StagedValue>,
}

struct Columns {
	/// An unmapped column headed exactly "category": its text is a hint only (CSV-5.4).
	category_hint: Option<usize>,
	date: Option<usize>,
	amount: Option<usize>,
	debit: Option<usize>,
	credit: Option<usize>,
	payee: Option<usize>,
	original: Option<usize>,
	memo: Option<usize>,
	category: Option<usize>,
	balance: Option<usize>,
	tags: Option<usize>,
	account: Option<usize>,
	id: Option<usize>,
	direction: Option<usize>,
	status: Option<usize>,
	excluded: Option<usize>,
	recurring: Option<usize>,
	kind: Option<usize>,
	mask: Option<usize>,
	parent: Option<usize>,
	owner: Option<usize>,
}

impl Columns {
	fn of(mapping: &Mapping, header: Option<&[String]>) -> Columns {
		let at = |role| mapping.column_of(role);
		let category_hint = header.and_then(|header| {
			header.iter().enumerate().position(|(place, cell)| {
				cell.eq_ignore_ascii_case("category")
					&& mapping.roles.get(place).copied().flatten().is_none()
			})
		});
		Columns {
			category_hint,
			date: at(Role::Date),
			amount: at(Role::Amount),
			debit: at(Role::Debit),
			credit: at(Role::Credit),
			payee: at(Role::Payee),
			original: at(Role::OriginalPayee),
			memo: at(Role::Memo),
			category: at(Role::Category),
			balance: at(Role::Balance),
			tags: at(Role::Tags),
			account: at(Role::Account),
			id: at(Role::Id),
			direction: at(Role::Direction),
			status: at(Role::Status),
			excluded: at(Role::Excluded),
			recurring: at(Role::Recurring),
			kind: at(Role::Kind),
			mask: at(Role::AccountMask),
			parent: at(Role::ParentCategory),
			owner: at(Role::Owner),
		}
	}
}

fn cell(record: &Record, column: Option<usize>) -> &str {
	column
		.and_then(|at| record.cells.get(at))
		.map_or("", String::as_str)
}

fn non_empty(text: &str) -> Option<String> {
	(!text.is_empty()).then(|| text.to_owned())
}

fn refuse(record: &Record, kind: RefusalKind, reason: impl Into<String>) -> Outcome {
	Outcome::Refused(Refusal {
		number: record.number,
		kind,
		reason: reason.into(),
	})
}

fn amount_failure(error: AmountError) -> (RefusalKind, &'static str) {
	match error {
		AmountError::NotANumber => (RefusalKind::Other, "its amount isn't a number"),
		AmountError::Ambiguous => (
			RefusalKind::AmountTwoWays,
			"its amount could be read two ways",
		),
		AmountError::FractionOfACent => (RefusalKind::Other, "its amount has a fraction of a cent"),
		AmountError::TooLarge => (RefusalKind::Other, "its amount is too large"),
	}
}

type Failure = (RefusalKind, String);

fn failure(error: AmountError) -> Failure {
	let (kind, reason) = amount_failure(error);
	(kind, reason.to_owned())
}

fn other(reason: &str) -> Failure {
	(RefusalKind::Other, reason.to_owned())
}

/// The signed amount of a record as the file gave it, before the switch.
fn given_amount(
	record: &Record,
	columns: &Columns,
	layout: Layout,
	mark: DecimalMark,
) -> Result<i64, Failure> {
	match layout {
		Layout::Signed => {
			let text = cell(record, columns.amount);
			if text.is_empty() {
				return Err(other("it has no amount"));
			}
			let (negative, magnitude) = parse_csv_parts(text, mark).map_err(failure)?;
			Ok(if negative { -magnitude } else { magnitude })
		}
		Layout::DebitCredit => {
			let debit = cell(record, columns.debit);
			let credit = cell(record, columns.credit);
			if debit.is_empty() && credit.is_empty() {
				return Err(other("it has no amount"));
			}
			let mut parts = [None, None];
			for (slot, text) in parts.iter_mut().zip([debit, credit]) {
				if text.is_empty() {
					continue;
				}
				let (negative, magnitude) = parse_csv_parts(text, mark).map_err(failure)?;
				if negative {
					return Err(other("a negative amount in a debit or credit column"));
				}
				*slot = Some(magnitude);
			}
			match parts {
				[Some(debit), Some(credit)] if debit != 0 && credit != 0 => {
					Err(other("it has both a debit and a credit"))
				}
				[Some(debit), Some(0)] | [Some(debit), None] => Ok(-debit),
				[Some(0), Some(credit)] | [None, Some(credit)] => Ok(credit),
				_ => Ok(0),
			}
		}
		Layout::Direction => {
			let text = cell(record, columns.amount);
			if text.is_empty() {
				return Err(other("it has no amount"));
			}
			let (negative, magnitude) = parse_csv_parts(text, mark).map_err(failure)?;
			if negative {
				return Err(other(
					"a negative amount where the type gives the direction",
				));
			}
			match cell(record, columns.direction).to_lowercase().as_str() {
				"debit" => Ok(-magnitude),
				"credit" => Ok(magnitude),
				_ => Err(other("its type isn't debit or credit")),
			}
		}
	}
}

struct Draft {
	row: ParsedRow,
	account: Option<SourceAccount>,
	changed: usize,
	dropped: usize,
}

fn read_record(
	record: &Record,
	columns: &Columns,
	mapping: &Mapping,
	options: &Options,
) -> Result<Draft, Failure> {
	let format: DateFormat = mapping.date_format.ok_or_else(|| {
		(
			RefusalKind::DateFormat,
			"its date format isn't chosen".to_owned(),
		)
	})?;
	let date_text = cell(record, columns.date);
	if date_text.is_empty() {
		return Err(other("it has no date"));
	}
	let date = parse_date(date_text, format, options.today).ok_or_else(|| {
		(
			RefusalKind::DateFormat,
			"its date doesn't match the format".to_owned(),
		)
	})?;
	let account = if columns.account.is_some() {
		let name = cell(record, columns.account);
		if name.is_empty() {
			return Err(other("it has no account"));
		}
		Some(SourceAccount {
			name: name.to_owned(),
			mask: non_empty(cell(record, columns.mask)),
		})
	} else {
		None
	};
	let layout = mapping.layout();
	let given = given_amount(record, columns, layout, mapping.decimal_mark)?;
	let amount = if layout == Layout::Signed && mapping.reverse_signs {
		-given
	} else {
		given
	};

	let ynab = mapping.preset == Some(Preset::Ynab);
	let payee_cell = cell(record, columns.payee);
	let original = cell(record, columns.original);
	let memo = cell(record, columns.memo);
	let (payee, notes) = if !payee_cell.is_empty() {
		(Some(payee_cell), non_empty(memo))
	} else if !original.is_empty() {
		(Some(original), non_empty(memo))
	} else if !memo.is_empty() {
		(Some(memo), None)
	} else {
		(None, None)
	};
	let imported_payee = if original.is_empty() {
		payee
	} else {
		Some(original)
	};

	let excluded = cell(record, columns.excluded).eq_ignore_ascii_case("true");
	let mut parsed_tags = split_tags(cell(record, columns.tags), mapping.tag_separator);
	if excluded && options.tag_excluded && !parsed_tags.tags.iter().any(|tag| tag == "excluded") {
		parsed_tags.tags.push("excluded".to_owned());
	}
	let balance = columns.balance.and_then(|at| {
		let text = record.cells.get(at)?;
		let (negative, magnitude) = parse_csv_parts(text, mapping.decimal_mark).ok()?;
		Some(if negative { -magnitude } else { magnitude })
	});
	Ok(Draft {
		row: ParsedRow {
			number: record.number,
			date,
			amount,
			payee: payee.map(str::to_owned),
			imported_payee: imported_payee.map(str::to_owned),
			notes: with_tags(notes, &parsed_tags.tags),
			category: non_empty(cell(record, columns.category.or(columns.category_hint))),
			parent_category: non_empty(cell(record, columns.parent)),
			account: None,
			id: non_empty(cell(record, columns.id)),
			balance,
			excluded,
			recurring: !cell(record, columns.recurring).is_empty(),
			marked_transfer: cell(record, columns.kind).eq_ignore_ascii_case("internal transfer"),
			starting_balance: ynab && ynab_register::is_starting_balance(payee_cell),
			split_part: ynab && ynab_register::is_split_part(memo),
			owner: !cell(record, columns.owner).is_empty(),
			tags_changed: parsed_tags.changed,
			tags_dropped: parsed_tags.dropped,
		},
		account,
		changed: parsed_tags.changed,
		dropped: parsed_tags.dropped,
	})
}

const TOO_BIG: &str =
	"The amounts in this file add up to more than we can hold, so we can't import it.";

pub fn analyze(
	file: &CsvFile,
	mapping: &Mapping,
	options: &Options,
) -> Result<Analysis, ImportError> {
	let columns = Columns::of(mapping, file.header.as_deref());
	let names = file.column_names();
	let mut account_index: HashMap<SourceAccount, usize> = HashMap::new();
	let mut analysis = Analysis {
		unmapped_columns: names
			.iter()
			.enumerate()
			.filter(|(at, _)| {
				mapping
					.roles
					.get(*at)
					.copied()
					.flatten()
					.is_none_or(|role| role == Role::Owner)
			})
			.map(|(_, name)| name.clone())
			.collect(),
		category_step: columns.category.is_some(),
		columns: names,
		outcomes: Vec::with_capacity(file.records.len()),
		accounts: Vec::new(),
		tag_changed: 0,
		tag_dropped: 0,
		layout: mapping.layout(),
		reverse_signs: mapping.reverse_signs,
		has_balance_column: columns.balance.is_some(),
		has_accounts: columns.account.is_some(),
		value: stated_value(file, mapping, &columns, options)?,
	};
	let mut absolute: i128 = 0;
	let records = if mapping.has_amount() {
		file.records.as_slice()
	} else {
		&[]
	};
	for record in records {
		if let Some(found) = record.wrong_width {
			analysis.outcomes.push(refuse(
				record,
				RefusalKind::Other,
				width_reason(found, file.columns),
			));
			continue;
		}
		if cell(record, columns.status).eq_ignore_ascii_case("pending") {
			analysis.outcomes.push(Outcome::Pending);
			continue;
		}
		match read_record(record, &columns, mapping, options) {
			Err((kind, reason)) => analysis.outcomes.push(refuse(record, kind, reason)),
			Ok(mut draft) => {
				absolute += i128::from(draft.row.amount.unsigned_abs());
				if absolute > i128::from(i64::MAX) {
					return Err(ImportError::Malformed(TOO_BIG.to_owned()));
				}
				analysis.tag_changed += draft.changed;
				analysis.tag_dropped += draft.dropped;
				draft.row.account = draft.account.map(|source| {
					if let Some(at) = account_index.get(&source) {
						return *at;
					}
					let at = analysis.accounts.len();
					account_index.insert(source.clone(), at);
					analysis.accounts.push(source);
					at
				});
				analysis.outcomes.push(Outcome::Row(Box::new(draft.row)));
			}
		}
	}
	if mapping.preset == Some(Preset::Ynab) {
		mark_ynab_transfers(&mut analysis);
	}
	Ok(analysis)
}

/// CSV-4.12: the account's value from its value column, on the latest date
/// the column has a value for, or over the whole file when there is no date
/// column. An account value must read the same on every such row; position
/// values are summed.
fn stated_value(
	file: &CsvFile,
	mapping: &Mapping,
	columns: &Columns,
	options: &Options,
) -> Result<Option<StagedValue>, ImportError> {
	let Some((at, positions)) = mapping.value_column() else {
		return Ok(None);
	};
	let mut cells: Vec<(Option<CivilDate>, usize, &str)> = Vec::new();
	for record in &file.records {
		if record.wrong_width.is_some()
			|| cell(record, columns.status).eq_ignore_ascii_case("pending")
		{
			continue;
		}
		let text = cell(record, Some(at));
		if text.is_empty() {
			continue;
		}
		let date = match (columns.date, mapping.date_format) {
			(Some(_), Some(format)) => {
				match parse_date(cell(record, columns.date), format, options.today) {
					Some(date) => Some(date),
					None => continue,
				}
			}
			_ => None,
		};
		cells.push((date, record.number, text));
	}
	let latest = cells.iter().filter_map(|(date, ..)| *date).max();
	let chosen: Vec<(usize, &str)> = cells
		.iter()
		.filter(|(date, ..)| *date == latest)
		.map(|(_, number, text)| (*number, *text))
		.collect();
	if chosen.is_empty() {
		return Err(ImportError::Malformed(
			"The value column has no value in it.".to_owned(),
		));
	}
	let mut amounts = Vec::with_capacity(chosen.len());
	for (number, text) in &chosen {
		let (negative, magnitude) = parse_csv_parts(text, mapping.decimal_mark).map_err(|_| {
			ImportError::Malformed(format!(
				"The value column has a cell that isn't an amount on row {number}."
			))
		})?;
		amounts.push(if negative { -magnitude } else { magnitude });
	}
	let value = if positions {
		amounts
			.iter()
			.try_fold(0i64, |sum, amount| sum.checked_add(*amount))
			.ok_or_else(|| ImportError::Malformed(TOO_BIG.to_owned()))?
	} else {
		let first = amounts[0];
		if amounts.iter().any(|amount| *amount != first) {
			return Err(ImportError::Malformed(match latest {
				Some(date) => format!(
					"The value column has different values on {}.",
					date.naive().format("%b %-d, %Y")
				),
				None => "The value column has different values.".to_owned(),
			}));
		}
		first
	};
	Ok(Some(StagedValue {
		date: latest,
		value: Some(Money::from_minor(value)),
		summed_rows: positions.then_some(amounts.len()),
		..StagedValue::default()
	}))
}

/// YNAB-7.4's marker: a payee `Transfer : X` where X is another account of the
/// file. Only a count for the review and the pair order, never a link (CSV-9.7).
fn mark_ynab_transfers(analysis: &mut Analysis) {
	let names: Vec<&str> = analysis
		.accounts
		.iter()
		.map(|account| account.name.as_str())
		.collect();
	let known: HashSet<&str> = names.iter().copied().collect();
	for outcome in &mut analysis.outcomes {
		let Outcome::Row(row) = outcome else { continue };
		let own = row.account.and_then(|at| names.get(at));
		let Some(target) = row
			.payee
			.as_deref()
			.and_then(ynab_register::transfer_target)
		else {
			continue;
		};
		if own.is_none_or(|own| *own != target) && known.contains(target) {
			row.marked_transfer = true;
		}
	}
}

impl Analysis {
	pub fn rows(&self) -> impl Iterator<Item = &ParsedRow> {
		self.outcomes.iter().filter_map(|outcome| match outcome {
			Outcome::Row(row) => Some(row.as_ref()),
			_ => None,
		})
	}

	pub fn refusals(&self) -> impl Iterator<Item = &Refusal> {
		self.outcomes.iter().filter_map(|outcome| match outcome {
			Outcome::Refused(refusal) => Some(refusal),
			_ => None,
		})
	}

	pub fn pending(&self) -> usize {
		self.outcomes
			.iter()
			.filter(|outcome| matches!(outcome, Outcome::Pending))
			.count()
	}

	/// Money in and money out of the readable rows, out as a positive figure.
	pub fn totals(&self) -> (i64, i64) {
		self.rows().fold((0, 0), |(money_in, money_out), row| {
			if row.amount >= 0 {
				(money_in + row.amount, money_out)
			} else {
				(money_in, money_out - row.amount)
			}
		})
	}

	/// CSV-4.7's first notice: every non-zero amount has one sign, as the
	/// file gave it, and the switch is off.
	pub fn all_one_sign(&self) -> bool {
		if self.layout != Layout::Signed || self.reverse_signs {
			return false;
		}
		let mut positive = 0;
		let mut negative = 0;
		for row in self.rows() {
			match row.amount.signum() {
				1 => positive += 1,
				-1 => negative += 1,
				_ => {}
			}
		}
		(positive > 0) != (negative > 0)
	}

	/// CSV-4.8: the statement balance and the check that earns it.
	pub fn balance(&self) -> Balance {
		let mut out = Balance {
			offered: None,
			checked: 0,
			disagreeing: 0,
			suggests_reversed: false,
		};
		if !self.has_balance_column || self.has_accounts {
			return out;
		}
		let readable: Vec<&ParsedRow> = self.rows().collect();
		let ascending = readable.windows(2).all(|pair| pair[0].date <= pair[1].date);
		let descending = readable.windows(2).all(|pair| pair[0].date >= pair[1].date);
		let offered_of = |row: Option<&&ParsedRow>| {
			row.and_then(|row| {
				row.balance.map(|amount| LedgerBalance {
					amount: Money::from_minor(amount),
					as_of: Some(row.date),
				})
			})
		};
		if let [only] = readable.as_slice() {
			out.offered = offered_of(Some(only));
			return out;
		}
		let oldest_first = match (ascending, descending) {
			(true, false) => true,
			(false, true) => false,
			_ => return out,
		};
		let mut all_flip = true;
		for window in self.outcomes.windows(2) {
			let (Outcome::Row(first), Outcome::Row(second)) = (&window[0], &window[1]) else {
				continue;
			};
			let (older, newer) = if oldest_first {
				(first, second)
			} else {
				(second, first)
			};
			let (Some(older_balance), Some(newer_balance)) = (older.balance, newer.balance) else {
				continue;
			};
			let moved = newer_balance - older_balance;
			out.checked += 1;
			if moved != newer.amount {
				out.disagreeing += 1;
			}
			if moved == newer.amount || moved != -newer.amount {
				all_flip = false;
			}
		}
		if out.disagreeing == 0 {
			out.offered = offered_of(if oldest_first {
				readable.last()
			} else {
				readable.first()
			});
		}
		out.suggests_reversed = self.layout == Layout::Signed
			&& !self.reverse_signs
			&& out.checked > 0
			&& out.disagreeing == out.checked
			&& all_flip;
		out
	}

	pub fn category_lines(&self) -> Vec<Line> {
		if !self.category_step {
			return Vec::new();
		}
		let mut order: Vec<String> = Vec::new();
		let mut lines: BTreeMap<String, Line> = BTreeMap::new();
		for row in self.rows() {
			let Some(text) = &row.category else { continue };
			let line = lines.entry(text.clone()).or_insert_with(|| {
				order.push(text.clone());
				Line {
					text: text.clone(),
					..Line::default()
				}
			});
			add_to(line, row);
			if line.parent.is_none() {
				line.parent.clone_from(&row.parent_category);
			}
		}
		order
			.into_iter()
			.filter_map(|text| lines.remove(&text))
			.collect()
	}

	pub fn account_lines(&self) -> Vec<Line> {
		let mut lines: Vec<Line> = self
			.accounts
			.iter()
			.map(|account| Line {
				text: account.label(),
				..Line::default()
			})
			.collect();
		for row in self.rows() {
			if let Some(line) = row.account.and_then(|at| lines.get_mut(at)) {
				add_to(line, row);
			}
		}
		lines
	}
}

fn add_to(line: &mut Line, row: &ParsedRow) {
	line.rows += 1;
	if row.amount >= 0 {
		line.money_in += row.amount;
	} else {
		line.money_out -= row.amount;
	}
}
