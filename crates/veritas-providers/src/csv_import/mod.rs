//! Bank CSV, the column mapper, saved mappings and the Mint, Monarch and
//! Copilot and YNAB register presets (D86 phase 3, docs/finance/csv-import.md).

pub mod analyze;
pub mod date;
pub mod loss;
pub mod mapper;
pub mod mapping;
pub mod preset;
pub mod read;
pub mod stage;
pub mod tags;
pub mod ynab_register;

pub use analyze::{
	Analysis, Balance, Line, Options, Outcome, ParsedRow, Refusal, RefusalKind, SourceAccount,
	analyze,
};
pub use date::{DateFormat, DateProof, parse_date};
pub use mapper::{MapperInput, MapperPreview, Notice, Proposal, preview};
pub use mapping::{
	Layout, Mapping, MappingProblem, Role, SavedMapping, SavedMappingsUnreadable, TagSeparator,
	clean_name, parse_saved, write_saved,
};
pub use preset::Preset;
pub use read::{CsvFile, Delimiter, ReadOptions, after_lines, decode_text, read};

/// Reads `bytes` the way `mapping` says: its delimiter, skipped lines and header.
pub fn open(bytes: &[u8], mapping: &Mapping) -> Result<CsvFile, crate::ImportError> {
	let text = decode_text(bytes)?;
	let options = mapping.read_options().ok_or_else(|| {
		crate::ImportError::Malformed("Choose how the file's cells are separated.".to_owned())
	})?;
	read(after_lines(&text, mapping.skip_first), options)
}
