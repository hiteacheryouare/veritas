//! Tags from a CSV cell, written into the notes as `#word` (CSV-8).

use super::mapping::TagSeparator;

#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct Tags {
	pub tags: Vec<String>,
	/// Tags whose whitespace became `-` (CL1).
	pub changed: usize,
	/// Tags that still held a `#` and were left out (CL2).
	pub dropped: usize,
}

/// The tags in `cell`, split on `separator`. The name test is Actual's
/// `/^[^#\s]+$/` (docs/actual-format.md section 4.10).
pub fn split_tags(cell: &str, separator: TagSeparator) -> Tags {
	let items: Vec<&str> = match separator {
		TagSeparator::Comma => cell.split(',').collect(),
		TagSeparator::Semicolon => cell.split(';').collect(),
		TagSeparator::Pipe => cell.split('|').collect(),
		TagSeparator::Space => cell.split_whitespace().collect(),
		TagSeparator::Whole => vec![cell],
	};
	let mut out = Tags::default();
	for item in items {
		let item = item.trim();
		let item = item.strip_prefix('#').unwrap_or(item);
		if item.is_empty() {
			continue;
		}
		if item.contains('#') {
			out.dropped += 1;
			continue;
		}
		let name = if item.chars().any(char::is_whitespace) {
			out.changed += 1;
			item.split_whitespace().collect::<Vec<_>>().join("-")
		} else {
			item.to_owned()
		};
		if !out.tags.contains(&name) {
			out.tags.push(name);
		}
	}
	out
}

/// `notes` with each tag appended as `#tag` after a single space, once each.
/// The notes text itself is never changed (CSV-8.2).
pub fn with_tags(notes: Option<String>, tags: &[String]) -> Option<String> {
	if tags.is_empty() {
		return notes;
	}
	let words: Vec<String> = tags.iter().map(|tag| format!("#{tag}")).collect();
	let joined = words.join(" ");
	match notes {
		Some(text) if !text.is_empty() => Some(format!("{text} {joined}")),
		_ => Some(joined),
	}
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn csv_e10_tags() {
		let cell = "Trip, Work Lunch, #tax, a#b,";
		let parsed = split_tags(cell, TagSeparator::Comma);
		assert_eq!(parsed.tags, ["Trip", "Work-Lunch", "tax"]);
		assert_eq!((parsed.changed, parsed.dropped), (1, 1));
		assert_eq!(
			with_tags(Some("Dinner".to_owned()), &parsed.tags).as_deref(),
			Some("Dinner #Trip #Work-Lunch #tax")
		);
		let whole = split_tags(cell, TagSeparator::Whole);
		assert!(whole.tags.is_empty());
		assert_eq!((whole.changed, whole.dropped), (0, 1));
		assert_eq!(
			with_tags(Some("Dinner".to_owned()), &whole.tags).as_deref(),
			Some("Dinner")
		);
	}

	#[test]
	fn separators_empty_items_and_a_lone_hash() {
		assert_eq!(
			split_tags("a b  c", TagSeparator::Space).tags,
			["a", "b", "c"]
		);
		assert_eq!(split_tags("a;b", TagSeparator::Semicolon).tags, ["a", "b"]);
		assert_eq!(split_tags("a|b|", TagSeparator::Pipe).tags, ["a", "b"]);
		let lone = split_tags("#, ,a,,", TagSeparator::Comma);
		assert_eq!(lone.tags, ["a"]);
		assert_eq!((lone.changed, lone.dropped), (0, 0));
		assert_eq!(split_tags("", TagSeparator::Comma), Tags::default());
		assert_eq!(
			split_tags("Trip,trip,Trip", TagSeparator::Comma).tags,
			["Trip", "trip"]
		);
		assert_eq!(split_tags("##a", TagSeparator::Comma).dropped, 1);
		assert_eq!(with_tags(None, &["x".to_owned()]).as_deref(), Some("#x"));
		assert_eq!(with_tags(None, &[]), None);
	}
}
