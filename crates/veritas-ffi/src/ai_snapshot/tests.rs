use super::conventions::{ALWAYS, ROUNDING};

const SPEC: &str = include_str!("../../../../docs/finance/snapshot.md");

fn spec_line(id: &str) -> &'static str {
	let prefix = format!("| {id} | ");
	let row = SPEC
		.lines()
		.find(|line| line.starts_with(&prefix))
		.unwrap_or_else(|| panic!("{id} is not in docs/finance/snapshot.md"));
	row[prefix.len()..].split(" | ").next().unwrap()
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
