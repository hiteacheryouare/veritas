//! A mapping (CSV-1) and the saved mappings kept in the budget (CSV-6).
//! Nothing from a row is ever part of either.

use std::collections::HashMap;

use serde_json::{Value, json};

use super::date::DateFormat;
use super::preset::Preset;
use super::read::{Delimiter, ReadOptions, after_lines, decode_text, read};
use crate::DecimalMark;

pub const MAPPING_NAME_MAX_CHARS: usize = 100;

/// What the user says a column is. The last eight are the columns of the
/// app exports and are set by their presets only (CSV-D3).
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Role {
	Date,
	Amount,
	Debit,
	Credit,
	Payee,
	OriginalPayee,
	Memo,
	Category,
	Balance,
	Tags,
	Account,
	Id,
	Direction,
	Status,
	Excluded,
	Recurring,
	Kind,
	AccountMask,
	ParentCategory,
	Owner,
	/// CSV-4.12: the account's whole value, repeated on its rows.
	AccountValue,
	/// CSV-4.12: one position's value per row, summed.
	PositionValue,
}

impl Role {
	pub const GENERIC: [Role; 14] = [
		Role::Date,
		Role::Amount,
		Role::Debit,
		Role::Credit,
		Role::Payee,
		Role::OriginalPayee,
		Role::Memo,
		Role::Category,
		Role::Balance,
		Role::Tags,
		Role::Account,
		Role::Id,
		Role::AccountValue,
		Role::PositionValue,
	];

	const PRESET_ONLY: [Role; 8] = [
		Role::Direction,
		Role::Status,
		Role::Excluded,
		Role::Recurring,
		Role::Kind,
		Role::AccountMask,
		Role::ParentCategory,
		Role::Owner,
	];

	pub fn is_generic(self) -> bool {
		!Role::PRESET_ONLY.contains(&self)
	}

	pub fn id(self) -> &'static str {
		match self {
			Role::Date => "date",
			Role::Amount => "amount",
			Role::Debit => "debit",
			Role::Credit => "credit",
			Role::Payee => "payee",
			Role::OriginalPayee => "original_payee",
			Role::Memo => "memo",
			Role::Category => "category",
			Role::Balance => "balance",
			Role::Tags => "tags",
			Role::Account => "account",
			Role::Id => "id",
			Role::Direction => "direction",
			Role::Status => "status",
			Role::Excluded => "excluded",
			Role::Recurring => "recurring",
			Role::Kind => "kind",
			Role::AccountMask => "account_mask",
			Role::ParentCategory => "parent_category",
			Role::Owner => "owner",
			Role::AccountValue => "account_value",
			Role::PositionValue => "position_value",
		}
	}

	pub fn parse(id: &str) -> Option<Role> {
		Role::GENERIC
			.into_iter()
			.chain(Role::PRESET_ONLY)
			.find(|role| role.id() == id)
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TagSeparator {
	Comma,
	Semicolon,
	Pipe,
	Space,
	Whole,
}

impl TagSeparator {
	pub fn id(self) -> &'static str {
		match self {
			TagSeparator::Comma => "comma",
			TagSeparator::Semicolon => "semicolon",
			TagSeparator::Pipe => "pipe",
			TagSeparator::Space => "space",
			TagSeparator::Whole => "whole",
		}
	}

	pub fn parse(id: &str) -> Option<TagSeparator> {
		[
			TagSeparator::Comma,
			TagSeparator::Semicolon,
			TagSeparator::Pipe,
			TagSeparator::Space,
			TagSeparator::Whole,
		]
		.into_iter()
		.find(|separator| separator.id() == id)
	}
}

pub fn decimal_mark_id(mark: DecimalMark) -> &'static str {
	match mark {
		DecimalMark::Automatic => "automatic",
		DecimalMark::Point => "point",
		DecimalMark::Comma => "comma",
	}
}

pub fn parse_decimal_mark(id: &str) -> Option<DecimalMark> {
	[
		DecimalMark::Automatic,
		DecimalMark::Point,
		DecimalMark::Comma,
	]
	.into_iter()
	.find(|mark| decimal_mark_id(*mark) == id)
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Mapping {
	pub delimiter: Option<Delimiter>,
	pub has_header: bool,
	pub skip_first: usize,
	pub skip_last: usize,
	/// The role of each column, by position.
	pub roles: Vec<Option<Role>>,
	pub date_format: Option<DateFormat>,
	pub decimal_mark: DecimalMark,
	pub reverse_signs: bool,
	pub tag_separator: TagSeparator,
	pub preset: Option<Preset>,
}

impl Default for Mapping {
	fn default() -> Self {
		Mapping {
			delimiter: None,
			has_header: true,
			skip_first: 0,
			skip_last: 0,
			roles: Vec::new(),
			date_format: None,
			decimal_mark: DecimalMark::Automatic,
			reverse_signs: false,
			tag_separator: TagSeparator::Comma,
			preset: None,
		}
	}
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Layout {
	/// One column, signed (CSV-4.5).
	Signed,
	/// A debit column and a credit column (CSV-4.6).
	DebitCredit,
	/// An unsigned amount and a debit or credit word, Mint's (CSV-9.1).
	Direction,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum MappingProblem {
	NoDate,
	NoAmount,
	AmountAndDebitCredit,
	DebitWithoutCredit,
	RoleUsedTwice(Role),
	NoDateFormat,
	NoAccount,
	DirectionWithoutAmount,
	/// CSV-4.12: one value column at most.
	TwoValueColumns,
	/// CSV-4.12: a value column sets one account's value, so not an app export.
	ValueWithAccounts,
}

impl Mapping {
	pub fn read_options(&self) -> Option<ReadOptions> {
		Some(ReadOptions {
			delimiter: self.delimiter?,
			has_header: self.has_header,
			skip_first: self.skip_first,
			skip_last: self.skip_last,
		})
	}

	pub fn column_of(&self, role: Role) -> Option<usize> {
		self.roles.iter().position(|set| *set == Some(role))
	}

	pub fn layout(&self) -> Layout {
		if self.column_of(Role::Debit).is_some() || self.column_of(Role::Credit).is_some() {
			Layout::DebitCredit
		} else if self.column_of(Role::Direction).is_some() {
			Layout::Direction
		} else {
			Layout::Signed
		}
	}

	/// The value column and whether it holds positions (CSV-4.12).
	pub fn value_column(&self) -> Option<(usize, bool)> {
		self.column_of(Role::AccountValue)
			.map(|at| (at, false))
			.or_else(|| self.column_of(Role::PositionValue).map(|at| (at, true)))
	}

	/// Whether rows are read at all: a file with only a value column stages none.
	pub fn has_amount(&self) -> bool {
		[Role::Amount, Role::Debit, Role::Credit]
			.into_iter()
			.any(|role| self.column_of(role).is_some())
	}

	/// Whether the account step applies: an app export, or a mapped account column.
	pub fn has_accounts(&self) -> bool {
		self.column_of(Role::Account).is_some()
	}

	/// Everything that keeps the mapper from continuing (CSV-3.2), except the
	/// preview, which the user must also have seen.
	pub fn problems(&self) -> Vec<MappingProblem> {
		let mut out = Vec::new();
		for (at, role) in self.roles.iter().enumerate() {
			if let Some(role) = role
				&& self
					.roles
					.get(..at)
					.is_some_and(|before| before.contains(&Some(*role)))
				&& !out.contains(&MappingProblem::RoleUsedTwice(*role))
			{
				out.push(MappingProblem::RoleUsedTwice(*role));
			}
		}
		let valued = self.value_column().is_some();
		if self.column_of(Role::AccountValue).is_some()
			&& self.column_of(Role::PositionValue).is_some()
		{
			out.push(MappingProblem::TwoValueColumns);
		}
		if valued && self.has_accounts() {
			out.push(MappingProblem::ValueWithAccounts);
		}
		let dated = self.column_of(Role::Date).is_some();
		if !dated && !(valued && !self.has_amount()) {
			out.push(MappingProblem::NoDate);
		}
		let amount = self.column_of(Role::Amount).is_some();
		let debit = self.column_of(Role::Debit).is_some();
		let credit = self.column_of(Role::Credit).is_some();
		if self.column_of(Role::Direction).is_some() && !amount {
			out.push(MappingProblem::DirectionWithoutAmount);
		}
		match (amount, debit, credit) {
			(false, false, false) if valued => {}
			(false, false, false) => out.push(MappingProblem::NoAmount),
			(true, true, _) | (true, _, true) => out.push(MappingProblem::AmountAndDebitCredit),
			(false, true, false) | (false, false, true) => {
				out.push(MappingProblem::DebitWithoutCredit);
			}
			_ => {}
		}
		if self.preset.is_some() && !self.has_accounts() {
			out.push(MappingProblem::NoAccount);
		}
		if self.date_format.is_none() && dated {
			out.push(MappingProblem::NoDateFormat);
		}
		out
	}
}

/// One mapping the user saved (CSV-6.1).
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct SavedMapping {
	pub id: String,
	pub name: String,
	pub signature: Vec<String>,
	pub mapping: Mapping,
	/// The role of each column by its normalized header text, so the mapping
	/// can be started from for a file with other columns (CSV-6.2).
	pub headers: Vec<(String, Role)>,
	pub account_id: Option<String>,
}

pub fn clean_name(name: &str) -> Result<String, &'static str> {
	let name = name.trim();
	if name.is_empty() {
		return Err("Name the mapping.");
	}
	if name.chars().any(|c| c == '\n' || c == '\r') {
		return Err("Put the mapping's name on one line.");
	}
	if name.chars().count() > MAPPING_NAME_MAX_CHARS {
		return Err("Keep the mapping's name to 100 characters.");
	}
	Ok(name.to_owned())
}

fn opt_string(value: &Option<String>) -> Value {
	value.as_ref().map_or(Value::Null, |text| json!(text))
}

impl SavedMapping {
	/// A mapping built from the one the user confirmed, for a file whose
	/// header has `signature`. The header texts come from that signature.
	pub fn new(
		id: String,
		name: String,
		signature: Vec<String>,
		mapping: Mapping,
		account_id: Option<String>,
	) -> SavedMapping {
		let headers = if mapping.has_header {
			signature
				.iter()
				.zip(&mapping.roles)
				.filter_map(|(header, role)| role.map(|role| (header.clone(), role)))
				.collect()
		} else {
			Vec::new()
		};
		SavedMapping {
			id,
			name,
			signature,
			mapping,
			headers,
			account_id,
		}
	}

	fn to_json(&self) -> Value {
		let mapping = &self.mapping;
		let columns: Vec<Value> = mapping
			.roles
			.iter()
			.enumerate()
			.filter_map(|(position, role)| {
				let role = (*role)?;
				let header = if mapping.has_header {
					self.signature.get(position).cloned()
				} else {
					None
				};
				Some(json!({
					"position": position,
					"header": header,
					"role": role.id(),
				}))
			})
			.collect();
		json!({
			"id": self.id,
			"name": self.name,
			"version": 1,
			"signature": self.signature,
			"delimiter": mapping.delimiter.map(Delimiter::id),
			"has_header": mapping.has_header,
			"skip_first": mapping.skip_first,
			"skip_last": mapping.skip_last,
			"columns": columns,
			"column_count": mapping.roles.len(),
			"date_format": mapping.date_format.map(DateFormat::id),
			"decimal_mark": decimal_mark_id(mapping.decimal_mark),
			"reverse_signs": mapping.reverse_signs,
			"tag_separator": mapping.tag_separator.id(),
			"account_id": opt_string(&self.account_id),
			"preset": mapping.preset.map(Preset::id),
		})
	}

	fn from_json(value: &Value) -> Option<SavedMapping> {
		let object = value.as_object()?;
		if object.get("version")?.as_u64()? != 1 {
			return None;
		}
		let text = |key: &str| object.get(key).and_then(Value::as_str).map(str::to_owned);
		let count = |key: &str| {
			object
				.get(key)
				.and_then(Value::as_u64)
				.and_then(|n| usize::try_from(n).ok())
		};
		let signature: Vec<String> = object
			.get("signature")?
			.as_array()?
			.iter()
			.map(|cell| cell.as_str().map(str::to_owned))
			.collect::<Option<_>>()?;
		let has_header = object.get("has_header")?.as_bool()?;
		let width = count("column_count")?;
		let mut roles = vec![None; width];
		let mut headers = Vec::new();
		for column in object.get("columns")?.as_array()? {
			let position = usize::try_from(column.get("position")?.as_u64()?).ok()?;
			let role = Role::parse(column.get("role")?.as_str()?)?;
			*roles.get_mut(position)? = Some(role);
			if let Some(header) = column.get("header").and_then(Value::as_str) {
				headers.push((header.to_owned(), role));
			}
		}
		let preset = match object.get("preset") {
			Some(Value::String(id)) => Some(Preset::parse(id)?),
			_ => None,
		};
		Some(SavedMapping {
			id: text("id")?,
			name: text("name")?,
			signature,
			mapping: Mapping {
				delimiter: match object.get("delimiter") {
					Some(Value::String(id)) => Some(Delimiter::parse(id)?),
					_ => None,
				},
				has_header,
				skip_first: count("skip_first")?,
				skip_last: count("skip_last")?,
				roles,
				date_format: match object.get("date_format") {
					Some(Value::String(id)) => Some(DateFormat::parse(id)?),
					_ => None,
				},
				decimal_mark: parse_decimal_mark(&text("decimal_mark")?)?,
				reverse_signs: object.get("reverse_signs")?.as_bool()?,
				tag_separator: TagSeparator::parse(&text("tag_separator")?)?,
				preset,
			},
			headers,
			account_id: text("account_id"),
		})
	}

	/// The roles this mapping gives a file with other columns: only the
	/// columns whose header text equals one of its own (CSV-6.2).
	pub fn roles_for_headers(&self, signature: &[String]) -> Vec<Option<Role>> {
		signature
			.iter()
			.map(|header| {
				self.headers
					.iter()
					.find(|(saved, _)| saved == header)
					.map(|(_, role)| *role)
			})
			.collect()
	}
}

/// The saved mappings in a `veritas_meta` value. A value that isn't a JSON
/// array of mappings of this shape reads as none and is never changed.
pub fn parse_saved(value: Option<&str>) -> Result<Vec<SavedMapping>, SavedMappingsUnreadable> {
	let Some(text) = value else {
		return Ok(Vec::new());
	};
	let parsed: Value = serde_json::from_str(text).map_err(|_| SavedMappingsUnreadable)?;
	parsed
		.as_array()
		.ok_or(SavedMappingsUnreadable)?
		.iter()
		.map(|item| SavedMapping::from_json(item).ok_or(SavedMappingsUnreadable))
		.collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct SavedMappingsUnreadable;

pub fn write_saved(mappings: &[SavedMapping]) -> Option<String> {
	if mappings.is_empty() {
		return None;
	}
	let array: Vec<Value> = mappings.iter().map(SavedMapping::to_json).collect();
	Some(Value::Array(array).to_string())
}

/// The header of `bytes` read the way `saved` says, as a signature.
fn header_signature(text: &str, saved: &SavedMapping) -> Option<Vec<String>> {
	let mapping = &saved.mapping;
	if !mapping.has_header {
		return None;
	}
	let options = mapping.read_options()?;
	let body = after_lines(text, mapping.skip_first);
	let file = read(
		body,
		ReadOptions {
			skip_last: 0,
			..options
		},
	)
	.ok()?;
	file.signature()
}

/// The saved mappings whose header signature equals the file's, read the way
/// each one says (CSV-6.2).
pub fn matching<'a>(
	bytes: &[u8],
	saved: &'a [SavedMapping],
) -> Result<Vec<&'a SavedMapping>, crate::ImportError> {
	let text = decode_text(bytes)?;
	let mut headers: HashMap<(Delimiter, usize, bool), Option<Vec<String>>> = HashMap::new();
	Ok(saved
		.iter()
		.filter(|mapping| {
			let Some(delimiter) = mapping.mapping.delimiter else {
				return false;
			};
			let signature = headers
				.entry((
					delimiter,
					mapping.mapping.skip_first,
					mapping.mapping.has_header,
				))
				.or_insert_with(|| header_signature(&text, mapping));
			signature
				.as_ref()
				.is_some_and(|signature| *signature == mapping.signature)
		})
		.collect())
}

/// CSV-6.2: which of the mappings that match the header is proposed, if
/// exactly one stands out. Several matches are narrowed by the target account.
pub fn proposed<'a>(
	matches: &[&'a SavedMapping],
	target_account: Option<&str>,
) -> Option<&'a SavedMapping> {
	match matches {
		[] => None,
		[only] => Some(*only),
		many => {
			let target = target_account?;
			let mut for_target = many
				.iter()
				.filter(|mapping| mapping.account_id.as_deref() == Some(target));
			let first = for_target.next()?;
			for_target.next().is_none().then_some(*first)
		}
	}
}

/// Whether a saved mapping can be applied to a file with no header (CSV-6.3).
pub fn fits_headerless(saved: &SavedMapping, columns: usize) -> bool {
	saved.mapping.roles.len() == columns
}

#[cfg(test)]
mod tests {
	use super::*;

	fn saved(name: &str, account: Option<&str>) -> SavedMapping {
		SavedMapping::new(
			format!("id-{name}"),
			name.to_owned(),
			vec![
				"date".to_owned(),
				"amount".to_owned(),
				"memo text".to_owned(),
			],
			Mapping {
				delimiter: Some(Delimiter::Comma),
				roles: vec![Some(Role::Date), Some(Role::Amount), Some(Role::Memo)],
				date_format: Some(DateFormat::MonthDayYear),
				..Mapping::default()
			},
			account.map(str::to_owned),
		)
	}

	#[test]
	fn a_saved_mapping_round_trips_through_its_json() {
		let one = saved("Everyday", Some("acct-1"));
		let text = write_saved(std::slice::from_ref(&one)).unwrap();
		assert_eq!(parse_saved(Some(&text)).unwrap(), vec![one]);
		assert_eq!(write_saved(&[]), None);
		assert_eq!(parse_saved(None).unwrap(), Vec::new());
	}

	#[test]
	fn a_value_that_isnt_a_list_of_mappings_is_unreadable_not_empty() {
		for text in ["not json", "{}", "[1]", "[{\"version\":2}]"] {
			assert_eq!(
				parse_saved(Some(text)),
				Err(SavedMappingsUnreadable),
				"{text}"
			);
		}
		assert_eq!(parse_saved(Some("[]")).unwrap(), Vec::new());
	}

	#[test]
	fn csv_e14_matching_proposing_and_starting_from() {
		let everyday = saved("Everyday", None);
		let savings = saved("Savings", Some("SAV"));
		let both = [everyday, savings];
		let file = b"Date,Amount,Memo  Text\n1/2/2026,5.00,x\n";
		let found = matching(file, &both).unwrap();
		assert_eq!(found.len(), 2);
		assert_eq!(
			proposed(&found, Some("SAV")).map(|m| m.name.as_str()),
			Some("Savings")
		);
		assert_eq!(proposed(&found, Some("CHK")), None);
		assert_eq!(proposed(&found, None), None);
		assert_eq!(
			proposed(&found[..1], None).map(|m| m.name.as_str()),
			Some("Everyday")
		);
		let other = b"Date,Amount,Memo Text,New\n1/2/2026,5.00,x,y\n";
		assert!(matching(other, &both).unwrap().is_empty());
		let roles = both[1].roles_for_headers(&[
			"date".to_owned(),
			"new".to_owned(),
			"memo text".to_owned(),
		]);
		assert_eq!(roles, vec![Some(Role::Date), None, Some(Role::Memo)]);
	}

	#[test]
	fn a_saved_mapping_holds_headers_and_never_a_row_value() {
		let one = saved("Everyday", None);
		let text = write_saved(&[one]).unwrap();
		for value in ["5.00", "1/2/2026", "Coffee Co"] {
			assert!(!text.contains(value), "{value} leaked into {text}");
		}
	}

	#[test]
	fn problems_name_what_blocks_the_mapper() {
		let mut mapping = Mapping {
			roles: vec![Some(Role::Date), Some(Role::Debit), None],
			..Mapping::default()
		};
		let problems = mapping.problems();
		assert!(problems.contains(&MappingProblem::DebitWithoutCredit));
		assert!(problems.contains(&MappingProblem::NoDateFormat));
		mapping.roles = vec![Some(Role::Date), Some(Role::Amount), Some(Role::Date)];
		mapping.date_format = Some(DateFormat::YearMonthDay);
		assert_eq!(
			mapping.problems(),
			vec![MappingProblem::RoleUsedTwice(Role::Date)]
		);
		mapping.roles = vec![Some(Role::Date), Some(Role::Amount), None];
		assert!(mapping.problems().is_empty());
		assert_eq!(mapping.layout(), Layout::Signed);
		mapping.roles = vec![Some(Role::Date), Some(Role::Debit), Some(Role::Credit)];
		assert!(mapping.problems().is_empty());
		assert_eq!(mapping.layout(), Layout::DebitCredit);
	}

	#[test]
	fn names_are_one_line_of_at_most_100() {
		assert_eq!(clean_name("  Everyday "), Ok("Everyday".to_owned()));
		assert!(clean_name("").is_err());
		assert!(clean_name("a\nb").is_err());
		assert!(clean_name(&"x".repeat(101)).is_err());
		assert!(clean_name(&"x".repeat(100)).is_ok());
	}
}
