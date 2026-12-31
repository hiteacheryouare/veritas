//! Actual 26.12's `filterCategoriesByConditions` and
//! `isSupportedCategoryCondition` (`spreadsheets/budgetDataQuery.ts:47-190`):
//! which categories a set of saved conditions can select, read in memory
//! from ids and names rather than through a transaction query. The spending
//! card's budget line and a custom report's rows use it.

use veritas_domain::{BudgetData, CoreError};
use veritas_rules::{JsPattern, UNSURE};

use crate::filter::filter_uses;
use crate::json::Json;
use crate::report_query::{like, normalise};

/// One category to test. Actual tests the "no category" row with `id` and
/// `group` both `None`.
#[derive(Clone, Copy)]
pub(crate) struct Candidate<'a> {
	pub id: Option<&'a str>,
	pub name: &'a str,
	pub group: Option<&'a str>,
}

enum Test {
	Is(Option<String>),
	IsNot(Option<String>),
	OneOf(Vec<Option<String>>),
	NotOneOf(Vec<Option<String>>),
	Contains(String),
	DoesNotContain(String),
	Matches(JsPattern),
	Everything,
}

struct Rule {
	group: bool,
	test: Test,
}

pub(crate) struct CategoryFilter {
	rules: Vec<Rule>,
	any: bool,
}

fn id(value: &Json) -> Option<String> {
	value.as_str().map(str::to_owned)
}

fn ids(value: Option<&Json>) -> Option<Vec<Option<String>>> {
	value?
		.as_array()?
		.iter()
		.map(|value| match value {
			Json::Null => Some(None),
			Json::String(text) => Some(Some(text.clone())),
			_ => None,
		})
		.collect()
}

fn is_id(value: Option<&Json>) -> bool {
	matches!(value, Some(Json::Null | Json::String(_)))
}

/// `None` when the condition can't be read in memory, which makes the whole
/// filter pass every category.
fn rule(condition: &Json) -> Result<Option<Rule>, CoreError> {
	let group = condition.get("field").and_then(Json::as_str) == Some("category_group");
	let value = condition.get("value");
	let text = value.and_then(Json::as_str);
	let test = match condition.get("op").and_then(Json::as_str) {
		Some("is") if is_id(value) => Test::Is(value.and_then(id)),
		Some("isNot") if is_id(value) => Test::IsNot(value.and_then(id)),
		Some("oneOf") => match ids(value) {
			Some(values) => Test::OneOf(values),
			None => return Ok(None),
		},
		Some("notOneOf") => match ids(value) {
			Some(values) => Test::NotOneOf(values),
			None => return Ok(None),
		},
		Some("contains") if text.is_some() => Test::Contains(normalise(text.unwrap_or_default())),
		Some("doesNotContain") if text.is_some() => {
			Test::DoesNotContain(normalise(text.unwrap_or_default()))
		}
		Some("matches") => match text {
			Some(source) if source.encode_utf16().count() > 256 => Test::Everything,
			Some(source) => {
				Test::Matches(JsPattern::new(source).map_err(|reason| filter_uses(&reason))?)
			}
			None => return Ok(None),
		},
		_ => return Ok(None),
	};
	Ok(Some(Rule { group, test }))
}

impl CategoryFilter {
	/// The category and category-group conditions among `conditions`, without
	/// a `customName`. With none, or one Actual can't read in memory, every
	/// category passes.
	pub(crate) fn new(conditions: &[Json], any: bool) -> Result<CategoryFilter, CoreError> {
		let mut rules = Vec::new();
		for condition in conditions {
			let custom = condition
				.get("customName")
				.is_some_and(|name| !matches!(name, Json::Null));
			let field = condition.get("field").and_then(Json::as_str);
			if custom || !matches!(field, Some("category" | "category_group")) {
				continue;
			}
			match rule(condition)? {
				Some(rule) => rules.push(rule),
				None => return Ok(CategoryFilter::everything()),
			}
		}
		Ok(CategoryFilter { rules, any })
	}

	pub(crate) fn everything() -> CategoryFilter {
		CategoryFilter {
			rules: Vec::new(),
			any: false,
		}
	}

	pub(crate) fn passes(
		&self,
		budget: &BudgetData,
		candidate: Candidate<'_>,
	) -> Result<bool, CoreError> {
		if self.rules.is_empty() {
			return Ok(true);
		}
		let mut results = Vec::with_capacity(self.rules.len());
		for rule in &self.rules {
			results.push(evaluate(rule, budget, candidate)?);
		}
		Ok(if self.any {
			results.contains(&true)
		} else {
			results.iter().all(|passed| *passed)
		})
	}
}

fn evaluate(rule: &Rule, budget: &BudgetData, candidate: Candidate<'_>) -> Result<bool, CoreError> {
	let key = if rule.group {
		candidate.group
	} else {
		candidate.id
	};
	let text: Option<String> = if rule.group {
		key.map(|key| {
			budget
				.category_groups
				.values()
				.find(|group| !group.tombstone && group.id.as_str() == key)
				.map_or_else(|| key.to_owned(), |group| group.name.clone())
		})
	} else {
		candidate.id.map(|_| candidate.name.to_owned())
	};
	let is = |value: &Option<String>| value.as_deref() == key;
	let contains = |needle: &str| {
		like(
			&format!("%{needle}%"),
			&normalise(text.as_deref().unwrap_or_default()),
		)
	};
	Ok(match &rule.test {
		Test::Is(value) => is(value),
		Test::IsNot(value) => !is(value),
		Test::OneOf(values) => values.iter().any(is),
		Test::NotOneOf(values) => !values.is_empty() && !values.iter().any(is),
		Test::Contains(needle) => contains(needle),
		Test::DoesNotContain(needle) => text.is_none() || !contains(needle),
		Test::Matches(pattern) => pattern
			.test(text.as_deref().unwrap_or_default())
			.map_err(|_| filter_uses(UNSURE))?,
		Test::Everything => true,
	})
}

#[cfg(test)]
mod tests {
	use veritas_domain::BudgetType;

	use super::*;

	const UNSURE_FILTER: &str = "One of this report's filters uses a regex we can't be sure we read the way Actual does. Change or remove that filter to show the report.";

	fn matching(pattern: &str) -> Result<CategoryFilter, CoreError> {
		let condition = serde_json::json!({"field": "category", "op": "matches", "value": pattern});
		CategoryFilter::new(&[Json::parse(&condition.to_string()).unwrap()], false)
	}

	fn message<T>(result: Result<T, CoreError>) -> String {
		match result {
			Err(CoreError::Invalid(message)) => message,
			Ok(_) => panic!("expected a refusal"),
			Err(other) => panic!("{other:?}"),
		}
	}

	#[test]
	fn a_category_regex_we_cant_read_is_refused_in_the_same_words_as_any_filter() {
		assert_eq!(message(matching("(a)\\1")), UNSURE_FILTER);

		let filter = matching("x").unwrap();
		let budget = BudgetData::empty(BudgetType::Envelope);
		let candidate = Candidate {
			id: Some("treats"),
			name: "Treats \u{1F600}",
			group: None,
		};
		assert_eq!(message(filter.passes(&budget, candidate)), UNSURE_FILTER);
	}
}
