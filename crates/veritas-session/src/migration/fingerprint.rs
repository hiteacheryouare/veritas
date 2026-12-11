//! MIG-3.8: the fingerprint that ties a widget override to the report and
//! widget it replaced. The hash is `veritas_domain::sha256_hex`.

use veritas_domain::{CustomReportRow, Widget};
use veritas_reports::Json;

enum Cell<'a> {
	Null,
	Integer(i64),
	Text(&'a str),
	Owned(String),
}

/// The lowercase hex SHA-256 of `[[report cells], [widget cells]]`, each cell
/// in the canonical dump's encoding (docs/oracle.md), with JSON columns
/// re-encoded with sorted keys first.
pub fn fingerprint(report: &CustomReportRow, widget: &Widget) -> String {
	fn text(value: &Option<String>) -> Cell<'_> {
		value.as_deref().map_or(Cell::Null, Cell::Text)
	}
	let integer = |value: Option<i64>| value.map_or(Cell::Null, Cell::Integer);
	let json = |value: &Option<String>| {
		value
			.as_deref()
			.map_or(Cell::Null, |raw| Cell::Owned(sorted_json(raw)))
	};
	let report_cells = [
		text(&report.start_date),
		text(&report.end_date),
		integer(report.date_static),
		text(&report.date_range),
		text(&report.mode),
		text(&report.group_by),
		text(&report.balance_type),
		integer(report.show_empty),
		integer(report.show_offbudget),
		integer(report.show_hidden),
		integer(report.show_uncategorized),
		integer(report.include_current),
		integer(report.trim_intervals),
		text(&report.interval),
		json(&report.conditions),
		text(&report.conditions_op),
		json(&report.metadata),
		Cell::Integer(i64::from(report.tombstone)),
	];
	let widget_cells = [text(&widget.kind), json(&widget.meta)];
	let mut encoded = String::from("[");
	for (index, cells) in [&report_cells[..], &widget_cells[..]]
		.into_iter()
		.enumerate()
	{
		if index > 0 {
			encoded.push(',');
		}
		encoded.push('[');
		for (position, cell) in cells.iter().enumerate() {
			if position > 0 {
				encoded.push(',');
			}
			match cell {
				Cell::Null => encoded.push_str("null"),
				Cell::Integer(value) => encoded.push_str(&value.to_string()),
				Cell::Text(value) => push_string(&mut encoded, value),
				Cell::Owned(value) => push_string(&mut encoded, value),
			}
		}
		encoded.push(']');
	}
	encoded.push(']');
	veritas_domain::sha256_hex(encoded.as_bytes())
}

/// JSON with every object's keys sorted and no insignificant whitespace, so
/// a re-serialised export doesn't change the fingerprint. Text that doesn't
/// parse is kept as it is.
fn sorted_json(raw: &str) -> String {
	match Json::parse(raw) {
		Ok(value) => sorted(value).stringify(),
		Err(_) => raw.to_owned(),
	}
}

fn sorted(value: Json) -> Json {
	match value {
		Json::Array(items) => Json::Array(items.into_iter().map(sorted).collect()),
		Json::Object(entries) => {
			let mut entries: Vec<(String, Json)> = entries
				.into_iter()
				.map(|(key, value)| (key, sorted(value)))
				.collect();
			entries.sort_by(|a, b| a.0.cmp(&b.0));
			Json::Object(entries)
		}
		other => other,
	}
}

/// The canonical dump's string escaping (docs/oracle.md, "Text layout").
fn push_string(out: &mut String, text: &str) {
	out.push('"');
	for c in text.chars() {
		match c {
			'"' => out.push_str("\\\""),
			'\\' => out.push_str("\\\\"),
			'\u{8}' => out.push_str("\\b"),
			'\t' => out.push_str("\\t"),
			'\n' => out.push_str("\\n"),
			'\u{c}' => out.push_str("\\f"),
			'\r' => out.push_str("\\r"),
			c if u32::from(c) < 0x20 => out.push_str(&format!("\\u{:04x}", u32::from(c))),
			c => out.push(c),
		}
	}
	out.push('"');
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn json_key_order_and_spacing_dont_change_it() {
		assert_eq!(
			sorted_json("{ \"b\": 1, \"a\": [ {\"d\":2,\"c\":3} ] }"),
			"{\"a\":[{\"c\":3,\"d\":2}],\"b\":1}"
		);
		assert_eq!(sorted_json("not json"), "not json");
	}
}
