//! YNAB's web export: a register file and a plan file (D86 phase 4,
//! docs/finance/ynab-import-export.md). This crate reads the files, the
//! amounts and the dates and words the loss lines. What the records become in
//! a budget is decided in the session.

pub mod cell;
pub mod files;
pub mod loss;
pub mod read;

pub use cell::{Cell, CellError, Marks, decimal_mark, parse_cell};
pub use files::{InputFile, MAX_ZIP_ENTRIES, Opened, PlanFile, PlanRefusal, open, open_up_to};
pub use read::{
	Block, DateChoice, DateSample, PlanOutcome, PlanRecord, RTA_COMBINED, Read, Refusal,
	RegisterRecord, is_rta, read_all,
};
