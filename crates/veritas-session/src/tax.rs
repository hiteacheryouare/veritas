//! Tax buckets as the app sets them: a category's bucket and what each tag
//! means (docs/finance/tax-buckets.md TAX-1 to TAX-4). Veritas organizes
//! what the user tagged and never judges it, so no bucket is refused on a
//! category of any kind.

use veritas_domain::{
	BudgetData, CategoryId, CategoryKind, CategoryMeta, CategoryMetaRow, CoreError, Row, TaxTag,
	is_js_whitespace,
};
use veritas_reports::{Bucket, Direction};

/// The bucket id a tag maps to when it takes a row out of its category's
/// bucket (TAX-2).
const EXCLUDE: &str = "none";

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum TagMeaning {
	Bucket(Bucket),
	/// Removes a row from its category's bucket, whatever its other tags say.
	Exclude,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct CategoryBucket {
	pub category: CategoryId,
	pub bucket: Option<Bucket>,
	/// The bucket counts the other way from the category's kind, such as
	/// Charitable giving on an income category, so its rows count as
	/// negative (TAX-4). Allowed; the app says so in a plain note.
	pub opposite_direction: bool,
	/// A stored bucket id Veritas doesn't know, which counts nowhere
	/// (TAX-3.6) and shows as "Unknown bucket" until it's replaced (TAX-10).
	pub unknown_bucket: bool,
	/// Archived, so the app labels it "Archived" rather than "Hidden" (TAX-10).
	pub archived: bool,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TagMapping {
	pub tag: String,
	/// `None` is a stored id Veritas doesn't know, which counts as unmapped
	/// (TAX-3.6) until the user remaps it.
	pub meaning: Option<TagMeaning>,
	pub stored: String,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct TaxSetup {
	/// Every live category, in no particular order.
	pub categories: Vec<CategoryBucket>,
	/// By tag, in code point order.
	pub tags: Vec<TagMapping>,
}

fn opposite(data: &BudgetData, category: &CategoryId, bucket: Bucket) -> bool {
	let income = data.category_kind(category) == CategoryKind::Income;
	(bucket.direction() == Direction::Inflow) != income
}

pub fn tax_setup(data: &BudgetData) -> TaxSetup {
	let categories = data
		.categories
		.values()
		.filter(|category| !category.tombstone)
		.map(|category| {
			let meta = data.category_meta.get(&category.id);
			let stored = meta.and_then(|meta| meta.tax_bucket.as_deref());
			let bucket = stored.and_then(Bucket::parse);
			CategoryBucket {
				category: category.id.clone(),
				bucket,
				opposite_direction: bucket
					.is_some_and(|bucket| opposite(data, &category.id, bucket)),
				unknown_bucket: stored.is_some() && bucket.is_none(),
				archived: meta.is_some_and(|meta| meta.archived_on.is_some()),
			}
		})
		.collect();
	let tags = data
		.tax_tags
		.iter()
		.map(|(tag, stored)| TagMapping {
			tag: tag.clone(),
			meaning: if stored == EXCLUDE {
				Some(TagMeaning::Exclude)
			} else {
				Bucket::parse(stored).map(TagMeaning::Bucket)
			},
			stored: stored.clone(),
		})
		.collect();
	TaxSetup { categories, tags }
}

/// A bucket, or `None` to clear it. `none` is never stored on a category:
/// it only means something on a tag (TAX-2). Keeping what is stored writes
/// nothing.
pub fn set_category_tax_bucket(
	data: &BudgetData,
	category: &CategoryId,
	bucket: Option<Bucket>,
) -> Result<Vec<Row>, CoreError> {
	data.categories
		.get(category)
		.filter(|found| !found.tombstone)
		.ok_or_else(|| CoreError::NotFound {
			entity: "category",
			id: category.to_string(),
		})?;
	let stored = data.category_meta.get(category);
	if stored.and_then(|meta| meta.tax_bucket.as_deref()) == bucket.map(Bucket::id) {
		return Ok(Vec::new());
	}
	let meta = stored.cloned().unwrap_or(CategoryMeta {
		kind: None,
		tax_bucket: None,
		archived_on: None,
	});
	Ok(vec![Row::CategoryMeta(CategoryMetaRow {
		category: category.clone(),
		meta: CategoryMeta {
			tax_bucket: bucket.map(|bucket| bucket.id().to_owned()),
			..meta
		},
	})])
}

/// Categories' buckets and tags' meanings as one change, each written as
/// `set_category_tax_bucket` or `set_tax_tag` writes it. Every category
/// must be live and every tag valid, or nothing is written. An entry that
/// keeps what is stored writes nothing, so a batch that changes nothing is
/// no change at all. A category or tag named twice takes its last entry.
pub fn set_tax_buckets(
	data: &BudgetData,
	categories: &[(CategoryId, Option<Bucket>)],
	tags: &[(String, Option<TagMeaning>)],
) -> Result<Vec<Row>, CoreError> {
	let mut rows = Vec::new();
	for (category, bucket) in last_entries(
		categories
			.iter()
			.map(|(category, bucket)| Ok((category.clone(), *bucket))),
	)? {
		rows.extend(set_category_tax_bucket(data, &category, bucket)?);
	}
	let tags = last_entries(
		tags.iter()
			.map(|(typed, meaning)| Ok((named_tag(typed)?, *meaning))),
	)?;
	for (tag, meaning) in tags {
		rows.extend(set_tax_tag(data, &tag, meaning)?);
	}
	Ok(rows)
}

/// `tag_text`, with a refusal that names the tag, since a batch holds many.
fn named_tag(typed: &str) -> Result<String, CoreError> {
	tag_text(typed).map_err(|error| match error {
		CoreError::Invalid(reason) => {
			let shown = typed.strip_prefix('#').unwrap_or(typed);
			CoreError::Invalid(format!("We can't map #{shown}. {reason}"))
		}
		other => other,
	})
}

/// Each key once, in the order first named, with its last value, so an
/// earlier entry for a key never reaches the stored data.
fn last_entries<K: PartialEq, V>(
	entries: impl Iterator<Item = Result<(K, V), CoreError>>,
) -> Result<Vec<(K, V)>, CoreError> {
	let mut kept: Vec<(K, V)> = Vec::new();
	for entry in entries {
		let (key, value) = entry?;
		match kept.iter_mut().find(|(seen, _)| *seen == key) {
			Some(slot) => slot.1 = value,
			None => kept.push((key, value)),
		}
	}
	Ok(kept)
}

/// The tag as Actual's `extractTagsFromText` would read it (TAX-1): one
/// leading `#` the user typed is dropped, and what's left must be a whole
/// tag, so it can't be blank or hold whitespace or another `#`.
pub fn tag_text(typed: &str) -> Result<String, CoreError> {
	let tag = typed.strip_prefix('#').unwrap_or(typed);
	if tag.is_empty() {
		return Err(CoreError::Invalid("Type a tag.".to_owned()));
	}
	if tag.chars().any(|c| c == '#' || is_js_whitespace(c)) {
		return Err(CoreError::Invalid(
			"A tag is one word with no spaces or # inside it.".to_owned(),
		));
	}
	Ok(tag.to_owned())
}

/// Maps a tag to a bucket or to exclude, or unmaps it with `None`. A mapped tag
/// gets a row in Actual's list if it has none, so its bucket follows a rename there (EXP-6.3).
pub fn set_tax_tag(
	data: &BudgetData,
	typed: &str,
	meaning: Option<TagMeaning>,
) -> Result<Vec<Row>, CoreError> {
	let tag = tag_text(typed)?;
	let bucket = meaning.map(|meaning| match meaning {
		TagMeaning::Bucket(bucket) => bucket.id().to_owned(),
		TagMeaning::Exclude => EXCLUDE.to_owned(),
	});
	if data.tax_tags.get(&tag) == bucket.as_ref() {
		return Ok(Vec::new());
	}
	let listed = bucket
		.as_ref()
		.and_then(|_| crate::tags::missing_tag(data, &tag));
	Ok(listed
		.into_iter()
		.chain([Row::TaxTag(TaxTag { tag, bucket })])
		.collect())
}

#[cfg(test)]
mod tests {
	use super::*;

	#[test]
	fn a_mapped_tag_is_in_actuals_list_so_a_rename_there_can_be_followed() {
		let mut data = BudgetData::empty(veritas_domain::BudgetType::Envelope);
		let rows = set_tax_tag(&data, "#med", Some(TagMeaning::Exclude)).unwrap();
		let [Row::Tag(tag), Row::TaxTag(_)] = rows.as_slice() else {
			panic!("{rows:?}");
		};
		assert_eq!((tag.name.as_str(), tag.tombstone), ("med", false));
		data.tags.insert(tag.id.clone(), tag.clone());
		assert_eq!(
			set_tax_tag(&data, "#med", Some(TagMeaning::Exclude))
				.unwrap()
				.len(),
			1
		);

		let id = tag.id.clone();
		data.tags.get_mut(&id).unwrap().tombstone = true;
		let rows = set_tax_tag(&data, "#med", Some(TagMeaning::Exclude)).unwrap();
		assert!(matches!(&rows[0], Row::Tag(tag) if tag.id == id && !tag.tombstone));
		assert_eq!(set_tax_tag(&data, "#other", None).unwrap(), []);
	}

	#[test]
	fn tag_text_follows_actuals_grammar() {
		assert_eq!(tag_text("#medical").unwrap(), "medical");
		assert_eq!(tag_text("Medical").unwrap(), "Medical");
		assert!(tag_text("##medical").is_err());
		assert!(tag_text("#").is_err());
		assert!(tag_text("").is_err());
		assert!(tag_text("rx refill").is_err());
		assert!(tag_text("rx\u{A0}refill").is_err());
		assert!(tag_text("med#rx").is_err());
	}
}
