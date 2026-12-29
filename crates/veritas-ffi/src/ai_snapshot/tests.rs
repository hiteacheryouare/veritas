use super::conventions::{
	ALWAYS, BASES, ESTIMATE_ROWS, INTEREST, LEFT_OUT, LEFT_OUT_LIST, LEFT_OUT_ROWS, PERCENT,
	PERCENT_C1, PERCENT_C22, ROUNDING, VALUE_UPDATE_ROWS, VALUE_UPDATED, left_out_list,
};

const SPEC: &str = include_str!("../../../../docs/finance/snapshot.md");

fn spec_cell(id: &str) -> &'static str {
	let prefix = format!("| {id} | ");
	let row = SPEC
		.lines()
		.find(|line| line.starts_with(&prefix))
		.unwrap_or_else(|| panic!("{id} is not in docs/finance/snapshot.md"));
	row[prefix.len()..].split(" | ").next().unwrap()
}

/// The spec's cell is the printed line, then for a conditional line the
/// sentence that says when it prints.
fn spec_line(id: &str) -> &'static str {
	let cell = spec_cell(id);
	[
		" Not printed when",
		" Printed only",
		" With percentages only on,",
	]
	.iter()
	.filter_map(|marker| cell.find(marker))
	.min()
	.map_or(cell, |at| &cell[..at])
}

#[test]
fn the_fixed_lines_are_word_for_word_the_specs() {
	for (id, line) in ALWAYS {
		assert_eq!(line, spec_line(id), "{id}");
	}
	assert_eq!(
		ROUNDING.replace("{step}", "{10 or 100}"),
		spec_line("X-1"),
		"X-1"
	);
	assert_eq!(PERCENT_C1, spec_line("C-1P"), "C-1P");
	assert_eq!(PERCENT, spec_line("X-10"), "X-10");
	assert_eq!(BASES, spec_line("X-11"), "X-11");
	assert_eq!(LEFT_OUT, spec_line("X-4"), "X-4");
	assert_eq!(LEFT_OUT_ROWS, spec_line("X-12"), "X-12");
	assert_eq!(LEFT_OUT_LIST, spec_line("X-13"), "X-13");
	assert_eq!(VALUE_UPDATED, spec_line("X-14"), "X-14");
	assert_eq!(VALUE_UPDATE_ROWS, spec_line("X-15"), "X-15");
	assert_eq!(INTEREST, spec_line("X-16"), "X-16");
	assert_eq!(ESTIMATE_ROWS, spec_line("X-17"), "X-17");
}

#[test]
fn percent_mode_drops_only_c22s_last_sentence() {
	assert!(spec_cell("C-22").contains("the last sentence is not printed"));
	let c22 = spec_line("C-22");
	let last = c22.rfind(". ").unwrap();
	assert_eq!(PERCENT_C22, &c22[..=last]);
}

#[test]
fn the_redaction_lines_are_word_for_word_the_specs() {
	let source = include_str!("conventions.rs");
	for (id, name) in [("X-2", "PAYEES"), ("X-3", "NOTES"), ("X-9", "DELETED")] {
		let text = spec_line(id);
		assert!(
			source.contains(&format!("\"{text}\";")),
			"{id}: {name} drifted from the spec"
		);
	}
}

#[test]
fn x4_lists_counts_as_the_spec_says() {
	assert_eq!(left_out_list(2, 3), "2 accounts and 3 categories");
	assert_eq!(left_out_list(0, 1), "1 category");
	assert_eq!(left_out_list(1, 0), "1 account");
	assert_eq!(left_out_list(0, 0), "");
}
