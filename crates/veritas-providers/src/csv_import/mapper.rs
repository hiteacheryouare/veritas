//! Everything the column mapper shows for a file under a mapping
//! (CSV-2.2, CSV-3.2, CSV-4, CSV-6.2, CSV-9.4). It is stateless: the shell
//! sends the file and the mapping again after every change.

use veritas_domain::CivilDate;

use super::analyze::{Analysis, Balance, Options, ParsedRow, analyze};
use super::date::{DateFormat, DateProof, parse_date, prove, readings};
use super::mapping::{Mapping, MappingProblem, Role, SavedMapping, matching, proposed};
use super::preset::{Preset, detect, generic_proposal};
use super::read::{
	CsvFile, Delimiter, ReadOptions, after_lines, decode_text, propose_delimiter, read,
};
use super::tags::split_tags;
use crate::ImportError;

pub const SAMPLE_ROWS: usize = 10;
const SAMPLE_REFUSALS: usize = 5;
const SAMPLE_DATES: usize = 3;
const SAMPLE_TAGS: usize = 3;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Proposal {
	None,
	Saved { id: String, name: String },
	Preset(Preset),
	Generic,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DateSample {
	pub text: String,
	pub readings: Vec<(DateFormat, CivilDate)>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct DatePreview {
	pub candidates: Vec<DateFormat>,
	pub proof: Option<DateProof>,
	pub samples: Vec<DateSample>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Notice {
	/// CSV-4.7: every non-zero amount has one sign.
	AllOneSign,
	/// CSV-4.8: the balance column says the signs are reversed.
	BalanceSuggestsReversed,
	/// CSV-9.7: the file is a YNAB register, which File > Import from YNAB reads whole.
	YnabRegister,
}

#[derive(Clone, Debug)]
pub struct MapperPreview {
	pub needs_delimiter: bool,
	pub raw_lines: Vec<String>,
	pub mapping: Mapping,
	pub columns: Vec<String>,
	pub sample_cells: Vec<Vec<String>>,
	pub records: usize,
	pub proposal: Proposal,
	pub preset: Option<Preset>,
	/// The user picked an app and the file isn't that app's: what it looks like.
	pub expected_mismatch: Option<Option<Preset>>,
	pub saved_matches: Vec<(String, String)>,
	pub problems: Vec<MappingProblem>,
	pub date: DatePreview,
	pub analysis: Option<Analysis>,
	pub sample: Vec<ParsedRow>,
	pub refusal_samples: Vec<(usize, String)>,
	pub money_in: i64,
	pub money_out: i64,
	pub notices: Vec<Notice>,
	pub balance: Option<Balance>,
	pub tag_samples: Vec<(String, Vec<String>)>,
}

pub struct MapperInput<'a> {
	pub bytes: &'a [u8],
	/// What the user has set so far. `None` starts from a proposal.
	pub mapping: Option<Mapping>,
	pub saved: &'a [SavedMapping],
	/// The app the user picked in the import dialog, if any (CSV-9.4).
	pub expected: Option<Preset>,
	pub target_account: Option<&'a str>,
	pub options: Options,
}

fn raw_lines(text: &str) -> Vec<String> {
	text.lines().take(5).map(str::to_owned).collect()
}

fn resize(roles: &mut Vec<Option<Role>>, columns: usize) {
	roles.resize(columns, None);
}

/// The date column's non-empty cells, over records that fit the header.
fn date_cells<'a>(file: &'a CsvFile, mapping: &Mapping) -> Vec<&'a str> {
	let Some(at) = mapping.column_of(Role::Date) else {
		return Vec::new();
	};
	file.records
		.iter()
		.filter(|record| record.wrong_width.is_none())
		.filter_map(|record| record.cells.get(at).map(String::as_str))
		.filter(|cell| !cell.is_empty())
		.collect()
}

fn date_preview(cells: &[&str], candidates: &[DateFormat], today: CivilDate) -> DatePreview {
	let proof = (!cells.is_empty()).then(|| prove(cells.iter().copied(), candidates, today));
	let samples = match &proof {
		Some(DateProof::Ambiguous(fits)) => {
			let mut seen: Vec<DateSample> = Vec::new();
			for cell in cells {
				let found = readings(cell, fits, today);
				let differs = found.windows(2).any(|pair| pair[0].1 != pair[1].1);
				if differs && !seen.iter().any(|sample| sample.text == *cell) {
					seen.push(DateSample {
						text: (*cell).to_owned(),
						readings: found,
					});
				}
				if seen.len() == SAMPLE_DATES {
					break;
				}
			}
			seen
		}
		_ => Vec::new(),
	};
	DatePreview {
		candidates: candidates.to_vec(),
		proof,
		samples,
	}
}

pub fn preview(input: MapperInput<'_>) -> Result<MapperPreview, ImportError> {
	let text = decode_text(input.bytes)?;
	let fresh = input.mapping.is_none();
	let mut mapping = input.mapping.clone().unwrap_or_default();
	let body = after_lines(&text, mapping.skip_first);
	if mapping.delimiter.is_none() {
		mapping.delimiter = propose_delimiter(body);
	}
	let empty = |mapping: Mapping, lines: Vec<String>| MapperPreview {
		needs_delimiter: true,
		raw_lines: lines,
		mapping,
		columns: Vec::new(),
		sample_cells: Vec::new(),
		records: 0,
		proposal: Proposal::None,
		preset: None,
		expected_mismatch: None,
		saved_matches: Vec::new(),
		problems: Vec::new(),
		date: DatePreview {
			candidates: DateFormat::ALL.to_vec(),
			proof: None,
			samples: Vec::new(),
		},
		analysis: None,
		sample: Vec::new(),
		refusal_samples: Vec::new(),
		money_in: 0,
		money_out: 0,
		notices: Vec::new(),
		balance: None,
		tag_samples: Vec::new(),
	};
	let Some(options) = mapping.read_options() else {
		return Ok(empty(mapping, raw_lines(body)));
	};
	let file = read(body, ReadOptions { ..options })?;
	let signature = file.signature();
	let preset = signature.as_deref().and_then(detect);
	let saved_matches = if mapping.has_header {
		matching(input.bytes, input.saved)?
	} else {
		Vec::new()
	};
	let mut proposal = Proposal::None;
	if fresh || mapping.roles.iter().all(Option::is_none) && mapping.roles.len() != file.columns {
		let signature = signature.clone().unwrap_or_default();
		if let Some(saved) = proposed(&saved_matches, input.target_account) {
			proposal = Proposal::Saved {
				id: saved.id.clone(),
				name: saved.name.clone(),
			};
			mapping = Mapping {
				delimiter: mapping.delimiter,
				..saved.mapping.clone()
			};
		} else if let Some(preset) = preset {
			proposal = Proposal::Preset(preset);
			mapping.roles = preset.roles(&signature);
			mapping.reverse_signs = preset.reverse_signs();
			mapping.preset = Some(preset);
		} else if !signature.is_empty() {
			let roles = generic_proposal(&signature);
			if roles.iter().any(Option::is_some) {
				proposal = Proposal::Generic;
			}
			mapping.roles = roles;
		}
	}
	resize(&mut mapping.roles, file.columns);

	let candidates: Vec<DateFormat> = mapping.preset.map_or_else(
		|| DateFormat::ALL.to_vec(),
		|preset| preset.date_candidates().to_vec(),
	);
	let cells = date_cells(&file, &mapping);
	let date = date_preview(&cells, &candidates, input.options.today);
	if mapping.date_format.is_none() {
		mapping.date_format = match (&date.proof, mapping.preset) {
			(Some(DateProof::Proven(format)), _) => Some(*format),
			(Some(DateProof::NoneFit), Some(preset)) => preset.unfit_date_order(),
			_ => None,
		};
	}
	let problems = mapping.problems();
	let ready = problems.is_empty();
	let analysis = ready
		.then(|| analyze(&file, &mapping, &input.options))
		.transpose()?;

	let mut preview = MapperPreview {
		needs_delimiter: false,
		raw_lines: Vec::new(),
		columns: file.column_names(),
		sample_cells: file
			.records
			.iter()
			.take(SAMPLE_ROWS)
			.map(|record| record.cells.clone())
			.collect(),
		records: file.records.len(),
		proposal,
		preset,
		expected_mismatch: input
			.expected
			.filter(|expected| preset != Some(*expected))
			.map(|_| preset),
		saved_matches: saved_matches
			.iter()
			.map(|saved| (saved.id.clone(), saved.name.clone()))
			.collect(),
		problems,
		date,
		analysis: None,
		sample: Vec::new(),
		refusal_samples: Vec::new(),
		money_in: 0,
		money_out: 0,
		notices: Vec::new(),
		balance: None,
		tag_samples: tag_samples(&file, &mapping),
		mapping,
	};
	if preset == Some(Preset::Ynab) {
		preview.notices.push(Notice::YnabRegister);
	}
	if let Some(analysis) = analysis {
		preview.sample = analysis.rows().take(SAMPLE_ROWS).cloned().collect();
		preview.refusal_samples = analysis
			.refusals()
			.take(SAMPLE_REFUSALS)
			.map(|refusal| (refusal.number, refusal.reason.clone()))
			.collect();
		let (money_in, money_out) = analysis.totals();
		preview.money_in = money_in;
		preview.money_out = money_out;
		let balance = analysis.balance();
		if analysis.all_one_sign() {
			preview.notices.push(Notice::AllOneSign);
		}
		if balance.suggests_reversed {
			preview.notices.push(Notice::BalanceSuggestsReversed);
		}
		preview.balance = analysis.has_balance_column.then_some(balance);
		preview.analysis = Some(analysis);
	}
	Ok(preview)
}

fn tag_samples(file: &CsvFile, mapping: &Mapping) -> Vec<(String, Vec<String>)> {
	let Some(at) = mapping.column_of(Role::Tags) else {
		return Vec::new();
	};
	let mut out: Vec<(String, Vec<String>)> = Vec::new();
	for record in &file.records {
		let Some(cell) = record.cells.get(at).filter(|cell| !cell.is_empty()) else {
			continue;
		};
		if out.iter().any(|(seen, _)| seen == cell) {
			continue;
		}
		out.push((cell.clone(), split_tags(cell, mapping.tag_separator).tags));
		if out.len() == SAMPLE_TAGS {
			break;
		}
	}
	out
}

/// The delimiter the file would be read with, for tests and the shell's first look.
pub fn first_delimiter(bytes: &[u8], skip_first: usize) -> Result<Option<Delimiter>, ImportError> {
	let text = decode_text(bytes)?;
	Ok(propose_delimiter(after_lines(&text, skip_first)))
}

/// Whether `text` parses as a date under `format`: the mapper's single-cell check.
pub fn date_reads(text: &str, format: DateFormat, today: CivilDate) -> Option<CivilDate> {
	parse_date(text, format, today)
}
