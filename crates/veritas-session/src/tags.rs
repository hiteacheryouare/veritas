//! Tags as Actual's tag UI treats them: the `tags` table edits of
//! `loot-core/src/server/tags/app.ts`, the notes splitter of
//! `desktop-client/src/notes/linkParser.ts`, and the autocomplete of
//! `components/autocomplete/TagAutocomplete.tsx`. A `#tag` in notes never
//! writes a `tags` row on its own; rows come from these commands.

use std::cmp::Ordering;
use std::collections::BTreeSet;

use veritas_actual::new_id;
use veritas_domain::{
	BudgetData, CoreError, Row, Tag, TagId, TaxTag, Transaction, is_js_whitespace,
};
use veritas_reports::normalise;

use crate::register::{self, TagSummary, tag_summaries};

/// The most matches the autocomplete lists (`useTags.ts` `limit: 100`).
const MATCH_LIMIT: usize = 100;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum NoteSegment {
	Text(String),
	Tag(String),
}

/// Splits notes into text and tags the way `parseNotes` does for tags. A
/// doubled `#` escapes the tag and collapses to one literal `#`, so the
/// segments don't always join back into the notes. URLs and markdown links
/// aren't detected here. Adjacent text is one segment.
pub fn parse_notes(notes: &str) -> Vec<NoteSegment> {
	let mut segments = Vec::new();
	let mut word_start = 0;
	let mut in_space = None;
	for (at, c) in notes.char_indices() {
		let space = is_js_whitespace(c);
		if in_space.is_some_and(|was| was != space) {
			push_run(
				&mut segments,
				&notes[word_start..at],
				in_space == Some(true),
			);
			word_start = at;
		}
		in_space = Some(space);
	}
	if let Some(space) = in_space {
		push_run(&mut segments, &notes[word_start..], space);
	}
	segments
}

fn push_run(segments: &mut Vec<NoteSegment>, run: &str, whitespace: bool) {
	if whitespace || !run.contains('#') || run == "#" {
		push_text(segments, run);
		return;
	}
	let mut last_empty = None;
	for (index, part) in run.split('#').enumerate() {
		if index == 0 {
			push_text(segments, part);
		} else if part.is_empty() {
			last_empty = Some(index);
			push_text(segments, "#");
		} else if last_empty == Some(index - 1) {
			push_text(segments, part);
		} else {
			last_empty = None;
			segments.push(NoteSegment::Tag(part.to_owned()));
		}
	}
}

fn push_text(segments: &mut Vec<NoteSegment>, text: &str) {
	if text.is_empty() {
		return;
	}
	match segments.last_mut() {
		Some(NoteSegment::Text(last)) => last.push_str(text),
		_ => segments.push(NoteSegment::Text(text.to_owned())),
	}
}

/// Actual's tag name rule, `/^[^#\s]+$/` (`tags/app.ts` `renameTag`).
pub fn is_valid_name(name: &str) -> bool {
	!name.is_empty() && !name.contains('#') && !name.chars().any(is_js_whitespace)
}

fn tag_name(text: &str) -> Result<&str, CoreError> {
	let name = text.trim_matches(is_js_whitespace);
	if is_valid_name(name) {
		Ok(name)
	} else {
		Err(CoreError::Invalid(
			"A tag name can't be blank or have spaces or #.".to_owned(),
		))
	}
}

/// The name a command means: a row's own, whatever it is, or else one a new
/// tag could have. `createTag` only trims (`tags/app.ts:61-65`), so a budget
/// can hold names with spaces or a `#`, such as YNAB's flags.
fn known_name<'a>(data: &BudgetData, text: &'a str) -> Result<&'a str, CoreError> {
	if find(data, text).is_some() {
		Ok(text)
	} else {
		tag_name(text)
	}
}

fn tag_color(text: &str) -> Result<String, CoreError> {
	let color = text.trim_matches(is_js_whitespace);
	let hex = color.strip_prefix('#').unwrap_or_default();
	if hex.len() == 6 && hex.chars().all(|c| c.is_ascii_hexdigit()) {
		Ok(color.to_owned())
	} else {
		Err(CoreError::Invalid(
			"A tag color is #RRGGBB, such as #23169C.".to_owned(),
		))
	}
}

/// Whether a tag can have this color, before there is a tag to give it to.
pub fn check_tag_color(color: &str) -> Result<(), CoreError> {
	tag_color(color).map(drop)
}

/// The row for `name`, a live one before a deleted one.
fn find<'a>(data: &'a BudgetData, name: &str) -> Option<&'a Tag> {
	let mut deleted = None;
	for tag in data.tags.values().filter(|tag| tag.name == name) {
		if !tag.tombstone {
			return Some(tag);
		}
		deleted.get_or_insert(tag);
	}
	deleted
}

fn new_tag(name: &str, color: Option<String>, hidden: bool) -> Tag {
	Tag {
		id: TagId::new(new_id()),
		name: name.to_owned(),
		color,
		description: None,
		hidden,
		tombstone: false,
	}
}

/// `createTag` on a row that exists: it comes back, with the color and
/// description it was given, `None` here, whatever it had (`tags/app.ts:44-54`).
fn revived(tag: &Tag, color: Option<String>) -> Tag {
	Tag {
		color,
		description: None,
		tombstone: false,
		..tag.clone()
	}
}

/// A tag's color, `None` for the theme's. A tag only written in notes gets a
/// row; a deleted one comes back.
pub fn set_tag_color(
	data: &BudgetData,
	name: &str,
	color: Option<&str>,
) -> Result<Vec<Row>, CoreError> {
	let name = known_name(data, name)?;
	let color = color.map(tag_color).transpose()?;
	Ok(vec![Row::Tag(match find(data, name) {
		Some(tag) if !tag.tombstone => Tag {
			color,
			..tag.clone()
		},
		Some(tag) => revived(tag, color),
		None => new_tag(name, color, false),
	})])
}

/// The row a tag written only in notes doesn't have yet, or a deleted one's back again.
pub(crate) fn missing_tag(data: &BudgetData, name: &str) -> Option<Row> {
	match find(data, name) {
		Some(tag) if !tag.tombstone => None,
		Some(tag) => Some(Row::Tag(revived(tag, None))),
		None => Some(Row::Tag(new_tag(name, None, false))),
	}
}

/// What `createTag` does for a name with no color: a new row, or the existing
/// one, deleted or not, reset to no color and no description.
pub fn create_tag(data: &BudgetData, name: &str) -> Result<Vec<Row>, CoreError> {
	let name = tag_name(name)?;
	Ok(vec![Row::Tag(match find(data, name) {
		Some(tag) => revived(tag, None),
		None => new_tag(name, None, false),
	})])
}

/// Creating a tag from the tag list. A name a live tag has is refused, as
/// Actual's Add button is off for one (`TagCreationRow.tsx` `isTagValid`); a
/// deleted tag's row comes back with the color and description given.
pub fn add_tag(
	data: &BudgetData,
	name: &str,
	color: Option<&str>,
	description: Option<&str>,
) -> Result<Vec<Row>, CoreError> {
	let name = tag_name(name)?;
	let color = color.map(tag_color).transpose()?;
	let tag = match find(data, name) {
		Some(tag) if !tag.tombstone => return Err(name_taken()),
		Some(tag) => revived(tag, color),
		None => new_tag(name, color, false),
	};
	Ok(vec![Row::Tag(Tag {
		description: description.map(str::to_owned),
		..tag
	})])
}

fn name_taken() -> CoreError {
	CoreError::Invalid("You already have a tag with that name.".to_owned())
}

/// `tags-update` with a description alone, kept as typed. No description and
/// an empty one read the same, so going between them writes nothing.
pub fn set_tag_description(
	data: &BudgetData,
	name: &str,
	description: &str,
) -> Result<Vec<Row>, CoreError> {
	let tag = live(data, known_name(data, name)?)?;
	if tag.description.as_deref().unwrap_or_default() == description {
		return Ok(Vec::new());
	}
	Ok(vec![Row::Tag(Tag {
		description: Some(description.to_owned()),
		..tag.clone()
	})])
}

/// `renameTag`: the row, and the tag in the notes of every transaction that
/// isn't deleted. A deleted tag keeps its name (`tags.tag` is `UNIQUE`), so
/// that name is taken too. What the tag means on the tax summary follows it,
/// as it does for one renamed in Actual (EXP-6.3).
pub fn rename_tag(data: &BudgetData, name: &str, to: &str) -> Result<Vec<Row>, CoreError> {
	let to = tag_name(to)?;
	let tag = live(data, known_name(data, name)?)?;
	if tag.name == to {
		return Ok(Vec::new());
	}
	match find(data, to) {
		Some(taken) if !taken.tombstone => return Err(name_taken()),
		Some(_) => {
			return Err(CoreError::Invalid(
				"You had a tag with that name before, so choose another one.".to_owned(),
			));
		}
		None => {}
	}
	let mut rows = vec![Row::Tag(Tag {
		name: to.to_owned(),
		..tag.clone()
	})];
	rows.extend(tagged_notes(data).filter_map(|(row, notes)| {
		let renamed = rename_in_notes(notes, &tag.name, to)?;
		Some(Row::Transaction(Transaction {
			notes: Some(renamed),
			..row.clone()
		}))
	}));
	if let Some(bucket) = data.tax_tags.get(&tag.name)
		&& !data.tax_tags.contains_key(to)
	{
		rows.push(Row::TaxTag(TaxTag {
			tag: tag.name.clone(),
			bucket: None,
		}));
		rows.push(Row::TaxTag(TaxTag {
			tag: to.to_owned(),
			bucket: Some(bucket.clone()),
		}));
	}
	Ok(rows)
}

/// `findTags` (`server/db/index.ts`): every row that isn't deleted and has a
/// `#` in its notes.
fn tagged_notes(data: &BudgetData) -> impl Iterator<Item = (&Transaction, &str)> {
	data.transactions
		.values()
		.filter(|row| !row.tombstone)
		.filter_map(|row| Some((row, row.notes.as_deref()?)))
		.filter(|(_, notes)| notes.contains('#'))
}

/// `renameTagInNotes` (`shared/tags.ts`), or `None` when the notes don't
/// carry the tag.
fn rename_in_notes(notes: &str, old: &str, new: &str) -> Option<String> {
	let mut renamed = String::with_capacity(notes.len());
	let mut kept = 0;
	for (at, _) in notes.match_indices('#') {
		let start = at + 1;
		if notes[..at].ends_with('#') || !notes[start..].starts_with(old) {
			continue;
		}
		let end = start + old.len();
		if notes[end..]
			.chars()
			.next()
			.is_some_and(|next| next != '#' && !is_js_whitespace(next))
		{
			continue;
		}
		renamed.push_str(&notes[kept..start]);
		renamed.push_str(new);
		kept = end;
	}
	(kept > 0).then(|| {
		renamed.push_str(&notes[kept..]);
		renamed
	})
}

/// `discoverTags`: a row for every tag in the notes that has no live one. A
/// deleted tag still in a note comes back.
pub fn discover_tags(data: &BudgetData) -> Vec<Row> {
	let names: BTreeSet<String> = tagged_notes(data)
		.flat_map(|(_, notes)| register::tags(Some(notes)))
		.collect();
	names
		.iter()
		.filter_map(|name| missing_tag(data, name))
		.collect()
}

/// Hides tags, or shows them again, in one go (`hideAllTags`). A tag with no
/// live row gets one.
pub fn set_tags_hidden(
	data: &BudgetData,
	names: &[String],
	hidden: bool,
) -> Result<Vec<Row>, CoreError> {
	each_name(data, names, |name| {
		Ok(Row::Tag(match find(data, name) {
			Some(tag) if !tag.tombstone => Tag {
				hidden,
				..tag.clone()
			},
			Some(tag) => Tag {
				hidden,
				..revived(tag, None)
			},
			None => new_tag(name, None, hidden),
		}))
	})
}

/// Tombstones the rows and leaves every note as it is (`deleteAllTags`).
pub fn delete_tags(data: &BudgetData, names: &[String]) -> Result<Vec<Row>, CoreError> {
	each_name(data, names, |name| {
		Ok(Row::Tag(Tag {
			tombstone: true,
			..live(data, name)?.clone()
		}))
	})
}

/// One row for each name, however often it's given.
fn each_name(
	data: &BudgetData,
	names: &[String],
	row: impl Fn(&str) -> Result<Row, CoreError>,
) -> Result<Vec<Row>, CoreError> {
	names
		.iter()
		.map(|name| known_name(data, name))
		.collect::<Result<BTreeSet<_>, _>>()?
		.into_iter()
		.map(row)
		.collect()
}

fn live<'a>(data: &'a BudgetData, name: &str) -> Result<&'a Tag, CoreError> {
	find(data, name)
		.filter(|tag| !tag.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "tag",
			id: name.to_owned(),
		})
}

/// A row of Actual's `tags` table, as its tag list shows it.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ListedTag {
	pub id: TagId,
	pub name: String,
	pub color: Option<String>,
	pub description: Option<String>,
	pub hidden: bool,
	/// Live rows whose notes carry the tag.
	pub count: usize,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagList {
	pub tags: Vec<ListedTag>,
	/// How many there are before the search.
	pub unfiltered: usize,
}

/// The tag list (`ManageTags.tsx`, `getTags`): tags with a live row, in
/// Actual's order, whose names hold `search` without regard to case or
/// accents. A tag only written in notes isn't one until it's discovered. The
/// search's own leading `#`s are dropped, since no name made here has one.
pub fn tag_list(data: &BudgetData, search: &str, with_hidden: bool) -> TagList {
	let wanted = normalise(
		search
			.trim_matches(is_js_whitespace)
			.trim_start_matches('#'),
	);
	let counts: std::collections::HashMap<String, usize> = tag_summaries(data)
		.into_iter()
		.map(|tag| (tag.name, tag.count))
		.collect();
	let shown: Vec<&Tag> = data
		.tags
		.values()
		.filter(|tag| !tag.tombstone && (with_hidden || !tag.hidden))
		.collect();
	let unfiltered = shown.len();
	let mut tags: Vec<ListedTag> = shown
		.into_iter()
		.filter(|tag| normalise(&tag.name).contains(&wanted))
		.map(|tag| ListedTag {
			id: tag.id.clone(),
			name: tag.name.clone(),
			color: tag.color.clone(),
			description: tag.description.clone().filter(|text| !text.is_empty()),
			hidden: tag.hidden,
			count: counts.get(&tag.name).copied().unwrap_or_default(),
		})
		.collect();
	tags.sort_by(|a, b| collate(&a.name, &b.name).then_with(|| a.name.cmp(&b.name)));
	TagList { tags, unfiltered }
}

/// `Intl.Collator` with `numeric` and `sensitivity: 'base'` (`tags/app.ts`),
/// close enough for names: no case or accents, a run of digits by its value,
/// and symbols before digits before letters.
fn collate(a: &str, b: &str) -> Ordering {
	let (a, b) = (normalise(a), normalise(b));
	let (mut a, mut b) = (a.as_str(), b.as_str());
	loop {
		let (Some(first), Some(second)) = (a.chars().next(), b.chars().next()) else {
			return a.len().cmp(&b.len());
		};
		if first.is_ascii_digit() && second.is_ascii_digit() {
			let (left, right) = (digits(a), digits(b));
			let (x, y) = (left.trim_start_matches('0'), right.trim_start_matches('0'));
			let order = x.len().cmp(&y.len()).then_with(|| x.cmp(y));
			if order.is_ne() {
				return order;
			}
			a = &a[left.len()..];
			b = &b[right.len()..];
			continue;
		}
		let order = (kind(first), first).cmp(&(kind(second), second));
		if order.is_ne() {
			return order;
		}
		a = &a[first.len_utf8()..];
		b = &b[second.len_utf8()..];
	}
}

fn digits(text: &str) -> &str {
	&text[..text
		.find(|c: char| !c.is_ascii_digit())
		.unwrap_or(text.len())]
}

fn kind(c: char) -> u8 {
	if c.is_alphabetic() {
		2
	} else {
		u8::from(c.is_numeric())
	}
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagCompletion {
	/// UTF-16 offsets of the word under the cursor, `#` included.
	pub range_start: usize,
	pub range_end: usize,
	pub matches: Vec<TagSummary>,
	pub create: Option<String>,
}

/// The tags to offer for the word the cursor ends, or `None` unless that word
/// starts with `#`. `cursor` is a UTF-16 offset into `text`.
///
/// Matches are visible tags whose name holds the text after the word's
/// leading `#`s as a case-insensitive subsequence, ranked exact, then prefix,
/// then any other; then shorter name, earlier first matching letter, more
/// uses, name. That simplifies the fzf ranking Actual uses. A bare `#` lists
/// every visible tag, most used first, then by name.
pub fn suggest_tags(data: &BudgetData, text: &str, cursor: usize) -> Option<TagCompletion> {
	let word = current_word(text, cursor)?;
	let typed = word.text.strip_prefix('#')?;
	let query = typed.trim_start_matches('#');
	let visible: Vec<TagSummary> = tag_summaries(data)
		.into_iter()
		.filter(|tag| !tag.hidden)
		.collect();

	let create =
		(!query.is_empty() && is_valid_name(query) && !visible.iter().any(|t| t.name == query))
			.then(|| query.to_owned());

	let mut matches = if query.is_empty() {
		visible
	} else {
		let wanted = lowercase(query);
		let mut ranked: Vec<(Rank, TagSummary)> = visible
			.into_iter()
			.filter_map(|tag| Rank::of(&tag, &wanted).map(|rank| (rank, tag)))
			.collect();
		ranked.sort_by(|(a, tag_a), (b, tag_b)| {
			a.cmp(b)
				.then_with(|| tag_b.count.cmp(&tag_a.count))
				.then_with(|| tag_a.name.cmp(&tag_b.name))
		});
		ranked.into_iter().map(|(_, tag)| tag).collect()
	};
	matches.truncate(MATCH_LIMIT);

	Some(TagCompletion {
		range_start: word.start,
		range_end: word.end,
		matches,
		create,
	})
}

fn lowercase(text: &str) -> Vec<char> {
	text.chars().flat_map(char::to_lowercase).collect()
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, PartialOrd, Ord)]
struct Rank {
	kind: u8,
	length: usize,
	start: usize,
}

impl Rank {
	fn of(tag: &TagSummary, wanted: &[char]) -> Option<Rank> {
		let name = lowercase(&tag.name);
		let mut start = None;
		let mut next = 0;
		for (at, c) in name.iter().enumerate() {
			if wanted.get(next) == Some(c) {
				start.get_or_insert(at);
				next += 1;
			}
		}
		if next < wanted.len() {
			return None;
		}
		let kind = if name == wanted {
			0
		} else if name.starts_with(wanted) {
			1
		} else {
			2
		};
		Some(Rank {
			kind,
			length: name.len(),
			start: start.unwrap_or_default(),
		})
	}
}

struct Word<'a> {
	text: &'a str,
	start: usize,
	end: usize,
}

/// `useCurrentWordRange.ts`: back from the cursor to the previous whitespace.
/// A cursor past the end, or at the start of a word, has no word.
fn current_word(text: &str, cursor: usize) -> Option<Word<'_>> {
	if cursor == 0 || cursor > text.encode_utf16().count() {
		return None;
	}
	let (end_byte, end) = boundary(text, cursor);
	let mut start_byte = end_byte;
	let mut start = end;
	for c in text[..end_byte].chars().rev() {
		if is_js_whitespace(c) {
			break;
		}
		start_byte -= c.len_utf8();
		start -= c.len_utf16();
	}
	(start_byte < end_byte).then(|| Word {
		text: &text[start_byte..end_byte],
		start,
		end,
	})
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagEdit {
	pub text: String,
	/// UTF-16 offset just after the inserted tag and its space.
	pub cursor: usize,
}

/// `handleSelect`: puts `#tag` where the typed word was, and a space after it
/// unless one already follows. Offsets are UTF-16 and are held to the text.
pub fn apply_tag_completion(
	text: &str,
	range_start: usize,
	range_end: usize,
	tag: &str,
) -> TagEdit {
	let (start_byte, start_units) = boundary(text, range_start);
	let (end_byte, _) = boundary(text, range_end.max(start_units));
	let space = if text[end_byte..].starts_with(' ') {
		""
	} else {
		" "
	};
	let mut edited = String::with_capacity(text.len() + tag.len() + 2);
	edited.push_str(&text[..start_byte]);
	edited.push('#');
	edited.push_str(tag);
	edited.push_str(space);
	edited.push_str(&text[end_byte..]);
	TagEdit {
		text: edited,
		cursor: start_units + 1 + tag.encode_utf16().count() + space.len(),
	}
}

/// The byte and UTF-16 offset of the last character start at or before
/// `units`.
fn boundary(text: &str, units: usize) -> (usize, usize) {
	let mut seen = 0;
	for (byte, c) in text.char_indices() {
		if seen + c.len_utf16() > units {
			return (byte, seen);
		}
		seen += c.len_utf16();
	}
	(text.len(), seen)
}

#[cfg(test)]
mod tests {
	use proptest::prelude::*;
	use veritas_domain::{
		AccountId, BudgetType, CivilDate, Money, SplitRole, Transaction, TransactionId,
	};

	use super::*;
	use crate::register;

	fn text(content: &str) -> NoteSegment {
		NoteSegment::Text(content.to_owned())
	}

	fn tag(name: &str) -> NoteSegment {
		NoteSegment::Tag(name.to_owned())
	}

	fn tag_names(notes: &str) -> Vec<String> {
		parse_notes(notes)
			.into_iter()
			.filter_map(|segment| match segment {
				NoteSegment::Tag(name) => Some(name),
				NoteSegment::Text(_) => None,
			})
			.collect()
	}

	/// The tag cases of `notes/linkParser.test.ts` ("tag offsets"). Its link
	/// cases need URL detection, which isn't ported, but a link beside a tag
	/// leaves the tag as it is.
	#[test]
	fn the_tags_in_each_of_actuals_cases_are_found() {
		let cases: [(&str, &[&str]); 11] = [
			("#tag", &["tag"]),
			("buy milk #food today", &["food"]),
			("#a #b  #c", &["a", "b", "c"]),
			("#a#b", &["a", "b"]),
			("word#tag", &["tag"]),
			("#dup and #dup", &["dup", "dup"]),
			("see https://example.com/x #after", &["after"]),
			(
				"#before [docs](https://example.com) #after",
				&["before", "after"],
			),
			("www.example.com, #after", &["after"]),
			("##escaped #real", &["real"]),
			("/usr/bin/x #path", &["path"]),
		];
		for (notes, expected) in cases {
			assert_eq!(tag_names(notes), expected, "{notes:?}");
		}
	}

	#[test]
	fn text_and_tags_come_out_in_order_with_whitespace_kept() {
		assert_eq!(
			parse_notes("buy milk #food today"),
			[text("buy milk "), tag("food"), text(" today")]
		);
		assert_eq!(
			parse_notes("a\n\t#b  #c"),
			[text("a\n\t"), tag("b"), text("  "), tag("c")]
		);
		assert_eq!(parse_notes("#a#b"), [tag("a"), tag("b")]);
		assert_eq!(parse_notes("word#tag"), [text("word"), tag("tag")]);
		assert_eq!(parse_notes(""), []);
		assert_eq!(parse_notes("  "), [text("  ")]);
	}

	#[test]
	fn a_doubled_hash_shows_as_one_literal_hash() {
		assert_eq!(
			parse_notes("##escaped #real"),
			[text("#escaped "), tag("real")]
		);
		assert_eq!(parse_notes("###a"), [text("##a")]);
		assert_eq!(parse_notes("#a##b#c"), [tag("a"), text("#b"), tag("c")]);
		assert_eq!(parse_notes("x##a#b"), [text("x#a"), tag("b")]);
		assert_eq!(parse_notes("a#"), [text("a#")]);
		assert_eq!(parse_notes("#"), [text("#")]);
		assert_eq!(parse_notes("## #"), [text("## #")]);
		assert_eq!(parse_notes("##"), [text("##")]);
	}

	#[test]
	fn words_split_at_javascript_whitespace() {
		assert_eq!(
			parse_notes("#a\u{a0}#b"),
			[tag("a"), text("\u{a0}"), tag("b")]
		);
		assert_eq!(parse_notes("#a\u{85}b"), [tag("a\u{85}b")]);
		assert_eq!(parse_notes("#a\u{feff}b"), [tag("a"), text("\u{feff}b")]);
		assert_eq!(parse_notes("#café"), [tag("café")]);
	}

	#[test]
	fn the_tags_in_every_case_are_the_registers_once_each() {
		for notes in [
			"one #two ##three #four",
			"#one#two",
			"a#b #b",
			"## # #",
			"#café ok",
			"#a\u{feff}b",
			"#a\u{85}b",
			"#a\u{a0}#b\u{2028}c",
			"#dup and #dup",
			"##escaped #real",
		] {
			assert_eq!(
				first_of_each(notes),
				register::tags(Some(notes)),
				"{notes:?}"
			);
		}
	}

	fn first_of_each(notes: &str) -> Vec<String> {
		let mut seen: Vec<String> = Vec::new();
		for name in tag_names(notes) {
			if !seen.contains(&name) {
				seen.push(name);
			}
		}
		seen
	}

	proptest! {
		#[test]
		fn any_notes_give_the_registers_tags(
			notes in proptest::collection::vec(
				prop_oneof![
					Just('#'), Just('#'), Just('a'), Just('b'), Just(' '), Just('\n'),
					Just('\u{a0}'), Just('\u{feff}'), Just('\u{85}'), Just('é'), Just('😀'),
				],
				0..40,
			).prop_map(|chars| chars.into_iter().collect::<String>())
		) {
			prop_assert_eq!(first_of_each(&notes), register::tags(Some(&notes)));
			let words: Vec<&str> = notes.split(is_js_whitespace).filter(|w| !w.is_empty()).collect();
			let shown: String = parse_notes(&notes)
				.iter()
				.map(|segment| match segment {
					NoteSegment::Text(content) => content.clone(),
					NoteSegment::Tag(name) => format!("#{name}"),
				})
				.collect();
			prop_assert!(shown.len() <= notes.len(), "only a doubled # shrinks the notes");
			prop_assert_eq!(
				shown.split(is_js_whitespace).filter(|w| !w.is_empty()).count(),
				words.len()
			);
		}
	}

	fn note_row(id: &str, notes: &str) -> Transaction {
		Transaction {
			id: TransactionId::new(id),
			account: AccountId::new("account"),
			date: CivilDate::new(2026, 10, 1).unwrap(),
			amount: Money::from_minor(-100),
			payee: None,
			imported_payee: None,
			category: None,
			notes: Some(notes.to_owned()),
			cleared: false,
			reconciled: false,
			split: SplitRole::None,
			transfer: None,
			schedule: None,
			starting_balance: false,
			sort_order: 1.0,
			tombstone: false,
			split_error: None,
		}
	}

	fn tag_row(name: &str, hidden: bool, deleted: bool) -> Tag {
		Tag {
			id: TagId::new(format!("id-{name}")),
			name: name.to_owned(),
			color: None,
			description: None,
			hidden,
			tombstone: deleted,
		}
	}

	/// `food` (3 uses), `foo`, `food-court`, `Roof`, `hobby` (2 uses, notes
	/// only), `old` hidden and `gone` deleted.
	fn budget() -> BudgetData {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for row in [
			tag_row("food", false, false),
			tag_row("foo", false, false),
			tag_row("food-court", false, false),
			tag_row("Roof", false, false),
			tag_row("old", true, false),
			tag_row("gone", false, true),
		] {
			data.tags.insert(row.id.clone(), row);
		}
		for (id, notes) in [
			("1", "#food #hobby"),
			("2", "#food #hobby"),
			("3", "#food #old"),
		] {
			data.transactions
				.insert(TransactionId::new(id), note_row(id, notes));
		}
		data
	}

	fn names(completion: &TagCompletion) -> Vec<&str> {
		completion
			.matches
			.iter()
			.map(|tag| tag.name.as_str())
			.collect()
	}

	#[test]
	fn a_bare_hash_lists_every_visible_tag_most_used_first() {
		let found = suggest_tags(&budget(), "#", 1).unwrap();
		assert_eq!(
			names(&found),
			["food", "hobby", "Roof", "foo", "food-court"]
		);
		assert_eq!((found.range_start, found.range_end), (0, 1));
		assert_eq!(found.create, None);
	}

	#[test]
	fn there_is_nothing_unless_the_word_starts_with_a_hash() {
		let data = budget();
		assert_eq!(suggest_tags(&data, "food", 4), None);
		assert_eq!(suggest_tags(&data, "", 0), None);
		assert_eq!(
			suggest_tags(&data, "#food ", 6),
			None,
			"the cursor follows a space"
		);
		assert_eq!(suggest_tags(&data, "#food", 0), None);
		assert_eq!(suggest_tags(&data, "#food", 99), None);
		assert_eq!(
			suggest_tags(&data, "a#b", 3),
			None,
			"the word starts with a"
		);
	}

	#[test]
	fn matches_are_a_case_insensitive_subsequence_ranked_exact_then_prefix() {
		let data = budget();
		let found = suggest_tags(&data, "#foo", 4).unwrap();
		assert_eq!(names(&found), ["foo", "food", "food-court"]);
		assert_eq!(found.create, None, "foo exists");

		let found = suggest_tags(&data, "#FOOD", 5).unwrap();
		assert_eq!(names(&found), ["food", "food-court"]);
		assert_eq!(
			found.create.as_deref(),
			Some("FOOD"),
			"tag names are case sensitive"
		);

		let found = suggest_tags(&data, "#fd", 3).unwrap();
		assert_eq!(names(&found), ["food", "food-court"]);

		let found = suggest_tags(&data, "#roof", 5).unwrap();
		assert_eq!(names(&found), ["Roof"]);
	}

	#[test]
	fn hidden_and_deleted_tags_are_never_offered() {
		let data = budget();
		let found = suggest_tags(&data, "#old", 4).unwrap();
		assert_eq!(names(&found), Vec::<&str>::new());
		assert_eq!(
			found.create.as_deref(),
			Some("old"),
			"no visible tag has it"
		);
		let found = suggest_tags(&data, "#gone", 5).unwrap();
		assert_eq!(found.create.as_deref(), Some("gone"));
	}

	#[test]
	fn equal_length_matches_rank_by_where_the_match_starts() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for name in ["ab", "xab", "a-b", "abc"] {
			let row = tag_row(name, false, false);
			data.tags.insert(row.id.clone(), row);
		}
		let found = suggest_tags(&data, "#ab", 3).unwrap();
		assert_eq!(names(&found), ["ab", "abc", "a-b", "xab"]);
	}

	#[test]
	fn create_is_the_single_hash_name_when_it_is_a_valid_new_tag() {
		let data = budget();
		let create = |typed: &str| {
			suggest_tags(&data, typed, typed.encode_utf16().count())
				.unwrap()
				.create
		};
		assert_eq!(create("#brand-new"), Some("brand-new".to_owned()));
		assert_eq!(create("##brand-new"), Some("brand-new".to_owned()));
		assert_eq!(create("#"), None);
		assert_eq!(create("##"), None);
		assert_eq!(create("#a#b"), None, "a tag name has no #");
		assert_eq!(create("#food"), None);
		assert_eq!(
			create("##food"),
			None,
			"food exists once the hashes are one"
		);
	}

	#[test]
	fn extra_leading_hashes_are_dropped_before_matching() {
		let found = suggest_tags(&budget(), "##foo", 5).unwrap();
		assert_eq!(names(&found), ["foo", "food", "food-court"]);
		assert_eq!((found.range_start, found.range_end), (0, 5));
	}

	#[test]
	fn the_word_runs_from_the_previous_whitespace_to_the_cursor() {
		let data = budget();
		let notes = "buy #foo now";
		let found = suggest_tags(&data, notes, 8).unwrap();
		assert_eq!((found.range_start, found.range_end), (4, 8));
		let found = suggest_tags(&data, notes, 6).unwrap();
		assert_eq!((found.range_start, found.range_end), (4, 6));
		assert_eq!(names(&found), ["foo", "food", "food-court", "Roof"]);
		let found = suggest_tags(&data, "x\n#fo", 5).unwrap();
		assert_eq!((found.range_start, found.range_end), (2, 5));
	}

	#[test]
	fn offsets_count_utf16_units() {
		let data = budget();
		let notes = "😀 é #fo";
		let units = notes.encode_utf16().count();
		assert_eq!(units, 8);
		let found = suggest_tags(&data, notes, units).unwrap();
		assert_eq!((found.range_start, found.range_end), (5, 8));
		assert_eq!(
			suggest_tags(&data, "😀 #fo", 6).map(|found| (found.range_start, found.range_end)),
			Some((3, 6))
		);
		assert_eq!(
			suggest_tags(&data, "😀 #fo", 1).map(|found| found.range_end),
			None,
			"mid-pair rounds down to the start of the word"
		);
	}

	#[test]
	fn the_list_stops_at_a_hundred() {
		let mut data = BudgetData::empty(BudgetType::Envelope);
		for index in 0..150 {
			let row = tag_row(&format!("t{index:03}"), false, false);
			data.tags.insert(row.id.clone(), row);
		}
		assert_eq!(suggest_tags(&data, "#", 1).unwrap().matches.len(), 100);
		assert_eq!(suggest_tags(&data, "#t", 2).unwrap().matches.len(), 100);
	}

	#[test]
	fn accepting_a_tag_replaces_the_word_and_adds_a_space() {
		let edit = apply_tag_completion("buy #fo now", 4, 7, "food");
		assert_eq!(edit.text, "buy #food now");
		assert_eq!(edit.cursor, 9, "after the tag: a space already follows");

		let edit = apply_tag_completion("buy #fo", 4, 7, "food");
		assert_eq!(edit.text, "buy #food ");
		assert_eq!(edit.cursor, 10);

		let edit = apply_tag_completion("#", 0, 1, "food");
		assert_eq!((edit.text.as_str(), edit.cursor), ("#food ", 6));

		let edit = apply_tag_completion("##fo\nnext", 0, 4, "food");
		assert_eq!((edit.text.as_str(), edit.cursor), ("#food \nnext", 6));
	}

	#[test]
	fn accepting_counts_utf16_units() {
		let edit = apply_tag_completion("😀 #fo", 3, 6, "café");
		assert_eq!(edit.text, "😀 #café ");
		assert_eq!(edit.cursor, 3 + 1 + 4 + 1);
		let edit = apply_tag_completion("#fo 😀", 0, 3, "😀");
		assert_eq!(edit.text, "#😀 😀");
		assert_eq!(edit.cursor, 3);
	}

	#[test]
	fn accepting_holds_odd_offsets_to_the_text() {
		let edit = apply_tag_completion("ab", 9, 12, "x");
		assert_eq!((edit.text.as_str(), edit.cursor), ("ab#x ", 5));
		let edit = apply_tag_completion("ab", 2, 1, "x");
		assert_eq!(edit.text, "ab#x ");
	}

	fn rows_of(rows: Vec<Row>) -> Tag {
		match rows.as_slice() {
			[Row::Tag(tag)] => tag.clone(),
			other => panic!("one tag row, got {other:?}"),
		}
	}

	fn named(names: &[&str]) -> Vec<String> {
		names.iter().map(|name| (*name).to_owned()).collect()
	}

	fn apply(
		data: &mut BudgetData,
		plan: impl FnOnce(&BudgetData) -> Result<Vec<Row>, CoreError>,
	) -> Tag {
		let tag = rows_of(plan(data).unwrap());
		data.tags.insert(tag.id.clone(), tag.clone());
		tag
	}

	#[test]
	fn a_color_is_stored_as_given_for_a_tag_that_was_only_in_notes() {
		let mut data = budget();
		let made = apply(&mut data, |data| {
			set_tag_color(data, "hobby", Some(" #aBc123 "))
		});
		assert_eq!(made.color.as_deref(), Some("#aBc123"));
		assert_eq!(made.name, "hobby");
		assert_eq!(made.description, None);
		assert!(!made.hidden && !made.tombstone);
		assert_eq!(data.tags.len(), 7);
		assert_eq!(made.id.as_str().len(), 36, "a new UUID, as Actual makes");
	}

	#[test]
	fn a_color_change_keeps_the_rest_of_the_row_and_none_clears_it() {
		let mut data = budget();
		let old = data.tags.get(&TagId::new("id-old")).unwrap().clone();
		let colored = apply(&mut data, |data| {
			set_tag_color(data, "old", Some("#00ff00"))
		});
		assert_eq!(
			colored,
			Tag {
				color: Some("#00ff00".to_owned()),
				..old.clone()
			}
		);
		assert!(colored.hidden);
		let cleared = apply(&mut data, |data| set_tag_color(data, "old", None));
		assert_eq!(cleared, old);
	}

	#[test]
	fn only_a_six_digit_hex_color_is_accepted() {
		let data = budget();
		for bad in [
			"",
			"red",
			"#fff",
			"#12345",
			"#1234567",
			"123456",
			"#gggggg",
			"#12 456",
			"rgb(1,2,3)",
		] {
			assert!(
				matches!(
					set_tag_color(&data, "food", Some(bad)),
					Err(CoreError::Invalid(_))
				),
				"{bad:?}"
			);
		}
		assert!(set_tag_color(&data, "food", Some("#FFFFFF")).is_ok());
		assert!(set_tag_color(&data, "food", Some("#ffffff")).is_ok());
	}

	#[test]
	fn a_deleted_tag_comes_back_with_the_new_color_and_no_description() {
		let mut data = budget();
		let id = TagId::new("id-gone");
		data.tags.get_mut(&id).unwrap().description = Some("kept?".to_owned());
		let back = apply(&mut data, |data| {
			set_tag_color(data, "gone", Some("#112233"))
		});
		assert_eq!(back.id, id, "the same row, not a second one");
		assert_eq!(back.color.as_deref(), Some("#112233"));
		assert_eq!(
			back.description, None,
			"createTag passes a null description"
		);
		assert!(!back.tombstone);
		assert_eq!(data.tags.len(), 6);
	}

	#[test]
	fn creating_a_tag_validates_the_name_and_revives_a_row_of_that_name() {
		let mut data = budget();
		for bad in ["", "  ", "#x", "a b", "a#b", "a\tb", "a\u{a0}b"] {
			assert!(
				matches!(create_tag(&data, bad), Err(CoreError::Invalid(_))),
				"{bad:?}"
			);
		}
		let made = apply(&mut data, |data| create_tag(data, "  fresh "));
		assert_eq!(made.name, "fresh");
		assert_eq!(made.color, None);

		data.tags.get_mut(&TagId::new("id-food")).unwrap().color = Some("#abcdef".to_owned());
		let reset = apply(&mut data, |data| create_tag(data, "food"));
		assert_eq!(reset.id.as_str(), "id-food");
		assert_eq!(
			reset.color, None,
			"createTag on an existing tag resets its color"
		);

		let back = apply(&mut data, |data| create_tag(data, "gone"));
		assert_eq!(back.id.as_str(), "id-gone");
		assert!(!back.tombstone);
	}

	#[test]
	fn hiding_and_showing_a_tag_changes_only_hidden() {
		let mut data = budget();
		let food = data.tags.get(&TagId::new("id-food")).unwrap().clone();
		let hidden = apply(&mut data, |data| {
			set_tags_hidden(data, &named(&["food"]), true)
		});
		assert_eq!(
			hidden,
			Tag {
				hidden: true,
				..food.clone()
			}
		);
		let shown = apply(&mut data, |data| {
			set_tags_hidden(data, &named(&["food"]), false)
		});
		assert_eq!(shown, food);

		let made = apply(&mut data, |data| {
			set_tags_hidden(data, &named(&["hobby"]), true)
		});
		assert!(made.hidden && made.color.is_none());
		assert_eq!(suggest_tags(&data, "#hob", 4).unwrap().matches, []);
	}

	#[test]
	fn deleting_a_tag_tombstones_its_row_and_touches_no_note() {
		let mut data = budget();
		let notes_before: Vec<_> = data
			.transactions
			.values()
			.map(|t| t.notes.clone())
			.collect();
		let gone = apply(&mut data, |data| delete_tags(data, &named(&["food"])));
		assert!(gone.tombstone);
		assert_eq!(gone.id.as_str(), "id-food");
		let notes_after: Vec<_> = data
			.transactions
			.values()
			.map(|t| t.notes.clone())
			.collect();
		assert_eq!(notes_before, notes_after);
		assert_eq!(
			register::tag_summaries(&data)
				.iter()
				.filter(|t| t.name == "food")
				.count(),
			1,
			"still listed, from the notes"
		);
		for name in ["food", "hobby", "never-seen", "gone"] {
			assert!(
				matches!(
					delete_tags(&data, &named(&[name])),
					Err(CoreError::NotFound { entity: "tag", .. })
				),
				"{name}"
			);
		}
	}

	fn write(data: &mut BudgetData, rows: Vec<Row>) {
		for row in rows {
			match row {
				Row::Tag(tag) => {
					data.tags.insert(tag.id.clone(), tag);
				}
				Row::Transaction(row) => {
					data.transactions.insert(row.id.clone(), row);
				}
				Row::TaxTag(TaxTag {
					tag,
					bucket: Some(bucket),
				}) => {
					data.tax_tags.insert(tag, bucket);
				}
				Row::TaxTag(TaxTag { tag, bucket: None }) => {
					data.tax_tags.remove(&tag);
				}
				other => panic!("an unexpected row: {other:?}"),
			}
		}
	}

	fn notes_of(data: &BudgetData, id: &str) -> String {
		data.transactions[&TransactionId::new(id)]
			.notes
			.clone()
			.unwrap()
	}

	fn listed(data: &BudgetData, search: &str, with_hidden: bool) -> Vec<String> {
		tag_list(data, search, with_hidden)
			.tags
			.into_iter()
			.map(|tag| tag.name)
			.collect()
	}

	/// The cases of `renameTagInNotes` in `loot-core/src/shared/tags.test.ts`,
	/// and a few more.
	#[test]
	fn a_tag_is_renamed_in_notes_as_actual_renames_it() {
		let renamed = |notes: &str| rename_in_notes(notes, "old", "new");
		for (notes, expected) in [
			("#old", "#new"),
			("lunch #old today", "lunch #new today"),
			("#old #old", "#new #new"),
			("#old#old", "#new#new"),
			("word#old", "word#new"),
			("#a#old#b", "#a#new#b"),
			("##old #old", "##old #new"),
			("#old\u{a0}x", "#new\u{a0}x"),
			("#older #old", "#older #new"),
			("é#old\n#old", "é#new\n#new"),
			("#old##old", "#new##old"),
		] {
			assert_eq!(renamed(notes).as_deref(), Some(expected), "{notes:?}");
		}
		for notes in ["", "old", "##old", "#older", "#Old", "#old-1", "# old"] {
			assert_eq!(renamed(notes), None, "{notes:?}");
		}
		assert_eq!(
			rename_in_notes("#a.b #axb", "a.b", "$&").as_deref(),
			Some("#$& #axb"),
			"names are text, never patterns"
		);
	}

	proptest! {
		#[test]
		fn renaming_changes_exactly_the_tags_the_register_reads(
			notes in proptest::collection::vec(
				prop_oneof![
					Just('#'), Just('#'), Just('a'), Just('a'), Just('b'), Just(' '),
					Just('\u{a0}'), Just('\u{feff}'), Just('\u{85}'), Just('é'),
				],
				0..40,
			).prop_map(|chars| chars.into_iter().collect::<String>())
		) {
			let before = register::tags(Some(&notes));
			let renamed = rename_in_notes(&notes, "a", "zz");
			prop_assert_eq!(renamed.is_some(), before.iter().any(|tag| tag == "a"));
			if let Some(renamed) = renamed {
				let expected: Vec<String> = before
					.iter()
					.map(|tag| if tag == "a" { "zz".to_owned() } else { tag.clone() })
					.collect();
				prop_assert_eq!(register::tags(Some(&renamed)), expected);
			}
		}
	}

	#[test]
	fn renaming_a_tag_rewrites_the_notes_that_carry_it_and_no_others() {
		let mut data = budget();
		let mut deleted = note_row("4", "#food");
		deleted.tombstone = true;
		data.transactions.insert(deleted.id.clone(), deleted);
		data.transactions
			.insert(TransactionId::new("5"), note_row("5", "#food-court ##food"));
		let rows = rename_tag(&data, "food", " meals ").unwrap();
		assert_eq!(rows.len(), 4, "the tag and three notes");
		write(&mut data, rows);
		assert_eq!(data.tags[&TagId::new("id-food")].name, "meals");
		assert_eq!(notes_of(&data, "1"), "#meals #hobby");
		assert_eq!(notes_of(&data, "3"), "#meals #old");
		assert_eq!(notes_of(&data, "4"), "#food");
		assert_eq!(notes_of(&data, "5"), "#food-court ##food");
	}

	#[test]
	fn a_name_in_use_or_kept_by_a_deleted_tag_is_refused() {
		let data = budget();
		for (to, why) in [
			("foo", "already have a tag"),
			("old", "already have a tag"),
			("gone", "had a tag with that name before"),
			("two words", "can't be blank"),
			("", "can't be blank"),
			("#x", "can't be blank"),
		] {
			let Err(CoreError::Invalid(message)) = rename_tag(&data, "food", to) else {
				panic!("{to:?} was taken");
			};
			assert!(message.contains(why), "{to:?}: {message}");
		}
		assert_eq!(rename_tag(&data, "food", "food").unwrap(), []);
		for name in ["gone", "hobby"] {
			assert!(matches!(
				rename_tag(&data, name, "x"),
				Err(CoreError::NotFound { entity: "tag", .. })
			));
		}
		assert_eq!(
			rename_tag(&data, "food", "hobby").unwrap().len(),
			4,
			"a name only in notes is free, as in Actual"
		);
	}

	/// `createTag` only trims, so the YNAB importer's flags can have spaces.
	#[test]
	fn a_tag_whose_name_couldnt_be_typed_here_can_still_be_changed() {
		for name in ["Needs review", "#1 priority", " padded"] {
			let mut data = budget();
			let row = tag_row(name, false, false);
			data.tags.insert(row.id.clone(), row.clone());

			let colored = apply(&mut data, |data| set_tag_color(data, name, Some("#112233")));
			assert_eq!(colored.color.as_deref(), Some("#112233"));
			let described = apply(&mut data, |data| {
				set_tag_description(data, name, "From YNAB")
			});
			assert_eq!(described.description.as_deref(), Some("From YNAB"));
			for hidden in [true, false] {
				let rows = set_tags_hidden(&data, &named(&[name, "food"]), hidden).unwrap();
				assert_eq!(rows.len(), 2);
				write(&mut data, rows);
				assert_eq!(data.tags[&row.id].hidden, hidden);
			}
			assert_eq!(data.tags.len(), 7, "{name:?}: no second row");

			assert!(matches!(
				rename_tag(&data, name, "still two words"),
				Err(CoreError::Invalid(_))
			));
			let mut renamed = budget();
			renamed.tags = data.tags.clone();
			let note = note_row("4", &format!("#{name} #food"));
			renamed.transactions.insert(note.id.clone(), note);
			let rows = rename_tag(&renamed, name, "review").unwrap();
			write(&mut renamed, rows);
			assert_eq!(renamed.tags[&row.id].name, "review");
			if name == "Needs review" {
				assert_eq!(notes_of(&renamed, "4"), "#review #food", "as Actual does");
			}

			let rows = delete_tags(&data, &named(&["food", name])).unwrap();
			write(&mut data, rows);
			assert!(data.tags[&row.id].tombstone && data.tags[&TagId::new("id-food")].tombstone);
		}
		assert!(
			matches!(
				set_tag_color(&budget(), "Needs review", None),
				Err(CoreError::Invalid(_))
			),
			"a new one still can't"
		);
	}

	#[test]
	fn names_that_only_look_alike_are_two_tags() {
		let mut data = budget();
		for name in ["caf\u{e9}", "cafe\u{301}"] {
			let row = tag_row(name, false, false);
			data.tags.insert(row.id.clone(), row);
		}
		let rows = delete_tags(&data, &named(&["cafe\u{301}"])).unwrap();
		assert_eq!(rows_of(rows).id.as_str(), "id-cafe\u{301}");
		let list = tag_list(&data, "", true).tags;
		let ids: BTreeSet<&TagId> = list.iter().map(|tag| &tag.id).collect();
		assert_eq!(ids.len(), list.len());
	}

	#[test]
	fn what_a_tag_means_for_tax_follows_its_name() {
		let mut data = budget();
		data.tax_tags
			.insert("food".to_owned(), "business_expense".to_owned());
		let rows = rename_tag(&data, "food", "meals").unwrap();
		write(&mut data, rows);
		assert_eq!(
			data.tax_tags.iter().collect::<Vec<_>>(),
			[(&"meals".to_owned(), &"business_expense".to_owned())]
		);

		data.tax_tags.insert("hobby".to_owned(), "none".to_owned());
		let rows = rename_tag(&data, "meals", "hobby").unwrap();
		write(&mut data, rows);
		assert_eq!(data.tax_tags["hobby"], "none", "EXP-6.3: its own stays");
	}

	#[test]
	fn adding_a_tag_takes_a_color_and_a_description_and_refuses_a_live_name() {
		let mut data = budget();
		let made = apply(&mut data, |data| {
			add_tag(data, "trip", Some("#112233"), Some("Summer"))
		});
		assert_eq!(made.color.as_deref(), Some("#112233"));
		assert_eq!(made.description.as_deref(), Some("Summer"));
		for name in ["trip", "food", "old"] {
			assert!(
				matches!(add_tag(&data, name, None, None), Err(CoreError::Invalid(_))),
				"{name}"
			);
		}
		assert!(add_tag(&data, "x", Some("red"), None).is_err());
		let back = apply(&mut data, |data| add_tag(data, "gone", None, Some("")));
		assert_eq!((back.id.as_str(), back.tombstone), ("id-gone", false));
		assert_eq!(back.description.as_deref(), Some(""));
	}

	#[test]
	fn a_description_is_kept_as_typed_and_an_unchanged_one_writes_nothing() {
		let mut data = budget();
		assert_eq!(set_tag_description(&data, "food", "").unwrap(), []);
		let said = apply(&mut data, |data| {
			set_tag_description(data, "food", " Eating out ")
		});
		assert_eq!(said.description.as_deref(), Some(" Eating out "));
		assert_eq!(
			set_tag_description(&data, "food", " Eating out ").unwrap(),
			[]
		);
		let cleared = apply(&mut data, |data| set_tag_description(data, "food", ""));
		assert_eq!(cleared.description.as_deref(), Some(""));
		assert!(set_tag_description(&data, "hobby", "x").is_err());
	}

	#[test]
	fn discovering_adds_the_tags_only_in_notes_and_brings_back_deleted_ones() {
		let mut data = budget();
		data.tags.get_mut(&TagId::new("id-gone")).unwrap().color = Some("#112233".to_owned());
		data.transactions.insert(
			TransactionId::new("4"),
			note_row("4", "#gone ##escaped #hobby"),
		);
		let mut deleted = note_row("5", "#unseen");
		deleted.tombstone = true;
		data.transactions.insert(deleted.id.clone(), deleted);
		let rows = discover_tags(&data);
		assert_eq!(rows.len(), 2);
		write(&mut data, rows);
		assert_eq!(
			listed(&data, "", true),
			["foo", "food", "food-court", "gone", "hobby", "old", "Roof"]
		);
		assert_eq!(data.tags[&TagId::new("id-gone")].color, None);
		assert_eq!(discover_tags(&data), []);
	}

	#[test]
	fn several_tags_are_deleted_or_hidden_together_or_not_at_all() {
		let mut data = budget();
		assert!(delete_tags(&data, &named(&["food", "never-seen"])).is_err());
		assert!(set_tags_hidden(&data, &named(&["food", "a b"]), true).is_err());
		let rows = set_tags_hidden(&data, &named(&["food", "foo", "food"]), true).unwrap();
		assert_eq!(rows.len(), 2);
		write(&mut data, rows);
		assert_eq!(listed(&data, "", false), ["food-court", "Roof"]);
		let rows = delete_tags(&data, &named(&["food", "Roof"])).unwrap();
		write(&mut data, rows);
		assert_eq!(listed(&data, "", true), ["foo", "food-court", "old"]);
	}

	#[test]
	fn the_list_is_the_tags_table_searched_by_name() {
		let mut data = budget();
		data.tags
			.get_mut(&TagId::new("id-food"))
			.unwrap()
			.description = Some("Roof garden".to_owned());
		let list = tag_list(&data, "", false);
		assert_eq!(list.unfiltered, 4, "hobby has no row and old is hidden");
		let food = list.tags.iter().find(|tag| tag.name == "food").unwrap();
		assert_eq!(food.count, 3);
		assert_eq!(listed(&data, "FOO", false), ["foo", "food", "food-court"]);
		assert_eq!(
			listed(&data, " #roof", false),
			["Roof"],
			"names only, never descriptions"
		);
		assert_eq!(listed(&data, "old", false), Vec::<String>::new());
		assert_eq!(listed(&data, "old", true), ["old"]);
		assert_eq!(tag_list(&data, "zzz", true).unfiltered, 5);
		let cafe = tag_row("Café", false, false);
		data.tags.insert(cafe.id.clone(), cafe);
		assert_eq!(listed(&data, "cafe", false), ["Café"]);
	}

	#[test]
	fn the_list_is_in_actuals_order() {
		let mut names = vec![
			"trip10", "Trip2", "trip02", "étude", "Zoo", "_x", "2027", "apple", "trip", "300",
		];
		names.sort_by(|a, b| collate(a, b).then_with(|| a.cmp(b)));
		assert_eq!(
			names,
			[
				"_x", "300", "2027", "apple", "étude", "trip", "Trip2", "trip02", "trip10", "Zoo"
			]
		);
	}
}
